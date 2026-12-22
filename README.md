# SimpleHelp Technician for iOS

Native SwiftUI technician app for SimpleHelp, defaulting to [https://hpconnect.me](https://hpconnect.me). Version 2 is a fully native client: technician username/password login, MFA, console lists, remote desktop, and terminal all run without `WKWebView` and without the Integration API.

The layout is adaptive. Compact iPhone uses a single-column console and a compact session HUD. The unfolded iPhone Duo inner display and iPad use a side-by-side `NavigationSplitView`, a full-bleed remote canvas, and an optional split of remote desktop plus native terminal.

Protocol details live in [`docs/simplehelp-webtech-protocol.md`](docs/simplehelp-webtech-protocol.md).

## Requirements

- Xcode 15 or later
- iOS 17.0+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- A SimpleHelp technician account (username, password, and email or TOTP MFA if required)

No third-party Swift packages are used.

## Sign in

1. Enter the server URL. The default is `https://hpconnect.me`.
2. Sign in with the same technician username and password used by WebTech.
3. Complete email or authenticator MFA, or a forced password reset, if the server asks.
4. Credentials are stored in the iOS Keychain. Face ID / Touch ID can unlock them for quick sign-in.

The app persists the `shelp-tc-sessionid` cookie and opens `wss://<host>/` for the console and for each remote session.

## Open the project

```bash
brew install xcodegen
xcodegen generate
open SimpleHelpTech.xcodeproj
```

Run the **SimpleHelpTech** scheme on an iPhone, iPhone Duo, or iPad simulator, or on a signed device.

## App features

- Native login, MFA, password reset, logout, and remembered-device handshake.
- Live Remote Access machine list with collapsible groups, search, online state, and one-tap connect that opens a native session immediately.
- Keychain-backed Remember password login, silent re-login when the session cookie expires, and optional remembered machine passwords.
- Support queue connect and active session terminate.
- Native remote desktop: `SHWB` and JSON PNG tiles, multi-monitor switching, pinch-zoom canvas, trackpad and direct-touch modes, technician key bar, clipboard, Ctrl+Alt+Del, and machine-password prompt.
- Native ANSI terminal on the same session socket, with post-resize rows/cols and Windows vs Unix shell selection.
- Protocol diagnostics drawer for handshake replies, frame counters, and tile errors.

## Tests

```bash
xcodegen generate
xcodebuild -project SimpleHelpTech.xcodeproj -scheme SimpleHelpTech -destination 'platform=iOS Simulator,name=iPhone 16' test
```

Unit tests cover the `SHWB` single/batch parser, plane 0/1/2 multiplexer, Java keycode mapper, auth/handshake payload encoding, machine-tap session `connectTo`, background abort reconnect, Keychain save/load/delete, machine grouping, mouse/keyboard/terminal/CAD wire frames, and Windows vs macOS Super key mapping.

## GitHub Actions IPA

Workflow: [`.github/workflows/build-ios.yml`](.github/workflows/build-ios.yml)

On the `xcode-27` runner the workflow selects Xcode 27.1 / `iphoneos27.1` so iPhone Duo can use native full-screen instead of the compatibility window:

1. Installs XcodeGen and generates `SimpleHelpTech.xcodeproj`.
2. Runs the unit tests on an iPhone simulator.
3. Builds a Release `iphoneos` binary with `CODE_SIGNING_ALLOWED=NO`.
4. Packages `SimpleHelpTech-v<version>-b<build>-unsigned.ipa` (`Payload/SimpleHelpTech.app`).
5. Uploads the unsigned IPA as the `SimpleHelpTech-unsigned-ipa` artifact.

Version tags (`v*`) and `workflow_dispatch` also publish the IPA files to a GitHub Release.

If these repository secrets are present, the workflow also builds `SimpleHelpTech-signed.ipa`:

- `IOS_P12_BASE64`
- `IOS_P12_PASSWORD`
- `IOS_PROVISION_BASE64`

## Sign and sideload the unsigned IPA

The unsigned artifact is ready for a signing service such as [arcticsign.io](https://arcticsign.io), or for local signing with a `.p12` certificate and `.mobileprovision` profile.

```bash
unzip SimpleHelpTech-unsigned.ipa
codesign --force --sign "Apple Development: Your Name (TEAMID)" \
  --entitlements entitlements.plist \
  Payload/SimpleHelpTech.app
zip -qry SimpleHelpTech-signed.ipa Payload
```

Then install with Apple Configurator, Sideloadly, AltStore, or another sideload tool that matches your provisioning profile.
