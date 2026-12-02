# Allium pairing trial

## Intent and constraints

Implement the approved clean Settings layout and a runnable Windows/Android trial without removing the search-centering, independent Notifications placement or Android registrant fix. Preserve Plum & Lilac Material 3, brief labels and existing card/sync behavior. Use Flutter 3.50.1, Dart 3.14.0, Android SDK 37 / target 36 / min 29 / JBR 25. Do not push or publish.

## Approach

Use Dart UDP broadcast on port 9528 for lean LAN discovery rather than native mDNS plugins. Announcements contain identity, bounded device name, IPv4 addresses and actual HTTP port, never the pairing key. Bind HTTP to 9527, falling back to a free port when occupied. Refresh addresses and announcements while Settings is active in LAN mode; expire stale Nearby entries. QR remains the explicit cross-subnet/Tailscale path when broadcast cannot traverse a network. Record names, all usable IPv4 candidates and port in each paired peer; try candidates during sync. Continue reading existing address/key-only peer records.

Reuse the HTTP listener for a bounded, expiring confirmation handshake. The initiator posts identity plus a cryptographically random request token; the receiver returns its own random nonce and identity. Both display the same six-digit digest of these values and identities. Only receiver Allow releases its key; the initiator then completes the exchange with its own key, and both persist each other. Reject, Cancel, timeout and full peer lists cannot silently pair. This confirms the compared code; LAN HTTP remains plaintext as in current sync and is not a claim of encrypted transport or resistance to a passive local-network observer.

QR uses a versioned Allium URI containing the device identity, name, addresses, port and long pairing key. Scanning requires explicit Connect. Possession of this QR is a pairing capability: an authorized connect request exchanges keys and saves both devices without another receiver prompt, matching the approved one-step QR flow. Never log or broadcast QR secrets. Validate scheme/version, IDs, names, candidate count, IPv4 literals, port and keys before connecting; refuse redirects. Use pure-Dart QR rendering and an Android-only scanner dependency with bundled decoding if compatible.

## Settings structure

Notifications toggle

Sync: LAN / Tailscale | Syncthing

LAN:
- This device: name / LAN and Tailscale addresses, QR toggle.
- Optional inline own QR, with Close.
- Optional incoming/outgoing pairing card: peer name / addresses / grouped six-digit code, Cancel or Reject + Allow.
- Nearby: unpaired devices, each name / addresses / Pair; None if empty.
- Peers: paired devices, name / addresses / remove; None if empty. Android scan action opens camera; a scan becomes an inline Cancel + Connect card.

Syncthing retains the existing folder picker. No manual peer form, key button or port input remains. Lists scroll and long names/addresses wrap without overflowing.

## Validation and non-goals

Test payload rejection, legacy peer persistence, wrong/expired token handling, reject/cancel, bidirectional code and QR exchange, actual port fallback and reachable-IP retry. Update widget checks for the clean Settings states and narrow layouts; retain search/card/preview regressions. Build Windows release and Android debug, install and launch on the named phone, inspect logcat, and capture available native screenshots. Document firewall/broadcast restrictions and untested physical camera permutations. No relay, Internet account, background Android service, encrypted LAN transport or release publication is added.
