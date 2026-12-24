-- Standalone first-download tests, no network:
--   cd /usr/lib/koreader && ./luajit /path/to/royalroad.koplugin/test_downloader.lua
local koreader = os.getenv("KOREADER_DIR") or "."
package.path  = koreader .. "/?.lua;" .. koreader .. "/frontend/?.lua;" .. koreader .. "/common/?.lua;" .. arg[0]:gsub("[^/]*$", "") .. "?.lua;" .. package.path
package.cpath = koreader .. "/common/?.so;" .. koreader .. "/libs/?.so;" .. package.cpath

local function stub(name, value)
    package.loaded[name] = value
    package.preload[name] = function() return value end
end

local shown, scheduled = {}, {}
local UIManager = {
    show = function(_, widget) shown[#shown + 1] = widget end,
    close = function() end,
    setDirty = function() end,
    preventStandby = function() end,
    allowStandby = function() end,
    scheduleIn = function(_, delay, callback)
        scheduled[#scheduled + 1] = { delay = delay, callback = callback }
    end,
}
local function widget(name)
    return {
        new = function(_, opts)
            opts = opts or {}
            opts._widget = name
            return opts
        end,
    }
end

for _, name in ipairs({
    "ffi/blitbuffer", "ui/widget/button", "ui/widget/buttondialog",
    "ui/widget/buttontable", "ui/widget/container/centercontainer",
    "device", "ui/font", "ui/widget/container/framecontainer",
    "ui/geometry", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
    "ui/widget/imagewidget", "ui/widget/infomessage", "ui/widget/inputdialog", "ui/widget/inputtext",
    "ui/widget/progresswidget", "ui/renderimage", "ui/size",
    "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/titlebar",
    "ui/widget/verticalgroup", "ui/widget/verticalspan",
    "libs/libkoreader-lfs", "ui/network/manager", "util",
}) do
    stub(name, widget(name))
end
stub("ui/uimanager", UIManager)
stub("socket", { gettime = function() return 0 end })
stub("logger", { info = function() end, warn = function() end, err = function() end })
stub("ffi/util", { template = function(s) return s end })
stub("gettext", function(s) return s end)
stub("datetime", { secondsToClockDuration = function(format, seconds) return format .. ":" .. seconds end })
G_reader_settings = { readSetting = function(_, _, default) return default end } -- luacheck: ignore
local next_cover
stub("royalroad/widgets", { extractEpubCover = function() return next_cover end })
package.loaded["util"].fileExists = function() return false end
package.loaded["util"].makePath = function() return nil, "no cache dir in tests" end

local D = require("royalroad/downloader")
local C = require("royalroad/constants")

local function url(id) return C.BASE_URL .. "/fiction/7/x/chapter/" .. id .. "/c" end

local good_html = {
    [url(1)] = "<html>chapter one</html>",
    [url(3)] = "<html>chapter three</html>",
}

local downloader = setmetatable({
    use_epub = true,
    rate_limit_delay = 0,
    downloaded_stories = {},
    saved = nil,
}, { __index = D })

function downloader:fetchPage(chapter_url)
    return good_html[chapter_url]
end
function downloader:extractChapterTitle(html)
    if html:find("chapter one") then return "Chapter One" end
    if html:find("chapter three") then return "Chapter Three" end
    return nil
end
function downloader:extractChapterContent(html)
    if html:find("chapter one") then return "<p>one</p>" end
    if html:find("chapter three") then return "<p>three</p>" end
    return nil
end
function downloader:saveAsEPUB(fiction_id, title, author, chapters, cover, urls)
    self.saved = { chapters = chapters, urls = urls }
    self.downloaded_stories[fiction_id] = {
        fiction_id   = fiction_id,
        title        = title,
        author       = author,
        cover_image  = cover,
        chapter_urls = urls,
        epub_path    = "/tmp/royalroad-test.epub",
    }
    return true
end
function downloader:saveAsHTML() end
function downloader:saveSettings() end
function downloader:saveSettingsDebounced() end
function downloader:_onDownloadComplete() end
function downloader:allowScreenSleep() end
function downloader:refreshManageMenu() end

local state = {
    fiction_id     = "7",
    story_title    = "Story",
    author         = "Author",
    chapter_urls   = { url(1), url(2), url(3) },
    cover_image    = nil,
    cover_url      = nil,
    total_chapters = 3,
    chapters_data  = {},
    start_time     = 0,
    cancelled      = false,
    progress_text  = { setText = function() end },
    progress_bar   = { setPercentage = function() end },
    eta_text       = { setText = function(self, text) self.text = text end },
    progress_dialog = {},
}

downloader:downloadNextChapter(state, 1)
while #scheduled > 0 do
    local job = table.remove(scheduled, 1)
    job.callback()
end

assert(downloader.saved, "EPUB was saved")
assert(#downloader.saved.chapters == 1, "only the good prefix is saved: " .. #downloader.saved.chapters)
assert(downloader.saved.chapters[1].title == "Chapter One", "saved the fetched chapter")
assert(not tostring(downloader.saved.chapters[1].content):find("could not", 1, true), "no placeholder content")
assert(#downloader.saved.urls == 1 and downloader.saved.urls[1] == url(1), "failed/remaining URLs not saved as chapters")

assert(state.eta_text.text == "ETA: classic:0", "ETA uses the user's duration format: " .. tostring(state.eta_text.text))

local entry = downloader.downloaded_stories["7"]
assert(entry.chapter_urls and #entry.chapter_urls == 1 and entry.chapter_urls[1] == url(1),
    "tracked chapter URLs are only the good prefix")
assert(entry.queued_chapter_urls and #entry.queued_chapter_urls == 3,
    "remaining chapters are queued: " .. tostring(entry.queued_chapter_urls and #entry.queued_chapter_urls))
assert(entry.partial_of == 3, "partial total preserved: " .. tostring(entry.partial_of))

-- Cover cache: the least recently used cover is evicted, freed, and unhooked from its story.
local MAX = C.CACHE.MAX_COVERS
local freed = {}
local cover_dl = setmetatable({ downloaded_stories = {}, cover_cache_dir = "/nonexistent" }, { __index = D })
local function load_cover(id)
    next_cover = { free = function() freed[id] = true end }
    cover_dl.downloaded_stories[id] = cover_dl.downloaded_stories[id] or {}
    cover_dl.downloaded_stories[id].cover_bb = cover_dl:cachedExtractCover(id, "x.epub")
    return next_cover
end
local first = load_cover(1)
for id = 2, MAX do load_cover(id) end
assert(cover_dl:cachedExtractCover(1, "x.epub") == first, "cached cover returned, and marked recently used")
load_cover(MAX + 1)
assert(not freed[1], "recently used cover survives")
assert(freed[2] and cover_dl.downloaded_stories[2].cover_bb == nil, "oldest cover freed and unhooked")
cover_dl:_invalidateCoverCache(1)
assert(freed[1] and cover_dl.downloaded_stories[1].cover_bb == nil, "invalidated cover freed and unhooked")
cover_dl:_invalidateCoverCache(1)

print("test_downloader: all passed")
