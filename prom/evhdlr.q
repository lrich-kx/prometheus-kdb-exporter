
// -------------------------------------------------------------------------------------- //
//                                    Default Metics                                      //
// -------------------------------------------------------------------------------------- //

// request-duration histogram buckets (seconds). The defaults suit slow HTTP-style requests; an
// in-memory q query is typically sub-millisecond, so set finer buckets for it, before the first
// enableInstHdlr call: PROM_REQUEST_BUCKETS=".0001,.001,.01,.1,1" or setRequestBuckets.
reqBuckets:.25 .5 1 5 10
if[count b:getenv`PROM_REQUEST_BUCKETS; reqBuckets:"F"$"," vs b]
setRequestBuckets:{[b]
    if[count activeStacks;'"request buckets must be set before enableInstHdlr"];
    if[not 9h=type b;'"buckets must be a float vector"];
    if[not all 0<1_deltas b;'"buckets must be strictly ascending"];
    reqBuckets::b;
    }
requestBuckets:{reqBuckets}

// request-duration summaries: on by default. Each keeps a window of observations (CACHELENGTH) that is
// sorted on every scrape, and each request observes into it, so a process whose dashboards read the
// histograms can turn them off, before the first enableInstHdlr call: PROM_REQUEST_SUMMARIES=0 or
// setRequestSummaries 0b. The kdb_*_summary_seconds metrics are then neither created nor served.
reqSummaries:not any (getenv`PROM_REQUEST_SUMMARIES)~/:(enlist "0";"false")   / ~, not in: in is element-wise on a string
setRequestSummaries:{[b]
    if[count activeStacks;'"request summaries must be set before enableInstHdlr"];
    if[not -1h=type b;'"request summaries must be a boolean"];
    reqSummaries::b;
    }
requestSummaries:{reqSummaries}

// process start (module load), seconds since the unix epoch, a long so serving keeps every digit
startSecs:`long$(.z.p-1970.01.01D0)div 1000000000

initEvHdlMetrics:{
    // build information, Prometheus "info" style: a gauge fixed at 1 carrying labels
    create([name:`kdb_info;mtype:`gauge;help:"kdb+ build: version, release date, os, cores";labels:`version`release`os`cores]);
    setv[`kdb_info;1;([version:`$string .z.K;release:`$string .z.k;os:.z.o;cores:`$string .z.c])];
    create([name:`process_start_time_seconds;mtype:`gauge;help:"process start time in seconds since the unix epoch";init:`]);
    setv[`process_start_time_seconds;startSecs;`];
    // request/handle counter instrumentation
    / number of open handles
    create([name:`kdb_handles_total; mtype:`gauge; help:"number of open handles (ipc and websocket)";init:`]);
    / number of requests counters
    create([name:`kdb_ipc_opened_total; mtype:`counter; help:"number of ipc sockets opened";init:`]);
    create([name:`kdb_ipc_closed_total; mtype:`counter; help:"number of ipc sockets closed";init:`]);
    create([name:`kdb_ws_opened_total;mtype:`counter;help:"number of websockets opened";init:`]);
    create([name:`kdb_ws_closed_total;mtype:`counter;help:"number of websockets closed";init:`]);
    create([name:`kdb_sync_total;mtype:`counter;help:"number of sync requests";init:`]);
    create([name:`kdb_async_total;mtype:`counter;help:"number of async requests";init:`]);
    create([name:`kdb_http_get_total;mtype:`counter;help:"number of http get requests";init:`]);
    create([name:`kdb_http_post_total;mtype:`counter;help:"number of http post requests";init:`]);
    create([name:`kdb_ws_total;mtype:`counter;help:"number of websocket messages";init:`]);
    create([name:`kdb_ts_total;mtype:`counter;help:"number of timer calls";init:`]);
    / number of error counters - NOTE on fusion lib these just blindly increment on each request - disabled here
    /create([name:`kdb_sync_err_total;mtype:`counter;help:"number of errors from sync requests";init:`]);
    /create([name:`kdb_async_err_total;mtype:`counter;help:"number of errors from async requests";init:`]);
    /create([name:`kdb_http_get_err_total;mtype:`counter;help:"number of errors from http get requests";init:`]);
    /create([name:`kdb_http_post_err_total;mtype:`counter;help:"number of errors from http post requests";init:`]);
    /create([name:`kdb_ws_err_total;mtype:`counter;help:"number of errors from websocket messages";init:`]);
    /create([name:`kdb_ts_err_total;mtype:`counter;help:"number of errors from timer calls";init:`]);
    // request duration instrumentation (summary and histogram for each instrument)
    / histograms
    bucketList:reqBuckets;
    create([name:`kdb_sync_histogram_seconds;mtype:`histogram;buckets:bucketList;help:"duration of sync requests";init:`]);
    create([name:`kdb_async_histogram_seconds;mtype:`histogram;buckets:bucketList;help:"duration of async requests";init:`])
    create([name:`kdb_http_get_histogram_seconds;mtype:`histogram;buckets:bucketList;help:"duration of http get requests";init:`]);
    create([name:`kdb_http_post_histogram_seconds;mtype:`histogram;buckets:bucketList;help:"duration of http post requests";init:`]);
    create([name:`kdb_ws_histogram_seconds;mtype:`histogram;buckets:bucketList;help:"duration of websocket messages";init:`]);
    create([name:`kdb_ts_histogram_seconds;mtype:`histogram;buckets:bucketList;help:"duration of timer calls";init:`]);
    / summaries
    quantList:(.25 .5 .75);
    if[reqSummaries;
      create([name:`kdb_sync_summary_seconds;mtype:`summary;quantiles:quantList; help:"duration of sync requests";init:`]);
      create([name:`kdb_async_summary_seconds;mtype:`summary;quantiles:quantList;help:"duration of async requests";init:`]);
      create([name:`kdb_http_get_summary_seconds;mtype:`summary;quantiles:quantList;help:"duration of http get requests";init:`]);
      create([name:`kdb_http_post_summary_seconds;mtype:`summary;quantiles:quantList;help:"duration of http post requests";init:`]);
      create([name:`kdb_ws_summary_seconds;mtype:`summary;quantiles:quantList;help:"duration of websocket messages";init:`]);
      create([name:`kdb_ts_summary_seconds;mtype:`summary;quantiles:quantList;help:"duration of timer calls";init:`])];
    // memory metrics gauges
    / set on polling
    create([name:`memory_usage_bytes;mtype:`gauge;help:"memory allocated";init:`]);
    create([name:`memory_heap_bytes;mtype:`gauge;help:"memory available in the heap";init:`]);
    create([name:`memory_heap_peak_bytes;mtype:`gauge;help:"maximum heap size so far";init:`]);
    create([name:`memory_heap_limit_bytes;mtype:`gauge;help:"limit on thread heap size";init:`]);
    create([name:`memory_mapped_bytes;mtype:`gauge;help:"mapped memory";init:`]);
    create([name:`memory_physical_bytes;mtype:`gauge;help:"physical memory available";init:`]);
    create([name:`kdb_syms_total;mtype:`gauge;help:"number of symbols";init:`]);
    create([name:`kdb_syms_memory_bytes;mtype:`gauge;help:"memory use of symbols";init:`]);
    }

// -------------------------------------------------------------------------------------- //
//                            Default Handler Instrumentation                             //
// -------------------------------------------------------------------------------------- //

// Default olFunc funcs are provided below which have setable customHdlrLogic function:
//  - on_po; on_pc; on_wo; on_wc; before_pg; after_pg; before_ps; after_ps; before_ph; after_pp; before_ws; after_ws; before_ts; after_ts; on_poll
//  - on_* is used to count open handles (gauge metric) and number of connections (counter metric)
//  - after_* and before_* are used to time requests (with both a summary and histogram metric)

// note po will start counting if handler instrument is enabled (via enableInstHdlr).
// if other handlers are open previous to this, [kdb_ipc_opened_total] will be < [kdb_handles_total]
po:{[f;hdl]on_po hdl;f hdl}
pc:{[f;hdl]on_pc hdl;f hdl}
wo:{[f;hdl]on_wo hdl;f hdl}
wc:{[f;hdl]on_wc hdl;f hdl}
pg:{[f;msg]tmp:before_pg msg;res:f msg;after_pg[tmp;msg;res];res}
ps:{[f;msg]tmp:before_ps msg;res:f msg;after_ps[tmp;msg;res];}
// note initial serve of metrics endpoint will only have mem states (after_ph only updated after serve)
// after_ph summaries will be available and served for subsequent endpoint polls - i.e. summary and histogram counts will be [kdb_http_get_total] -1
ph:{[f;msg]tmp:before_ph msg;if[METRICS_ENDPOINT~msg 0;on_poll[msg]];res:f msg;after_ph[tmp;msg;res];res} 
pp:{[f;msg]tmp:before_pp msg;res:f msg;after_pp[tmp;msg;res];res}                                         
ws:{[f;msg]tmp:before_ws msg;res:f msg;after_ws[tmp;msg;res];res}   / must return res: .z.ws replies to the client with it (upstream #21)
ts:{[f;dtm]tmp:before_ts dtm;res:f dtm;after_ts[tmp;dtm;res];}

// on metrics poll set memory metrics (.Q.w[])
memmetrics:`memory_usage_bytes`memory_heap_bytes`memory_heap_peak_bytes`memory_heap_limit_bytes`memory_mapped_bytes`memory_physical_bytes`kdb_syms_total`kdb_syms_memory_bytes
on_poll:{[msg] setv[;;`]'[memmetrics;value"f"$.Q.w[]];}

// for each handle
// - increment total handles
// - set number of open handles
on_po:{[msg]
  inc[`kdb_ipc_opened_total;`];
  setv[`kdb_handles_total;"f"$count .z.W;`];}
on_pc:{[msg]
  inc[`kdb_ipc_closed_total;`];
  setv[`kdb_handles_total;"f"$count .z.W;`];}
on_wo:{[msg]
  inc[`kdb_ws_opened_total;`];
  setv[`kdb_handles_total;"f"$count .z.W;`];}
on_wc:{[msg]
  inc[`kdb_ws_closed_total;`];
  setv[`kdb_handles_total;"f"$count .z.W;`];}

// for each before
// - increment qry counter
// - return timestamp
before:{[cntr;msg] inc[cntr;`]; .z.p};

// for each after
// - determine duration
// - add duration to summary and history observations
after:{[hist;summ;tmp;msg;res]
      tm:(10e-10)*.z.p-tmp;
      obs[hist;tm;`];
      if[reqSummaries; obs[summ;tm;`]];};

// programmatically define before/afters for each handler, the metric names built once here
beforeOf:{before`$"kdb_",x,"_total"}
afterOf:{after . `$"kdb_",/:x,/:("_histogram_seconds";"_summary_seconds")}
before_pg:beforeOf"sync"
after_pg :afterOf"sync"
before_ps:beforeOf"async"
after_ps :afterOf"async"
before_ph:beforeOf"http_get"
after_ph :afterOf"http_get"
before_pp:beforeOf"http_post"
after_pp :afterOf"http_post"
before_ws:beforeOf"ws"
after_ws :afterOf"ws"
before_ts:beforeOf"ts"
after_ts :afterOf"ts"

// -------------------------------------------------------------------------------------- //
//                                  Configure/Override APIS                                //
// -------------------------------------------------------------------------------------- //

// hooks available for override: on_* handlers plus before/after pairs for each request handler
instHooks:`on_poll`on_po`on_pc`on_wo`on_wc,raze{`$("before_";"after_"),\:x}each string`pg`ps`ph`pp`ws`ts

// user can set on_*, before/after_* once defaults enabled
overRideInstHdlr:{[funcName;func]
      if[not funcName in instHooks;'"Provided function not available for override"];
      .z.m[funcName]:func;
      }

// list of possible active default(s)
defaultStacks:([
    po:{overLoadHdlr[`.z.po;po]};
    pc:{overLoadHdlr[`.z.pc;pc]};
    wo:{overLoadHdlr[`.z.wo;wo]};
    wc:{overLoadHdlr[`.z.wc;wc]};
    pg:{overLoadHdlr[`.z.pg;pg]};
    ps:{overLoadHdlr[`.z.ps;ps]};
    ph:{overLoadHdlr[`.z.ph;ph]};
    pp:{overLoadHdlr[`.z.pp;pp]};
    ws:{overLoadHdlr[`.z.ws;ws]};
    ts:{overLoadHdlr[`.z.ts;ts]}
    ])

// user activated defaults
activeStacks:()
enableInstHdlr:{[hdlrs]
    if[not count activeStacks;initEvHdlMetrics[]];
    if[not all hdlrs in `po`pc`wo`wc`pg`ps`ph`pp`ws`ts;'"Handler override non-existent"];
    if[any hdlrs in activeStacks;'"Handle(s) already customized"];
    activeStacks,:hdlrs;
    {defaultStacks[x][]} each hdlrs;
    }