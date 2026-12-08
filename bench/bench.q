// per-call cost of the metric update paths, the instrumented handlers and the scrape, in us per op
// run from the repo root: QPATH=$PWD q bench/bench.q -q </dev/null
// each case is timed as a batch of n calls: one warm-up batch, then the best of 3
prom:use`prom
P:.m.prom                                                 / module internals, for on_poll and serve

run:{[n;f] t0:.z.p; do[n;f[]]; 1e-3*(.z.p-t0)%n}          / mean us/op over one batch of n calls
bench:{[nm;n;f] run[n;f]; us:min run[n] each 3#f; -1 (-28$nm),": ",.Q.f[3;us]," us/op"; us}

q:"sum til 5000"                                          / a few us: .z.p ticks in us, and a 0 ns request was rejected by obs
.z.ts:{value q}
prom.enableInstHdlr`po`pg`ps`ts;                           / creates the default metrics
prom.create([name:`bench_c;mtype:`counter;help:"bench counter";init:`]);
prom.create([name:`bench_g;mtype:`gauge;help:"bench gauge";init:`]);
prom.create([name:`bench_cl;mtype:`counter;help:"labelled counter";labels:`method`code]);
prom.create([name:`bench_new;mtype:`counter;help:"a new label every call";labels:enlist`id]);
prom.create([name:`bench_h;mtype:`histogram;help:"bench histogram";init:`]);
prom.create([name:`bench_hl;mtype:`histogram;help:"labelled histogram";labels:`method`code]);
prom.create([name:`bench_s;mtype:`summary;help:"bench summary";init:`]);   / default CACHELENGTH window

/ fill every summary the cases touch, so each runs with a full window of unsorted values
/ (a sorted window would flatter serve: its quantiles sort each window)
w:1+first prom.metricMeta[][`bench_s;`cacheLength]
-1"filling 4 summary windows (",string[w]," observations each)";
{prom.obs[x;;`] each 1e-6+w?1e-3} each `bench_s`kdb_sync_summary_seconds`kdb_async_summary_seconds`kdb_ts_summary_seconds;
lbl:([method:`GET;code:`200])
.b.id:0

cases:(
    ("inc counter";               20000; {prom.inc[`bench_c;`]});
    ("setv gauge";                20000; {prom.setv[`bench_g;1f;`]});
    ("inc labelled counter";      20000; {prom.inc[`bench_cl;lbl]});
    ("obs histogram";             20000; {prom.obs[`bench_h;.003;`]});
    ("obs labelled histogram";    20000; {prom.obs[`bench_hl;.003;lbl]});
    ("obs summary (full)";        20000; {prom.obs[`bench_s;.003;`]});
    ("wrapped .z.po (on_po)";     20000; {.z.po 0i});
    ("native value";              20000; {value q});
    ("wrapped .z.pg";             20000; {.z.pg q});
    ("wrapped .z.ps";             20000; {.z.ps q});
    ("wrapped .z.ts";             20000; {.z.ts .z.p});
    ("on_poll (memory gauges)";    2000; {P.on_poll`});
    ("serve (full windows)";         20; {P.serve[]});
    ("inc first-seen label";       2000; {prom.inc[`bench_new;([id:.b.id+:1])]});   / adds 8000 instances: keep last
    ("inc labelled, 8000 labels";  20000; {prom.inc[`bench_new;([id:.b.id])]});   / the newest label set
    ("serve (+8000 instances)";      20; {P.serve[]}))
r:(`$cases[;0])!bench .' cases;
-1 (-28$"pg overhead"),": ",.Q.f[3;r[`$"wrapped .z.pg"]-r`$"native value"]," us/op";
-1 "instances: ",string count prom.metrics[];
exit 0
