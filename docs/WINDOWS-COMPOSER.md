# Windows composer investigation and local verification

## Confirmed defect and change

`lib/ui/app.dart`, `_InboxPageState._search`, wrapped the composer `TextField`
in a default-focusable `Focus` solely to intercept Windows Enter.
Keyboard traversal therefore stopped on that wrapper before entering the actual
editor. At that stop, the editor did not have primary focus or a valid caret,
and Flutter's editing actions could not operate on it.

The wrapper now has `canRequestFocus: false`. It still receives key events
bubbling from its focused editor, so the existing Enter handler remains intact.
Backspace, Delete, navigation and mouse selection remain Flutter's own editing
operations; there is no custom editing implementation.

The wrapper and Enter handler already exist in the public root commit
`9b75001aeb5af23baf4fa54a193f7e2aa001f6f8` and in `v0.1.0`. Inspection of
`v0.1.0..main` found no later change to that handler or the composer focus node.
The later composer layout change is `8f167d0` (vertical alignment only).
The application-wide keyboard handler only intercepts Windows Escape and
Ctrl+V outside an editor; card mouse regions and drag listeners are outside the
composer. Native activation changes do not add an editing-key interceptor.

**Limit:** this proves a traversal defect, not that it is the exact cause of all
three reported failures in an already mouse-focused Windows composer. Baseline
Enter, deletion and caret tests passed when directly focusing the field, and a
background native baseline probe also accepted Enter, Backspace and Left.
No post-`v0.1.0` commit causing those directly-focused failures was established.
The updated installation needs the tester's reproduction/acceptance check; do not
represent the full reported regression as conclusively diagnosed.

## Regression checks

Six new widget tests in `test/widget_test.dart` cover:

- Tab traversal enters the actual composer editor, not the wrapper.
- Windows Enter creates a card after keyboard traversal and typing.
- Backspace/Delete and Left/Right/Home/End preserve working editing after typing.
- Shift+Enter is not consumed; native multiline text-input updates insert a newline.
- Enter does not create a card while an IME composing range is active.
- Mouse caret placement, mouse drag selection and Up/Down navigation after typing.

Restoring the original focusability made the traversal, Enter setup and caret
editing tests fail (three failures); all six pass with the fix. The Shift+Enter
widget test explicitly supplies the native editing update, because raw widget
key events do not themselves generate platform text input. Real hardware IME
and Shift+Enter acceptance remain manual checks.

Final required checks on Windows, Flutter 3.50.1 / Dart 3.14.0:

| Command | Result |
| --- | --- |
| `flutter analyze` | Exit 0, no issues, 8.2 seconds |
| `dart format --output=none --set-exit-if-changed lib test` | Exit 0, 19 files, 0 changes |
| `flutter test` | Exit 0, all 48 tests passed |

A temporary native debug probe used an isolated store and posted Win32 input
messages without foreground keyboard/mouse injection. With editor focus, it
observed `abcd` -> Left (offset 3) -> Backspace (`abd`, offset 2) -> Delete (`ab`),
Home (0), Right (1), End (2), Up/Down caret movement, and Enter clearing the
composer after card creation. Probe files/data and its processes were removed.
No user application-support data was read or modified by the probe.

The production change does not alter Ctrl+V image paste, window/card actions,
the Android platform guard, multiline input configuration or the IME guard.

## Build and local Scoop installation

A clean `flutter clean`, Bootstrap and `tools/Package.ps1` release build passed,
including obfuscation, runtime/license checks and private-path scanning.
Bootstrap handled this machine's disabled symlink support through its existing
junction/retry mechanism. PowerShell 7 was used for packaging and hashing.

Intentional local artifact: `dist/Allium-0.1.1-windows-x64.zip`
(13,237,276 bytes), SHA-256:

```text
9e70741f326535ef76d31db9baafa05a4bf9c1ef4648637382ad0ac9902239f3
```

The existing Scoop Allium process (PID 74640) was stopped only after verifying
its executable path; user approval subsequently confirmed that action. Every
installed runtime file was replaced from the staged package, including `data/`
and DLLs, and all 36 staged files were hash-verified against the installation.
The existing Scoop metadata, `current` junction, shim and Start menu shortcut
were preserved; both launchers still target the updated `current` installation.
No Allium process was left running.

- Installation: `%USERPROFILE%\scoop\apps\allium\0.1.1`
- Junction: `%USERPROFILE%\scoop\apps\allium\current` -> `0.1.1`
- `allium.exe`: 137,728 bytes; modification time `2026-12-02T15:17:30Z`
- Executable SHA-256: `f5b4542ffa01124935dc33ca0f4f7683c14f2c872e5d94770413efbe862b2587`
- `data/app.so` SHA-256: `f65960cb6a770c9d34fb2721d3491bf0ac68d3d0c3cea5cec51b5278f4d9d5a6`

This is a local patch of the existing 0.1.1 installation, not a new published
version. Scoop still reports 0.1.1; reinstalling/updating from the published
bucket can replace this local patch. No GitHub bucket, release, tag, push or
main-branch merge was performed.
