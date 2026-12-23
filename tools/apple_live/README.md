# Apple two-client check

Run only on a dedicated interactive Mac test account. This opens **visible** test windows, changes focus and shows the Allium menu. It needs Flutter and CocoaPods dependencies already cached, Xcode, iOS 26.5 Simulator, Python 3.9+ and a logged-in WindowServer. No Accessibility, screen recording, LAN permission or clipboard access is required. Do not approve prompts. Do not use a checkout, a previous archive, an existing simulator or a delivery build.

```bash
set -eo pipefail
mkdir -p build
work=$(mktemp -d "$PWD/build/apple-live.XXXXXX")
git archive HEAD apple assets ios macos lib pubspec.yaml pubspec.lock analysis_options.yaml tools/apple_live | tar -x -C "$work"
cd "$work"
touch .live-archive
# In a subshell if your build environment overrides HOME or TMPDIR:
(bash tools/apple_live/build.sh)
# Real login HOME for the two isolated app containers and CoreSimulator:
python3 tools/apple_live/run.py
```

The runner creates and removes **only its own** iPhone 17 simulator. If interrupted, check the UUID in `.live-device` against `xcrun simctl list devices` and the name `Allium Live <first eight characters of .live-id>` before shutting down and deleting that simulator. Verify `.live-pid` still identifies the executable under this archive before stopping it. Each Mac bundle has a separate sandbox; never reuse its profile. Keep `evidence/` only; do not publish raw build output, app containers, command files or pairing credentials. A failed panel expectation is recorded and returns nonzero after the remaining checks.

## What this exercises

- A real iOS debug simulator app (VM service and publication disabled) and macOS release app run `AlliumApp`, `AppController`, `PairingService`, `PeerSync` and the persistent inbox. The live entry point requires the matching UUID native guard. Synthetic names, private board, disabled notifications and no global shortcut. No code is added to shipping targets. Driver commands and observations are atomic files in the respective sandbox temporary directories, not network control ports.
- In **the archive only**, `isolate.py` replaces interface selection and broadcast routing with separate randomized receiving ports on the same host. A sender is still required because the receiver now shares its IP. Both clients must discover the other by real UDP hello/reply. The driver supplies no HTTP endpoint, peer key, card database or mock transport. This checks actual same-host discovery, pairing and HTTP sync, **not** interface enumeration, external LAN broadcast, local-network permissions, firewall behavior or physical iOS hardware.
- Pairing starts from discovered IDs. Confirm only after matching codes appear on both clients; only transient digests cross the driver boundary. Test receiver rejection, initiator cancellation, actual two-minute expiry, malformed QR and over-limit text. The product compares displayed codes visually; there is no code-entry endpoint to test a wrong number against. This is not a hostile-wire parser test.
- Store/controller actions create text, URL, a synthetic PNG and two independent file cards each way. Check visible laid-out text, filename or decoded image in each actual inbox, matching IDs/revisions and SHA-256 against the source bytes. Edit/delete checks are store-level. Terminate the simulator app, make two offline edits on Mac, restart both processes and compare identity, pairing, exact live records, hashes and revisions. A backdated card checks real expiry without modifying a clock. No native picker, multi-selection, clipboard or URL opening is implied.
- `focus.swift` is a separate app that actually becomes active and key. Precondition, resign, asynchronous blur answer, Flutter focus changes, visibility, draft text and reactivation are logged; event offsets are microseconds relative to each trace's first event. The editable state receives synthetic `userUpdateTextEditingValue` input. Esc and Command-W are locally queued AppKit key events targeting this key window, **not physical keyboard events**. Close calls `performClose`; menu tracking invokes the same popup body without a physical right-click. These are not direct blur callbacks or global event injection.
- `*-phone.png` is `simctl io` on that UUID. `*-mac-window.png` is the actual owned WindowServer window at best available native resolution, excluding shadows. `*-mac-frame.png` is a separate Flutter 2× raster of the live repaint boundary, not desktop pixels or an enlarged screenshot. `menu.png` is the app-owned popup if available. Never capture the whole desktop. `mac-*` and `phone-*` denote the **sender**; compare `before`, `text-link`, `image` and `files` with the same suffix across clients. No screenshots are taken during pairing.
