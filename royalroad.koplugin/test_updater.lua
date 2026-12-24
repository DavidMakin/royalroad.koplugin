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
    "ui/widget/container/centercontainer", "device",
    "ui/font", "ui/widget/container/framecontainer", "ui/geometry",
    "ui/widget/progresswidget", "ui/size",
    "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/titlebar",
    "ui/widget/verticalgroup", "ui/widget/verticalspan",
    "socket", "ui/network/manager",
}) do stub(name, {}) end
local sidecar, sidecar_opens
stub("docsettings", {
    open = function()
        sidecar_opens = sidecar_opens + 1
        return sidecar
    end,
})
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
stub("royalroad/widgets", {})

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

-- A raising check is reported as a failed fetch, not thrown.
local raising = fresh("<html/>")
raising.extractChapterURLs = function() error("parser blew up") end
local raised_update, raised_failed = raising:_checkStory("7", story)
assert(raised_update == nil and raised_failed == true, "error becomes a failed check")
local ok_update = fresh("<html/>"):_checkStory("7", story)
assert(ok_update and ok_update.new_chapters == 3, "a good check passes through")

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
        unfetched_urls    = stopped_early and { url(3) } or nil,
        old_position      = { percent_finished = 1 },
        progress_dialog   = {},
    }
end

local function rebuild_downloader(open)
    local downloader = setmetatable({
        downloaded_stories = {
            ["7"] = {
                title = "Story", chapter_urls = { url(1) }, epub_path = "/tmp/x.epub",
                -- Stale values: neither outcome below may leave them.
                partial_of = 9, queued_chapter_urls = { url(1) },
                unread_new_count = 1,
            },
        },
        saved = false,
        saveSettingsDebounced = function() end,
        _invalidateCoverCache = function() end,
        fetchPage = function() return nil end,
        fetchImage = function() return nil end,
        extractCoverURL = function() return nil end,
        ui = { document = open and { file = "/tmp/x.epub" } or nil },
    }, { __index = U })
    function downloader:saveAsEPUB(fiction_id, _, _, chapters, _, chapter_urls)
        self.saved = true
        self.saved_chapters = chapters
        self.downloaded_stories[fiction_id].chapter_urls = chapter_urls
        return true
    end
    return downloader
end

local function rebuild(open, stopped_early)
    sidecar = { data = { percent_finished = 1 }, flush = function(self) self.flushed = true end }
    sidecar_opens = 0
    local dl = rebuild_downloader(open)
    local state = rebuild_state(stopped_early)
    state.on_complete = function() end
    dl:rebuildEPUBWithNewChapters(state)
    return dl
end

-- The open book's sidecar belongs to the reader: the EPUB is rebuilt, the sidecar is not touched.
local open_dl = rebuild(true, false)
assert(open_dl.saved, "open book is still rebuilt")
assert(sidecar_opens == 0, "open book's sidecar is not opened: " .. sidecar_opens)

-- A partial update failure keeps the remaining URLs resumable.
local partial_dl = rebuild(false, true)
local partial_entry = partial_dl.downloaded_stories["7"]
assert(partial_dl.saved and #partial_dl.saved_chapters == 2, "good prefix saved")
assert(partial_entry.chapter_urls[1] == url(1) and partial_entry.chapter_urls[2] == url(2),
    "only successful URLs recorded")
assert(partial_entry.queued_chapter_urls and #partial_entry.queued_chapter_urls == 3,
    "remaining URLs stay queued")
assert(partial_entry.partial_of == 3, "partial progress kept")

-- A complete update clears resumable state.
local done_dl = rebuild(false, false)
local done_entry = done_dl.downloaded_stories["7"]
assert(done_entry.queued_chapter_urls == nil and done_entry.partial_of == nil,
    "complete update clears queued/partial state")
assert(done_entry.unread_new_count == 2, "new chapter counted once")
-- A closed book's progress is scaled down so the new chapter shows as unread.
assert(sidecar.flushed and sidecar.data.percent_finished == 0.5,
    "closed book's progress scaled: " .. tostring(sidecar.data.percent_finished))

print("test_updater: all passed")
