// run from the repo root: QPATH=$PWD q tests/buckets.q -q </dev/null
// configurable request buckets need a fresh process (they must be set before enableInstHdlr)
prom:use`prom
.t.e:{if[not value x;-1 x]}
t)0b~@[prom.setRequestBuckets;`a`b;0b]               / must be floats
t)0b~@[prom.setRequestBuckets;.5 .1;0b]              / must be ascending
prom.setRequestBuckets .0001 .001 .01 .1 1;
t)(.0001 .001 .01 .1 1)~prom.requestBuckets[]
prom.enableInstHdlr`pg;
.z.pg "1+1";
s:prom.serve[]
t)0<count ss[s;"kdb_sync_histogram_seconds_bucket{le=\"0.0001\"}"]
t)0=count ss[s;"kdb_sync_histogram_seconds_bucket{le=\"0.25\"}"]
// the default pg hooks count a sync request once and observe its duration once in each duration metric
/ (a query of some us: .z.p ticks in us, and a request timed at 0 would be rejected by obs)
pgn:{m:prom.metrics[]; (exec first first val from m where metric=`kdb_sync_total),{[m;x] exec first cnt from m where metric=x}[m] each `kdb_sync_histogram_seconds`kdb_sync_summary_seconds}
n0:pgn[]
t)4999950000=.z.pg "sum til 100000"
t)(n0+1)~pgn[]
-1"buckets.q done";
exit 0
