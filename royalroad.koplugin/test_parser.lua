-- Standalone parser tests, no network:
--   cd /usr/lib/koreader && ./luajit /path/to/royalroad.koplugin/test_parser.lua
local koreader = os.getenv("KOREADER_DIR") or "."
package.path  = koreader .. "/?.lua;" .. koreader .. "/frontend/?.lua;" .. koreader .. "/common/?.lua;" .. arg[0]:gsub("[^/]*$", "") .. "?.lua;" .. package.path
package.cpath = koreader .. "/common/?.so;" .. koreader .. "/libs/?.so;" .. package.cpath

require("ffi/loadlib") -- util.lua needs ffi.loadlib, normally set up by KOReader's startup
local P = require("royalroad/parser")

-- Nested divs inside the chapter must not end the content early.
local page = '<html><div class="chapter-content"><div>a</div><p>b</p></div><div>after</div></html>'
assert(P:extractChapterContent(page) == "<div>a</div><p>b</p>", "nested div kept: " .. tostring(P:extractChapterContent(page)))
assert(P:extractChapterContent("<html>no content</html>") == nil, "missing content is nil")

-- Decoy paragraphs hidden by a generated class are removed, real ones kept.
local decoy = '<style>.zz9{display:none;speak:never;}</style>'
    .. '<div class="chapter-content"><p class="zz9">stolen by bots</p><p>real text</p></div>'
local content = P:extractChapterContent(decoy)
assert(not content:find("stolen by bots", 1, true), "decoy stripped: " .. content)
assert(content:find("real text", 1, true), "real text kept")

-- Chapter list: read each entry's url, dedupe, ignore other fictions.
local listing = 'window.chapters = [{"id":1,"url":"/fiction/7/s/chapter/11/a"},{"id":2,"volumeId":null,"url":"/fiction/7/s/chapter/12/b"},'
    .. '{"id":1,"url":"/fiction/7/s/chapter/11/a"},{"id":3,"url":"/fiction/8/x/chapter/99/z"}]'
local chapters = P:extractChapterURLs(listing, "7")
assert(#chapters == 2, "two unique chapters of fiction 7: " .. #chapters)
assert(chapters[2] == "https://www.royalroad.com/fiction/7/s/chapter/12/b", "order and base url kept")

-- Chapter identity survives a story rename; legacy URLs fall back to the raw URL.
local urls = require("royalroad/urls")
assert(urls.chapterKey("https://www.royalroad.com/fiction/7/old-slug/chapter/11/a")
    == urls.chapterKey("https://www.royalroad.com/fiction/7/new-slug/chapter/11/b"), "slug change keeps the key")
assert(urls.chapterKey("https://example.com/legacy") == "https://example.com/legacy", "legacy fallback")
assert(urls.hasDuplicateKeys({ "/fiction/7/a/chapter/1/x", "/fiction/7/b/chapter/1/y" }), "renamed duplicate detected")

-- Repair planning: stub the UI modules repair.lua pulls in.
package.preload["ui/widget/infomessage"] = function() return {} end
package.preload["ui/network/manager"]    = function() return {} end
package.preload["ui/uimanager"]          = function() return {} end
package.preload["gettext"]               = function() return function(s) return s end end
local R = require("royalroad/repair")

local function u(id, slug) return "https://www.royalroad.com/fiction/7/" .. slug .. "/chapter/" .. id .. "/c" end
local stored = { u(2, "old"), u(1, "old"), u(2, "new") }
local epub   = { "two-old", "one", "two-new" }

assert(select(2, R._planRepair({ u(1, "a") }, { "x", "y" }, nil)) == "count_mismatch", "length mismatch refused")
assert(select(2, R._planRepair({ u(1, "a"), u(2, "a") }, { "x", "y" }, nil)) == "no_duplicates", "nothing to repair")

-- Live list shorter than the unique stored set is truncated: drop nothing.
local plan = R._planRepair(stored, epub, { u(1, "new") })
assert(not plan.authoritative and plan.dropped_count == 0, "truncated live list is not authoritative")
assert(#plan.new_chapters == 2 and plan.new_chapters[1] == "one" and plan.new_chapters[2] == "two-new",
    "dedupe keeps last occurrence, ordered by chapter id")

-- Complete live list: chapters the site no longer lists are dropped.
plan = R._planRepair(stored, epub, { u(1, "new"), u(3, "new") })
assert(plan.authoritative and plan.dropped_count == 1 and #plan.new_chapters == 1, "deleted chapter dropped")

-- Repair maps old chapter positions to their new positions.
local remap_plan = R._planRepair(stored, epub, nil)
assert(remap_plan.index_map[2] == 1 and remap_plan.index_map[3] == 2, "duplicate chapter 2 maps to last copy")
assert(remap_plan.index_map[1] == nil, "dropped duplicate has no new position")

-- Spine shift remap: cover, title, chapter_001 (duplicate dropped), chapter_002, chapter_003.
local remap = R._buildSpineRemap(
    { "cover.xhtml", "title.xhtml", "chapter_001.xhtml", "chapter_002.xhtml", "chapter_003.xhtml" },
    remap_plan.index_map, true)
assert(remap[1] == 1 and remap[2] == 2, "front matter stays in place")
assert(remap[3] == nil, "dropped chapter has no destination")
assert(remap[4] == 3 and remap[5] == 4, "kept chapters shift down: " .. tostring(remap[4]) .. "," .. tostring(remap[5]))

local data = {
    last_xpointer = "/body/DocFragment[5]/body/div/p[2].10",
    bookmarks = { { xpointer = "/body/DocFragment[4]/body/div.3" } },
    note = "unchanged",
}
assert(R._remapXPointers(data, remap), "xpointers changed")
assert(data.last_xpointer == "/body/DocFragment[4]/body/div/p[2].10", "last_xpointer remapped: " .. data.last_xpointer)
assert(data.bookmarks[1].xpointer == "/body/DocFragment[3]/body/div.3", "nested xpointer remapped")
assert(data.note == "unchanged", "unrelated data untouched")
assert(not R._remapXPointers({ note = "/body/other[1]" }, remap), "no xpointer is a no-op")

print("test_parser: all passed")
