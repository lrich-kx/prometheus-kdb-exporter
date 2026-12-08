// load prometheus library
\l ::prom.q

// load in default event handlers
\l ::evhdlr.q

// public functions
export:([
    create;inc;incr;dec;decr;setv;obs;del;init:initMetric;  // methods
    metrics:{instances[]};metricMeta:{metricMeta};             // current metrics
    overLoadHdlr;                                          // overload a handler
    enableInstHdlr;overRideInstHdlr;                       // enable and customize default metrics 
    addCollector;delCollector;collectors;                  // collectors run on every serve
    setRequestBuckets;requestBuckets;                      // request-duration histogram buckets
    setRequestSummaries;requestSummaries;                  // request-duration summaries on or off
    serve                                                  // what is served to poll endpoint
    ])