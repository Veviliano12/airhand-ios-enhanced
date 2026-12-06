<p align="center"><img src="assets/icon.svg" width="96" alt="Airhand"></p>

<h1 align="center">Airhand</h1>

<p align="center"><b>High-performance, low-latency remote desktop</b><br>QUIC transport · hardware encoding and decoding · up to 120 fps<br>Windows · macOS · Linux · Android · iOS · browser</p>

<p align="center"><b>English</b> · <a href="README.zh-CN.md">简体中文</a></p>

---

Airhand is a **high-performance, low-latency** remote desktop: the screen is encoded on the GPU (AV1 / HEVC / H.264) at up to 120 fps and sent over QUIC; when the network slows down it skips to the latest frame instead of letting lag pile up; and the mouse pointer is drawn locally, so it moves without delay.

The same program is both the **host** (the device being controlled) and the **controller** (the device you control it from). The two sides meet through a **relay server** that you deploy yourself. It's small, and Docker Compose deploys it with one command. Enter the other side's 6-digit **control code** to connect.

> [!NOTE]
> **Work in progress (0.4.1).** Build the relay, clients and web service from the same v10 revision; earlier builds cannot be mixed. Video uses one QUIC stream per frame. [Protocol versions](docs/development.md#protocol-versions)

## ✨ Built for Vibe Coding on the Go: Mac + iPhone Remote Workstation (Fork of [sqlpxc/airhand](https://github.com/sqlpxc/airhand))

> **Why we built this edition:**
> When you're Vibe Coding with AI agents, the most frustrating moments happen when **you need to step away while your agent is still building/testing, or when you're reviewing UI from your phone**:
> - **Need to leave now, but your AI agent is still running?** Normally you have to sit and wait — closing the Mac lid kills Wi-Fi and suspends the task.
> - **Spot a UI bug while reviewing on your iPhone?** Without a physical keyboard you can't hit screenshot shortcuts, and circling bugs with a remote trackpad cursor is painful.
> - **Want to peek at your desk, hardware rig, or room remotely?** Opening Photo Booth clutters your Mac workspace.

100% protocol-compatible with upstream Airhand v10 hosts and relays (all new control messages use high CBOR tags silently skipped by legacy peers), adding **4 Vibe Coding superpowers** plus **native iOS ergonomic polish**:

### 📊 Upstream Airhand vs. Airhand Enhanced

| Feature | Upstream Airhand | Airhand Enhanced (This Fork) |
| :--- | :--- | :--- |
| **⚡ Lid-Closed On the Go & Overheat Guard** | ❌ No (closing lid on battery sleeps Mac and kills AI tasks) | ✅ Mac + iPhone synced `SleepDisabled=1` + battery virtual display; live **Battery / CPU / Thermal State** strip right in the iOS header; auto overheat banner with 1-tap turn-off & ≤20% battery cutoff |
| **✂️ Double-Tap Quick Screenshot & Smart Paste** | ❌ No (no keyboard shortcuts on phone to grab & annotate UI bugs) | ✅ Double-tap floating button for 0ms freeze, finger crop/circle/arrow, single `Copy` button writes PNG to Mac clipboard AND auto-pastes (`⌘V`) via `AXUIElement` if an AI input is focused |
| **📷 Headless Remote Mac Camera in Spaces** | ❌ No (desktop capture only) | ✅ Zero-window AVFoundation capture mounted as `[ 1 ] [ 2 ] [ 3 ] [ 📷 ]` in multi-display Spaces; swiping back to desktop immediately releases camera hardware |
| **🎙️ Global 44pt Pure Voice Input Bar** | ❌ No (must pop half-screen software keyboard) | ✅ Dual entry (Quick Actions & KeyBar mic) opens a 44pt floating bar without popping the system keyboard; on-device `SFSpeechRecognizer` live dictation with auto-Enter & remote-mic mutual exclusion |
| **✨ iOS Ergonomics & Design System** | △ Basic (nested display picker, 3-finger keyboard) | ✅ Tap-input auto-keyboard (Retina I-Beam detection), macOS Spaces swipe + 20pt nano pill, iOS HIG Gestalt drawer & unified Design Tokens / Obsidian components |

### 🔥 Four Core Vibe Coding Superpowers

1. **⚡ Lid-Closed On the Go (`合盖随身走` · Mac + iOS Synced + Overheat Protection)**
   - **Pain point solved**: Your AI agent is mid-build/mid-refactor, and you have to leave right now — without worrying about your Mac sleeping or overheating in your bag.
   - **How it works**: Connect your Mac to Wi-Fi or your phone's hotspot, toggle **`★ Lid-Closed On the Go`** in the Mac menu bar (shows live `⚡ 12m` elapsed timer) or from your iPhone drawer, unplug power, **close the lid and walk away**!
   - **Under the hood**: Enables `SleepDisabled=1` AND pre-stages Airhand's virtual display on battery; samples official `NSProcessInfo.thermalState` + Mach CPU load every 15s (zero `sudo`, zero private APIs) and surfaces live Battery / CPU / Thermal telemetry directly in the iOS menu header, firing an instant overheat banner with a 1-tap **Turn Off Lid Awake** action whenever thermal pressure hits Serious/Critical or sustained unplugged CPU ≥ 85%. Auto-disables at ≤ 20% battery or on app quit.

<p align="center"><img src="assets/demos/lid-closed-go.gif" width="760" alt="Lid-Closed On the Go Demo"></p>

2. **✂️ Double-Tap Quick Screenshot & Finger Annotation → Smart Auto-Paste to AI**
   - **Pain point solved**: Reviewing a page remotely on your iPhone with no keyboard — circling a bug and sending it to your AI chat on Mac used to take 6 clumsy steps.
   - **How it works**: **Double-tap the floating button** (or tap "Screenshot" in the menu) → **0ms instant frame freeze** → circle, box, arrow, or crop directly with your finger → tap the single **`Copy`** button!
   - **Smart paste**: Copies crisp PNG straight into macOS `NSPasteboard`, and checks macOS Accessibility (`AXUIElement`) — **if a text input (AI chat box) is focused on Mac, it automatically pastes (`⌘V`) it right in**; otherwise it stays cleanly in your Mac clipboard.

<p align="center"><img src="assets/demos/quick-screenshot.gif" width="760" alt="Quick Screenshot and Smart Paste Demo"></p>

3. **📷 Headless Remote Mac Camera inside Multi-Display Spaces (`[ 1 ] [ 2 ] [ 3 ] [ 📷 ]`)**
   - **Pain point solved**: Checking your desk, room, or hardware setup remotely without popping any preview window onto your Mac desktop.
   - **How it works**: Toggle **Camera** in the iPhone drawer and it mounts as the **N+1th virtual screen** in your top nano pill (`[ 1 ] [ 2 ] [ 3 ] [ 📷 ]`). **Two-finger swipe horizontally** to glide seamlessly between your Mac desktops and live Mac camera!
   - **On-demand privacy & battery**: Zero preview window on Mac (AVFoundation NV12 zero-copy straight into VideoToolbox). Swiping back to a desktop **automatically stops the Mac camera hardware** (turning off the green LED) while keeping `[ 📷 ]` pinned for instant swipe-back; fully respects macOS Camera TCC permission, hardware LED, and includes a one-click stop item in the Mac menu bar.

<p align="center"><img src="assets/demos/remote-camera-space.gif" width="760" alt="Remote Camera in Multi-Display Demo"></p>

4. **🎙️ WeChat-Style Hold-to-Talk Voice Input (Release to Type/Copy · Slide to Edit)**
   - **Pain point solved**: Typing prompts while walking or reviewing code in landscape blocks half the remote screen — you want to speak naturally, fix an occasional typo effortlessly, and never lose text even if no input box is focused yet.
   - **How it works**: **Press and hold the floating button to speak** → a compact **7-bar live-waveform Obsidian pill** grows elastically with your words at the top (never blocking Mac's bottom AI chat box), alongside `× Cancel` and `✎ Edit` satellite targets:
     - **Release in place**: cleanly captures trailing syllables, types straight into a focused Mac input, or **automatically saves to the Mac clipboard** if no input is active yet;
     - **Slide inward to `✎ Edit` & release**: stops recording immediately and **auto-focuses the draft card with the keyboard ready in one step** — fix typos and tap **`✓ Confirm`**.

<p align="center"><img src="assets/demos/voice-hold-input.gif" width="760" alt="WeChat-Style Hold-to-Talk Voice Input Demo"></p>

<p align="center"><img src="assets/demos/thermal-telemetry.gif" width="760" alt="Externalized Thermal & CPU Telemetry and Overheat Alert Demo"></p>

### 💎 Native iOS Ergonomic Polish

- **Tap-Input Auto-Keyboard & Non-Shrinking Floating KeyBar**: Single-tapping any text field (accurate macOS Retina I-Beam detection) opens the keyboard automatically — no extra 3-finger tap required. Remote canvas never shrinks; high-contrast 44pt single-row keycap dock + tap-blank-area to dismiss.
- **macOS Spaces–Style Multi-Display Switching**: 1:1 interactive two-finger horizontal swipe with cached snapshots, mid-gesture cancel-and-snap-back, and a 20pt persistent top nano pill.
- **Floating Landscape Obsidian Drawer**: Dynamic Island–aware floating rounded drawer with mathematically symmetric cards, **3-section grouped tiles** (Quick Actions / Device & Media / Session), zero-jump custom subpage headers, and auto-hidden remote cursor while open.
- **One-Command Personal Apple ID Deploy**: Run `./ios/scripts/deploy-iphone.sh` with any free Apple ID, or download prebuilt unsigned `.ipa` and `macOS arm64 .dmg` from [GitHub Releases](https://github.com/Veviliano12/airhand-ios-enhanced/releases). See [UX Guide (ZH)](docs/ios-ux-guide.zh-CN.md) and [AGENTS.md](AGENTS.md).

<details>
<summary>🎬 More Interactive iOS UX Demos (Keyboard / Multi-Display / Floating Drawer)</summary>

#### Remote Keyboard Input & Tap-Blank-to-Dismiss
<p align="center"><img src="assets/demos/keyboard-ux.gif" width="760" alt="Remote Keyboard UX"></p>

#### macOS Spaces–Style Multi-Display Switching
<p align="center"><img src="assets/demos/multi-display.gif" width="760" alt="Multi-Display Switching"></p>

#### Floating Landscape Obsidian Drawer
<p align="center"><img src="assets/demos/landscape-drawer.gif" width="760" alt="Floating Landscape Drawer"></p>

</details>

## Performance

Every stage from capture to display is built for low latency:

- **Hardware encoding and decoding**: the host encodes on the GPU (NVENC / Quick Sync / AMF, VideoToolbox, MediaCodec) in low-latency mode without B-frames; the controller decodes on the GPU (WebCodecs / MediaCodec). Measured with a 4K screen streamed at 1080p, hardware AV1 encoding takes about 7 ms per frame (RTX graphics card)
- **The best format**: AV1 > HEVC > H.264, automatically picking the most efficient format both sides support; scaling and color conversion use SIMD, and all buffers are reused
- **No lag build-up**: the host limits the bytes in flight (≈ bitrate × (RTT + 50 ms)) and skips to the latest frame on a slow network; the bitrate follows the measured queueing delay and bandwidth on every acknowledgement, backing off within a few hundred milliseconds and recovering gradually
- **Direct path**: besides the relay, the two ends punch a direct path through their NATs (on the same LAN, or whenever the NAT isn't symmetric), so video and audio stop detouring through the server; the lower-latency path is picked automatically, and if the direct path breaks the session falls back to the relay without dropping
- **QUIC + BBR**: BBR congestion control is steadier than Cubic on lossy networks such as Wi-Fi or long-distance links; control messages, audio and video are queued separately, so mouse input and pings never wait behind a large frame; the relay only forwards bytes and never parses the video
- **Loss doesn't stall the picture**: each frame travels on its own QUIC stream, so a lost packet only holds up that frame. A frame that keeps not arriving is abandoned (no more retransmitting stale data) and the encoder continues from a long-term reference frame the controller already has (reference invalidation) instead of sending a large keyframe (Windows H.264, NVIDIA AV1; other encoders send a keyframe)
- **Decode and show**: the decoder runs in low-latency mode, and each frame is drawn to a desynchronized canvas as soon as it's decoded, without waiting for vsync
- **Local pointer**: the remote cursor's shape is mirrored locally, and moving it happens locally
- **Low bandwidth**: no frames are sent while the screen is still, so an idle desktop uses almost nothing; sessions that aren't on screen drop to 5 fps

See [How it works → Video](docs/architecture.md#video) for details.

## Features

- **Windows system service**: the lock screen, the sign-in screen and UAC prompts can be seen and controlled, and the computer can be reached after boot, before anyone signs in
- **Works with the monitor off** (Windows): when the host's monitor is switched off (or there's none), a virtual display fills in automatically; while a controller is connected the screen doesn't turn off and the computer doesn't sleep. On a Mac the same goes for a closed laptop lid (on a power adapter) or a Mac mini with no display
- **Smooth on a Mac's Wi-Fi** (macOS): AirDrop's Wi-Fi peer-to-peer link (AWDL) keeps borrowing a Mac's wireless card, which makes remote control over Wi-Fi stutter now and then. The controller says so when it happens, and an option in the menu pauses AWDL while a remote session runs on Wi-Fi (as host or controller) and resumes it afterwards
- **Privacy mode** (Windows, macOS): with one click the remote computer's monitors all go blank and its keyboard and mouse stop working, so only you can see and control it; it ends by itself after you disconnect, with the remote screen locked first
- **Fixed control codes**: they survive restarts, upgrades and even server restarts until you change them yourself
- **Console**: browser-style tabs to control several computers at once, plus a multi-screen overview to watch them all. Computers you've connected to are saved and reconnect with one click; if one is offline, it connects as soon as it comes back
- **Web console**: the controller can also run in Docker and be used from a browser, with nothing to install on the computer you control from
- **Android**: control computers and phones from a phone as a trackpad or touchscreen, or share your own screen to get help (a device needs the pairing code shown on the phone the first time, and you're notified whenever one connects); watch on a TV with the remote
- **iPhone / iPad**: the same remote control as on Android (trackpad / touch gestures, keyboard, mouse with pointer lock on iPad, game controls), or share the screen through the system screen broadcast (view only: iOS doesn't let apps be controlled)
- **Audio**: the host's system audio plays on the controller (Opus + adaptive jitter buffer), with optional A/V sync for watching videos. The other way, the controller can send its microphone to meeting apps and voice typing on Windows, macOS 14.2+ and Linux (PipeWire) hosts. Mac and Linux hosts publish **Airhand Microphone** while forwarding is on
- **Handy tools**: two-way clipboard sync (text, plus files and folders, sent when you paste), typing the clipboard as keystrokes, system shortcuts (Win, Alt+Tab, Ctrl+Shift+Esc…), multiple monitors (switch between them, show and control several at once, or give each its own window to put on your own screens in full screen), keyboard lock in fullscreen, quality presets
- **Secure by default**: sessions are end-to-end encrypted, so the relay server can't see the screen or keystrokes; the first connection needs the pairing code from the other computer's tray (it never goes through the server), and its identity is recognized afterwards; TLS 1.3 with certificate pinning, brute-force protection for control codes; the host always sees who is connected and can disconnect them with one click
- **Leaves nothing behind**: the host is just a tray icon and doesn't start a WebView; everything worth keeping is in one `config.toml`, other runtime files are deleted on exit, and nothing is left after [uninstalling](docs/usage.md#uninstalling) (Windows has an uninstaller, where you choose whether the virtual display driver goes too; macOS has "Uninstall Airhand…" in the menu, Linux takes two commands)
- **Automatic updates**: released builds check GitHub Releases for new versions, on the stable (default) or pre-release channel; computers download, verify and install them with one click (Windows, macOS, Linux), Android hands them to the system installer, iOS opens the download page. [Details](docs/usage.md#updates)
- **English and Chinese**: follows the system language; notices from the other computer and the server also appear in **your** language

## Platforms

| Platform | Host | Controller | Notes |
|---|:-:|:-:|---|
| Windows 10 / 11 | ✅ | ✅ | Installed; for all users the host runs as a system service |
| macOS 13+ | ✅ | ✅ | The host needs the Screen & System Audio Recording and Accessibility permissions |
| Linux | ✅ | ✅ | The host supports X11 desktops only, with software encoding for now |
| Android 7+ phones / tablets | ✅ | ✅ | Can only be watched until the accessibility service is turned on; the controller connects to one device at a time |
| Android TV / Google TV | — | View only | Operated entirely with the remote |
| iOS / iPadOS 17+ | View only | ✅ | Sharing uses the system screen broadcast; iOS doesn't allow controlling the device |
| Browser (web console) | — | ✅ | Chrome / Edge, Safari 16.4+, Firefox 130+ |

See [Known limitations](docs/limitations.md) for platform-specific caveats.

## How it works

```mermaid
flowchart LR
    host["Host<br>Windows / macOS / Linux / Android / iOS"]
    relay["Relay server<br>airhand-server (Docker)"]
    ctrl["Controller<br>desktop console / web console / Android / iOS"]
    host <-->|"QUIC · UDP 4433"| relay
    relay <-->|"QUIC · UDP 4433"| ctrl
    host -. "direct (when possible)" .- ctrl
```

The host connects to the relay server and gets a 6-digit control code; the controller uses that code to find it. The server only registers codes, pairs sessions and forwards bytes; sessions are end-to-end encrypted, so it can't see their content. Both the host and the controller connect out to the server, so neither needs an open port or a public IP. Once a session starts, the two ends also try to punch a direct path; when that works, the video no longer goes through the server (otherwise it stays on the relay). See [How it works](docs/architecture.md) for details.

## Quick start

You need:

- A machine both sides can reach, with Docker and **UDP 4433** open
- Rust, Node.js 20+ and CMake to build the client (per-platform requirements in [Building](docs/building.md#requirements))

### 1. Deploy the relay server

```bash
git clone https://github.com/Veviliano12/airhand-ios-enhanced.git
cd airhand-ios-enhanced
docker compose up -d
docker compose logs airhand | grep fingerprint   # note the certificate's SHA-256 fingerprint
```

The certificate and the control-code database live in `data/`. **Keep that directory**: with a new certificate, clients you've already built can no longer connect. Server settings are in [Deployment](docs/deploy.md#relay-server).

### 2. Build the client

Compile in the server address and the fingerprint from step 1.

Windows (PowerShell):

```powershell
cd client
npm install
$env:AIRHAND_SERVER    = "relay.example.com:4433"
$env:AIRHAND_SERVER_FP = "<fingerprint from step 1>"
npm run tauri build
```

macOS / Linux:

```bash
cd client
npm install
export AIRHAND_SERVER=relay.example.com:4433
export AIRHAND_SERVER_FP=<fingerprint from step 1>
npm run tauri build
```

The packages are under `client/src-tauri/target/release/bundle/`:

| System | Package |
|---|---|
| Windows | `nsis/Airhand_<version>_x64-setup.exe` |
| macOS | `macos/Airhand.app`, `dmg/Airhand_<version>_<arch>.dmg` |
| Linux | `deb/Airhand_<version>_amd64.deb` |

The server address and fingerprint can also be changed later in [`config.toml`](docs/usage.md#configuration-file). For the Android APK, see [Building → Android](docs/building.md#android-apk).

### 3. Connect

1. Install Airhand on both computers (on Windows run the installer: installing for all users needs administrator rights, installing just for yourself doesn't but can't control the lock screen and UAC prompts; on macOS grant the permissions it asks for the first time)
2. On the computer **to be controlled**, right-click the tray icon (on macOS, click the menu bar icon) to see its 6-digit **control code**
3. On **your** computer, choose **Open console** from the tray menu (**Switch to controller** on macOS / Linux) and enter the code. The first time you connect to that computer, also enter the 6-digit **pairing code** from its tray menu; after that it isn't needed

The full guide is in [Usage](docs/usage.md).

### Without installing a client: the web console

Start the web console on any machine with Docker and use it from a browser:

```bash
cd web
AIRHAND_SERVER=relay.example.com:4433 AIRHAND_SERVER_FP=<fingerprint> docker compose up -d
```

Open `http://localhost:8080` on that machine, or `https://<its address>:8080` from other computers. For the access password, the HTTPS certificate and reverse proxies, see [Deployment → Web console](docs/deploy.md#web-console-docker).

## Documentation

| Document | Contents |
|---|---|
| [Usage](docs/usage.md) | Host, Windows installation, configuration file, uninstalling, console, quality, language |
| [Deployment](docs/deploy.md) | Relay server settings, web console, reverse proxies |
| [Android](docs/android.md) | Controlling from a phone, sharing the phone, gestures, TVs |
| [iOS](docs/ios.md) | iPhone / iPad: controlling, sharing the screen, building the IPA |
| [Building](docs/building.md) | Per-platform requirements and packages, signing, APK |
| [How it works](docs/architecture.md) | Architecture, source layout, Windows service, video and audio pipelines, A/V sync, files on disk |
| [Security](docs/security.md) | Encryption and pinning, brute-force protection, control codes and resume tokens |
| [Known limitations](docs/limitations.md) | Known issues by platform |
| [Development](docs/development.md) | Tests, debugging tools, project conventions |

## Security notes

- Everything runs over TLS 1.3 (QUIC), and clients verify the server by its certificate fingerprint. A client built without a fingerprint remembers the server's certificate on its first connection and refuses a different one later, so only that first connection is unprotected; pin the fingerprint for releases
- **End-to-end encryption**: the picture, sound, keyboard and mouse input and the clipboard are encrypted between the host and the controller, so the relay server can neither read nor alter them; it only knows who connected to whom, when, and how much traffic flowed. The web console is where end-to-end encryption ends, so the machine running it can see the picture
- **Control code + pairing code**: the server knows every control code, so the first connection also needs the pairing code from the host's tray (it never goes through the server, and pairing pauses after 5 wrong codes); the host then remembers that controller. The Windows host runs as SYSTEM, so whoever can connect controls the computer with administrator rights; the host's tray always shows who is connected and lets you disconnect them or change the control code or pairing code

See [Security](docs/security.md) for details.

## Contributing

| Directory | Contents |
|---|---|
| `crates/` | The protocol (`airhand-proto`), the client-to-relay link (`airhand-link`) and the phone core shared by Android and iOS (`airhand-mobile`) |
| `server/` | Relay server |
| `web/` | Web console service |
| `client/` | Desktop client: Tauri (Rust) + React UI, which the web console uses too |
| `android/` | Android app (Kotlin + Jetpack Compose) and its JNI wrapper of the phone core |
| `ios/` | iOS / iPadOS app (SwiftUI + UIKit), screen broadcast extension and the C ABI wrapper of the phone core |

How to run the tests, the debugging tools and the project conventions (protocol versions, UI strings…) are in [Development](docs/development.md).

## License

[MIT](LICENSE)
