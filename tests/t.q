// run from the repo root: QPATH=$PWD q tests/t.q
prom:use`prom
.t.e:{if[not value x;-1 x]}

a:([name:`metric_A; mtype:`counter;   help:"some description"; init:`]);
b:([name:`metric_B; mtype:`histogram; help:"some description"; labels:`method`status`handler; buckets:0.1 0.5 1 2.5]);
c:([name:`metric_C; mtype:`gauge;     help:"some description" ]);
d:([name:`metric_D; mtype:`summary;   help:"some description"; labels:`method`status`handler; quantiles:0.5 0.9 0.99; cacheLength:5000])
b:([name:`metric_B; mtype:`histogram; help:"some description"; labels:`method`status`handler; buckets:0.1 0.5 1 2.5]);
e:([name:`metric_E; mtype:`gauge;     help:"some description"; buckets:0.1 0.5 1 2.5]);

// create, init
t)0=count prom.metricMeta`
t)0=count prom.metrics`
prom.create d;
t)1=count prom.metricMeta`
prom.create a;
t)2=count prom.metricMeta`
t)1=count prom.metrics`
prom.create each (b;c);
prom.init[`metric_B;([method:"GET";status:"200";handler:"/hist"])]
prom.init[`metric_C;`]
prom.init[`metric_D;([method:"GET";status:"200";handler:"/summ"])]
t)4=count prom.metrics`
t)0=@[prom.create;e;0]

// maths
t)0=.[prom.inc;  (`metric_B;([method:"GET"; handler:"/hist"])); 0]
t)0=.[prom.inc;  (`metric_B;([method:"GET"; status:"200"; handler:"/hist"])); 0]
prom.inc[`metric_A;]each ``;
t)2=first exec first val from prom.metrics[] where metric=`metric_A
prom.incr[`metric_C;15;`]
t)15=first exec first val from prom.metrics[] where metric=`metric_C
t)0=.[prom.dec; (`metric_A;`); 0]
prom.decr[`metric_C;5;`];
t)10=first exec first val from prom.metrics[] where metric=`metric_C

// label keys in any order address one instance, named in definition order
prom.create([name:`metric_L;mtype:`counter;help:"labels";labels:`a`b]);
prom.inc[`metric_L;([a:`x;b:`y])]; prom.inc[`metric_L;([b:`y;a:`x])];
t)(enlist`$"a=\"x\",b=\"y\"")~exec label from prom.metrics[] where metric=`metric_L
t)(enlist 2)~exec first val from prom.metrics[] where metric=`metric_L
prom.del`metric_L

// an observation may be 0 (a request timed at 0 ns on a coarse clock), not negative
t)(::)~@[prom.obs[`metric_D;0;];([method:"GET";status:"200";handler:"/summ"]);{x}]
t)"observation must be >= 0"~@[prom.obs[`metric_D;-1;];([method:"GET";status:"200";handler:"/summ"]);{x}]
t)"value argument must be > 0"~@[prom.incr[`metric_A;0;];`;{x}]

// serving format (Prometheus text exposition)
prom.obs[`metric_D;0.2;([method:"GET";status:"200";handler:"/summ"])]
prom.obs[`metric_B;0.2;([method:"GET";status:"200";handler:"/hist"])]
s:prom.serve[]
t)0<count ss[s;"quantile=\"0.5\""]
t)0=count ss[s;"percentile"]
t)0<count ss[s;"le=\"+Inf\""]
t)0<count ss[s;"metric_B_bucket{method=\"GET\",status=\"200\",handler=\"/hist\",le=\"+Inf\"} 1"]   / histogram series need the _bucket suffix
t)0<count ss[s;"\nmetric_B_count{"]
t)0=count ss[s;"+inf\""]
t)0<count ss[s;"metric_B_count{method=\"GET\",status=\"200\",handler=\"/hist\"} 1"]

// handler overrides - every documented hook can be overridden, unknown names rejected
hooks:`on_poll`on_po`on_pc`on_wo`on_wc,raze{`$("before_";"after_"),\:x}each string`pg`ps`ph`pp`ws`ts
noop:{$[x like "after_*";{[tmp;msg;res]};{[a]}]}                 / after_* hooks are triadic, the rest monadic
t)all {(::)~.[prom.overRideInstHdlr;(x;noop x);0b]}each hooks
t)0b~.[prom.overRideInstHdlr;(`nope;{[a]});0b]

// override takes effect on the instrumented handler
prom.enableInstHdlr`ps;
fired:0b
prom.overRideInstHdlr[`before_ps;{[msg] fired::1b; prom.inc[`kdb_async_total;`]; .z.p}]
.z.ps "1+1"
t)fired
t)1=first exec first val from prom.metrics[] where metric=`kdb_async_total

// histogram bucket counts stay long after observations (no int/long mix)
t)7h=type value first exec val from prom.metrics[] where metric=`metric_B
// enableInstHdlr is silent
t)(::)~prom.enableInstHdlr`pg

// setv must not collapse the val column (fresh gauge set first, then a counter created)
prom.create([name:`metric_S;mtype:`gauge;help:"gauge set before anything else"])
prom.setv[`metric_S;1f;`]
t)0h=type exec val from prom.metrics[]
t)(::)~@[prom.create;([name:`metric_T;mtype:`counter;help:"counter after setv";init:`]);0b]
t)1=first exec first val from prom.metrics[] where metric=`metric_S

// exposition text ends with a newline (promtool rejects a missing terminator)
t)"\n"~last prom.serve[]

// websocket wrapper must return the handler's result (upstream #21 regression guard)
.z.ws:{value x}
prom.enableInstHdlr`ws;
t)2~.z.ws "1+1"
/ (kdb_ws_total is not asserted here: before_ws was replaced by a no-op in the override test above)

// collector registry: every registered collector runs on each serve, by name, replaceable
prom.create([name:`metric_R;mtype:`gauge;help:"set by a collector";init:`])
runs:0
prom.addCollector[`rows;{runs::runs+1; prom.setv[`metric_R;42f;`]}]
s:prom.serve[]
t)1=runs
t)0<count ss[s;"metric_R 42"]
prom.addCollector[`rows;{runs::runs+10}]                  / same name replaces, never stacks
prom.serve[];
t)11=runs
t)`rows in prom.collectors[]
// a failing collector is trapped and counted; the others still run and serve still answers
prom.addCollector[`boom;{'"kaboom"}]
s:prom.serve[]
t)21=runs
t)0<count ss[s;"prom_collector_errors_total{collector=\"boom\"} 1"]
prom.delCollector`boom
t)not `boom in prom.collectors[]
t)0b~@[prom.addCollector[`bad];42;0b]                / a collector must be a function

// request buckets are configurable, but only before the default metrics exist
t)0b~@[prom.setRequestBuckets;.001 .01;0b]           / enableInstHdlr already ran above: refused
t)(.25 .5 1 5 10)~prom.requestBuckets[]

// kdb_info and process start time arrive with the default metrics
s:prom.serve[]
t)0<count ss[s;"kdb_info{version=\""]
t)0<count ss[s;"process_start_time_seconds "]
