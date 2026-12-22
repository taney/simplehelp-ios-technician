# SimpleHelp WebTech Protocol: Native SwiftUI iOS Technician Client Spec

Source: static assets served by \`https://hpconnect.me/webapps/technician/\`, read with unauthenticated HTTP GET only. No login, POST, or binary was used.
Asset \`Last-Modified\`: Fri, 11 Dec 2026 10:22:39 GMT. The JS does not embed a server version string, so "6.5.0.0" is taken from the task and was not verified from the assets.
The JS is **unminified**, with readable class and field names.

> Items marked **[inferred]** are not proven by the JS. They need a live authenticated capture, which is outside this read-only pass, to confirm.
> Items marked **[quirk]** are bugs or oddities in the shipped web client.

---

## 0. Architecture overview

- **Authentication is HTTP + cookie.** The login page \`/webapps/login\` POSTs JSON to \`/auth/v1/account/*\`. The server sets the session cookie **\`shelp-tc-sessionid\`**. The JS reads that cookie with \`document.cookie\`, so it is not HttpOnly.
- **Everything else runs over ONE WebSocket per page**, opened to the server root: \`wss://hpconnect.me/\` (no path).
  - Console page \`/webapps/technician/\`: machine list, groups, support queue, active sessions, and live notifications.
  - Session page \`/webapps/technician/session?id=<target>\`: remote desktop, input, clipboard, terminal, and Ctrl+Alt+Del. Each opened session is a **separate WebSocket** with its own login handshake.
- **Wire format:** JSON text frames, multiplexed by integer **planes**, plus **binary frames** (magic \`SHWB\`) that carry PNG screen tiles.
- There is **no \`/api/v1/\`** usage anywhere in WebTech.

### Asset map (all GET, 200)
| URL | Purpose |
|---|---|
| \`/webapps/technician/\` | Console HTML (Support / Access lists) |
| \`/webapps/technician/session.html?id=X\` | 302 to \`/webapps/technician/session?id=X\` |
| \`/webapps/technician/session?id=X\` | Session HTML (canvas, xterm, control bar) |
| \`/webapps/login\` | Login HTML (username/password, MFA, password reset, OIDC options) |
| \`/webapps/login/js/login.js\` | HTTP auth flow |
| \`/webapps/js/sh_utils.js\` | \`POST\`/\`GET\` helpers, status check, logout, login redirect |
| \`/webapps/technician/js/primary-index.js\` | Console bootstrap |
| \`/webapps/technician/js/primary-session.js\` | Session bootstrap (\`connectTo\`) |
| \`/webapps/technician/js/server.js\` | WS URL builder |
| \`/webapps/technician/js/techclient/techclient.js\` | WS connect, login handshake, mux, binary decoder, console requests |
| \`/webapps/technician/js/techclient/msg.js\` | \`PC\` and \`MSG\` constants |
| \`/webapps/technician/js/session/session.js\` | Session sub-planes: screen, input, clipboard, chat, async, terminal, machine-password handshake |
| \`/webapps/technician/js/session/sessionui.js\` | Key/mouse mapping, PNG drawing, terminal UI, display picker |
| \`/webapps/technician/js/session/screendimension.js\` | Display list and scale factor |
| \`/webapps/technician/js/types/constants.js\` | \`VirtualKeys\` (Java keycodes and modifier masks) |
| \`/webapps/technician/js/types/grabspec.js\` | \`GrabSpec\` |
| \`/webapps/technician/js/techconsole/*.js\` | Console UI and data models |
| \`/webapps/technician/js/utils.js\`, \`platform.js\` | \`getCookie\`, touch/long-press handling, OS detection |
| \`/webapps/labs\` | Same HTML as \`/webapps/technician/\`. \`isLabs = pathname.includes("/labs")\` switches Connect to the Remote Work desktop launcher |

---

## 1. Authentication and 2FA

### 1.1 HTTP endpoints (JSON, same-origin)
All POSTs use \`Content-Type: application/json\` and \`fetch\` with default credentials, so cookies are stored and sent automatically. Responses are JSON.

| Step | Method and URL | Request body | Response (fields used by JS) |
|---|---|---|---|
| Session status | \`GET /auth/v1/account/status\` (optionally \`?state=<oidc state>\`) | none | \`{ "code": N }\`. **1** = logged in; **0** = not logged in; **2** = MFA pending; **4** = password reset required. HTTP 401 means redirect to login |
| Login | \`POST /auth/v1/account/login\` | \`{ "username": "...", "password": "..." }\` (**plaintext over TLS, no hashing or encoding**) | \`{ success, sessionToken, passwordResetRequired, minimumPasswordLength, mfaSetupSecret, emailMFARequired, appMFARequired }\` |
| Start or poll MFA | \`POST /auth/v1/account/mfa\` | \`{}\` | \`{ type, emailAddress?, login?, hostname?, secret?, codeLength?, issuer?, sessionToken? }\` |
| Submit MFA code | \`POST /auth/v1/account/mfa\` | \`{ "code": "123456" }\` | \`success:false\` means invalid code. Otherwise handled like a login response |
| Password reset (forced) | \`POST /auth/v1/account/resetpwd\` | \`{ "newPassword": "..." }\` | handled like a login response |
| SSO options | \`GET /auth/v1/account/login_options\` | none | array of \`{ name, type }\` (OIDC providers) |
| SSO start | \`POST /auth/v1/account/oidc_get\` | login option plus \`callback: <redirect path>\` | string URL, or \`{ auth_url }\`, or \`{ pending: true }\` (retry after 1 s) |
| Logout | \`POST /auth/v1/account/logout\` | \`{}\` | ignored |
| UI strings | \`POST /auth/v1/translate\` | \`{ language, keys:[...] }\` | \`{ translations: {...} }\` |

MFA \`type\` codes: \`100\` OK_TWOTIERREQUIRED (email code sent; show \`emailAddress\`), \`110\` OK_TWOTIERRESENDCODE, \`120\` OK_APPCODEREQUIRED (TOTP app), \`130\` OK_APPCODERESENDCODE, \`140\` OK_APPSETUPREQUIRED (TOTP enrolment; show QR for \`otpauth://totp/<login>@<hostname>?secret=..&digits=<codeLength>&issuer=..\`, rendered by \`/sh-qrcode-gen?code=..&w=150\`), \`141\` OK_MFA_SWITCH, \`150\` CHALLENGE_REQUIRED.

**Login flow for native client:**
1. \`GET /auth/v1/account/status\`.
2. \`POST /auth/v1/account/login\` with username and password.
3. If \`success\` is false, the credentials were rejected.
4. If \`passwordResetRequired\`, collect a new password (at least \`minimumPasswordLength\`) and \`POST resetpwd\`.
5. If any MFA flag is set, \`POST mfa {}\` to learn the type, then \`POST mfa {code}\`.
6. On success, \`URLSession\`'s cookie storage holds \`shelp-tc-sessionid\`. **[inferred]** The cookie is set by \`Set-Cookie\` on the login/MFA response. \`sessionToken\` in the JSON is the same value the JS later reads from the cookie. If the cookie is missing, fall back to storing \`sessionToken\` and sending it as \`Cookie: shelp-tc-sessionid=<token>\`.

Use one \`HTTPCookieStorage\` shared by the HTTP calls and \`URLSessionWebSocketTask\`, so the cookie also rides on the WS upgrade request.

### 1.2 WebSocket login handshake (every WS connection)
\`\`\`
new WebSocket("wss://" + location.host)   // binaryType = "arraybuffer"
\`\`\`
Native: \`URLSessionWebSocketTask\` to \`wss://hpconnect.me/\`. No subprotocol is requested.

1. **Client to server, first text frame:**
\`\`\`json
{"credentials":{"username":null,"password":null,"sessionToken64":"<value of cookie shelp-tc-sessionid>"}}
\`\`\`
The console and session pages call \`connect()\` with no username or password, so they authenticate purely by the session cookie or token. (\`connect(username, password)\` exists but is unused by the pages.)

2. **Server to client, login response** \`{ "code": N, "message": ... }\`:

| code | name | client behaviour |
|---|---|---|
| 1 | PC.OK | authenticated. Wait for the metadata frame (step 3) |
| 3 | PC.OK_PASSWORD_CHANGE | password reset required, so close and go to login |
| 170 | PC.TOTP_TOKEN_REQUEST | reply with the text frame \`{"key": <stored key or null>, "os": "<OS> (WebTech)"}\`, e.g. \`"iOS (WebTech)"\`. This is a remembered-device token, **not** a prompt for a 2FA code |
| 171 | PC.TOTP_TOKEN_SET | store \`message\` as the device key (web uses \`localStorage[host]\`), then keep waiting |
| 190 | PC.WAIT_FOR_AUTHORISATION | device needs admin approval. Keep waiting on the same handler |
| other | failure | close |

3. **Server to client, metadata frame:** \`{ "transientTechUser": { uniqueID, displayName, username, emailAddress, permissions: { canRemoteAccess, canRemoteSupport, ... }, allowRemoteWork?, allowRemoteWorkMachinePicking? } }\`.
   After this frame the connection is ready for multiplexed traffic.
4. **Session page only:** it then sends \`connectTo\` (section 3.1).

**Keepalive:** none at the app level. There are no ping messages in the JS. Rely on WS ping/pong or reconnect.
**Keepalive of the HTTP session / re-login:** \`GET /auth/v1/account/status\`.
**Disconnect handling:** when the console WS closes, the web client calls \`logout()\` and redirects to login. When the session WS closes, the canvas turns greyscale and shows "Connection terminated".

---

## 2. Multiplexing format (JSON)

Every post-login text frame is:
\`\`\`json
{ "plane": <int>, "payload": <object> }
\`\`\`

**Top-level planes (TechClient):**
| plane | name | use |
|---|---|---|
| 0 | PLANE_TECHSERVER | request/response transactions (lists, connect, kill) |
| 1 | PLANE_TECHNOTIFY | unsolicited notifications |
| 2 | PLANE_USERCONNECT | remote session channel. Its payload is itself a nested \`{plane, payload}\` |

**Transactions on plane 0.** The request is wrapped:
\`\`\`json
{ "plane": 0, "payload": { "type": -1524849380, "conv": 0, "payload": { "type": <request type>, ... } } }
\`\`\`
- \`type -1524849380\` = \`TechClient.MT_WRAP\`.
- \`conv\` starts at 0 and increments per request.
- The response arrives as \`{ "plane": 0, "payload": { "conv": <same>, "payload": <result> } }\`. Match it by \`conv\`. The handler receives \`payload.payload\`.

### 2.1 Console requests (plane 0)
| Operation | inner request | response payload |
|---|---|---|
| Machine list | \`{ "type": 13000 }\` (GET_MACHINE_LIST) | \`{ "machines": [Machine, ...] }\` |
| Support queue (waiting customers) | \`{ "type": 12000 }\` (GET_CUSTOMER_LIST) | \`{ "customers": [Customer, ...] }\` |
| Active support sessions | \`{ "type": 14000 }\` (GET_CUSTOMER_SESSIONS_LIST) | \`{ "sessions": [Session, ...] }\` |
| Connect to Remote Access machine | \`{ "type": 8000, "machineID": "SG_..." }\` (CONNECT_TO_MACHINE) | result, or license error |
| Connect to support customer | \`{ "type": 2000, "connectToID": "<customerID>" }\` (CONNECT_TO) | result, or license error |
| Terminate support session | \`{ "type": 5000, "id": "<sessionID>" }\` (KILL) | none used |

Target selection rule from the JS: an id starting with \`"SG_"\` uses CONNECT_TO_MACHINE (8000). Anything else uses CONNECT_TO (2000). The web UI opens \`session.html?id=<machineID|customerID>\` in a new tab, and the session page calls \`connectTo(id)\` after \`loginSuccess\`.

License error: the connect response has \`"type": -3\` (PC.LICENSE) with \`note\`, optional \`translationKey\`, and \`sessionLimit\`.

**Machine** fields used by the UI: \`machineID\` (string, \`"SG_..."\`), \`name\`, \`online\` (bool), \`sessionCount\` (int; >0 means "in session"), \`os\` (string), \`consoleUser\` (string), \`groups\` (array of group-name strings, the path from root to parent; empty or missing means top level). The server may send more fields; decode tolerantly. The native client also reads \`hostname\`, \`wanIP\`, and any LAN fields present on the machine object (\`ipAddresses\`, \`lanIP\`, \`localIP\`, \`internalIP\`, \`networkAdapters\`). WebTech's machine list UI itself only renders OS and console user. The Integration API Machine Object documents \`wanIP\` plus \`ipAddresses\` as \`[{ ip, mac, name }]\` LAN adapters, and \`/machines/get\` returns that object.
**Customer** fields: \`customerID\`, \`os\`, \`username\`, \`details\` (object of label to value, rendered as the customer name/summary).
**Session** fields: \`sessionID\`, \`customer\` (a Customer object).
**Groups:** built client-side from each machine's \`groups\` path. There is no separate group request.

Permissions: the machine list is shown if \`transientTechUser.permissions.canRemoteAccess\` (or, for Remote Work users, \`allowRemoteWork && allowRemoteWorkMachinePicking\`). The support tab is shown if \`permissions.canRemoteSupport\`.

### 2.2 Notifications (plane 1)
\`{ "plane": 1, "payload": { "type": <PC.NOTIFY_*>, ... } }\`

| type | name | handled as |
|---|---|---|
| 10026010 | NOTIFY_BATCH | \`messages: [...]\`, each handled recursively |
| 10001000 | NOTIFY_LISTCHANGED | reload support queue (GET_CUSTOMER_LIST) |
| 10003000 | NOTIFY_CUSTOMER_LIVECHANGED | reload active sessions (GET_CUSTOMER_SESSIONS_LIST) |
| 10007000 | NOTIFY_MACHINE_ADDED | \`machine\`: insert |
| 10010000 | NOTIFY_MACHINE_REMOVED | \`machine\`: remove |
| 10010001 | NOTIFY_MACHINE_REMOVED_BY_ID | \`machine\` holds the id **[quirk]** \`removeMachineByID\` is called but not defined in the shipped JS |
| 10008000 / 10009000 | NOTIFY_MACHINE_ONLINE / OFFLINE | \`machine\`: update |
| 10012000 | NOTIFY_MACHINE_DATA_CHANGED | \`machine\`: update |
| 10011000 | NOTIFY_MACHINE_FILTERABLE_CHANGED | \`machine\`: update |
| 10025000 | NOTIFY_REMOTE_USER_ACCEPT | session: remote user must accept |
| 10024000 | NOTIFY_SGUPDATING | session: remote is updating |
| 10013000 / 10014000 | NOTIFY_SESSION_ADDED / REMOVED | ignored |

Other constants exist (history, alerts, metrics, chat, tech online/offline, and so on) but **the WebTech UI does not use them**. The native client should treat notifications as hints to refetch the relevant list.

---

## 3. Remote desktop session protocol

### 3.1 Starting a session
1. Open a **new** WS \`wss://hpconnect.me/\` and do the section 1.2 handshake with the same cookie.
2. After metadata, send on plane 0:
\`\`\`json
{"plane":0,"payload":{"type":-1524849380,"conv":0,"payload":{"type":8000,"machineID":"SG_xxx"}}}
\`\`\`
   or \`"type":2000,"connectToID":"<customerID>"\` for a support customer.
3. **Session channel setup on plane 2:**
   - The first plane-2 message is "machine details". The client logs it, then treats later plane-2 payloads as nested mux \`{ "plane": <sub>, "payload": {...} }\`.
   - The setup handshake happens on **sub-plane 0**, which is later reused as the input plane:
     - Server \`{type: -4517462}\` (SOCKET_FIRST): client sends \`{"plane":2,"payload":{"plane":0,"payload":{"password":""}}}\`.
     - Server \`{type: -572662307}\` (SOCKET_FIRST_MACHINEPASSWORD) or \`{type: 1126292666}\` (SOCKET_BADPASSWORD): prompt for the machine password and send \`{"password":"<entered>"}\` on sub-plane 0.
     - Server \`{type: -1412623820}\` (SOCKET_PASSWORDOK): client sends its BasicTechUser on sub-plane 0:
       \`{"uniqueID":..,"displayName":..,"username":..,"emailAddress":..,"isOnline":true}\`.
       Then the client registers the sub-planes.
   - **[inferred]** Exact ordering of the first plane-2 messages. The JS switches handlers after the first plane-2 message regardless of its content.

**Session sub-planes (inside plane 2):**
| sub-plane | client |
|---|---|
| 0 | InputClient (also setup handshake before SOCKET_PASSWORDOK) |
| 1 | ScreenClient |
| 2 | ClipboardClient |
| 3 | ChatClient (stub: logs only) |
| 4 | AsyncClient (commands, session info, CAD, terminate) |
| 5 | TerminalClient |

Envelope for any session message:
\`\`\`json
{"plane":2,"payload":{"plane":<sub>,"payload":{ ...message... }}}
\`\`\`

### 3.2 Screen initialisation (sub-plane 1)
- On construction, ScreenClient sends **continuous mode**:
  \`{"plane":2,"payload":{"plane":1,"payload":{"type":196624,"continuousSend":true}}}\`
- The server sends **SCREEN_SIZE_PACKET** (196613). Its JSON shape, as read by \`ScreenDimensionHandler\`:
\`\`\`json
{"type":196613,
 "dimensions":[
   {"logicalBounds":{"x":0,"y":0,"width":1920,"height":1080},
    "physicalSize":{"width":3840,"height":2160}}
 ]}
\`\`\`
  - One entry per display. \`scaleFactor = physicalSize.width / logicalBounds.width\` (for example 2 on Retina). PNG tiles arrive at physical resolution.
  - **[inferred]** \`physicalSize\` field names other than \`width\` are unused.
- The client then sends a **SCREEN_GRAB** (196609) for the selected display:
\`\`\`json
{"plane":2,"payload":{"plane":1,"payload":{
  "type":196609,
  "grabArea":{"x":0,"y":0,"width":1920,"height":1080},
  "enc":3, "fil":53, "comp":100, "coldepth":256, "suggested_delay":0 }}}
\`\`\`
  Constants: \`ENC_RGB=3\`, \`FIL_LARGE=53\` (128 px chunks), \`COMP_NONE=100\`.
- **Force full redraw:** \`{"type":196627}\` (SCREEN_FORCE_RESEND_ALL) on sub-plane 1.
- **Switching displays:** set the selected display index locally, resize the canvas to that display's \`logicalBounds\`, then send SCREEN_GRAB with the new \`grabArea = logicalBounds\` (including its \`x\`/\`y\` origin), then SCREEN_FORCE_RESEND_ALL. There is no separate "select monitor" message.

### 3.3 Inbound screen tiles
Tiles arrive either as JSON or as binary frames. Both decode to the same structure.

**JSON form** (sub-plane 1):
- Single: \`{"plane":2,"payload":{"plane":1,"payload":{"type":196631,"x":..,"y":..,"img":"<base64 PNG>"}}}\` (SCREEN_PACKET_AS_PNG). \`pngBytes\` may be absent, in which case the UI uses \`img\`.
- Batch: \`{"type":196617,"messages":[{"type":196631,"x":..,"y":..,"img"|"pngBytes":..}, ...]}\` (SCREEN_PACKET_BATCH).

**Binary form.** All integers are **big-endian int32** (\`DataView.getInt32\` default). Magic \`0x53485742\` = ASCII \`"SHWB"\`, version 1.

Single tile, kind 1 (WS_BINARY_KIND_SCREEN_PNG), minimum 36 bytes:
| offset | size | field |
|---|---|---|
| 0 | 4 | magic \`53 48 57 42\` |
| 4 | 4 | version = 1 |
| 8 | 4 | kind = 1 |
| 12 | 4 | outerPlane (2) |
| 16 | 4 | innerPlane (1) |
| 20 | 4 | type (196631) |
| 24 | 4 | x (absolute screen coordinate) |
| 28 | 4 | y |
| 32 | 4 | payloadLength |
| 36 | payloadLength | PNG bytes |

Batch, kind 2 (WS_BINARY_KIND_SCREEN_PNG_BATCH):
| offset | size | field |
|---|---|---|
| 0 | 4 | magic SHWB |
| 4 | 4 | version = 1 |
| 8 | 4 | kind = 2 |
| 12 | 4 | outerPlane |
| 16 | 4 | innerPlane |
| 20 | 4 | count |
| 24 | ... | \`count\` records, each: \`type\` i32, \`x\` i32, \`y\` i32, \`payloadLength\` i32, then \`payloadLength\` PNG bytes |

The decoder rejects a batch with trailing bytes. It rebuilds \`{"type":196617,"messages":[chunks]}\`.

**Drawing:**
- \`x\` and \`y\` are **absolute** in the virtual desktop. Subtract the selected display's \`logicalBounds.x\`/\`y\` to get the canvas position.
- Draw the PNG at \`(x - offsetX, y - offsetY)\` with destination size \`naturalSize / scaleFactor\`, clipped to the display bounds.
- Tiles may be 128 px chunks or arbitrary dirty rectangles.

**Other inbound async messages** (sub-plane 4):
- \`COMMAND_SESSION_INFO\` (-791674879): \`{ machineTitle, hostname, osNameWithBitness }\`.
- \`WAYLAND_CAPTURE_WARNING\` (196658).

**Not implemented in WebTech:** cursor image/position (\`COMMAND_CURSOR_CHANGE\` -1061158856 and \`COMMAND_CURSOR_LOCATION_CHANGE\` -1061158855 are defined but never handled), \`SCREEN_TRANSLATE_AREA\`, cached chunks, and audio (\`SOUND_*\`). The remote cursor is presumably drawn into the tiles **[inferred]**.

### 3.4 Outbound input (sub-plane 0)

**Mouse.** Coordinates are **absolute logical screen coordinates**: canvas-relative point plus the selected display's \`logicalBounds.x\`/\`y\`, clamped to the display.
\`\`\`json
{"plane":2,"payload":{"plane":0,"payload":{"type":131073,"point":{"x":100,"y":200}}}}                          // MOUSE_MOVE
{"plane":2,"payload":{"plane":0,"payload":{"type":131074,"point":{"x":100,"y":200},"button":1024,"nativebutton":0}}} // MOUSE_DOWN
{"plane":2,"payload":{"plane":0,"payload":{"type":131075,"point":{"x":100,"y":200},"button":4096,"nativebutton":2}}} // MOUSE_UP (right)
{"plane":2,"payload":{"plane":0,"payload":{"type":131076,"amount":-1}}}                                           // MOUSE_WHEEL
\`\`\`
- Button masks: left \`BUTTON1_DOWN_MASK = 1024\`, middle \`BUTTON2_DOWN_MASK = 2048\`, right \`BUTTON3_DOWN_MASK = 4096\`.
- \`nativebutton\`: 0 = left, 1 = middle, 2 = right (DOM \`event.button\`).
- The web "right-click" toggle forces right button (4096 / 2) on the next tap.
- Wheel \`amount\` is in notches (Java Robot): +down, -up. Pixel deltas are accumulated at 20 px per notch. The web client sends wheel only on desktop browsers; a native app can send it for trackpad scroll.
- Double-click constants (\`MOUSE_DOWN_DOUBLE\` 131077 / \`MOUSE_UP_DOUBLE\` 131078) exist but are not sent. Send two down/up pairs.
- Touch mapping in the web client: a tap sends down then up at lift. A 1 s long-press enters drag mode (down, moves, up). A native app can offer trackpad mode, direct-touch mode, and long-press-drag.

**Keyboard.** \`MSG.KEY = 65536\`:
\`\`\`json
{"plane":2,"payload":{"plane":0,"payload":{
  "type":65536,
  "modifier":0,
  "keyPressed":true,
  "andRelease":false,
  "preferMappedMode":false,
  "javaKeycode":65,
  "nativeKeycode":-1,
  "characterTyped":65535 }}}
\`\`\`
- **Special or mapped keys** (Enter, arrows, F-keys, modifiers, letters/digits in chords): \`preferMappedMode:false\`, \`javaKeycode\` = Java VK, \`characterTyped:65535\` (CHAR_UNDEFINED).
- **Printable characters:** \`preferMappedMode:true\`, \`characterTyped\` = Unicode code point, \`javaKeycode:0\` (VK_UNDEFINED). This is how iOS soft-keyboard text should be sent, as press with the matching release (\`keyPressed:false\`), or use \`andRelease:true\`.
- \`modifier\` mask: SHIFT=1, CTRL=2, META=4, ALT=8, ALT_GRAPH=32.
- Send key-down with \`keyPressed:true\` and key-up with \`keyPressed:false\`. \`andRelease:true\` on a press means press+release, used by virtual key buttons and typed-text paste.
- On session start the web client releases possibly stuck modifiers by sending key-up for VK_SHIFT 16, VK_CONTROL 17, VK_ALT 18, VK_META 157, and VK_WINDOWS 524.
- \`KEY_TYPED_TEXT\` (65559), \`KEY_COMBINATION\` (65561), and \`INPUT_BATCH\` (65554) are defined but unused.

Java VK values (from \`VirtualKeys\`):
ENTER 10, BACK_SPACE 8, TAB 9, SHIFT 16, CONTROL 17, ALT 18, PAUSE 19, CAPS_LOCK 20, ESCAPE 27, SPACE 32, PAGE_UP 33, PAGE_DOWN 34, END 35, HOME 36, LEFT 37, UP 38, RIGHT 39, DOWN 40, COMMA 44, MINUS 45, PERIOD 46, SLASH 47, 0–9 = 48–57, SEMICOLON 59, EQUALS 61, A–Z = 65–90, OPEN_BRACKET 91, BACK_SLASH 92, CLOSE_BRACKET 93, NUMPAD0–9 = 96–105, MULTIPLY 106, ADD 107, SEPARATOR 108, SUBTRACT 109, DECIMAL 110, DIVIDE 111, DELETE 127, NUM_LOCK 144, SCROLL_LOCK 145, F1–F12 = 112–123, F13–F24 = 61440–61451, PRINTSCREEN 154, INSERT 155, META 157, BACK_QUOTE 192, QUOTE 222, ALT_GRAPH 65406, WINDOWS 524, CONTEXT_MENU 525.

The web function-key panel offers F1–F24 plus latchable modifiers Shift/Ctrl/Meta/Alt. A latched modifier is OR-ed into \`modifier\`, the key is sent with \`andRelease:true\`, and the latch is then cleared.

JS \`event.key\` to VK map used by the web client: Alt→18, AltGraph→65406, Control→17, Meta→157, Shift→16, Enter→10, Tab→9, " "→32, arrows→37–40, Home 36, End 35, PageUp 33, PageDown 34, Backspace 8, Delete 127, Escape 27, F1–F24, Insert 155, ContextMenu 525. With Ctrl/Meta/Alt held, letters, digits, and punctuation are mapped by physical \`event.code\`.

### 3.5 Session commands (sub-plane 4, AsyncClient)
Requests are wrapped:
\`\`\`json
{"plane":2,"payload":{"plane":4,"payload":{"type":524288,"conv":"<n>","command":{ ... }}}}
\`\`\`
\`conv\` is a string counter. Responses carry the same \`conv\`.

| Action | command |
|---|---|
| Ctrl+Alt+Del | \`{"type":65558,"command":{"type":-1061158876}}\`: REQUEST_ELEVATION_AND_RUN wrapping COMMAND_DO_CONTROL_ALT_DELETE |
| End session / disconnect | \`{"type":202113158}\` (COMMAND_TERMINATE_SESSION), then close the WS after 1 s |
| Remote OS info (terminal shell choice) | \`{"type": <MSG.COMMAND_GET_MACHINE_INFO>}\`. **[quirk]** the constant is commented out in \`msg.js\`, so the shipped client serialises \`command: {}\` (undefined fields are dropped). The expected value is **-1061158878**. Response: \`{ os: { base_type: "WINDOWS" \| ... } }\` |

Defined but **not used** by WebTech: COMMAND_BLANK_SCREEN (-1061158873), COMMAND_LOCK_DESKTOP (-1061158784), COMMAND_BLOCK_CONTROL (-1061158872), COMMAND_REBOOT (-1061158879), COMMAND_MONITOR_OFF (-1061158800), quality/compression (\`COMMAND_SET_COMPRESSION\`), bandwidth, and audio capture. A native client could try them, but server support through the WebTech bridge is unverified. The iOS client sends \`COMMAND_REBOOT\` and, if the bridge does not acknowledge it, offers a Terminal restart fallback.

File transfer constants \`FTP_*\` (458752+) are present in \`msg.js\`, but WebTech never constructs an FTP client or registers an FTP sub-plane. The native File Transfer sheet sends those messages on session sub-plane 6 and reports the limitation if no reply arrives.

### 3.6 Clipboard (sub-plane 2)
| Direction | message |
|---|---|
| Send local text to remote | \`{"type":262163,"textContent":"..."}\` (CLIP_PUTSTATE) |
| Send and paste | \`{"type":262164,"textContent":"..."}\` (CLIP_PUTSTATE_AND_PASTE) |
| Request remote clipboard | \`{"type":262162}\` (CLIP_GETSTATE) |
| Remote to client, reply | \`{"type":262162,"textContent":"..."}\`, or \`fileList:[...]\`, or \`image:...\`. Only text is used |
| Remote clipboard changed | \`{"type":262165}\` (CLIP_STATE) |

Modes (local preference only): SYNC, PUSH, PULL, NONE_WITH_KEY_SHORTCUTS, NONE_NOTHING (default). SYNC/PUSH poll the local clipboard every 1.5 s. SYNC/PULL fetch on CLIP_STATE. In shortcut mode, Ctrl/Cmd+V sends the clipboard and pastes, and Ctrl/Cmd+C/X fetches the remote clipboard 150 ms after key-up. "Type clipboard" sends each character as a KEY press+release with \`preferMappedMode:true\`.

---

## 4. Remote terminal / shell

The terminal is **multiplexed on the same session WS**, sub-plane 5. There is no separate socket, and xterm.js runs only in the browser UI.

1. **Start.** After the machine password handshake, AsyncClient requests machine info. It then calls \`requestTerminal(shell)\` with **shell = 1 for Windows, 3 otherwise**:
\`\`\`json
{"plane":2,"payload":{"plane":5,"payload":{"type":655369,"terminalNumber":0,"shell":1}}}   // TERMINAL_NEW
\`\`\`
   Because of the \`COMMAND_GET_MACHINE_INFO\` quirk above, shell selection may not work in the shipped web client. A native client should send type -1061158878, or pick the shell from the machine's \`os\` string.
2. **Input** (keystrokes, including control characters and escape sequences):
\`\`\`json
{"plane":2,"payload":{"plane":5,"payload":{"type":655362,"terminalNumber":0,"dataString":"ls\r"}}}   // TERMINAL_COMMAND
\`\`\`
3. **Resize:**
\`\`\`json
{"plane":2,"payload":{"plane":5,"payload":{"type":655364,"terminalNumber":0,"rows":24,"cols":80}}}   // TERMINAL_WIN_SIZE
\`\`\`
   **[quirk]** The web \`fitTerminal()\` sends the rows/cols from *before* the fit. Send the new size.
4. **Output** (inbound): \`{"type":655363,"data":"<terminal text with ANSI sequences>"} on sub-plane 5\`. Feed \`data\` to a VT emulator. SwiftTerm is a good choice on iOS.
5. \`TERMINAL_CLOSE\` (655370) is defined but unused. Only \`terminalNumber: 0\` is used.

---

## 5. Capability inventory (what is and isn't in the WebTech JS)

**Present:**
- Login with email or TOTP MFA, TOTP enrolment, forced password reset, OIDC/SSO options, logout, status check.
- Remote Access machine list with groups, online/offline, in-session, OS, console user, live updates, and an online-only filter.
- Support queue (waiting customers) with Connect, and active support sessions with Terminate.
- Remote desktop: PNG tiles (JSON or binary), multi-monitor list and switching, continuous updates, force redraw.
- Mouse (move/down/up/wheel, right-click), keyboard (mapped keys, Unicode, modifiers, F1–F24).
- Clipboard text (send, send+paste, fetch, change notifications).
- Remote terminal (xterm-compatible data).
- Ctrl+Alt+Del, machine password prompt, session info (title/host/OS), end session.
- Remote-user-accept and machine-updating notifications.
- Labs/Remote Work mode: launches the desktop Remote Work app via \`simplehelp-rw://?JW_machine=..&JW_technician=..&JW_sid64=<cookie>\`. Not relevant to the native client.

**Absent from WebTech** (constants exist in \`msg.js\`, but no client code uses them):
- File transfer (FTP_* 458752+)
- Diagnostics / sysinfo / processes / services / registry (COMMAND_SYSINFO, COMMAND_STATS, COMMAND_REG_*)
- Chat (MESSAGE_SEND 327681; ChatClient is a stub)
- Audio (SOUND_*)
- Cursor shape/position
- Thumbnails of machines
- Toolbox (COMMAND_RUN_TOOLBOX_ITEM)
- Alerts, history, admin/technicians, monitoring
- Power actions: reboot, shutdown, WOL, lock, blank screen
- Quality/FPS/scale controls (only local zoom exists)
- Recordings

These remain desktop-Technician-only unless a future server exposes them. Whether the server would accept such messages over the WebTech WS is unknown and was not tested.

---

## 6. Swift implementation outline

\`\`\`swift
// 1. Auth (URLSession with shared cookie storage)
//    GET  /auth/v1/account/status
//    POST /auth/v1/account/login   {"username":u,"password":p}
//    POST /auth/v1/account/mfa     {} then {"code":c}
//    POST /auth/v1/account/resetpwd {"newPassword":p}
//    POST /auth/v1/account/logout  {}
//
// 2. Console socket
final class WebTechSocket {
    let task: URLSessionWebSocketTask   // wss://hpconnect.me/
    var conv = 0
    var pending: [Int: (JSON) -> Void] = [:]
    // login: send {"credentials":{"username":null,"password":null,"sessionToken64":cookie}}
    // handle codes 1/3/170/171/190; then metadata; then route by plane
}
// transaction: {"plane":0,"payload":{"type":-1524849380,"conv":n,"payload":{...}}}
//
// 3. Session socket (one per remote session): same login, then connectTo,
//    plane-2 setup handshake, then sub-planes 0..5.
//
// 4. Binary tile decode (big-endian):
func i32(_ d: Data, _ o: Int) -> Int32 { d[o..<o+4].reduce(Int32(0)) { ($0 << 8) | Int32($1) } }
// check magic 0x53485742, version 1; kind 1 single / kind 2 batch; PNG -> CGImage/UIImage -> draw
\`\`\`

Model notes:
- Decode all server JSON tolerantly (\`JSONSerialization\` or \`Decodable\` with optionals), because payloads carry extra fields.
- Keep \`transientTechUser\` per socket. Permissions gate the tabs.

## 7. Open questions to verify with an authenticated capture (not done here)
1. Cookie attributes and whether \`sessionToken\` equals the \`shelp-tc-sessionid\` cookie.
2. Exact plane-2 setup message order and machine-details content.
3. Whether SCREEN_PACKET_AS_PNG JSON frames still occur, or only binary \`SHWB\` frames.
4. Whether the terminal shell auto-selection works despite the undefined \`COMMAND_GET_MACHINE_INFO\`.
5. Whether unused commands (blank, lock, reboot) are honoured over the WebTech bridge.
