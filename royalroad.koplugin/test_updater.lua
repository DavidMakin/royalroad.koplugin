-- Standalone update-planning tests:
--   cd /usr/lib/koreader && ./luajit /path/to/royalroad.koplugin/test_updater.lua
local koreader = os.getenv("KOREADER_DIR") or "."
package.path = koreader .. "/?.lua;" .. koreader .. "/frontend/?.lua;" .. koreader .. "/common/?.lua;" .. arg[0]:gsub("[^/]*$", "") .. "?.lua;" .. package.path
package.cpath = koreader .. "/common/?.so;" .. koreader .. "/libs/?.so;" .. package.cpath

local function stub(name, value)
    package.loaded[name] = value
    package.preload[name] = function() return value end
end
for _, name in ipairs({
    "ffi/blitbuffer", "ui/widget/button", "ui/widget/buttontable",
    "ui/widget/container/centercontainer", "device", "docsettings",
    "ui/font", "ui/widget/container/framecontainer", "ui/geometry",
    "ui/widget/infomessage", "ui/widget/progresswidget", "ui/size",
    "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/titlebar",
    "ui/uimanager", "ui/widget/verticalgroup", "ui/widget/verticalspan",
    "socket", "ui/network/manager",
}) do stub(name, {}) end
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

print("test_updater: all passed")
