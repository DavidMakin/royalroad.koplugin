# AGENTS.md

This file provides guidance to AI coding agents when working with code in this repository.

## Project Overview

KOReader plugin for downloading web fiction as EPUB files:
- **Royal Road** - Downloads stories from royalroad.com

## Project Structure

```
royalroad.koplugin/
├── _meta.lua          # Plugin metadata
├── main.lua           # Main implementation (loads modules below)
├── test_anubis.lua    # Standalone tests, run with KOReader's LuaJIT (see file header)
├── test_http.lua      # fetchPage + Anubis flow against a fake server
└── royalroad/
    ├── constants.lua      # URLs, timeouts, rate limits
    ├── http.lua           # fetchPage / fetchImage with retry + backoff
    ├── anubis.lua         # Anubis proof-of-work solver (SHA-256 `fast` only)
    ├── parser.lua         # HTML/JSON parsing (story, chapters, content)
    ├── urls.lua           # Chapter identity keying (fiction_id:chapter_id)
    ├── downloader.lua     # Download orchestration
    ├── epub.lua           # EPUB read/write (saveAsEPUB, extractChaptersFromEPUB)
    ├── repair.lua         # EPUB repair (dedupe + drop deleted chapters)
    ├── updater.lua        # Update detection + UI
    ├── story_detail.lua   # Story options dialog
    └── widgets.lua        # Shared widget helpers
```

## Git & Commits (MANDATORY)

- 1 thing/fix/new feature per commit
- Always attribute the bug reporter when committing a fix for an issue: add a `Co-authored-by:` trailer with their GitHub identity.


## Development Commands

These are Lua-based KOReader plugins. No build commands - plugins run directly in KOReader.

### Testing

1. Copy plugin directories to KOReader's plugin directory:
   - On Kobo/Kindle: `/mnt/onboard/.adds/koreader/plugins/`
   - On Android: `/sdcard/koreader/plugins/`
   - On macOS: `~/Library/Application Support/koreader/plugins/`

2. Restart KOReader

3. Access via: Menu → Tools → [Plugin Name]

See `TESTING.md` for detailed testing instructions.

## Architecture

### Plugin System

KOReader plugins follow a specific structure:
- Directory name must end in `.koplugin`
- `_meta.lua` defines plugin metadata
- `main.lua` contains the main implementation extending `WidgetContainer`

### Key Components

- Extends `WidgetContainer` base class
- Integrates with KOReader's menu system via `addToMainMenu()`
- Uses KOReader UI components: `InputDialog`, `InfoMessage`
- Handles settings persistence via `LuaSettings`

### Chapter Identity & EPUB Repair

- Royal Road chapter URLs embed a stable site-wide id: `/fiction/{fiction_id}/{slug}/chapter/{chapter_id}/{chapter_slug}`. The `{slug}` changes when an author renames/reorganises their fiction; `chapter_id` never does.
- **Never compare full URLs for identity.** Use `urls.chapterKey()` (`royalroad/urls.lua`) which returns `fiction_id:chapter_id` and falls back to the raw URL for legacy formats. This is what prevents renamed chapters from being re-downloaded as "new" (duplicating the EPUB).
- Royal Road serves chapter lists in `window.chapters` JSON but **always truncated** (verified: a 261-chapter story serves ~184 entries). A single HTML fetch is never a complete chapter list. Anything that decides to *drop* chapters based on the live list must guard: treat the live list as authoritative only when `#current >= #deduped_stored`.
- `repairStoryDuplicates(fiction_id)` (in `repair.lua`) rebuilds a corrupted EPUB: pairs EPUB chapters with `story.chapter_urls` by index, dedupes by identity key (last occurrence wins), and — only when the live list is provably complete — drops chapters deleted from the site. Preserves the cover. It does not touch the sidecar: the reading position stays right when the reader was in the first copy of the duplicated chapters, and lands in the wrong chapter past that point, because the spine shifts.

### In-Book Contents (end of `title.xhtml`)

- Every EPUB carries a reader-visible contents list with one link per chapter, built by `_buildContentsBlock` in `epub.lua` from the `toc_entries` list `_buildTocStructures` collects in its chapter loop. `saveAsEPUB` rewrites the whole EPUB on every update, so it is regenerated — and therefore current — each time chapters are added.
- **The contents are appended to `title.xhtml` behind a `page-break-before`, not given a spine item of their own.** Reading order is still cover page, title page, contents, chapters, and the break makes the contents read as their own page — but they add no spine item. This is the whole design constraint, not a detail:
  - KOReader stores reading positions as xpointers into `/body/DocFragment[N]`, where `N` is the **spine index**. Any extra document ahead of the chapters moves every chapter's `N` on by one, so every stored position lands a chapter early — or fails to resolve and drops the reader at the start of the book.
  - Riding along inside the title page, the contents can grow from one page to many as chapters are added without touching a single index. Page count is layout; xpointers don't depend on layout.
- **Do not try to fix a spine shift by rewriting the DocSettings sidecar.** That was tried (`_shiftSidecarForTocPage`, v0.20.0) and lost a write race: KOReader flushed its own in-memory sidecar one second after the plugin's repair and overwrote it, leaving the reader at the start of the book. Verified on a real book — the repaired `last_xpointer` was gone while `percent_finished`, which the plugin never touches, had been recalculated by KOReader. The sidecar belongs to whoever has the document open; never contend for it.
- Reached from KOReader's TOC menu, not by paging: `_buildTocStructures` adds a `Table of Contents` navPoint (NCX), a nav entry (`nav.xhtml`) and an `epub:type="toc"` landmark, all pointing at `title.xhtml#contents`. `nav.xhtml` remains the machine-readable nav document and stays **out** of the spine.
- Any future change that inserts or removes a spine item ahead of the chapters silently moves every reader's position, and there is no safe way to compensate afterwards. Add front matter to `title.xhtml` instead.

### Story Exclusion (skip in "Update all")

- A story is excluded when its settings carry `story.excluded == true`; the field persists with all other story settings (any full-field settings save round-trip preserves it, no per-field copy needed).
- Excluded stories are **skipped by "Update all"** (`performUpdateCheck` in `updater.lua` filters them out of `targets`, counts them, and reports "Skipped N excluded stories" when the rest are up to date; exits early with an info message when every story is excluded). Individual updates (`checkSingleStoryForUpdates`, the per-story "Check for updates" button) are **not** filtered — exclusion only affects the batch path.
- Toggle points: story options dialog (`story_detail.lua`, button after the download actions) and the hold menu in the downloads list (`downloads_ui.lua`). The toggle never touches `story.unread_new_count` — the badge is only cleared when a check is **selected** (see below), since excluding a story doesn't make its unread chapters read.
- Visual indicators (plugin's own story list UI only — KOReader's library renders covers via `FileManagerBookInfo` and is untouched): a red corner ribbon with a white ⊘ (SVG `icons/excluded_ribbon.svg`, drawn as primitives because KOReader's renderer — NanoSVG — cannot render `<text>`; rendered via `ImageWidget` inside an `OverlapGroup` child with `overlap_align = "right"` in `widgets.lua`, both `StoryListItem` and `StoryCoverCell`), a grayed-out title, and a `[excluded]` suffix in the downloads list and batch-select list.

### New-Chapters Ribbon ("+N new" badge)

- When a download adds chapters, the download path sets `unread_new_count` (`entry.unread_new_count += #new_chapters` in `updater.lua`); the story then shows a blue corner ribbon with a white plus (SVG `icons/new_ribbon.svg`, same NanoSVG-primitive constraints and `ImageWidget` rendering as the exclusion ribbon) in `widgets.lua` `newBadge()`, positioned on the **bottom-right** corner — opposite the exclusion ribbon (top-right) so both can coexist.
- The ribbon is cleared the moment a check is **selected**. Every check entry point routes through `updater.lua` `clearNewBadges(only)` (`only` = optional `fiction_id -> truthy` set, `nil` = all stories) at check start, before any fetch, so the badge acknowledges the user's intent rather than the fetch outcome: `checkSingleStoryForUpdates` (per-story), `performUpdateCheck` ("Update all"), and `batchUpdate` (batch-selected). A failed fetch does **not** restore it. `clearNewBadges` also rebuilds the downloads list (`refreshManageMenu`) when one is open — the `[+N new]` title suffix and the ribbon overlay are baked into the item widgets at build time, so clearing the field alone leaves the badge on screen; it deliberately does **not** refresh when no menu is open, since `refreshManageMenu()` would open one. Opening story options does **not** clear it (viewing options is not an acknowledgement).
- It can also be cleared manually without running a check, via the same helper: a `Clear new status` button in the story options dialog (`story_detail.lua`) and `Clear new-chapters badge` in the downloads-list hold menu (`downloads_ui.lua`). Both only appear while `unread_new_count > 0`.
- The optional "Check for updates on open" setting (`auto_check_updates`, off by default, `main.lua` `onShowRoyalRoadMenu`) starts a check when the plugin menu entry or the dispatcher menu action opens the downloads list. It runs only when `NetworkMgr:isOnline()` already (no Wi-Fi prompt on open) and passes `keep_badges = true` through `checkForUpdates` to `performUpdateCheck`, which then skips `clearNewBadges()` — an automatic check is not the user acknowledging the badges.
- When a check finds updates for **more than one** story, `showUpdateMenu` (`updater.lua`) schedules "Update All" after `auto_update_delay` seconds (setting "Auto-update all after", default 10, `0` = off). The dialog shows a fixed notice, not a live countdown (no per-second e-ink refresh). Every exit from the dialog goes through `closeDialog`, which unschedules the timer. The single-story dialog never auto-starts.
- `performUpdateCheck` (`updater.lua`) filters `story.excluded == true` stories out of `targets`, counts them in `excluded_count`, reports "Skipped N excluded stories" alongside the up-to-date message, and shows "All stories are excluded from updates." when every story is excluded.
- KOReader `OverlapGroup` positions children via `overlap_align` (`"left"/"center"/"right"`), never via an `align` field; vertical offset is always top. Mirrored (RTL) UIs flip `"right"` to `"left"` automatically — do not compensate manually.

### Bot Protection (Anubis)

- Since 2026-10-26 royalroad.com answers plain clients with an Anubis challenge page and **HTTP 200**, so a status check alone treats it as content. `fetchPage` detects `<script id="anubis_challenge">`, solves it once (`anubis.lua`), and retries with the `techaro.lol-anubis-auth*` cookie, which it keeps in memory (`self._anubis_cookies`).
- Only the SHA-256 `fast` algorithm with no extensions is solved (`slow` is deliberately rejected until it has been seen live) (hash of `randomData .. nonce` needs `difficulty` leading hex zeros). `argon2id` or `css-load` is reported as blocked, not parsed: KOReader ships no argon2 library, and one cannot be assumed on every device.
- The solve blocks the UI thread, capped at 30 s (unmeasured on real e-ink hardware; revisit after a device test). A failed fetch shows a throttled "blocking automated access" message.
- The pass-challenge request must not follow redirects, or the auth cookie on the 302 is lost.

### HTTP Fetching
- Uses Lua's `socket.http` library
- Rate limiting: 1.5s between requests

### HTML Parsing
- Uses Lua pattern matching to extract content
- Site-specific selectors for title, author, chapters, content

### EPUB Generation
- Uses KOReader's `Archiver` module
- Combines chapters into single EPUB with metadata

## HTML Structure

### Royal Road
- Title: `<h1>` with `property="name"`
- Author: `span[property="author"]`
- Chapter content: `div.chapter-content`
- Chapter URLs: `/fiction/{ID}/chapter/{CHAPTER_ID}`

## File Locations

- Downloaded EPUBs: `{KOReader data dir}/royalroad/`
- Settings: `{KOReader settings dir}/royalroad.lua`
- Logs: KOReader's standard log output (crash.log)

## Developer Documentation

Full documentation: https://koreader.rocks/doc/

### Key Modules for Plugin Development

| Module | Purpose |
|--------|---------|
| `koplugin.*` | Plugin base classes and examples (HelloWorld, wallabag, exporter) |
| `ui.widget.*` | UI widgets (Button, Dialog, InputDialog, InfoMessage, TextWidget, etc.) |
| `ui.widget.container.*` | Layout containers (WidgetContainer, CenterContainer, VerticalGroup, etc.) |
| `ui.uimanager` | Widget display and event management |
| `luasettings` | Settings persistence |
| `datastorage` | Directory paths for data/settings |
| `ffi.archiver` | ZIP/epub creation |
| `ffi.util` | File operations |
| `gettext` | Internationalization |
| `ui.trapper` | Progress dialogs and UI interaction for background jobs |
| `logger` | Logging |
| `util` | General utilities |
| `dispatcher` | Event dispatching |
| `ui.data.css_tweaks` | CSS customization |
| `socketutil` | HTTP request utilities |

### Important Topics

- [Development Guide](topics/Development_guide.md.html) - Getting started with KOReader development
- [Events](topics/Events.md.html) - Event system for plugin communication
- [Unit Tests](topics/Unit_tests.md.html) - Testing patterns
- [DataStore](topics/DataStore.md.html) - Data persistence
- [Hacking](topics/Hacking.md.html) - Advanced customization

### Plugin Examples in KOReader

Reference implementations for plugin patterns:
- `koplugin.HelloWorld` - Minimal plugin skeleton
- `koplugin.QRClipboard` - Simple plugin with QR functionality
- `koplugin.wallabag` - Plugin that fetches web content
- `koplugin.exporter` - Plugin for exporting data (similar to EPUB export)

## Dependencies

All dependencies provided by KOReader:
- `socket.http`, `ltn12` - HTTP requests
- `archiver` - EPUB creation
- `ui/widget/*` - UI components
- `luasettings` - Settings persistence
- `datastorage`, `ffi/util` - File operations
- `gettext` - Internationalization

## Cross-Platform Compatibility (MANDATORY)

This plugin must work on **all devices KOReader supports**: Kindle, Kobo, Android, Linux, macOS, and any other platform KOReader runs on.

- **Never write device-specific code** unless the feature is genuinely unavailable on other platforms (e.g. Android wake lock APIs).
- When accessing KOReader widget internals (fields like `page_return_arrow`, `return_button`, `page_info`, etc.), always guard with `if self.field then` — these may be absent or named differently across KOReader versions and platforms.
- Test logic paths mentally for both e-ink devices (Kindle/Kobo) and general-purpose OSes (Android/Linux).
- If a platform-specific branch is truly required, wrap it with the appropriate `Device:isKindle()`, `Device:isAndroid()`, etc. check and leave a comment explaining why no cross-platform alternative exists.
- Any bug that only reproduces on one platform is a bug — fix it portably, not with a platform guard.

## Use KOReader Built-ins First (MANDATORY)

Before writing any new helper function, utility, or feature, check whether KOReader already provides it.

- Search the KOReader source (`util`, `ffi/util`, `ui/widget/*`, `luasettings`, `datastorage`, `socketutil`, etc.) before rolling your own.
- KOReader's utility modules cover: string manipulation, file operations, HTTP, table helpers, time formatting, screen dimensions, path handling, and more.
- If KOReader provides it, use it. Do not duplicate it.
- If unsure whether something exists, check the [KOReader API docs](https://koreader.rocks/doc/) or grep the KOReader source before writing new code.

## Shell Scripts (MANDATORY)

All shell scripts (`.sh` files and inline shell in CI workflows) must pass `shellcheck` with no errors or warnings, including SC2250 (always use `${VAR}` braces around variable references). Run `shellcheck <file>` before committing any shell script.

## Known Limitations

- A chapter that fails to fetch or parse is never stored as a placeholder (its URL would count as downloaded and it would never be fetched again). Both the first download and the update path stop at the first failure and keep the chapters before it; Resume or the next update check fetches the rest. A chapter that always fails therefore blocks the chapters after it.
- No official APIs - relies on HTML scraping
- HTML structure changes will break parsers
- Paywalled/restricted content not supported
- Royal Road's `window.chapters` JSON is truncated server-side, so downloads may miss late chapters if a story page changes mid-download
- EPUB repair (dedupe) is offline-safe; dropping site-deleted chapters requires a provably complete live chapter list, which the site rarely serves — when the list is incomplete the repair keeps all chapters
