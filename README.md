<div align="center">

# SimpleHelp Technician for iOS & iPhone Duo

**Native SwiftUI technician client for SimpleHelp 6.5 — built directly on the WebTech WebSocket protocol with zero `WKWebView`.**

[![iOS 27 / iPhone Duo](https://img.shields.io/badge/iOS_27-iPhone_Duo_Native-38A1FF?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/taney/simplehelp-ios-technician)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Native_No_WebView-7B5CFF?style=for-the-badge&logo=swift&logoColor=white)](https://github.com/taney/simplehelp-ios-technician)
[![Latest Release](https://img.shields.io/github/v/release/taney/simplehelp-ios-technician?style=for-the-badge&color=22C55E&label=Latest%20Release)](https://github.com/taney/simplehelp-ios-technician/releases)
[![Xcode 27.1](https://img.shields.io/badge/SDK-iphoneos27.1-1F2937?style=for-the-badge&logo=xcode&logoColor=white)](.github/workflows/build-ios.yml)

<br/>

![SimpleHelp Technician for iOS & iPhone Duo Hero Showcase](docs/screenshots/hero-showcase.png)

</div>

---

## Overview

**SimpleHelp Technician for iOS** is a native SwiftUI client for SimpleHelp 6.5 servers (defaulting to [`https://hpconnect.me`](https://hpconnect.me), configurable to any SimpleHelp server URL). Login, machine management, remote desktop, VT100/ConPTY terminal, file transfer, clipboard/vault, and multi-machine Toolbox all talk natively to SimpleHelp's WebTech WebSocket and Integration APIs—without `WKWebView` or third-party Swift packages.

Compiled with **Xcode 27.1** and the **`iphoneos27.1`** SDK so both the folded and unfolded **iPhone Duo** displays render full-bleed, edge-to-edge with zero letterboxing or compatibility-mode scaling.

> Protocol documentation: [`docs/simplehelp-webtech-protocol.md`](docs/simplehelp-webtech-protocol.md) · Current marketing version: **`v2.1.17`**

---

## Highlights in `v2.1.17`

- **Trusted Device Survives Updates** — The SimpleHelp remembered-device token and a stable client identifier are stored in the default app Keychain, keyed by server and username. The app does not use `identifierForVendor`, and it does not set a team-prefixed Keychain access group. Login restores saved cookies, and the WebSocket handshake sends the stored token. The diagnostic log records whether that token was found and sent.
- **Slow Machine Wait On The First Try** — Attempt 0 uses the longer of the ping-based wait and the machine's recent p90 connect time plus a margin. A machine that recently took 10 seconds or more waits 60 seconds. The connecting screen shows `Waiting for <machine> to accept… Ns` while that reply is outstanding.
- **First-Frame Watchdog After Setup** — The watchdog starts only after `SOCKET_PASSWORDOK` and the screen request. Retries resend the screen grab, continuous send, and full frame on the same socket. A machine with a recent slow connect waits 6 seconds between those retries. It does not disconnect while `connectTo` is still pending.
- **Brief Inactive Does Not Drop The Session** — Control Center or the notification shade does not pause connect timers. Backgrounding holds the pending connect for about 30 seconds, then returning resumes the same socket when it is still open.
- **Faster First Quality Choice** — A machine with a recent slow connect starts in Low-Bandwidth, then Auto can step up. The first quality sample is taken after about 5 seconds.
- **Return Keeps The Last Frame** — Coming back to the same machine within a few minutes keeps the last screen, shows Reconnecting, and opens one session socket. Copying diagnostic logs stays in the app and does not open a share sheet.

## Highlights in `v2.1.16`

- **First Screen Retry** — After the remote screen size arrives, the app waits about 3 seconds for the first tile. If none arrives, it resends the screen grab, continuous send, and full-frame request up to two times, then reconnects instead of leaving a black screen.
- **Early Frames Kept** — Screen tiles that arrive before the display size are buffered and drawn as soon as the display is ready.
- **Slow Machine History On The First Try** — A machine that recently took about 20 seconds to answer gets a first wait of at least 40 seconds, capped at 60 seconds. A fast server ping no longer cuts that wait to 10 or 15 seconds.
- **Live Socket Keeps Waiting** — If `connectTo` is still unanswered but the socket is receiving server messages, the wait extends toward 60 seconds instead of dropping the connection.
- **Background Retry** — Connection and retry timers pause while the app is inactive and resume when it returns to the foreground.
- **Auto Starts Balanced On One Slow Ping** — A single ping over 150 ms starts Balanced. Low-Bandwidth still requires session samples or a power constraint.

## Highlights in `v2.1.15`

- **Color-Coded Session Stats** — The in-session pill colors latency and frame rate separately. Latency is green under 100 ms, yellow from 100 through 250 ms, and red above 250 ms. Frame rate is green at 8 fps or higher, yellow from 3 through 7 fps, and red at 2 fps or lower during active use. A value that has not been measured yet, or a frame rate after the remote screen has been idle with no input, stays neutral. The colors reuse the existing measurements and do not add polling or change Auto or manual quality.

## Highlights in `v2.1.14`

- **Auto Connection Mode** — Auto is the default. It measures server latency once, then uses existing session traffic to choose Crisp, Balanced, or Low-Bandwidth. A manual choice stays until you return to Auto.
- **Supported Grab Settings Only** — Auto changes `SCREEN_GRAB` compression, color depth, filter, and suggested delay, plus the local publish interval. It does not change the remote display resolution. The grab area stays at the selected monitor's logical size.
- **Adaptive Retries** — The first `connectTo` wait follows measured WebSocket ping latency: 10 seconds under 50 ms, 15 seconds from 50 to 150 ms, and 25 seconds above 150 ms. Later retries get more time, up to 60 seconds. If the ping is unavailable, the app uses a neutral 15-second wait instead of treating the handshake duration as latency.
- **Low Overhead Monitoring** — Auto sends one bounded WebSocket ping before `connectTo`, then uses draw time, input response, and backlog. Idle desktops and low traffic do not lower quality. Low Power Mode and a hot device check less often and can still lower quality.

## Highlights in `v2.1.13`

- **Slow Machines Can Finish Connecting** — `connectTo` now waits up to 60 seconds. A machine that answers after about 20 seconds is no longer disconnected just before its reply arrives.
- **Setup Timeout Starts After the Reply** — The remote-desktop setup timer starts only after `connectTo` succeeds, so a slow reply does not consume the setup window.
- **Hard Stop Still Ends a Dead Connection** — If the machine never answers, the app closes the socket and shows one error with **Reconnect**.
- **Console Notifications Are Not Connect Failures** — Session sockets ignore routine console notices such as `10004000`, `10013000`, and `10023000` instead of logging them as unhandled errors.
- **Connection Timing Without Private Data** — The log records how many milliseconds `connectTo` waited, without credentials or message contents.
- **Logs Survive Background and Close** — Diagnostic lines are flushed when the app leaves the foreground, and warnings are written immediately.

## Highlights in `v2.1.12`

- **Faster Screen Updates** — Tiles are drawn into the framebuffer without copying the whole desktop image after every tile. The canvas publishes at most once per display refresh.
- **Snappier Pointer Input** — Pointer moves are coalesced to the latest position, and pointer motion no longer redraws the remote canvas until a new frame arrives.
- **Less Diagnostic Overhead** — High-frequency cursor packets are no longer written to the log on every message, and diagnostic lines are buffered instead of opening the log file for each event.
- **Session Timing Log** — Every couple of seconds the log records tile count, draw time, publish time, and frame gap so a later log can separate network delay from app processing delay.

## Highlights in `v2.1.11`

- **Session Notification Batches Are Unpacked** — The session socket now expands `NOTIFY_BATCH` (`10026010`) the same way the console does, so a batched `connectTo` reply or remote-user approval is handled instead of being ignored.
- **Remote-User Approval Keeps Waiting** — If the remote user must accept the session, the app stays on that prompt instead of timing out after 20 seconds.
- **One Connection Error** — A failed or timed-out connection shows a single error card with one **Reconnect** button.
- **Clearer Setup Diagnostics** — During connection setup the log records plane, type, conversation id, keys, and nested batch types without credentials, tokens, client names, or message contents. Repeated mouse-move skip lines are throttled.

## Highlights in `v2.1.10`

- **Stalled Remote Connections Time Out** — If `connectTo` or session setup does not finish, the app stops waiting, closes the stalled socket, and shows a clear error with **Reconnect**.
- **Reconnect Starts One Clean Attempt** — Reconnect opens a fresh session socket and sends a single new connect request instead of leaving the previous handshake hanging.
- **Stable Session Toolbar** — Top toolbar buttons stay visible while connecting or after a failed connection, stay put while a menu is open, and no longer rebuild on every inbound session packet.
- **Connection Diagnostics** — Timeouts and unexpected or unhandled incoming messages are written to the diagnostic log without passwords, tokens, or other secrets.
- **Visible Version and Build** — The marketing version and build number appear on login, Machines, Settings, and the connecting / reconnect screens.

## Highlights in `v2.1.9`

- **Large Screen Frames Stay Connected** — Session and console WebSockets accept messages up to 64 MB, so multi-monitor frames no longer abort the connection with “Message too long.”
- **Reconnect After a Dropped Session** — An unexpected socket close shows Disconnected and a Reconnect button instead of leaving a black screen.
- **View-Only Stays Off Unless Chosen** — New sessions start with control. View-Only turns on only from Connect View-Only, the session toolbar, or the opt-in setting, and an active View-Only session shows “View-Only · Tap to take control.”
- **Copy All Diagnostic Logs** — Settings and the in-session menu can copy or share a timestamped diagnostic log. The log keeps the last 3,000 events on disk, includes app, device, screen, and server details, and strips passwords, tokens, and auth headers.
- **Stacked Monitor Switching** — Monitor 2 and All Monitors place tiles for both positive and negative vertical origins, pointer drags use that same origin, and a monitor switch resends the grab if no frame arrives.
- **Stable Session Menu** — The session menu is a sheet with Disconnect pinned at the top, and live video frames no longer rebuild it or snap its scroll position.
- **Pan and Zoom Stay Put** — Routine frame updates no longer reset the remote canvas zoom or scroll position.
- **Monitor Choice Sticks** — Monitor 2 and All Monitors keep the selected display when screen metadata arrives, and tiles render in either virtual-desktop or local coordinates.
- **Monitor Switching Redraws the Canvas** — Choosing Monitor 1, Monitor 2, or All clears the previous desktop, requests that display’s grab area, and fits the viewport. The Monitor button keeps its label, and the menu shows each display’s resolution.
- **View-Only Mode** — Start a session view-only from the machine list, Machine Detail, or Settings. The session toolbar can lock or unlock control, and view-only blocks remote mouse, keyboard, shortcut, Ctrl+Alt+Del, and paste input while pan, zoom, and monitor switching stay available.
- **Always-Visible Monitor Switcher** — The Monitor control stays on the session toolbar even when SimpleHelp reports one display, shows the detected resolution, and can refresh the display list.
- **Stable Machine List While Scrolling** — Live SimpleHelp machine events update a silent background store. The Machines list redraws only when a visible row changes, waits until scrolling stops, and restores the last cached fleet for that server on launch.
- **Independent Customize Top Toolbar & Customize Bottom Buttons** — The top overflow menu opens **Customize Top Toolbar**, and the bottom bar's customize button opens **Customize Bottom Buttons**. Each bar's order, visibility, and reset are saved separately, so changing one never rearranges the other.
- **Fixed-Width, Anti-Jump Toolbar** — Latency and FPS telemetry uses fixed-width monospaced digits in its own overlay, so live updates no longer shift the toolbar, overflow menu, or top-left Menu button.
- **LAN IP + Disk Size & Usage in Device Information** — See a machine's LAN and WAN IP addresses with one-tap copy, plus disk size and usage bars for each volume.
- **Restart Remote Machine** — Reboot a remote machine from Device Information behind a machine-named confirmation, with a one-tap Terminal fallback.
- **Official SimpleHelp Technician App Icon** — Official Light and Dark SimpleHelp Technician icons.
- **Native iPhone Duo Full-Bleed Layout on Xcode 27.1** — Built with Xcode 27.1 / `iphoneos27.1` so folded and unfolded iPhone Duo displays render edge-to-edge with no letterboxing.

- **Native iPhone Duo & iOS 27 Full-Bleed Layout** — Edge-to-edge unfolded canvas with official Light and Dark SimpleHelp Technician app icons.
- **Multi-Monitor Switcher** — Switch between `Monitor 1`, `Monitor 2`, …, or `All` right from the floating HUD, with per-monitor zoom and pan memory.
- **Up to 4 Live Sessions** — Keep up to four remote sessions connected simultaneously with a compact HUD switcher and an **Open Sessions** banner on Machines—hop between servers without re-handshaking.
- **Bluetooth Mouse, Trackpad & Direct Touch** — Full hover, scroll, right-click, and drag support for hardware pointers on iOS 17+, plus clean direct-touch left-click isolation (two-finger tap or secondary pointer button for right-click).
- **Quality Presets & Live Telemetry** — Use **Auto**, or switch manually between **Crisp**, **Balanced**, and **Low-Bandwidth**. These update WebTech `SCREEN_GRAB` compression, color depth, filter, and delay parameters, alongside a live latency / FPS pill. Auto does not change remote resolution.
- **Keyboard Auto-Pan & Customizable Shortcut Bar** — Automatically pans the remote canvas so the cursor stays above the iOS keyboard, paired with a reorderable shortcut bar (`Ctrl+Alt+Del`, `Win+X`, `Alt+Tab`, `Ctrl+Shift+Esc`, `Win+R`, `Esc`, `Tab`, `Copy`, `Paste`, `F1–F12`).
- **Draggable Split-Screen Terminal** — Side-by-side Remote Desktop + native VT100/ConPTY PowerShell terminal with a draggable divider and pinch-to-zoom.
- **Device Information, Disk Usage & Remote Reboot** — Inspect multiple LAN/WAN IPs with one-tap copy, monitor local disk usage bars, and trigger confirmed `COMMAND_REBOOT` restarts (with a one-tap Terminal fallback if the bridge does not acknowledge).
- **In-Session File Transfer** — Browse remote directories, download files straight to the iOS share sheet, and upload from the iOS Files picker with progress tracking.
- **Pinned & Recent Machines** — Pin frequent servers with a swipe or tap so they stay at the top of the Machines console alongside your last eight sessions.

---

## Screenshots

> *All screenshots below use 100% synthetic demo data (`Acme Corp`, `HQ-DC01`, `FIN-WS04`, `LAB-MAC02`, `10.42.10.14`, `203.0.113.42`, `support.example.com`).*

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/screenshots/01-machines.png">
        <img src="docs/screenshots/01-machines.png" alt="Machines Console with Pinned & Recent and Nested Groups" width="100%"/>
      </a>
      <br/>
      <strong>Machines Console</strong><br/>
      <sub>Pinned &amp; Recent servers, live Open Sessions banner, search, and collapsible nested <code>/</code> client groups.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/screenshots/02-remote-desktop.png">
        <img src="docs/screenshots/02-remote-desktop.png" alt="Full-Bleed Remote Desktop with v2.1.0 HUD and Shortcut Bar" width="100%"/>
      </a>
      <br/>
      <strong>Full-Bleed Remote Desktop</strong><br/>
      <sub>Multi-session switcher, Monitor 1/2 picker, Crisp quality + latency/FPS telemetry, and customizable shortcut bar.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/screenshots/03-split-terminal.png">
        <img src="docs/screenshots/03-split-terminal.png" alt="Draggable Split-Screen Remote Desktop and ConPTY Terminal" width="100%"/>
      </a>
      <br/>
      <strong>Draggable Split-Screen Terminal</strong><br/>
      <sub>Side-by-side desktop and native VT100 / PowerShell ConPTY terminal with measured grid and one-line quick keys.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/screenshots/04-device-info-files.png">
        <img src="docs/screenshots/04-device-info-files.png" alt="Device Information Sheet and Remote File Transfer Browser" width="100%"/>
      </a>
      <br/>
      <strong>Device Information &amp; File Transfer</strong><br/>
      <sub>One-tap LAN/WAN IP copy, local disk usage bars, remote machine restart, and interactive remote file browser.</sub>
    </td>
  </tr>
</table>

---

## Download, Sign & Sideload

### Current Test Build: `v2.1.17` (build `141` or higher)

This test version is produced by the [Build iOS IPA](.github/workflows/build-ios.yml) GitHub Actions workflow as an unsigned `.ipa` artifact. A GitHub Release is not published for the test build.

Previous public build: [`v2.1.9` build `102`](https://github.com/taney/simplehelp-ios-technician/releases/tag/v2.1.9-b102) · All published builds: [Releases](https://github.com/taney/simplehelp-ios-technician/releases)

Successful `main` and version-tag builds publish a [GitHub Release](https://github.com/taney/simplehelp-ios-technician/releases) tagged `v<version>-b<build>` with raw **`.ipa`** files attached directly (no zip wrapper):

- `SimpleHelpTech-v<version>-b<build>-unsigned.ipa`
- `SimpleHelpTech-v<version>-b<build>-signed.ipa` *(attached automatically when repository signing secrets are configured)*

### Install on iPhone / iPhone Duo

1. Download the unsigned `SimpleHelpTech-v2.1.17-b<build>-unsigned.ipa` from the GitHub Actions run for this test build.
2. Sign and install using **ArcticSign**, **AltStore**, **SideStore**, **Sideloadly**, or **Apple Configurator**.
3. Launch the app and confirm the version label reads **v2.1.17** with the matching build number.
4. Confirm your SimpleHelp server URL and sign in with your technician credentials.
5. Leave quality on **Auto**, or pick Crisp, Balanced, or Low-Bandwidth. If a remote session stays on **Connecting** and the machine never answers, wait for the timeout and automatic retry, then tap **Reconnect** if needed.

### If a connection stalls

1. Leave the session open. The first wait follows measured server latency, from 10 to 25 seconds, or 15 seconds if the ping is unavailable. A machine with a recent slow connection waits at least 40 seconds, and an active socket can extend the wait toward 60 seconds. Remote approval, machine updates, and password entry keep their longer waits. If the screen size arrives but no tile draws, the app resends the screen request and then reconnects.
2. If the automatic retries finish without a connection, read the timeout message and tap **Reconnect**.
3. Copy diagnostic logs from Settings or the session menu if you need to inspect the timeout. Logs omit credentials and record the connect wait in milliseconds.

### Local Signing (Optional)

```bash
unzip SimpleHelpTech-v2.1.17-b141-unsigned.ipa
codesign --force --sign "Apple Development: Your Name (TEAMID)" \
  --entitlements entitlements.plist \
  Payload/SimpleHelpTech.app
zip -qry SimpleHelpTech-signed.ipa Payload
```

---

## Supported SimpleHelp Features

### Sign-In & Trusted Device
- Native username/password authentication against `/auth/v1/account/*`, email or TOTP MFA, forced password reset, and logout.
- Session cookies and trusted-device tokens (`SHPC.totpTokenSet`) persist in the default iOS Keychain, keyed by server and username, so a trusted device is not prompted for TOTP after an app update.
- Optional Face ID / Touch ID lock, remembered technician password, and silent re-login when the session cookie expires.

### Console & Multi-Session
- Live Remote Access machine list with nested `/` groups (e.g., `Acme Corp / Servers`, `Acme Corp / Workstations`), collapsible folders, search, and online/total badges.
- **Pinned & Recent** keeps pinned machines and the last eight sessions at the top of Machines.
- Up to **4 live sessions** remain connected in memory with instant switching from either the Machines banner or the in-session HUD.
- Support queue connect, active session list, and automatic console WebSocket reconnect when returning from the background.

### Remote Desktop & Input
- Native `SHWB` and JSON PNG tile decoder with **Monitor 1 / 2 / All** switching (`SCREEN_GRAB` `logicalBounds` + `SCREEN_FORCE_RESEND_ALL`).
- Direct touch, trackpad mode with retina pointer, pinch-to-zoom, two-finger pan, Fit / 1:1 canvas reset, and full iOS 17+ Bluetooth mouse & trackpad support.
- Two-step `Ctrl+Alt+Del` elevation handshake and persistent top-left **Menu** button even when the HUD is collapsed.
- *Note on Blank Remote Screen & Lock Remote Input:* WebTech defines `COMMAND_BLANK_SCREEN` and `COMMAND_BLOCK_CONTROL`, but server support over the WebTech bridge is unverified, so the app intentionally omits unverified toggles rather than faking them.

### Split-Screen Terminal, Device Info & File Transfer
- Native VT100 / ConPTY terminal with viewport-measured monospace grid, CR/LF handling, and `TERMINAL_WIN_SIZE` updates.
- **Device Information** reads hostname, LAN IP(s), WAN IP, and disk volumes from WebTech machine details plus Integration API `/api/v1/machines/get` and `/api/v1/machines/monitoring/get` when a token is configured.
- **Restart Machine** sends `COMMAND_REBOOT` behind a machine-named confirmation prompt and offers a one-tap Terminal fallback if unacknowledged.
- **File Transfer** browses remote paths, downloads to the iOS share sheet, and uploads from Files (using `FTP_*` frames on sub-plane 6 and reporting a clear message if the WebTech bridge does not expose an FTP plane).

### Clipboard, Vault & Multi-Machine Toolbox
- **Clipboard & Vault:** Send, Send & Paste, Fetch, and **Enter as Typed** (paced Unicode keystroke injection for Windows login fields), plus per-machine Keychain secrets and server Custom Machine Properties (`/api/v1/machines/properties/get`).
- **Toolbox:** Lists tools via `/api/v1/tools/list`, runs in-session via `COMMAND_RUN_TOOLBOX_ITEM`, or executes headless batch runs across multiple selected machines (`/api/v1/tools/run`) with searchable Group / Sub-group filters, live progress, stdout/stderr logs, and **Retry Failed**.
- **Appearance:** `System`, `Light`, and `Dark` modes paired with five accent themes (*Heart Pressed*, *Slate*, *Ocean*, *Emerald*, *Amber*).

---

## Build from Source & Tests

### Requirements
- **Xcode 27.1** with **`iphoneos27.1`** SDK for native iPhone Duo full-screen builds
- **iOS 17.0+** deployment target
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- A SimpleHelp technician account *(optional: SimpleHelp Integration API token for Toolbox and Custom Machine Properties)*

```bash
brew install xcodegen
xcodegen generate
open SimpleHelpTech.xcodeproj
```

Run the unit test suite:

```bash
xcodegen generate
xcodebuild -project SimpleHelpTech.xcodeproj \
  -scheme SimpleHelpTech \
  -destination 'platform=iOS Simulator,name=iPhone 16' test
```

Unit tests cover the `SHWB` parser, plane multiplexer, key mapping, auth handshake, Keychain persistence, nested groups, pointer/keyboard/terminal/CAD frames, split-ratio clamping, Enter as Typed, vault storage, Toolbox batch execution, monitor switching, shortcut-bar persistence, pinned/recent ordering, quality presets, LAN IP & disk volume parsing, restart framing, file-transfer models, 4-session multi-session switching, diagnostic log redaction, ring-buffer limits, copy output, log flush after backgrounding, stalled-connection timeouts, a delayed `connectTo` reply, a single clean reconnect attempt, unpacking batched session notifications, Auto quality selection, adaptive retry waits, and passive monitoring overhead.

### GitHub Actions CI
Workflow: [`.github/workflows/build-ios.yml`](.github/workflows/build-ios.yml) runs on the `xcode-27` runner to generate the project, execute unit tests, and archive an unsigned Release `.ipa` (plus a signed `.ipa` when `IOS_P12_BASE64`, `IOS_P12_PASSWORD`, and `IOS_PROVISION_BASE64` secrets are configured). GitHub Releases are published from `main` and version tags. Feature-branch test builds keep the unsigned IPA as a workflow artifact.

---

## Changelog

### v2.1.17 (build 127+)
- The remembered-device token and a stable client identifier persist in the default Keychain across app updates, keyed by server and username.
- Attempt 0 uses machine connect history, including the p90 of recent connects plus a margin, and a slow machine waits 60 seconds. The connecting screen counts the seconds while the machine accepts.
- A machine with a recent slow connect starts in Low-Bandwidth, and the first Auto sample is taken after about 5 seconds.
- The first-frame watchdog starts only after session setup. Retries resend the screen grab, continuous send, and full frame on the same socket. A machine with a recent slow connect waits 6 seconds between retries.
- A brief inactive state no longer pauses the session. Backgrounding holds a pending connect for about 30 seconds, and that background time does not count against the connect timeout.
- Returning to the same machine within a few minutes keeps the last screen, shows Reconnecting, and opens one session socket without waiting for the console list.
- Copying diagnostic logs uses the clipboard and does not open a share sheet.
- Technician online/offline notifications are logged, and a cancelled LAN IP lookup is not reported as a failure.

### v2.1.16 (build 119+)
- A missing first screen tile triggers a resend, then a clean reconnect, instead of a silent black screen.
- Tiles that arrive before the screen size are buffered and replayed.
- Recent slow connect history raises the first wait, with a 40-second floor and a 60-second cap.
- An active socket that is still receiving messages extends the connect wait toward 60 seconds.
- Backgrounding pauses connect and retry timers; foregrounding resumes them.
- One ping over 150 ms no longer starts Low-Bandwidth by itself.

### v2.1.15 (build 118+)
- The session statistics pill colors latency and frame rate independently.
- Latency is green under 100 ms, yellow from 100 through 250 ms, and red above 250 ms.
- Frame rate is green at 8 fps or higher, yellow from 3 through 7 fps, and red at 2 fps or lower during active use. An unmeasured value, or a quiet screen with no input, stays neutral.

### v2.1.14 (build 115+)
- Auto is the default connection mode and can be overridden with Crisp, Balanced, or Low-Bandwidth.
- Auto uses one latency measurement and passive session counters. It changes supported `SCREEN_GRAB` settings and local publish pacing, not remote resolution.
- The first connection wait follows one WebSocket ping. Later retries get more time, up to 60 seconds.
- Quality drops only on slow input response, slow drawing, or backlog, and it can recover when those measurements improve.
- Low Power Mode and a hot device check less often and can still lower quality. Ending a session cancels a pending retry.

### v2.1.13 (build 113+)
- `connectTo` waits up to 60 seconds so a slow remote machine can answer after about 20 seconds.
- The setup timer starts after the `connectTo` reply, and a connection that never answers still ends with one error and **Reconnect**.
- Routine console notifications are ignored during a session instead of being logged as unhandled errors.
- Connect timing is logged in milliseconds, and diagnostic lines are flushed when the app backgrounds or closes.

### v2.1.12 (build 111+)
- Remote desktop tiles no longer rebuild the full canvas image after every tile, and the session publishes frames at display refresh rate.
- Pointer moves send the latest position instead of queueing every intermediate move, and pointer motion no longer forces a canvas redraw by itself.
- Cursor packets are omitted from the diagnostic log, and log writes are buffered.
- A periodic timing line records draw time, publish time, and frame gap without machine names or screen contents.

### v2.1.11 (build 109+)
- Session sockets unpack `NOTIFY_BATCH` messages, including batched `connectTo` replies and remote-user approval notices.
- A remote-user approval prompt no longer fails at the normal 20-second `connectTo` timeout.
- A failed or timed-out connection shows one error card and one **Reconnect** button.
- Setup logs record message structure and nested batch types without credentials or message contents.

### v2.1.10 (build 103+)
- A remote connection that never receives a `connectTo` reply, or never finishes session setup, now times out instead of remaining on **Connecting** with a black screen.
- Timeout cleanup closes the stalled session socket and shows **Reconnect**, which starts one clean connection attempt.
- The top session toolbar stays visible while connecting, after a failed connection, and while a menu is open.
- Diagnostic logs record connection timeouts and unhandled incoming messages without credentials.
- The app shows **v2.1.10** and the build number on login, Machines, Settings, and the connecting screen.

### v2.1.9 (build 102)
- **Download:** [SimpleHelpTech-v2.1.9-b102-unsigned.ipa](https://github.com/taney/simplehelp-ios-technician/releases/download/v2.1.9-b102/SimpleHelpTech-v2.1.9-b102-unsigned.ipa) · [Release page](https://github.com/taney/simplehelp-ios-technician/releases/tag/v2.1.9-b102) (Pre-release; `v2.1.3-b86` remains Latest)
- WebSocket messages up to 64 MB no longer drop multi-monitor sessions.
- An unexpected disconnect shows a Reconnect button.
- New sessions start with control unless View-Only was explicitly chosen.

### v2.1.8
- Settings and the remote-session menu can copy or share diagnostic logs.
- Diagnostic logs keep connection, monitor, tile, pointer, and view-only events, and they omit credentials.

### v2.1.7
- Monitor switching places each tile from its own coordinates, including stacked monitors with a negative Y origin.
- Pointer drags on All Monitors use the virtual-desktop origin, and a switch that draws no frame resends the grab.

### v2.1.6
- The session menu stays open while the remote desktop updates, and Disconnect stays pinned at the top.
- Pan and zoom are preserved across live frame updates.
- Monitor switching keeps the selected display, and Monitor 2 and All Monitors draw incoming tiles instead of going black.

### v2.1.5 (build 93)
- **Download:** [SimpleHelpTech-v2.1.5-b93-unsigned.ipa](https://github.com/taney/simplehelp-ios-technician/releases/download/v2.1.5-b93/SimpleHelpTech-v2.1.5-b93-unsigned.ipa) · [Release page](https://github.com/taney/simplehelp-ios-technician/releases/tag/v2.1.5-b93)
- Monitor switching clears the previous desktop, requests the selected grab area, and fits the canvas for Monitor 1, Monitor 2, and All.
- The Monitor button keeps a visible label, and the menu lists each display with its resolution.

### v2.1.4
- View-Only mode can be chosen before connecting, toggled during a session, and enabled by default in Settings.
- The Monitor switcher stays visible for single-display sessions and can refresh the reported displays.
- Display parsing accepts additional SimpleHelp screen packet shapes, including negative monitor origins.

### v2.1.3 (build 86)
- **Download:** [SimpleHelpTech-v2.1.3-b86-unsigned.ipa](https://github.com/taney/simplehelp-ios-technician/releases/download/v2.1.3-b86/SimpleHelpTech-v2.1.3-b86-unsigned.ipa) · [Release page](https://github.com/taney/simplehelp-ios-technician/releases/tag/v2.1.3-b86)
- Machine list notifications update a silent live store and flush to the UI only when a visible row changes.
- List updates pause while the Machines list is scrolling and apply when scrolling stops.
- Device Information reads the live machine record immediately, and the last fleet snapshot is cached per server.
- Built with Xcode 27.1; 96/96 unit tests passed.

### v2.1.2 (build 84)
- **Download:** [SimpleHelpTech-v2.1.2-b84-unsigned.ipa](https://github.com/taney/simplehelp-ios-technician/releases/download/v2.1.2-b84/SimpleHelpTech-v2.1.2-b84-unsigned.ipa) · [Release page](https://github.com/taney/simplehelp-ios-technician/releases/tag/v2.1.2-b84)
- The top overflow menu now opens **Customize Top Toolbar**, and the bottom bar customize button opens **Customize Bottom Buttons**.
- Top toolbar and bottom button order, visibility, and reset are saved separately. Existing shortcut-bar layouts stay in place.
- Built with Xcode 27.1; 91/91 unit tests passed.

### v2.1.1 (build 83)
- **Download:** [SimpleHelpTech-v2.1.1-b83-unsigned.ipa](https://github.com/taney/simplehelp-ios-technician/releases/download/v2.1.1-b83/SimpleHelpTech-v2.1.1-b83-unsigned.ipa) · [Release page](https://github.com/taney/simplehelp-ios-technician/releases/tag/v2.1.1-b83)
- Session telemetry uses fixed-width monospaced digits and sits in its own overlay, so latency and FPS updates no longer shift the toolbar, overflow menu, or top-left Menu button.
- The Menu button style depends only on screen width and size class.
- GitHub Release publishing runs on `ubuntu-latest` so it does not wait for a second macOS runner.

### v2.1.0
- Official Light and Dark SimpleHelp Technician app icons.
- Direct finger taps send a left click only; right click stays on two-finger tap and hardware pointer secondary click, with serialized mouse move/down/up ordering.
- Session HUD **Monitor** switcher (`Monitor 1`, `Monitor 2`, `All`) with per-monitor zoom and pan memory.
- Keyboard auto-pan and customizable shortcut bar (`Esc`, `Tab`, `Win`, `Ctrl`, `Alt`, `Alt+Tab`, `Ctrl+Shift+Esc`, `Win+R`, `Win+X`, `Copy`, `Paste`, `F1–F12`).
- Bluetooth mouse and trackpad hover, scroll, right-click, and drag support on iOS 17+.
- **Pinned & Recent** machines section and **Open Sessions** banner supporting up to 4 live concurrent sessions.
- **Crisp / Balanced / Low-Bandwidth** quality presets with live latency / FPS telemetry pill.
- **Device Information** LAN IP, WAN IP, and Disk Size & Usage bars with one-tap copy.
- Confirmed **Restart Machine** (`COMMAND_REBOOT`) with Terminal fallback and in-session **File Transfer** browser.

### v2.0.15
- Console Toolbox multi-machine checklist, Select All Online, Clear, Include Offline, bounded concurrent batch execution, live Batch Run Results, and Retry Failed.
- Settings Appearance Mode (`System` / `Light` / `Dark`) and Color Theme picker.

<details>
<summary><strong>Earlier Releases (v2.0.0 – v2.0.14)</strong></summary>

- **v2.0.14:** Searchable Group, Sub-group, and Machine pickers for Toolbox that preserve scroll position across background refreshes.
- **v2.0.13:** Integration API `/api/v1/tools/*` Toolbox integration, nested group filter, and automated GitHub Release `.ipa` publishing.
- **v2.0.12:** Persistent top-left in-session Menu and primary toolbar Clipboard access.
- **v2.0.11:** Enter as Typed, Custom Machine Properties, and per-machine Keychain vault with masked secrets.
- **v2.0.10:** Draggable side-by-side Split Screen divider, pinch-zoom & pan, and in-session Menu.
- **v2.0.9:** Keychain-persisted trusted-device cookies & TOTP key, measured ConPTY terminal grid, and single-line split terminal keys.
- **v2.0.8:** Auto-hiding session toolbar above trackpad overlay and retina pointer hotspot fix.
- **v2.0.7:** Two-step `Ctrl+Alt+Del` handshake, nested `/` machine groups, and Terminal/Split startup after `SOCKET_PASSWORDOK`.
- **v2.0.6:** Xcode 27.1 / `iphoneos27.1` CI pipeline for native iPhone Duo full-screen.
- **v2.0.5:** Trackpad & direct-touch input, `VK_WINDOWS`, immediate terminal start, and Keyboard toggle.
- **v2.0.4:** Keychain password remember, silent re-login, optional machine passwords, and collapsible groups.
- **v2.0.3:** Instant session launch on tap and seamless background console reconnect.
- **v2.0.2:** WebSocket handshake and visible version/build numbers.
- **v2.0.1:** `Keep-Alive: timeout=0` login retry and version labels.
- **v2.0.0:** Native SwiftUI rewrite of the SimpleHelp Technician client.

</details>
