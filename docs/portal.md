# SipDesk and the SIPCraft portal

SipDesk can sign in to a [SIPCraft](https://github.com/Jeishod/sipcraft) user portal with the same account as the
web portal. The portal is optional and separate from the SIP line: SipDesk still registers with its own SIP profile,
and the portal session adds what the PBX knows about the user's calls on every device (Linear project "SipDesk as
native portal client": SIP-171, SIP-172, SIP-173; SIP-170 adds per-device SIP credentials on top of the same session).

## Signing in (SIP-171)

Settings → SIPCraft portal → Sign in: the portal address (`https://pbx.example.com`, the path is ignored), login and
password. SipDesk calls `POST /api/v0/me/auth/login` and keeps only the `sipcraft_portal` session cookie, in Keychain
(service `io.github.jeishod.sipdesk.portal`, this Mac only, not synchronised); the password is not stored. The address and
login are kept in `~/Library/Application Support/SIPDesk/portal.json`. When the session ends (logout elsewhere, password
change, the 12 h limit, the account disabled), SipDesk says so and asks to sign in again.

- `https` is required; `http` is accepted only for a portal on this Mac (`localhost`, `127.0.0.1`, `::1`) for development.
- The cookie is sent only to the chosen origin: SipDesk keeps its own cookie, not a shared store, and follows no redirect.
- Writes carry `X-SIPCraft-CSRF: 1` like the web portal.

Code: `Sources/SIPCore/Portal/` (client, stream parser, frames, agent status; tests in
`Tests/SIPCoreTests/PortalTests.swift`) and `Sources/SIPDesk/PortalModel.swift`, `PortalViews.swift`.

## Live state

SipDesk opens one `GET /api/v0/me/events` stream (SIPCraft ADR 0018) and keeps it open while signed in. It reconnects
after 2 s, doubling to 60 s, and at once after the Mac wakes. A dropped connection clears the calls on the line until the
next snapshot. Frames used:

| Frame | Used for |
|---|---|
| `me.line` | calls on the user's extension on any device, with the caller card |
| `me.queues` | the Queues tab and the agent status |
| `me.features` | do-not-disturb on the PBX |
| `me.presence` | do-not-disturb when the account lacks `me:features` |
| `me.voicemail` | kept for the voicemail badge (not shown yet) |
| `me.message` | a colleague's text, shown as a notice |
| `me.status` | the agent status and wrap-up time (SIP-152, SIP-154) |

## Caller card

- **A call SipDesk handles**: the call panel shows the portal's name when the SIP `From` has none, and the context the PBX
  knows: the queue and how long the caller waited, the number dialled (DID) and the menus passed. The portal call is
  matched to the SIP call by the other party's number (exact digits, else the last 7 digits, else the only call in that
  direction).
- **A call on another device** (a desk phone, the browser phone): the dialer shows "On your line" with the same card, and
  the menu-bar icon shows the ring. When a call starts ringing there SipDesk opens its panel, unless a call is open in
  SipDesk; the account sheet has a switch to turn that off. Answering such a call from SipDesk needs server-side call
  control (SIP-156).

## Agent status and queues

With a portal session the header's status menu is the agent status for all queues: Available, Paused (with a reason
from the tenant's list, or none) and Do not disturb, plus connecting or disconnecting the SIP line. SipDesk folds the
per-queue state into one status (DND wins, then any paused queue) and applies a choice with the existing portal API:
`PATCH /api/v0/me/features {"dnd": …}` and `POST /api/v0/me/queues/{id}/pause|unpause`, only for queues the agent is
logged in to, on a SIPCraft without SIP-152. Where SIPCraft has `GET|PUT /api/v0/me/status` (SIP-152) SipDesk reads the
`me.status` frame and sends one `PUT` (a `404` falls back to the per-queue requests). During wrap-up after a queue call
the Queues tab shows the time left and "Ready" (`POST /api/v0/me/status/ready`, SIP-154).

The Queues tab (shown when the account has `me:queues` and the extension serves a queue) lists each queue with its
state, the callers waiting and the longest wait, and log in, log out, pause and resume per queue.

## Links (SIP-172)

SipDesk opens these links; none of them places a call, the user checks the number and presses Call:

| Link | Action |
|---|---|
| `sip:1002@pbx.example.com`, `sips:…`, `tel:+44…` | put the address in the dialer |
| `sipdesk://dial?to=<number or SIP address>` (also `sipdesk://call?to=…`) | put it in the dialer |
| `sipdesk://open` | open the SipDesk panel |
| `sipdesk://portal?url=<https portal address>` | open the portal sign-in with the address filled in |

A target is at most 256 characters without control characters, quotes or angle brackets; a link that does not parse is
refused with a notice. The portal can link a number as `sipdesk://dial?to=<number>` (percent-encoded) or `tel:`.

## UI kit tokens and themes (SIP-173)

The colours, radii and spacing come from the portal's UI kit (`web/portal/src/theme/tokens.css` in SIPCraft):
`Sources/SIPDesk/DesignTokens.swift` is generated from it, light and dark values for every colour token, and `Theme`
maps the app's roles onto them. Regenerate after the kit changes:

```bash
python3 Scripts/sync-ui-tokens.py ../sipcraft/web/portal/src/theme/tokens.css
python3 Scripts/sync-ui-tokens.py ../sipcraft/web/portal/src/theme/tokens.css --check   # exit 1 when out of date
```

Settings has the theme switch of the portal: System (default), Light, Dark, saved in `appearance.json`. The panel uses the
system font (SF Pro) rather than the portal's Inter, to match macOS. `--render-preview` renders dark unless
`--preview-appearance light|system` is given.
