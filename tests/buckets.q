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
-1"buckets.q done";
exit 0
