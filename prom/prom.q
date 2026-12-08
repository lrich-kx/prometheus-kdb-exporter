
// -------------------------------------------------------------------------------------- //
//                                    Initialization                                      //
// -------------------------------------------------------------------------------------- //

// set config from env vars
if[not count METRICS_ENDPOINT:getenv`METRICS_ENDPOINT;METRICS_ENDPOINT:"metrics"];
CACHELENGTH:100000^"I"$getenv`CACHELENGTH

// endpoint
-1"NOTE: setting .z.ph for /",METRICS_ENDPOINT;
.z.ph_orig:.z.ph
.z.ph:{[msg] $[METRICS_ENDPOINT~msg 0; .h.hy[`txt] serve[]; .z.ph_orig msg]}

// init vals
metricMeta:([]);
.z.M.metrics set ([] metric:`$();mtype:`$();label:`$();total:`float$();cnt:`long$();val:());
// lookups kept beside them so an update goes straight to its definition and row, never scanning:
// (the null-symbol sentinel keeps the values a general list: dictionaries would collapse to a table)
mdef:(enlist`)!enlist(::);       / metric -> its definition, flipped as validateLabels and validateOp read it
rows:(`$())!();                  / metric -> (labels;row indices into metrics), in step with the table
                                 / (labels carry `u#, so finding one is a hash lookup at any cardinality)

// -------------------------------------------------------------------------------------- //
//                                         APIs                                           //
// -------------------------------------------------------------------------------------- //

// validate API args on create
validateCreate:{[args]
    if[args[`name] in key metricMeta;'"Metric already defined"];
    if[not all key[args] in `name`mtype`labels`help`quantiles`buckets`cacheLength`init;'"Unsupported keys provided"];
    if[not all `name`mtype`help in key args;'"Minimum keys missing"];
    if[not args[`mtype] in `summary`gauge`histogram`counter;'"Invalid metric type"];
    if[args[`mtype] in `gauge`counter; if[any `quantiles`buckets`cacheLength in key args;'"args not accepted for counter/gauge metric"]];
    if[`histogram~args[`mtype];
        if[any `quantiles`cacheLength in key args;'"args not accepted for histogram metric"];
        if[not `buckets in key args;args[`buckets]:(.25 .5 1 5 10)]
        ];
    if[`summary~args[`mtype];
        if[`buckets in key args;'"args not accepted for summary metric"];
        if[not `quantiles in key args;args[`quantiles]:(.25 .5 .75)];
        if[not `cacheLength in key args;args[`cacheLength]:CACHELENGTH]
        ];
    :args;
    }

// the rules an operation must pass for a metric type. op is "+" incr, "-" decr, ":" setv, " " obs
opRule:{[mtype;op]
    if[":"~op; if[not `gauge~mtype;'"set option only available on gauge metric"]];
    if[mtype~`counter; if[not "+"~op;'"counters can only be incremented/increased - operation not allowed"]];
    if[" "~op; if[not mtype in `summary`histogram;'"observations only available on histogram or summary metric"]];
    if[(not " "~op) and mtype in `summary`histogram;'"only observations allowed on histogram/summary metric"];
    }

// the rules depend only on (mtype;op), so run them once here: opErr[mtype;op] is the first message
// they raise, "" when the operation is allowed
ops:`incr`decr`setv`obs
opErr:{x!{[m] ops!{[m;o] @[{opRule[x;y];""}m;o;::]}[m] each "+-: "} each x}`counter`gauge`histogram`summary

// validate operation
validateOp:{[mtype;op;vl]
    $[`obs~op; if[vl<0;'"observation must be >= 0"];   / 0 is a valid observation, e.g. a request timed at 0 ns
      (not `setv~op) and vl<=0; '"value argument must be > 0"];
    if[count e:opErr[mtype;op];'e];
    }

// return label string for downstream logic
validateLabels:{[mmeta;labels]
       useLabels:`labels in key mmeta;
       $[useLabels;if[`~labels;'"labels required"];$[not `~labels;'"labels not accepted";:`]];
       lkeys:raze mmeta`labels;
       if[not lkeys~key labels;          / keys given in definition order cannot fail either check
           if[count key[labels] except lkeys;'"label keys not found"];
           if[count lkeys except key labels;'"missing labels"]];
       :makeLabel[raze[lkeys]!labels@lkeys]; // order labels naming as per creation order
       }

// create metric meta - all instances based against this
create:{[args]
    args:validateCreate[args];
    metricMeta[args`name]:enlist args;
    mdef[args`name]:flip enlist args,$[`histogram~args`mtype;enlist[`bounds]!enlist"f"$args[`buckets],0W;()!()];
    rows[args`name]:(`u#`$();`long$());
    if[`init in key args; initMetric[args`name;args`init]];
    }

// delete metric class and all instances
del:{[met]
    metricMeta _: met;
    mdef _: met;
    delete from .z.M.metrics where metric=met;
    reindex[];
    }

// rebuild rows from the table after a delete has shifted the row numbers
reindex:{rows::key[mdef]!{[t;m] exec (`u#label;i) from t where metric=m}[.z.M.metrics] each key mdef;}

// row of an instance, null if it does not exist yet
rowOf:{[met;lbl] r:rows met; r[1] r[0]?lbl}

// update metric table with initial value(s)
initMetricVals:{[mmeta;labels]
    (metric;mtype):raze mmeta[`name`mtype];
    i:count metrics;
    if[mtype in `counter`gauge; initVal:enlist 0];
    if[`summary~mtype; initVal:()];
    if[`histogram~mtype;buckets:raze mmeta[`buckets]; initVal:(buckets,0W)!(count[buckets]+1)#0];
    $[mtype in `summary`histogram;
        .z.M.metrics upsert ([metric:metric;mtype:mtype;total:0f;cnt:0;val:initVal;label:labels]);
        .z.M.metrics upsert ([metric:metric;mtype:mtype;val:initVal;label:labels])
        ];
    rows[metric;0],:labels; rows[metric;1],:i;   / appended in place: `u# is kept, nothing is copied
    }

// the instance table as metrics[] returns it: each summary window in observation order, oldest first
instances:{
    if[not count s:where `summary=(t:metrics)`mtype; :t];
    @[t;`val;@[;s;:;{$[count y;(x mod count y) rotate y;y]}'[t[`cnt]s;t[`val]s]]]
    }

getMetric:{[metric] if[(::)~m:mdef metric;'"metric not found"];m}   / an unknown (or null) name finds the sentinel

// init a new instance of a metric
initMetric:{[met;labels]
       mmeta:getMetric[met];
       lbl:validateLabels[mmeta;labels];
       if[not null rowOf[met;lbl];'"metric instance already exists"];
       initMetricVals[mmeta;lbl];
       }

// update one instance (row i) in place: a counter or gauge by its operation, else by metric type
opFns:`incr`decr`setv!({[i;vl] metrics[i;`val]+:vl;};{[i;vl] metrics[i;`val]-:vl;};{[i;vl] metrics[i;`val]:(),vl;})   / (), keeps val a list (setv would otherwise store an atom)
tally:{[i;vl] metrics[i;`total]+:`float$vl; metrics[i;`cnt]+:1;}
// bounds is the bucket keys as floats, set on create: comparing against the mixed (buckets,0W) keys is slower
updHist:{[mm;i;vl] tally[i;vl]; d:metrics[i;`val]; metrics[i;`val]:d+vl<=first mm`bounds;}   / (+: cannot amend a dictionary cell)
// a summary keeps its last cacheLength+1 observations (what the earlier copy-then-append kept) in a
// ring: append until it is full, then overwrite the oldest in place. instances[] restores the order.
updSumm:{[mm;i;vl]
    c:metrics[i;`cnt]; tally[i;vl];
    $[c<r:1+0|first mm`cacheLength; metrics[i;`val],:`float$vl; metrics[i;`val;c mod r]:`float$vl];
    }

// generic metric upd for all mtypes - init new instance before operation (non-existent)
updMetric:{[met;vl;lbl;op]
    mmeta:getMetric[met];
    lbl:validateLabels[mmeta;lbl];
    validateOp[mtype:first mmeta`mtype;op;vl];
    if[null i:rowOf[met;lbl]; initMetricVals[mmeta;lbl]; i:rowOf[met;lbl]];
    $[`summary~mtype; updSumm[mmeta;i;vl]; `histogram~mtype; updHist[mmeta;i;vl]; opFns[op][i;vl]];
    }

// projections for methods
decr:{updMetric[x;y;z;`decr]}; incr:{updMetric[x;y;z;`incr]}; setv:{updMetric[x;y;z;`setv]}; obs:{updMetric[x;y;z;`obs]}; inc:incr[;1;]; dec:decr[;1;]

// -------------------------------------------------------------------------------------- //
//                                         Serving                                        //
// -------------------------------------------------------------------------------------- //

// write metric header
writeHdr:{raze each ("# HELP ";"# TYPE "),'string[x],/:" ",'(metricMeta[x;`help];string metricMeta[x;`mtype])} 

// calculate provided percentiles on poll
quantile:{[q;x]r[0]+(p-i 0)*last r:0^deltas asc[x]i:0 1+\:floor p:q*-1+count x}                                

// used for label values - adjusting for histogram
wrapstring:{"\"",$[x~"0W";"+Inf";x],"\""}                                                                     

// make the label string based on kv pairs for creating distinct instruments for a give metric
makeLabel:{`$"," sv string[key x],/'"=",/'wrapstring each string value x}                                      
                                              
// create combined metric label for each agg'd metrics (based on tag)
// tag parametrized (used `le for histogram, `quantile for summary here)
makeCombLabel:{[tag;k;v;l]                                                                                     
    metricLabel:{string[x],/:"=",/:wrapstring each string y}[tag;k];
    if[not `~l;metricLabel:string[l],/:",",'metricLabel];
    ("{",'metricLabel,\:"} "),'string v
    }

// create sum and count label for agg'd metrics (from total and cnt columns)
makeExtraLabel:{[data] ("_sum";"_count"),'{$[not `~x;"{",string[x],"} ";" "]}[data`label],/:string(data`total`cnt)}

// format each metric (each table row) for serving
fmtMetric:{[data];
    (name;mtype;label):data`metric`mtype`label;
    if[mtype~`histogram;
        d:data`val;
        :((string[name],"_bucket"),/:makeCombLabel[`le;key d;get d;label]),string[name],/:makeExtraLabel[data]
        ];

    if[mtype~`summary;
        v:data`val;
        / init value is () - if served display this as 0
        if[not count v; v:enlist 0];
        pctl:raze metricMeta[name;`quantiles];
        :string[name],/:makeCombLabel[`quantile;pctl;quantile[pctl;v];label],makeExtraLabel[data]
        ];

    if[mtype in `gauge`counter;
        v:first data`val;
        $[not `~label;res:"{",string[label],"} ",string v;res:" ",string v];
        :enlist string[name],res
        ];
    }

// counters and gauges: one line per instance, built for all of a metric's instances at once
fmtScalar:{[t]
    pre:"{",/:string[l:t`label],\:"} ";
    pre[w]:count[w:where null l]#enlist" ";
    string[first t`metric],/:pre,'string first each t`val
    }

// write all metrics to a servable string
// for each metric, fmt each submetric (i.e. each label) - for a single metric there can be multiple row values, one per label set and add the header
writeMetric:{[met]
    t:select from .z.M.metrics where metric=met;
    "\n" sv writeHdr[met],$[(first t`mtype) in `gauge`counter; fmtScalar t; raze fmtMetric each t]
    }
serve:{runCollectors[]; if[not count mets:distinct exec metric from .z.M.metrics;:""]; ("\n" sv writeMetric each mets),"\n"};   / exposition format requires a terminating newline

// -------------------------------------------------------------------------------------- //
//                                   Collector registry                                   //
// -------------------------------------------------------------------------------------- //

// named functions run on every serve, to set gauges from process state just before a scrape.
// One slot per name: adding an existing name replaces it. The null-symbol sentinel keeps the
// dictionary's values a general list.
collectorFns:(enlist`)!enlist(::)
addCollector:{[nm;fn] if[not -11h=type nm;'"collector name must be a symbol"]; if[not (type fn) within 100 112h;'"collector must be a function"]; collectorFns[nm]:fn;}
delCollector:{[nm] collectorFns _: nm;}
collectors:{key[collectorFns] except `}

// a failing collector must not stop the scrape: trap it, count it, say so on stderr
collectorFailed:{[nm;e]
    if[not `prom_collector_errors_total in key metricMeta;
        create([name:`prom_collector_errors_total;mtype:`counter;help:"collector failures during a scrape";labels:enlist`collector])];
    inc[`prom_collector_errors_total;([collector:nm])];
    -2"prom: collector ",string[nm]," failed: ",$[10h=type e;e;string e];
    }
runCollectors:{{[nm] @[collectorFns nm;::;collectorFailed nm]} each collectors[];}

// -------------------------------------------------------------------------------------- //
//                         Handler Override and Packaged Defaults                          //
// -------------------------------------------------------------------------------------- //

// base event handlers (for stacking on)
baseHdlrs:([zpo:{[x]};zpc:{[x]};zwo:{[x]};zwc:{[x]};zpg:value;zps:value;zph:{[x]};zpp:{[x]};zws:{[x]};zts:{[x]}])

// NOTE these need to be set post any other .z* definition - defining .z* post overload will overide it
// this creates a new overloaded function and projects with existing, or default (baseHdlrs), handler function
//  - i.e. hdlrFunc:olFunc[existingHdlrFunc;]
// olFunc function should have:
//  - signature => olFunc[existingHdlrFunc;argToExistingHdlrFunc]
//  - at minimum needs to call existingHdlrFunc[argToExistingHdlrFunc]
//  - custom handler logic before and/or after existingHdlrFunc func call (ideally wrapped in a function for readability)
//  - when overloading pg and ps, needs to return the result of existingHdlrFunc[argToExistingHdlrFunc]
// existingFunc[argToExistingFunc] and associate argToExistingFunc are:
//   - handle    => .z.po[hdl]; .z.pc[hdl]; .z.wo[hdl]; .z.wc[hdl]
//   - message   => .z.pg[msg]; .z.ps[msg]; .z.ws[msg]; .z.ph[msg]; .z.pp[msg]
//   - timestamp => .z.ts[dtm]

overLoadHdlr:{[hdlr;olFunc]
    if[`err~hdlrDef:@[value;hdlr;`err];hdlrDef:baseHdlrs[`$ssr[string hdlr;".";""]]];
    hdlr set olFunc[hdlrDef]
    }