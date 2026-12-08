// run from the repo root: QPATH=$PWD q tests/exposition.q -q </dev/null
// Pins the served text, the instance table and the validation errors against tests/exposition.golden,
// so a change to the update path can be checked for identical output (the -8! line is byte-exact). A fresh process: no default
// metrics, no collectors. Regenerate the golden file only for an intended output change:
//   QPATH=$PWD q tests/exposition.q -q -regen </dev/null
prom:use`prom
\c 2000 2000
.t.e:{if[not value x;-1 x]}

prom.create([name:`c_total;mtype:`counter;help:"a counter";init:`]);
t)(enlist enlist 0)~exec val from prom.metrics[]           / a lone counter: val stays a list of lists
prom.create([name:`g;mtype:`gauge;help:"a gauge";labels:`host]);
prom.create([name:`h_seconds;mtype:`histogram;help:"a histogram";labels:`method`code;buckets:.1 .5 1]);
prom.create([name:`s_seconds;mtype:`summary;help:"a summary";quantiles:.1 .5 .9;cacheLength:5;init:`]);
prom.create([name:`sl_seconds;mtype:`summary;help:"a labelled summary";labels:`method;quantiles:.25 .5 .75;cacheLength:3]);

ov:{.01*1+(x*37) mod 101}                                  / deterministic, unordered observations
n:0                                                       / observations made so far
out:()                                                    / one record per checkpoint
// observe k more values on every instrument, then record the served text and the instance table
upto:{[k]
    {prom.obs[`s_seconds;ov n;`];
     prom.obs[`sl_seconds;ov n+50;([method:`GET])];
     prom.obs[`sl_seconds;ov n+80;([method:"POST"])];
     prom.obs[`h_seconds;ov n;([method:"GET";code:"200"])];
     prom.obs[`h_seconds;.5;([method:`PUT;code:`500])];    / on a bucket bound: counted in le="0.5"
     prom.inc[`c_total;`];
     prom.incr[`g;.5;([host:`a])];
     prom.decr[`g;.25;([host:`a])];
     prom.setv[`g;`float$n;([host:"b"])];
     n::n+1} each til k;
    m:prom.metrics[];
    out,:enlist "## after ",string[n]," observations\n",prom.serve[],("\n" sv -3!'m),"\n",raze[string -8!m],"\n";
    }

/ summary windows: empty, partly filled, exactly full (cacheLength+1 kept), then wrapping
upto 0; upto 1; upto 2; upto 2; upto 1; upto 1; upto 5; upto 7

/ validation errors, and a rejected update leaves no trace
err:{[f;a] $[10h=type r:.[f;a;{x}];r;"ok"]}         / the message, or ok when the call succeeds
errs:(
    err[prom.inc;(`nope;`)];
    err[prom.inc;(`g;`)];
    err[prom.inc;(`c_total;([host:`a]))];
    err[prom.incr;(`g;1;([host:`a;dc:`x]))];
    err[prom.obs;(`h_seconds;.1;([method:`GET]))];
    err[prom.incr;(`c_total;-1;`)];
    err[prom.incr;(`c_total;0;`)];
    err[prom.setv;(`c_total;1;`)];
    err[prom.decr;(`c_total;1;`)];
    err[prom.obs;(`g;1;([host:`a]))];
    err[prom.inc;(`h_seconds;([method:`GET;code:`200]))];
    err[prom.obs;(`s_seconds;-1;`)];
    err[prom.obs;(`s_seconds;0;`)];
    err[prom.init;(`c_total;`)];
    err[prom.init;(`nope;`)];
    err[prom.create;enlist([name:`c_total;mtype:`counter;help:"again"])])
out,:enlist "## errors\n","\n" sv errs;
out,:enlist "## after the errors\n",prom.serve[];

/ deleting a metric shifts the rows after it: later updates must still land on the right instance
prom.del`h_seconds;
prom.inc[`c_total;`];
prom.create([name:`h_seconds;mtype:`histogram;help:"recreated";labels:`method`code;buckets:enlist 1f]);
prom.init[`g;([host:`c])];
upto 3

/ many instances of one counter and one gauge, with symbol and string label values, long and float values
prom.create([name:`many_total;mtype:`counter;help:"many label sets";labels:`id`kind]);
prom.create([name:`many_g;mtype:`gauge;help:"many label sets";labels:enlist`id]);
{prom.incr[`many_total;1+x mod 7;([id:`$"i",string x;kind:$[x mod 2;"odd";`even]])]} each til 200;
{prom.setv[`many_g;$[x mod 3;x%8;x];([id:string x])]} each til 200;
out,:enlist "## many instances\n",prom.serve[];

golden:`$":tests/exposition.golden"
txt:"\n" vs "\n" sv out
if[`regen in `$1_'.z.x; golden 0: txt; -1"wrote ",1_string golden; exit 0]
want:read0 golden
t)want~txt
if[not want~txt; -1"first difference at line ",string[1+i],"\n  expected: ",(want i),"\n  got:      ",txt i:first where not (c#want)~'(c:max count each(want;txt))#txt]
exit 0
