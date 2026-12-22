# SimpleHelp Technician for iOS

Native SwiftUI technician client for SimpleHelp 6.5, defaulting to [https://hpconnect.me](https://hpconnect.me). Version 2 talks to the WebTech WebSocket protocol directly. Login, the machine console, remote desktop, terminal, clipboard, vault, and toolbox all run without `WKWebView`.

The app is built for iPhone Duo. CI compiles with **Xcode 27.1** and the **`iphoneos27.1`** SDK so both the folded and unfolded displays use native full-bleed, edge-to-edge layout instead of the iPhone compatibility window or letterboxing.

Protocol notes live in [`docs/simplehelp-webtech-protocol.md`](docs/simplehelp-webtech-protocol.md).

Current marketing version: **2.1.0**.

## Requirements

- Xcode 27.1 for device builds that need native iPhone Duo full-screen (`iphoneos27.1`)
- iOS 17.0 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- A SimpleHelp technician account (username, password, and email or TOTP MFA if required)
- Optional: a SimpleHelp Integration API token from Administration, used for Toolbox and Custom Machine Properties

No third-party Swift packages are used.

## Features

### Sign-in and trusted device

- Username/password login against `/auth/v1/account/*`, email or TOTP MFA, forced password reset, and logout.
- Session cookies, including the trusted-device cookie, are stored in the iOS Keychain and restored before `/auth/v1/account/status`.
- The `SHPC.totpTokenSet` remembered-device key is stored in the Keychain so a trusted iPhone is not asked for TOTP on every launch.
- Optional Face ID / Touch ID lock, remembered technician password, and silent re-login when the session cookie expires.

### Console

- Live Remote Access machine list with nested `/` groups such as `CWDL - CWDL CPAs / Servers`, collapsible folders, search, and online/total badges.
- **Pinned & Recent** sits at the top of Machines. Pin or unpin with the pin button or a swipe action. Pins and the last eight sessions stay on this iPhone.
- Device Information shows hostname, **LAN IP**, WAN IP, and **Disk Size & Usage**. LAN IP is read from WebTech machine fields such as `ipAddresses`, `lanIP`, and `localIP`, then from Integration API `/api/v1/machines/get` adapter `ip` values when a token is saved. Disk volumes come from machine details, `/api/v1/machines/monitoring/get` (`disks[].name` and `usedPercentage`), and disk-related machine properties, including bytes, GB/TB, free/total, and percentages. Multiple local IPs and volumes are listed separately, with usage bars and one-tap copy for addresses.
- Up to **4 live sessions** can stay connected. The Machines tab shows an **Open Sessions** banner, and the session HUD has a compact switcher so hopping between machines does not re-handshake.
- Tapping an online machine opens a native session immediately.
- Support queue connect, active session list, and Toolbox tab.
- Returning from the background reconnects the console socket without a POSIX abort banner.

### Remote session

- Native remote desktop from `SHWB` and JSON PNG tiles. When the remote reports more than one display, the session HUD shows a **Monitor** pill for `Monitor 1`, `Monitor 2`, … and `All`. Switching sends `SCREEN_GRAB` for that display's `logicalBounds`, or the union of every display for All Monitors, then `SCREEN_FORCE_RESEND_ALL`. Zoom and pan are remembered per monitor for the rest of the session.
- Trackpad and direct-touch input, retina pointer, pinch-to-zoom, and two-finger pan while zoomed. Fit and 1:1 reset the canvas.
- Bluetooth mice and trackpads can hover, scroll, right-click, and drag. Hardware scroll uses a pan recognizer with scroll events; secondary button presses and pointer context-menu gestures send a remote right-click.
- Opening the iOS keyboard pans the canvas so the remote cursor stays above the keyboard.
- A collapsible shortcut bar sits above the keyboard and can be toggled from the HUD. It includes Esc, Tab, Win, Ctrl, Alt, Alt+Tab, Ctrl+Shift+Esc, Win+R, Win+X, Copy, Paste, and F1–F12. Users can hide or reorder keys; the layout is stored in `UserDefaults`.
- Session HUD quality is **Crisp**, **Balanced**, or **Low-Bandwidth**. Those presets change the WebTech `SCREEN_GRAB` `comp`, `coldepth`, `fil`, and `suggested_delay` fields, and Low-Bandwidth also throttles client framebuffer publishes. A compact latency / FPS pill updates from input-to-frame timing.
- **Blank Remote Screen** and **Lock Remote Input** are not shown. WebTech defines `COMMAND_BLANK_SCREEN` and `COMMAND_BLOCK_CONTROL`, but the shipped WebTech session client never sends them and server support over that bridge is unverified, so this app does not fake the toggles.
- Two-step Ctrl+Alt+Del elevation handshake.
- Native VT100 / ConPTY terminal with measured monospace grid, independent CR/LF handling, and `TERMINAL_WIN_SIZE` updates.
- Resizable side-by-side Split Screen: desktop on the left, terminal on the right, draggable divider.
- In-session **Menu** stays at the top-left, including when the toolbar is collapsed. It can browse machines, switch sessions, run Toolbox items, and return to the console.
- **Clipboard** is on the primary session toolbar.
- **Restart Machine** is in the session menu behind a confirmation that names the machine. It sends `COMMAND_REBOOT` (`-1061158879`). If the WebTech bridge does not acknowledge the command, the HUD says so and offers a one-tap Terminal fallback (`shutdown /r /t 0`, `sudo shutdown -r now`, or `sudo reboot`).
- **File Transfer** opens from the session HUD. It can browse common paths, download a remote file to the iOS share sheet, and upload from the Files picker with progress. SimpleHelp Desktop file transfer uses `FTP_*` messages (`458752+`). WebTech does not register an FTP session plane, so this client sends those messages on sub-plane 6 and reports a clear error if the bridge does not answer.

### Clipboard & Vault

- Send, Send & Paste, Fetch, and **Enter as Typed**.
- Enter as Typed sends each Unicode scalar as a `KEY` message, turns line breaks into mapped Enter, and paces keystrokes for Windows login fields.
- **Machine Properties (Server)** loads Custom Machine Properties from `/api/v1/machines/properties/get` when an Integration API token is saved. Password-like keys are masked until revealed.
- **Saved for This Machine** stores label/value pairs in the Keychain, keyed by machine ID, with optional password masking, Copy, and Enter as Typed. This works without an API token.

### Toolbox

- Lists tools with `POST /api/v1/tools/list` and `Authorization: Bearer <token>`.
- Runs a tool on the connected machine over the session `COMMAND_RUN_TOOLBOX_ITEM` path, and from the console tab with headless `/api/v1/tools/run` plus status/output polling.
- Target picker uses searchable Group and Sub-group sheets. Paths split on `\` or `/`, with `All Sub-groups` and `(root)` filters, machine search, and online-first status. The open picker keeps its scroll position across background machine-list refreshes.
- Console Toolbox uses a multi-select machine checklist with tickboxes, online/offline badges, search, **Select All Online**, **Clear**, and **Include Offline**. Background machine-list polling keeps the selected machine IDs and does not reset the list.
- A sticky **Run** bar shows the selected count and tool. Running on two or more machines asks for a one-tap confirmation, then executes with at most four concurrent Integration API requests.
- **Batch Run Results** shows a live `succeeded / total` summary, a progress bar while running, expandable stdout/stderr/error rows, and **Retry Failed**.
- If no Integration API token is configured, Toolbox asks you to add one in Settings instead of calling a missing `/tools/list` route.

### Appearance

- Settings includes **Appearance Mode** (`System`, `Light`, `Dark`) and a **Color Theme** picker with Heart Pressed (default), Slate, Ocean, Emerald, and Amber.
- Light, Dark, and System modes use semantic backgrounds and theme accent colors across Login, Machines, session sheets, Terminal chrome, Split Screen chrome, Clipboard/Vault, Toolbox, and Settings.

## Setup

```bash
brew install xcodegen
xcodegen generate
open SimpleHelpTech.xcodeproj
```

Run the **SimpleHelpTech** scheme on an iPhone, iPhone Duo, or iPad.

1. Enter the server URL. The default is `https://hpconnect.me`.
2. Sign in with the technician username and password used by WebTech.
3. Complete email or authenticator MFA if the server asks.
4. Optional: open **Settings**, paste a SimpleHelp Integration API token, and tap **Save Token**. The token stays in the Keychain and is used for Toolbox and server machine properties.

## Download, sign, and sideload

Every successful push build publishes a GitHub Release tagged `v<version>-b<build>` and attaches the raw IPA files:

- `SimpleHelpTech-v<version>-b<build>-unsigned.ipa`
- `SimpleHelpTech-v<version>-b<build>-signed.ipa` when signing secrets are configured

Open the release on the iPhone, download the `.ipa` directly, then sign and install it with a sideload tool such as Sideloadly, AltStore, or Apple Configurator. The Actions artifact `SimpleHelpTech-unsigned-ipa` remains as a backup.

The unsigned IPA can also be signed locally:

```bash
unzip SimpleHelpTech-v2.1.0-b<build>-unsigned.ipa
codesign --force --sign "Apple Development: Your Name (TEAMID)" \
  --entitlements entitlements.plist \
  Payload/SimpleHelpTech.app
zip -qry SimpleHelpTech-signed.ipa Payload
```

## Screenshots

These mockups use only fake demo data such as `Acme Corp`, `HQ-DC01`, `Northwind`, and `Demo Lab`.

![Machines list with Pinned & Recent demo servers](docs/screenshots/machines.png)

![Remote Desktop HUD with Monitor switcher, quality, and shortcut bar](docs/screenshots/session-hud.png)

![Split Screen with a demo Windows login and PowerShell terminal](docs/screenshots/split-screen.png)

![Clipboard and Vault sheet with masked demo secrets](docs/screenshots/clipboard-vault.png)

![Multi-machine Toolbox with checklist and sample scripts](docs/screenshots/toolbox.png)

![Settings Appearance Mode and Color Theme picker](docs/screenshots/appearance.png)

![Device Information with demo LAN IP and disk usage](docs/screenshots/device-info.png)

## Tests

```bash
xcodegen generate
xcodebuild -project SimpleHelpTech.xcodeproj -scheme SimpleHelpTech -destination 'platform=iOS Simulator,name=iPhone 16' test
```

Unit tests cover the `SHWB` parser, plane multiplexer, key mapping, auth handshake, session connect, reconnect, Keychain persistence, nested machine groups, mouse/keyboard/terminal/CAD frames, split-ratio clamping, Enter as Typed framing, vault storage, Toolbox `/api/v1` request construction, Toolbox group filtering, multi-machine Toolbox selection, bounded batch execution with Retry Failed, Appearance / theme persistence, monitor switching and per-monitor zoom memory, shortcut-bar persistence, pinned/recent machine ordering, quality/bandwidth grab settings, LAN IP parsing, disk size/usage parsing, restart command framing, file-transfer models, and multi-session switching with a four-session cap.

## GitHub Actions

Workflow: [`.github/workflows/build-ios.yml`](.github/workflows/build-ios.yml)

On the `xcode-27` runner the workflow:

1. Selects Xcode 27.1 and checks for the `iphoneos27.1` SDK.
2. Generates the Xcode project, runs unit tests, and builds an unsigned Release IPA.
3. Uploads the IPA as an Actions artifact.
4. On `push` and `workflow_dispatch`, publishes a GitHub Release with the raw `.ipa` assets and notes that include version, build number, and commit SHA.

Pull request runs still build and upload the artifact, and they do not create a release.

If these repository secrets are present, the workflow also builds and attaches a signed IPA:

- `IOS_P12_BASE64`
- `IOS_P12_PASSWORD`
- `IOS_PROVISION_BASE64`

## Changelog

### v2.1.0
- Session HUD gained a Monitor switcher (`Monitor 1`, `Monitor 2`, `All`) with per-monitor zoom and pan memory.
- Keyboard auto-pan keeps the remote cursor visible, and a customizable shortcut bar adds Esc, Tab, Win, Ctrl, Alt, Alt+Tab, Task Manager, Win+R, Win+X, Copy, Paste, and F1–F12.
- Bluetooth mouse and trackpad hover, scroll, right-click, and drag are supported on iOS 17+.
- Machines can be pinned, and a Pinned & Recent section keeps frequent servers one tap away.
- Crisp / Balanced / Low-Bandwidth quality presets write WebTech `SCREEN_GRAB` parameters, with a live latency / FPS pill. Blank Screen and Lock Input stay hidden because WebTech does not expose those commands.
- Device Information shows LAN IP, WAN IP, and Disk Size & Usage, including multiple adapters and volumes.
- Restart Machine asks for confirmation, sends `COMMAND_REBOOT`, and offers a Terminal fallback if the WebTech bridge does not acknowledge it.
- In-session File Transfer can browse, download, and upload, and documents that WebTech does not open the Desktop FTP plane.
- Up to four live sessions stay connected, with a HUD switcher and an Open Sessions banner on Machines.
- Direct finger taps send a left click only. Right click stays on two-finger tap and hardware pointer secondary click. Mouse move, down, and up are sent in that order.

### v2.0.15
- Console Toolbox can run a tool on multiple machines with a checklist, Select All Online, Clear, Include Offline, search, and a sticky Run bar.
- Multi-machine runs confirm when two or more machines are selected, execute with bounded concurrency, and show Batch Run Results with Retry Failed.
- Settings gained Appearance Mode (System / Light / Dark) and Color Theme choices, keeping Heart Pressed as the default palette.

### v2.0.14
- Toolbox Group, Sub-group, and Machine pickers open searchable sheets so background refreshes no longer reset scroll position.
- Group paths split on `\` or `/` into a top-level Group and Sub-group, including `(root)` and `All Sub-groups`.

### v2.0.13
- Toolbox lists and runs tools through `/api/v1/tools/*` with the Integration API Bearer token.
- Missing-token Toolbox state points to Settings instead of showing `HTTP 404 for /tools/list`.
- Toolbox target picker gained a nested group filter, machine search, and online status.
- Push builds publish a GitHub Release with the raw IPA attached.

### v2.0.12
- In-session Menu stays at the top-left, including when the toolbar is collapsed.
- Clipboard is on the primary session toolbar.

### v2.0.11
- Enter as Typed for clipboard text, arbitrary values, and vault entries.
- Optional Integration API token for Custom Machine Properties.
- Per-machine Keychain vault with masked secrets.

### v2.0.10
- Draggable side-by-side Split Screen divider.
- Pinch-zoom and pan on the remote desktop, including in Split Screen.
- In-session Menu for machines, active sessions, and Toolbox.

### v2.0.9
- Trusted-device cookies and TOTP device key persist in the Keychain.
- Terminal grid is measured from the real viewport, with ConPTY CR/LF handling.
- Split terminal keys stay on one line. Clipboard sheet uses a high-contrast dark background.

### v2.0.8
- Session toolbar stays tappable above the trackpad overlay, with an auto-hiding handle.
- Trackpad cursor is a retina pointer with the hotspot at the arrow tip.

### v2.0.7
- Two-step Ctrl+Alt+Del handshake, canvas touch overlay, and Terminal/Split start after `SOCKET_PASSWORDOK`.
- Nested `/` machine groups.
- Official SimpleHelp app icon and Heart Pressed IT logo on launch, splash, and login.

### v2.0.6
- CI builds with Xcode 27.1 / `iphoneos27.1` for native iPhone Duo full-screen.

### v2.0.5
- Trackpad and direct-touch mouse input, Windows `VK_WINDOWS`, immediate terminal start, Keyboard button, and Ctrl+Alt+Del envelope.

### v2.0.4
- Keychain password remember, silent re-login, optional machine passwords, and collapsible machine groups.

### v2.0.3
- Tapping an online machine opens a session. Background return reconnects the console socket.

### v2.0.2
- WebSocket handshake and visible version/build numbers.

### v2.0.1
- `Keep-Alive: timeout=0` login retry and version labels.

### v2.0.0
- Native SwiftUI rewrite of the technician client.
