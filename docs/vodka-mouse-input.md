# VODKA mouse input

## What I observed

Before my edits, JaviMap displayed a cursor that I could not move. Clicks registered inconsistently. I separately tested VODKA's F6 cursor mode and found that it stopped camera movement. I want JaviMap to own its cursor while open. I kept BBC for my intimacy mods and have not established it as the cause.

After the cursor edits, I tested an earlier PR revision in Story Mode. Repeatedly opening and closing JaviMap worked. Mouse movement, clicks, wheel scrolling and camera stability all appeared correct. I tested mouse and keyboard only. Controller input and non-VODKA hosts remain untested.

I also pressed F6 with JaviMap open and saw two cursors. The opening state check worked when I enabled F6 before opening the panel. The first guard blocked later F6 presses but the opening release then failed. I revised the guard to allow my own queued release. My latest VODKA test appears successful with the revised behavior. I completed further in-game checks and log review. I have no verified controller result for the current build. I did not check non-ViceHook regressions. VODKA has shut down, so I could not test a newer VODKA build.

## How I approached it

- I first investigated cursor visibility and mouse state. A visible cursor and partially working clicks did not establish that JaviMap owned the movement input.
- I tried suppressing look input and holding the camera position. The camera-hold approach produced visible flicker and background movement in my test. I removed that approach.
- I checked VODKA's F6 behavior. It demonstrated that input isolation was possible, but using its cursor mode would introduce a second cursor owner. I initially left F6 alone. Testing later showed that enabling it while JaviMap was open produced two cursors.
- I investigated raw-input registration. Windows allows only one target window per raw-input device class within a process. Registering another mouse target in the game process can replace the existing registration.
- I adapted [LightEastDS's dedicated raw-input approach](https://github.com/FiveNine/truekeys/pull/81). I use a separate reader process so JaviMap's mouse registration does not replace VODKA's registration in the game process. I credit LightEastDS for the suggestion and ownership analysis.

## Implementation and compatibility

On a process named `vodka.exe`, I intercept the main executable's imported `GetRawInputData`, `GetRawInputBuffer` and `GetAsyncKeyState` where present. While the panel is open and the reader has confirmed registration, I clear mouse reports and suppress mouse-button state through those imports. Keyboard reports pass through. I do not set camera transforms. On opening the panel I check the VODKA toggle byte and send an F6 press and release only when it is active. I leave it unchanged when it is already off and leave its state unchanged on closing the panel.

The state check scans the executable for the F6 toggle instruction sequence and validates that both accesses reference the same writable byte. I skip the toggle if the signature is absent or ambiguous. This depends on the VODKA build and needs verification after updates. I log the release result and the state 500 ms later so I can verify whether VODKA processed it. While the panel is open, I guard queued F6 messages for the game window and allow my marked opening release through.

I restored the message guard for the open panel because JaviMap owns the cursor then. Closing the panel removes the guard and leaves F6 available. Other input paths may bypass the message guard. Other host processes retain the existing JaviMap mouse path.

The reader receives raw input in its own process and forwards relative movement and buttons over a local pipe. It ignores input while the game is not foreground. No network service is involved in this input path.

I preserve the import pointer I find and use a conditional exchange when installing the hook. This lets an existing hook remain in the call chain and avoids overwriting a concurrent change. I keep the plugin module loaded while its hook addresses may be referenced. On a ViceHook reload I clear the panel state and stop the reader. A full game restart is the reliable way to replace the pinned module with a new build.

This is a best-effort compatibility path. A mod using another module's imports, dynamically resolved functions, a different input API, or a later replacement of the same imports may bypass the filter. While the panel is open, other consumers of these main-executable imports can also see filtered mouse input. I have not verified every mod combination. I did not change BBC files or VODKA settings.

## Build and install

From `src/padhold`, run `cargo test --release --locked` and `cargo build --release --locked`. I use the included Cargo configuration for the static CRT. Keep both build artifacts from the same build.

With the game closed, copy `target/release/gta6_map_pad_hold.dll` to the mod directory as `gta6-map-pad-hold.asi` and copy `target/release/javimap-raw-reader.exe` beside it. I leave the existing Lua and data files in place. The optional `build.ps1 -ModsDir <path>` performs these copies after building.

## Verify and recover

1. In offline Story Mode, open JaviMap with the configured toggle key. Move the cursor, click entries and scroll. Press F6 while the panel is open and record whether VODKA shows a second cursor or the camera moves. Close the panel and check that F6 works again.
2. Close the panel and check normal camera movement, clicks and controller input. Repeat after Alt+Tab and with BBC and other usual mods enabled.
3. Check the ViceHook log for `JaviMap raw reader: registration confirmed`, the installed import count and the blocked motion counters. A missing reader or failed registration leaves the raw filter inactive.
4. If input remains broken, record the VODKA and ViceHook versions, installed import count, reader status, relevant log lines and other input mods. Close the game and restore the previous ASI and its matching files. Remove the new reader only if no other installation uses it.

Earlier revisions passed some in-game checks. The current revision still needs in-game testing for F6, flicker and TrueKeys with and without the optional patch. I have not verified non-ViceHook regressions. I cannot test a VODKA update because the project has shut down. The unit tests cover mouse-packet clearing and preservation of keyboard and short packets. They do not replace in-game compatibility testing.

## Optional TrueKeys compatibility

I use a process-local event to tell a cooperating TrueKeys runtime when JaviMap owns input under VODKA. JaviMap creates the event without loading or requiring TrueKeys. If event creation fails, JaviMap continues normally. Other hosts keep the existing behavior.

Stock TrueKeys does not read this event. To enable cooperation with the supplied TrueKeys 0.6.2 source, I included [the optional patch](../compat/truekeys-0.6.2-javimap.patch). The patch is for the supplied source revision and retains the upstream GPL-3.0 license. I recommend reviewing it before applying it to another revision.

From a separate copy of the TrueKeys source, run `git apply --check <path-to-patch>`, then `git apply <path-to-patch>`. Build with `cargo build --release -p truekeys-runtime --features standin --locked`. With the game closed, back up the installed TrueKeys stand-in and replace it with the resulting `truekeys_runtime.dll` using the installed stand-in's filename. Keep the game's original FidelityFX DLL backup intact.

The patched runtime checks the event once per input tick. I also suspend TrueKeys cursor management in its window procedure and request release of its own clip and visibility state on the window thread. While it is set, I suppress TrueKeys camera additions while keeping its normal key, button and action processing active. When the event is reset, normal processing resumes. The event name includes the process ID. A stock runtime or missing JaviMap event leaves TrueKeys on its normal path.

I have verified the builds and the event's set/reset behavior in tests. I still need to test the two patched mods together in game, including opening and closing the map, camera stability, cursor navigation and resuming normal controls. I also recommend testing JaviMap with no TrueKeys installed.

### Current F6 investigation

My latest test found F6 unresponsive even with the panel closed. The previous build logged the VODKA cursor state as off on panel opening. I have not established why VODKA ignored F6.

I added passive diagnostics that sample F6 while the host has the foreground window and log changes in the detected cursor state. The diagnostic itself does not send or intercept F6. The open-panel guard handles queued F6 separately. A short press can fall between samples, and other input hooks may affect the observed state.

After restarting VODKA, I will press and briefly hold F6 with the panel closed, release it, and repeat with the panel open. I will compare the `JaviMap F6 diagnostic` entries with the visible cursor behavior. I still need to verify flicker and test with TrueKeys absent.

### Cursor ownership follow-up

I found that pausing the TrueKeys input tick left its window procedure enforcing cursor clipping. I updated the optional patch to yield that management while JaviMap is open and resume it when the panel closes. I need an in-game test of both cursor owners, repeated toggles and flicker.

### Host selection and duplicate instances

I use the separate raw reader for both VODKA and other ViceHook hosts. This avoids replacing the host's raw mouse registration in the game process. I include the reader beside the ASI for every host. TrueKeys is optional and no TrueKeys DLL is loaded by JaviMap.

I keep host-specific policy in `src/padhold/src/input_host.rs`. The VODKA profile installs its executable import filter and F6 guard. The generic ViceHook profile uses the host's input blocking API. Future launcher policies can be added there. A launcher without ViceHook's script, event and input exports needs a separate adapter.

I saw two JaviMap registrations in one VODKA session. Both copies could issue an opening-time F6 release. I added a process-local ownership object so cooperating builds register only one input owner. Older copies without this guard can still conflict. I recommend removing duplicate installations and restarting the game before testing.

I tested the ownership claim and release in a unit test. I still need in-game verification with TrueKeys absent, VODKA absent, and repeated JaviMap toggles.

### VODKA cursor after closing the panel

My latest log showed one JaviMap input owner and a skipped duplicate. F6 still changed the detected VODKA state with the panel closed. The previous TrueKeys patch resumed its cursor watchdog on panel close, which could hide or pin VODKA's cursor.

I updated the optional TrueKeys patch to yield cursor management for the whole VODKA session. TrueKeys input resumes when JaviMap closes. On other hosts, cursor management follows the existing behavior unless JaviMap is open. I still need to verify visible cursor behavior in game.

### Shared cursor ownership

My latest test showed F6 visible again, with camera movement, and F6 could also activate VODKA's cursor while JaviMap was open. I extended the optional TrueKeys signal to cover both the open JaviMap panel and active VODKA cursor mode. The new event is `JaviMap.InputOwned.v2` with the process ID appended. TrueKeys suppresses camera additions while either owns the mouse and continues processing normal actions.

I also filter F6 from the supported VODKA asynchronous key and raw keyboard paths while JaviMap is open. The queued opening release still uses its marked window message. Other input paths can bypass these hooks. I require the matching JaviMap and TrueKeys builds for the new signal. Without TrueKeys, JaviMap continues on its existing path.

I tested packet filtering and rebuilt both projects. I still need to verify camera stability and cursor ownership in game with both cursor modes.

### Direct F6 message guard

I added a window-procedure guard for direct F6 messages while the panel is open. I forward my marked release and leave other messages alone. The subclass stays in the chain in pass-through mode after closing the panel so I do not overwrite another mod's subclass. I log blocked direct messages. The bounded state-release fallback remains available for input paths that bypass the window procedure.

I still need to test whether this removes the visible flash and whether other mods preserve their window behavior.

### Stock installations

| Setup | Expected behavior |
| --- | --- |
| VODKA without TrueKeys | Build and install the JaviMap ASI and matching raw reader. No VODKA source changes or TrueKeys files are required. The VODKA executable signature must match for cursor release. |
| VODKA with stock TrueKeys | JaviMap runs without a TrueKeys dependency, but stock TrueKeys does not read the ownership event and may still move the camera or manage the cursor. I cannot guarantee exclusive cursor ownership in this combination. |
| VODKA with cooperating TrueKeys | Apply the included optional patch to the matching TrueKeys source and build it. Use the matching JaviMap build. This integration still needs in-game verification. |
| ViceHook without VODKA or TrueKeys | The generic profile uses ViceHook input blocking and the separate reader. It does not install VODKA hooks. I have not verified this host in game. |

For stock TrueKeys conflicts, I recommend testing with TrueKeys disabled first. If that resolves the conflict, users can choose to build the optional patch or report the conflict upstream. I do not modify another mod or its settings automatically. A VODKA build with an unrecognized signature skips the F6 release and logs the failure. Other input paths can bypass the guards.

The standard build command is `cargo build --release --locked` in `src/padhold`. Install both the ASI and reader from that build. Keep the existing Lua data and user progress. The optional TrueKeys patch is not required to compile JaviMap.

### Preserve normal TrueKeys actions

The earlier patch returned early from the entire TrueKeys input tick while the ownership event was set. This could suppress normal interactions. I removed that early return and restrict suppression to camera additions and cursor management. I still need in-game regression testing of normal controls.

### TrueKeys with VODKA input disabled

TrueKeys' `vodka = on` option intentionally changes VODKA's effective `Enabled` setting to 0 and requests a restart. VODKA's F6 cursor mode is then unavailable. I check the bindings file supplied through `LARP_MNK_BINDINGS` and skip VODKA-specific F6 interception and releases when it explicitly disables input. If the file cannot be read, the existing VODKA behavior remains the fallback.

The optional TrueKeys patch still coordinates camera ownership with JaviMap. Stock TrueKeys does not receive this signal. Updating TrueKeys can replace the patched DLL, so I must reapply and rebuild the patch after an update. Normal TrueKeys actions remain enabled. I have not verified this combination in game.

### Cursor visibility with TrueKeys VODKA mode

I corrected the patch to let TrueKeys manage cursor visibility when its VODKA option is on. In that configuration VODKA input is disabled. The earlier patch suspended cursor management based only on the process name, which could leave the cursor visible during play. In-game verification is still pending.

### Host detection, cross-module IAT and hot-reload lifecycle (2027-01-01)

VODKA 1.1.5 broke mouse isolation for JaviMap while VODKA 1.1.2 still worked. Root cause chain, verified from `ViceHook.log` and read-only process inspection:

1. VODKA 1.1.4+ defaults `launch.renderer` to `native`. Native mode starts `vodka-native.exe` (`--hosted`), which runs the game as `cache/native/<hash>/larp.exe` loading `hustler_game.dll`.
2. `raw_filter::is_vodka()` matched only executable names `vodka.exe` / `vodka-continued.exe` / `vodka-legacy.exe`, so it returned `false` for `larp.exe`. The log showed `host=ViceHook` on VODKA.
3. Because `host.is_vodka()` was false, three protections were skipped: the VODKA IAT filter, the F6 guard and PR #5's `mouse_message` left-click filter.
4. Falling into the `!host.is_vodka()` branch ran the LMB-only `larp_isolate` WndProc hook on VODKA's `larp.exe` (`larpRawMouseSink` does not exist there -> `larpRawMouseSink WndProc hook failed` on every panel open).
5. `GetRawInputData` / `GetRawInputBuffer` / `GetAsyncKeyState` are imported by `hustler_game.dll`, `SDL3.dll` and others, **not** by the main `larp.exe` IAT. Any filter that only scans the main executable's IAT finds 0 mouse slots on VODKA Native.

Fixes implemented in `src/raw_filter.rs` and `src/lib.rs`:

- **Host identity without hardcoded exe names**: `looks_like_vodka()` combines exe name (including `vodka-native.exe`), module markers (`hustler_game.dll` plus a `native`/`vodka` path segment) and locating `vodka-continued-launcher.exe` within five parent directories. Unit-tested for legacy, native and unknown-folder layouts.
- **Cross-module IAT hooking by function name**: `raw_filter::install()` enumerates all loaded modules via Toolhelp32 and patches `GetRawInputData`, `GetRawInputBuffer` and `GetAsyncKeyState` slots in every module's IAT (skipping our own module). It stores canonical `user32.dll` pointers for trampolines so hooks never chain into another DLL's thunk or into our own hook.
- **Event-driven on-demand install (no constant background polling)**: `raw_filter::install()` runs at three times only: backend start, input mode switch (backend restart), and each panel open (for VODKA Relay). It rescans only newly loaded modules and re-applies hooks only where a tracked slot was restored to its recorded original pointer. Slots claimed by other hook frameworks are left alone (no chain stomping). While the panel is closed the hooks stay in place but pass straight through (`blocking()` is false), avoiding repeated page-permission churn and log spam.
- **Clean teardown**: `on_unload()` and `stop_input_backend(Relay)` call `raw_filter::uninstall()`, restoring only slots that still point to our hooks and belong to currently loaded modules (`GetModuleHandleExW(FROM_ADDRESS|UNCHANGED_REFCOUNT)` check under the loader lock). No dangling IAT pointers remain after hot reload or backend switch.
- **Hot reload lifecycle fixes**:
  - Removed `GET_MODULE_HANDLE_EX_FLAG_PIN` (`GetModuleHandleExW(5, ...)`) in `script_main_impl`. PIN kept every old shadow copy (`%TEMP%/ViceHook/<pid>-N/gta6-map-pad-hold.asi`) mapped forever; verified two simultaneous mappings `11704-1` and `11704-2` in `larp.exe`. Now uses flags `6` (`FROM_ADDRESS|UNCHANGED_REFCOUNT`).
  - `script_main_impl` captures `GENERATION` at entry and exits its loop when `GENERATION` changes in `on_unload`, so a stale script thread cannot keep running `holdGamePad`/`larp_isolate`/`raw_filter::install` alongside the new copy.
- **Honest status reporting (production default)**: on each panel open/close logs `panel hold ON (pad except START + raw mouse filter slots=N ready=true)` (or an explicit `WARNING raw mouse filter 0 active slots`), never claiming `mouse isolated` unconditionally. The duplicate-registration message is logged at most once per process.
- **Debug-only health snapshot (default OFF)**: `isolation_health.json` is written every 2 s into the mod data directory **only when an empty flag file `isolation_health_debug.flag` exists in that same directory** (`mods\scripts\random-event-tracker\`). By default the flag is absent: no slot inspection (`health_report()`), no JSON formatting and no file writes happen. When enabled by creating the flag file, the JSON contains `{pid, host, backend, open, reader_ready, input_owner, hooks_active, hooks_tracked, pending_slots[]}` (stale entries from unloaded modules are pruned on each `install()`).
- Verified hot reload trigger behavior: editing/copying `main.lua` reloads Lua only (`Lua mod ... reloaded after its files changed`, progress preserved). Reloading `.asi` plugins requires ViceHook's plugin reload (in-game `Insert` or console `reload`), which loads the new ASI without restarting the game (`plugins unloaded (2), loading them again` -> `ViceHookOnLoad`).

### Long-term prevention plan (so input isolation does not silently regress again)

1. **Never key host policy off a single executable filename**: host detection must combine process path, loaded module markers and nearby launcher files, and live in a pure, unit-tested function. Whenever VODKA/ViceHook/LMB ships a new launcher major version, add its real process/module sample to `raw_filter::tests` before release.
2. **Never assume Raw Input lives in the main EXE's IAT**: games routinely call Raw Input from engine DLLs (`hustler_game.dll`, `SDL3.dll`) or delay-loaded DLLs. Filter by imported function name across all modules, and re-ensure hooks on panel open (plus backend start/switch) to cover late-loaded modules without a constant background timer.
3. **Make hot reload stateless across generations**: never `PIN` our module, always unregister/stop in `on_unload`, and make every long-running loop check `GENERATION` so an old generation exits immediately. Old copies must never write IAT slots while a new copy is active.
4. **30-second acceptance gate** (after any launcher update or hot deploy):
   - Copy the new `.asi` into `mods\gta6-map-pad-hold.asi` and run the in-game plugin reload (`Insert` or console `reload`).
   - Open JaviMap in game and check the `ViceHook.log` line for that open: it must read `raw mouse filter slots=N ready=true` with `N > 0` (expected 15+ on VODKA 1.1.5) and must not contain `WARNING raw mouse filter 0 active slots`.
   - Verify in game: camera does not turn with mouse movement, left click does not fire/punch, panel clicks/wheel work, closing the panel immediately restores camera and firing, and character switching works normally.
   - Optional deep diagnosis only: create an empty `isolation_health_debug.flag` file in `mods\scripts\random-event-tracker\`, reproduce, and inspect `isolation_health.json` (`hooks_active == hooks_tracked` and `pending_slots == []` expected). Delete both files after diagnosing so production stays clean.
