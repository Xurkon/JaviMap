# VODKA mouse input

## Cursor lifecycle follow-up

After PR #1 was merged, I observed a second cursor after prolonged use. Taking a full-screen screenshot with Windows Snipping Tool could also leave a cursor visible. I have not yet captured which cursor was responsible in either case.

I changed the VODKA relay guard to track each window's previous procedure for that window's lifetime. It can attach to a replacement window after focus changes. I install the guard before queuing a tagged F6 release and retry an enabled VODKA state in short bursts with a five-second cooldown. Closing the panel releases the guard. F6 remains available outside the panel.

While the panel owns its drawn pointer, I handle `WM_SETCURSOR` only over the foreground game's client area. I request a cursor refresh after attaching and when Windows reports a visible pointer, sampled at most twice per second. On release I ask the normal window procedure to restore cursor handling. I do not change the Windows display count or the Snipping Tool cursor. This cannot hide a cursor drawn independently by a launcher or another overlay.

The `JaviMap cursor lifecycle` log records the detected VODKA toggle state and Windows visibility while the panel is open. `None` means the observation was unavailable or the game was not foreground. Changed samples are summarized at most once every five seconds. A visible Windows cursor and a launcher-drawn cursor can have different causes.

For in-game verification, keep the panel open through repeated full-screen Snipping Tool captures, return focus, and check movement, clicks, scrolling and camera stability. Then close the panel and verify F6 and normal aiming and shooting. Repeat after a long session and with TrueKeys absent. I have not verified these scenarios in game for this follow-up.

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
