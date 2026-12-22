# SimpleHelp Technician for iOS

Native SwiftUI technician app for SimpleHelp **6.5.0.0**, defaulting to [https://hpconnect.me](https://hpconnect.me). The dashboard talks to the Integration API (`/api/v1/...`). Remote control, terminal, and support sessions run in a tuned `WKWebView` around the WebTech console at `/webapps/technician/`.

The layout is adaptive: tabbed navigation on compact iPhone, and a multi-column `NavigationSplitView` on iPad and large unfolded displays.

## Requirements

- Xcode 15 or 16
- iOS 17.0+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- A SimpleHelp Integration API token (dashboard)
- A technician login for WebTech sessions (username, password, and TOTP or email 2FA)

No third-party Swift packages are used.

## Generate an API token

1. Sign in to the SimpleHelp Technician Console as an administrator.
2. Open **Administration → Integrations**.
3. Enable the Integration API if needed and create a token with permission to list machines, sessions, tools, alerts, and history.
4. Copy the token. This app never ships with a token and does not store one in source control.

The token is saved in the iOS Keychain (`Security.framework`). The server URL defaults to `https://hpconnect.me` and can be changed in Setup or Settings.

## Open the project

```bash
brew install xcodegen
xcodegen generate
open SimpleHelpTech.xcodeproj
```

Select an iPhone or iPad simulator, or a signed device, and run the **SimpleHelpTech** scheme.

On first launch:

1. Confirm the server URL.
2. Paste the Integration API token.
3. Tap **Test Connection**.
4. Optionally open the WebTech console before a token is configured.

WebTech login cookies persist across launches through `WKWebsiteDataStore.default()`.

## App features

- Machines: search, group and online filters, thumbnails, pull-to-refresh, hardware, monitoring, screen preview, notes, and properties.
- Queue: waiting support customers plus active support and access sessions, with one-tap WebTech launch.
- Toolbox: list scripts, pick one or more machines, run a tool, and poll status plus console output.
- Alerts and history from the Integration API.
- Remote session HUD: virtual trackpad, technician keybar (`Esc`, `Tab`, sticky `Ctrl`/`Alt`/`Cmd/Win`, arrows, `F1`–`F12`, `Ctrl+Alt+Del`, paste text), fit-to-screen, fullscreen, and reload.
- Optional Face ID / Touch ID app lock.

## GitHub Actions IPA

Workflow: [`.github/workflows/build-ios.yml`](.github/workflows/build-ios.yml)

On `macos-latest` the workflow:

1. Installs XcodeGen and generates `SimpleHelpTech.xcodeproj`.
2. Builds a Release `iphoneos` binary with `CODE_SIGNING_ALLOWED=NO`.
3. Packages `SimpleHelpTech-unsigned.ipa` (`Payload/SimpleHelpTech.app`).
4. Uploads the unsigned IPA as the `SimpleHelpTech-unsigned-ipa` artifact.

If these repository secrets are present, the same workflow also builds and uploads `SimpleHelpTech-signed.ipa`:

- `IOS_P12_BASE64` — base64-encoded signing certificate (`.p12`)
- `IOS_P12_PASSWORD` — password for that `.p12`
- `IOS_PROVISION_BASE64` — base64-encoded `.mobileprovision`

Encode secrets with:

```bash
base64 -i Certificates.p12 | pbcopy
base64 -i profile.mobileprovision | pbcopy
```

## Sign and sideload the unsigned IPA

The unsigned artifact is ready for a signing service such as [arcticsign.io](https://arcticsign.io), or for local signing with a `.p12` certificate and `.mobileprovision` profile.

Local example with `codesign` after installing the certificate and profile:

```bash
unzip SimpleHelpTech-unsigned.ipa
codesign --force --sign "Apple Development: Your Name (TEAMID)" \
  --entitlements entitlements.plist \
  Payload/SimpleHelpTech.app
zip -qry SimpleHelpTech-signed.ipa Payload
```

Then install with Apple Configurator, Sideloadly, AltStore, or another sideload tool that matches your provisioning profile.

The WebTech session view still requires a normal technician login. The Integration API token does not replace WebTech authentication or 2FA.
