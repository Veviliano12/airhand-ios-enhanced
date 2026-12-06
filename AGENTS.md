# AGENTS.md — AI Coding Agent Guide for Airhand (iOS UX Enhanced)

This repository is an iOS UX–enhanced fork of [sqlpxc/airhand](https://github.com/sqlpxc/airhand) (MIT License).
Read this file before modifying `ios/` so you never repeat known iOS/Xcode/UIKit pitfalls.

---

## 1. Repository & iOS UX Architecture Map

All iOS UX enhancements live strictly in `ios/` (zero protocol changes; 100% compatible with upstream v10 relay & desktop hosts):

| File | Responsibility |
|---|---|
| `ios/Airhand/Session/SessionController.swift` | Core UIKit remote session controller: floating non-shrinking keyboard viewport, Retina-calibrated I-Beam auto-keyboard on tap (`didLeftTap` + 350ms `pendingAutoKeyboardUntil`), tap-blank-to-dismiss, dedicated below-UI `cursorHostView` (auto-hidden when drawer/sheet/camera open), macOS Spaces–style 2-finger display & camera swipe (`stageDisplays`), opaque black backdrop isolation, `sizeThatFits` banner sizing, landscape floating drawer with negative `additionalSafeAreaInsets` symmetry fix, `FloatingMenuButton` (single-tap menu, double-tap instant screenshot, long-press keyboard). |
| `ios/Airhand/Session/ScreenshotEditor.swift` | Zero-latency remote frame freeze + finger annotation editor (pen, rect, arrow, 4-corner crop, single smart `Copy` button sending PNG to Mac pasteboard with `AXUIElement` auto-paste when an input field is focused). |
| `ios/Airhand/Session/Gestures.swift` | Multi-touch state machine: 1-finger trackpad/touch, 2-finger vertical scroll / pinch zoom / continuous horizontal display swipe (`twoKind == 3`, deadzone-compensated origin `twoSwipeStartCx`, stale-velocity guard), 3-finger keyboard toggle, `didLeftTap(_ p: CGPoint)`. |
| `ios/Airhand/Session/SessionViews.swift` | SwiftUI session overlays: 20pt persistent nano multi-display + camera pill (`DisplayQuickBar` `[1][2][3][📷]`), fixed-stage centered `DisplaySwitchHUD`, layout-priority-safe `SessionBanner` (with live camera stop pill and persisted AWDL auto-dismiss), crisp single-row 44pt dark `KeyBar`. |
| `ios/Airhand/Session/SessionMenu.swift` | Landscape floating drawer & portrait sheet menu: 3-section grouped tactile tiles (Quick Actions / Device & Media / Session), zero-jump custom Obsidian top bar in `SubpageShell`, centered `SubpageCard`s across all subpages (`Shortcuts`, `Quality`, `Clipboard`, `Displays`, `BatteryAwake` / `合盖随身走`, `Privacy`, `Game`). |
| `ios/Airhand/Controller/VideoDecoder.swift` | VideoToolbox hardware decoder: retains latest `CVPixelBuffer` for instant zero-black-screen `snapshotImage() -> CGImage?` via `VTCreateCGImageFromCVPixelBuffer`, plus `expectNewDisplayFrame` / `cancelExpectedDisplayFrame` keyframe handoff hook (with 35ms stale-packet guard). |
| `ios/Airhand/Controller/RemoteSession.swift` | Session state: physically sorted `orderedDisplays`, unified `stageDisplays` (displays + optional pinned `📷` camera slot), Option-A on-demand camera switching (`selectStageDisplay`), `setBatteryAwake`, `sendClipboardImage`. |
| `ios/Airhand/Core/ControllerClient.swift` & `ios/Airhand/UI/ConnectView.swift` | Relay connection diagnostics: tapping the status pill reveals the exact disconnect reason and triggers immediate reconnect. |
| `ios/Shared/Model.swift` & `ios/Shared/L10n.swift` | `DisplayInfo`, `BatteryAwakeState`, `CameraState`, and ZH/EN localization strings. |
| `ios/scripts/deploy-iphone.sh` | One-command build & install to a physical iPhone (works with free Personal Apple IDs, zero repo dirt). |
| `ios/scripts/build-ipa.sh` | Official Release arm64 unsigned / signed `.ipa` packager. |
| `crates/airhand-proto/src/session.rs` & `crates/airhand-link/` | Backwards-compatible high-tag CBOR extensions (silently skipped by upstream v10 peers): `#[n(100)] BatteryAwake`, `#[n(101)] Camera`, `#[n(102)] ClipboardImage` (Bulk lane, up to 1.8 MiB PNG + `auto_paste`). |
| `client/src-tauri/src/host/power.rs`, `virtual_display/mac.rs`, `tray.rs` | macOS `★ 合盖随身走` (`Lid-Closed On the Go`): toggles `SleepDisabled=1`, unlocks standby virtual display on battery (`ac.0 || power::battery_awake()`), displays live `⚡ <dur>` in Mac top bar, enforces ≤20% unplugged auto-cutoff and clean shutdown restore. |
| `client/src-tauri/src/host/capture/camera_mac.m`, `camera.rs`, `clipboard.rs`, `host/session.rs` | Headless macOS `AVCaptureSession` camera capture (prefers built-in Mac camera, NV12 zero-copy into VideoToolbox, zero local preview window, tray active indicator + one-click stop), plus `ah_pasteboard_set_png` + `ah_focused_is_text_input` (`AXUIElement`) for smart screenshot auto-paste. |

---

## 2. One-Command Build & Deploy Workflows

### Deploy to a connected physical iPhone (free Apple ID supported)
```bash
./ios/scripts/deploy-iphone.sh
```
- Optional env vars: `AIRHAND_SERVER=host:4433`, `AIRHAND_SERVER_FP=<sha256>`, `TEAM_ID=<10-char>`, `BUNDLE_ID=<id>`, `AIRHAND_AUTO_CONNECT=1` (local dev only).
- Generates an isolated temp Xcode project under `ios/build/dev-iphone/` (gitignored).
- Reuses `ios/build/rust/iphoneos/libairhand_ios.a` after the first build (~5s incremental Swift builds, ~2s install).

### Build a clean unsigned Release IPA (for GitHub Releases / AltStore / SideStore / Sideloadly / TrollStore)
```bash
./ios/scripts/build-ipa.sh
# Output: ios/build/Airhand.ipa (no personal server/cert/Team ID baked in)
```

---

## 3. Hard-Won Engineering Rules (Do NOT Regress These!)

1. **Free Personal Apple ID signing**:
   - Upstream `ios/project.yml` includes `App Group` + `ReplayKit Broadcast Extension`, which require a paid Apple Developer account.
   - `ios/scripts/deploy-iphone.sh` intentionally generates a separate dev project without those entitlements so anyone with a free Apple ID can deploy in 1 command. Keep `ios/project.yml` intact for paid/Release builds.
2. **CoreDevice `IXRemoteErrorDomain error 6` on install**:
   - Installing raw 19MB `.app` bundles (or installing while Airhand is actively streaming video over the network/USB) frequently drops XPC with `error 6`.
   - Always keep `ENABLE_DEBUG_DYLIB: NO`, compress to `.ipa` (`zip -1`), terminate the running `Airhand` process first, poke `devicectl device info lockState`, and install with `--timeout 25` + retry.
3. **Landscape drawer card alignment on Dynamic Island iPhones**:
   - In landscape, UIKit reports symmetric `59pt` left/right safe area insets. If a flush-right drawer hosts a `NavigationStack` + `ScrollView` with default safe areas, `ScrollView` indents content 59pt from the right while the nav bar spans full width — pushing all cards off-center to the left.
   - Fix already in place: floating rounded drawer (`menuDrawerFrame`) positioned clear of the Dynamic Island side (`interfaceOrientation == .landscapeLeft` vs `.landscapeRight`), with `host.safeAreaRegions = []` so nav bar and all cards share exact symmetric `16pt` horizontal padding.
4. **Never toggle `UIHostingController.view.frame` to `.zero` for animated SwiftUI HUDs**:
   - Toggling `displayHudHost.view.frame` between `.zero` and a centered rect (especially with `sizingOptions = [.intrinsicContentSize]`) causes SwiftUI spring transitions to fly to/from `(0, 0)` on the top-left.
   - Keep `displayHudHost.view` on a permanent full-width top stage (`CGRect(x: 0, y: topAnchorY, width: b.width, height: 64)`) and center inside SwiftUI `ZStack(alignment: .top)`.
5. **Display-switch transitions must isolate the stationary `video` layer**:
   - `AVSampleBufferDisplayLayer` cannot be reliably snapshotted with `UIView.snapshotView`; always use `VideoDecoder.snapshotImage()` (`VTCreateCGImageFromCVPixelBuffer`).
   - Always place an opaque black `swipeBackdropView` above `video` (below `outgoingView` and `preview`) during commit/tap transitions so stationary `video` never bleeds through the gap or letterbox margins.
   - Always call `UIView.performWithoutAnimation { preview.layoutIfNeeded() }` before starting `UIViewPropertyAnimator` so Auto Layout subviews never swoop in from `(0, 0)`.
   - Never mutate `video.frame` while `video.transform != .identity` (update `bounds` + `center` instead).
6. **Floating keyboard model**:
   - Never shrink `fittedRect()` when the keyboard opens. Keep `keyboardDockHost.safeAreaRegions = []` so the 44pt dark `KeyBar` sits flush above the iOS keyboard with zero double safe-area gap.
   - 3-finger tap opens keyboard only when `cursorIsTextInput || textInputActivated` (I-Beam geometry check); long-press FAB (0.38s) or menu always force-toggles.
7. **Privacy before commit/push**:
   - Never commit personal `AIRHAND_SERVER`, `AIRHAND_SERVER_FP`, `TEAM_ID`, control codes, pairing codes, UDIDs, or absolute `/Users/...` paths.
