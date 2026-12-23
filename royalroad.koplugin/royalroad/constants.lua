return {
    BASE_URL        = "https://www.royalroad.com",
    USER_AGENT      = "Mozilla/5.0 (compatible; KOReader/1.0)",

    HTTP = {
        CONNECT_TIMEOUT = 10,
        TOTAL_TIMEOUT   = 60,
    },

    NETWORK = {
        SCHEDULE_DELAY      = 0.1,
        YIELD_DELAY         = 0.01,
        -- Page cache is per-URL and shared across all callers within a session.
        -- A story page fetched for update-checking will satisfy a subsequent
        -- fetchPageCached call for the same URL within this window.
        PAGE_CACHE_TTL      = 300,
        DEFAULT_RATE_LIMIT  = 1.5,
        RATE_LIMIT_BACKOFF  = 2, -- blocks the UI thread: 2+4+6 s worst case, then the caller stops and keeps what it has
    },

    CACHE = {
        -- Must cover the largest page the downloads list can show (mosaic 8x8),
        -- or loading one page evicts covers that page is still drawing.
        MAX_COVERS = 64,
    },

    SEARCH = {
        MAX_RESULTS   = 20,
        URL_PATH      = "/fictions/search?title=",
    },

    DEFAULTS = {
        MOSAIC_COLS     = 3,
        MOSAIC_ROWS     = 2,
        VIEW_MODE       = "list",
        SORT_MODE       = "title",
        COLLECTION_NAME = "Royal Road",
        AUTO_UPDATE_DELAY = 10, -- seconds before "Update All" starts by itself; 0 = never
    },
}
