# JaviMap — GTA6 内置地图 (Built-in Map & Checklist)

![JaviMap](screenshots/cover.jpg)

An in-game interactive map & checklist overlay for **GTA6 PC Story Mode (offline single-player only)**. Supports **LMB / LarpMoreBetter**, **VODKA / Vodka Continued**, and other **ViceHook 0.31.0+** hosts.

> **ONLY for offline Story Mode. NEVER use in GTA Online / multiplayer.**

## Download / 下载

- **GitHub Release (recommended)**: https://github.com/ctform/JaviMap/releases/latest (`javimap-v0.9.1.zip`, current: **v0.9.1**)
- **Mod listing (gta6-mods.io)**: https://gta6-mods.io/mods/javimap-built-in-map-assistant-5-199-spots-gps-waypoints-en
- **Official guide**: https://javimap.app.workbuddy.host/?sharecode=EHDGGNS66O

### AI one-click install / AI 一键安装

> 请帮我安装 GTA6 内置地图（JaviMap v0.9.1）：下载并解压
> https://github.com/ctform/JaviMap/releases/download/v0.9.1/javimap-v0.9.1.zip
> 然后读取包里的 `AI_INSTALL.md`，严格按它合并到我的 GTA 游戏 mods 目录，保留已有 `progress.json`。找不到目录或下载失败就先问我，不要猜。

## Highlights / 功能亮点

- **5,246 spots / 69 categories**: 267 random events, 201 easter eggs, 3,675 collectibles (47 categories), 1,103 activities (20 categories).
- **Nearby Radar**: 10 closest spots to where you stand, with distance, category filters and 1-tap GPS.
- **Trilingual UI & data (中文 / English / Русский)**: v0.9.0 adds full Russian translation for UI and all 5,246 spots plus a Cyrillic controller keyboard, and a refreshed UI.
- **Native GPS & checklist**: real game waypoints and progress checkmarks (`progress.json` — never touches game saves). Optional auto-complete on arrival.
- **Search anywhere**: EN / 中文 / Русский (Russian names, descriptions & guides follow gta6map.io/ru; self-contained Cyrillic controller keyboard + Russian keyboard input; pinyin IME for Chinese), `/` shortcut with recent queries.
- **Controller + mouse + photos**: full pad/mouse support, 5,190 entries with photos/map thumbnails cached inside the ASI (static-CRT Rust, no Python or VC++ runtime needed).

## Supported launchers / 支持的启动器

| Launcher family | Input backend | Notes |
| --- | --- | --- |
| **LMB / LarpMoreBetter** (ViceHook 0.31.0+) | `auto` → `relay` | External `javimap-raw-reader.exe` drives the panel cursor; v0.8.1 filters mouse packets in `GetRawInputData` so camera stays still and switch wheel works |
| **VODKA / Vodka Continued / VODKA Legacy** (incl. 1.1.5 Native mode) | `auto` → `relay` | Cross-module raw mouse filter + left-click passthrough block; tested on 1.1.2 and 1.1.5 Native |
| Other ViceHook 0.31.0+ hosts | `auto` → `relay` | External reader process avoids raw-input registration inside the game |

Keep `javimap-raw-reader.exe` **beside** `gta6-map-pad-hold.asi`. `input_mode.txt` (`auto` / `legacy` / `relay`) is re-read every 500 ms while running — default `auto` needs no setup.

### VODKA notes

- VODKA's automatic **F6 cursor release** depends on a build-specific signature; if unavailable, press F6 manually (mouse isolation still works).
- Stock TrueKeys may still own cursor/camera — see [docs/vodka-mouse-input.md](docs/vodka-mouse-input.md) for the optional TrueKeys cooperation patch.

## Install / 安装

1. Close the game completely. Make sure **ViceHook 0.31.0+** is installed (if your launcher doesn't include it).
2. Extract the zip and merge its `mods/` folder into the game's existing `mods/` folder (the one containing `ViceHook.dll`). Do **not** create `mods/scripts/scripts/`.
3. Package contents: `mods/gta6-map-pad-hold.asi`, `mods/javimap-raw-reader.exe`, and `mods/scripts/random-event-tracker/`.
4. **Your `progress.json` is not in the zip and is never overwritten.**
5. Restart the game (especially after replacing `.asi` / `.exe`), enter **Story Mode**, press **`PageUp`** or **`R3 + D-Pad Left`**.

Verify in `mods/ViceHook.log`:
```text
content map lua ready: 5246 tasks, 69 groups
gta6-map-pad-hold: registered
```

## Controls / 操作

- **Open/close**: `PageUp` or `R3 + D-Pad Left` (START cannot be intercepted).
- **Navigate**: D-Pad / arrows / `WASD`, left stick; `LB/RB` or `Q/E` switch tabs; `B` / `Backspace` / `Esc` / right-click = back.
- **Waypoint**: `A` / `Enter` / left-click (press again to cancel). **Mark done**: hold `A` ~0.5 s or `Space`.
- **Search**: `F` (keyboard typing) or `X` (controller on-screen keyboard) or `/` (opens straight to search + recent 6).
- **Nearby Radar**: tap `A` = set/clear destination, hold `A` / `Space` = mark done, `Y` = open category page.
- **Detail / UI scale**: mouse wheel, right stick or `PgDn` scroll detail; `-` / `=` (or numpad) adjust UI scale, `Settings` has Host scale for DPI-stretched displays.

## Known limits

- Offline Story Mode only. **Never use in GTA Online.**
- Visible cursor updates on the game's render frames.
- Street-spawn vehicles and random events have spawn prerequisites/probabilities; some community easter-egg markers are approximate (noted in entry text).

## Release history / 版本记录

Full notes & downloads: https://github.com/ctform/JaviMap/releases

- **v0.8.1** (latest) — LMB mouse camera isolation & character-switch fix.
- **v0.8.0** — Nearby Radar, controller on-screen keyboard, 5,246 spots, external mouse reader by default.
- **v0.7.3** — Runtime input adapter (LMB + VODKA), 4,999 spots.
- **v0.7.2 / v0.7.1 / v0.7.0 / v0.1.1** — Randy 17-car & mission audit; Hidden Packages & CN polish; English search rework; first public release with EN/CN switching.

## Credits

- VODKA mouse input work: **Xurkon** ([PR #1](https://github.com/ctform/JaviMap/pull/1)), raw-input suggestion adapted from LightEastDS / TrueKeys.
- Data: gta6map.io, GTA6Help / GTAVIMap and community contributors (see `数据来源与许可.md` and `CREDITS_EN.md` in the zip).
- Built on ViceHook 0.31+; tested with LMB / LarpMoreBetter and Vodka Continued 1.1.2.
