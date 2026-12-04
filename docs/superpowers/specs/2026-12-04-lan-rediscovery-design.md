# LAN rediscovery and peer status design

Approved by the coordinator for task `task_f44b0435fa21`.

## Intent
Recover paired connections after DHCP or network changes without opening Nearby; show concise connection state in the existing Settings peer rows.

## Approach
Reuse PairingService's UDP 9528 sockets and refresh cycle, announcing every 15 seconds when LAN peers exist. Nearby scanning remains independent. Match announcements by stored device ID, authenticate candidate HTTP endpoints with the stored Bearer key before changing config, retain stored Tailscale endpoints, persist only verified new endpoints, and immediately request sync. Do not trust UDP names or keys.

Centralize endpoint/IP ordering in model.dart: 192.168, 10, physical 172.16–31, Tailscale, other endpoints, virtual interfaces/known bridges last. Filter link-local, unspecified and multicast. Keep localhost/127.0.0.1 compatibility for local workflows/tests; do not advertise loopback interfaces.

Probe candidate records requests concurrently, accepting the first authenticated valid response and cancelling losers before a single sync exchange. Expose per-device syncing/synced/offline state, endpoint, last successful timestamp and brief failure reason through AppController. Extend peer rows with a small Plum/Lilac dot and concise status, wrapping addresses at narrow widths.

## Alternatives
Sequential retry is rejected because dead virtual interfaces accumulate timeouts. Trusting announcements is rejected because UDP is unauthenticated. A separate discovery service or UI redesign adds no needed behavior.

## Constraints
No dependencies, release tags or publishing. Keep legacy config loading, identity/key/name and existing sync semantics. Background means while the existing application/background-sync runtime is alive, not a new OS service.

## Verification and delivery
Unit/network tests for ordering, filtering, race cancellation/status, authenticated UDP rediscovery and rejection; widget tests for peer states and narrow widths. Run flutter analyze/test, build Windows release and Android release APK, update/relaunch the local Scoop installation and inspect bindings/Settings. Check adb devices; install only with an explicit serial if present.
