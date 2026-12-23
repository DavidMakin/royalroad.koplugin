-- Standalone update-planning tests:
--   cd /usr/lib/koreader && ./luajit /path/to/royalroad.koplugin/test_updater.lua
local koreader = os.getenv("KOREADER_DIR") or "."
package.path = koreader .. "/?.lua;" .. koreader .. "/frontend/?.lua;" .. koreader .. "/common/?.lua;" .. arg[0]:gsub("[^/]*$", "") .. "?.lua;" .. package.path
package.cpath = koreader .. "/common/?.so;" .. koreader .. "/libs/?.so;" .. package.cpath

local function stub(name, value)
    package.loaded[name] = value
    package.preload[name] = function() return value end
end
local shown = {}
for _, name in ipairs({
    "ffi/blitbuffer", "ui/widget/button", "ui/widget/buttontable",
    "ui/widget/container/centercontainer", "device", "docsettings",
    "ui/font", "ui/widget/container/framecontainer", "ui/geometry",
    "ui/widget/progresswidget", "ui/size",
    "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/titlebar",
    "ui/widget/verticalgroup", "ui/widget/verticalspan",
    "socket", "ui/network/manager",
}) do stub(name, {}) end
stub("ui/widget/infomessage", {
    new = function(_, opts) return opts end,
})
stub("ui/uimanager", {
    show = function(_, widget) shown[#shown + 1] = widget end,
    close = function() end,
    setDirty = function() end,
    scheduleIn = function() end,
})
stub("logger", { info = function() end, warn = function() end, err = function() end })
stub("ffi/util", { template = function(s) return s end })
stub("gettext", function(s) return s end)

local U = require("royalroad/updater")
local C = require("royalroad/constants")
local function url(id) return C.BASE_URL .. "/fiction/7/x/chapter/" .. id .. "/c" end

local function fresh(html)
    return setmetatable({
        fetchPage = function() return html end,
        extractCoverURL = function() return nil end,
        extractChapterURLs = function() return { url(1), url(2), url(3), url(4) } end,
    }, { __index = U })
end

local story = {
    title = "Story",
    chapter_urls = { url(1) },
    queued_chapter_urls = { url(2), url(3) },
}
local update, failed = fresh("<html/>"):_computeStoryUpdate("7", story)
assert(not failed, "fetch succeeded")
assert(update.new_chapters == 3, "queued + new chapters: " .. update.new_chapters)
assert(#update.current_urls == 3, "all download URLs returned: " .. #update.current_urls)
assert(update.current_urls[1] == url(2) and update.current_urls[2] == url(3)
    and update.current_urls[3] == url(4), "queued URLs come first, then new ones")

local function rebuild_state(stopped_early)
    return {
        fiction_id        = "7",
        story             = {
            title = "Story", author = "Author",
            chapter_urls = { url(1) }, cover_url = nil, epub_path = "/tmp/x.epub",
        },
        existing_chapters = { { title = "One", content = "one" } },
        new_chapters      = { { title = "Two", content = "two" } },
        new_urls          = { url(2) },
        all_urls          = { url(1), url(2), url(3) },
        stopped_early     = stopped_early,
        old_progress      = {},
        progress_dialog   = {},
    }
end

local function rebuild_downloader(open)
    local downloader = setmetatable({
        downloaded_stories = {
            ["7"] = {
                title = "Story", chapter_urls = { url(1) }, epub_path = "/tmp/x.epub",
                partial_of = 3, queued_chapter_urls = { url(1), url(2), url(3) },
                unread_new_count = 1,
            },
        },
        saved = false,
        saveSettingsDebounced = function() end,
        _invalidateCoverCache = function() end,
        fetchPage = function() return nil end,
        fetchImage = function() return nil end,
        extractCoverURL = function() return nil end,
        _isEpubOpen = function() return open end,
    }, { __index = U })
    function downloader:saveAsEPUB(fiction_id, title, author, chapters, cover, chapter_urls)
        self.saved = true
        self.saved_chapters = chapters
        self.downloaded_stories[fiction_id].chapter_urls = chapter_urls
        return true
    end
    return downloader
end

-- An update completing while the book was opened must not replace the EPUB.
shown = {}
local open_dl = rebuild_downloader(true)
local completed = false
local state = rebuild_state(false)
state.on_complete = function() completed = true end
open_dl:rebuildEPUBWithNewChapters(state)
assert(not open_dl.saved, "open book is not rewritten")
assert(completed, "batch continues after refusing an open book")
assert(#shown == 1 and shown[1].text:find("Close", 1, true), "close-book message shown")

-- A partial update failure keeps the remaining URLs resumable.
local partial_dl = rebuild_downloader(false)
local partial_state = rebuild_state(true)
partial_state.on_complete = function() end
partial_dl:rebuildEPUBWithNewChapters(partial_state)
local partial_entry = partial_dl.downloaded_stories["7"]
assert(partial_dl.saved and #partial_dl.saved_chapters == 2, "good prefix saved")
assert(partial_entry.chapter_urls[1] == url(1) and partial_entry.chapter_urls[2] == url(2),
    "only successful URLs recorded")
assert(partial_entry.queued_chapter_urls and #partial_entry.queued_chapter_urls == 3,
    "remaining URLs stay queued")
assert(partial_entry.partial_of == 3, "partial progress kept")

-- A complete update clears resumable state.
local done_dl = rebuild_downloader(false)
local done_state = rebuild_state(false)
done_state.on_complete = function() end
done_dl:rebuildEPUBWithNewChapters(done_state)
local done_entry = done_dl.downloaded_stories["7"]
assert(done_entry.queued_chapter_urls == nil and done_entry.partial_of == nil,
    "complete update clears queued/partial state")
assert(done_entry.unread_new_count == 2, "new chapter counted once")

print("test_updater: all passed")
