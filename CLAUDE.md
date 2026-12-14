# Space Glide

macOS menu bar app that finishes trackpad Space swipes on a custom curve. Swift 6 package, no Xcode project.

## Commands

- `make test`: unit tests (GlideCore only). Run after any change to curve or layout math.
- `make build`: release build and sign into `build/Space Glide.app`.
- `make check`: run the built binary with `--check` (private APIs resolve, Space count).
- `make run`: rebuild and relaunch. This quits the user's running copy, so ask first.
- Use `xcrun swift …`, not bare `swift`: a swiftly toolchain earlier in PATH fails with this SDK.
- Always pass `--scratch-path .build.nosync` (the scripts do). The folder is in iCloud Documents.

## Layout

- `Sources/GlideCore`: pure, testable logic (`DockSpring`, `Bezier`, `Shape`, `Curve`, `SpaceLayout`, `adjustedVelocity`). Uses `package` access. No AppKit, no private APIs.
- `Sources/SpaceGlide`: `AppDelegate` (event tap, landing animation, menu), `HIDAccess` (private IOHIDEvent/SkyLight bridge), `SpaceReader` (SkyLight Space list), `DockSwipe` (private CGEvent fields), `CurveEditor` (curve window), `main.swift` (entry, `--check`).

## Versioning

- The version lives only in `VERSION`. Build number = git commit count.
- New versions are git commits and tags (`v0.9`), not new files. Bump `VERSION` and add a `CHANGELOG.md` entry for user-visible changes.
- `Archive/` holds the old single-file versions. It is gitignored; don't edit it.

## Gotchas

- The Accessibility permission is tied to the code signature. Ad-hoc builds lose it every rebuild; the "Space Glide Local Signing" cert (`make cert`) keeps it. Bundle ID `local.spaceglide.editor`: changing it resets permissions and saved settings.
- codesign fails inside iCloud ("resource fork … detritus"). `scripts/build.sh` signs in a temp dir and copies the app back with `ditto`.
- The event tap runs on the main thread. Keep work in `handle(_:event:proxy:)` and `tick` minimal; no WindowServer calls on the release path.
- Debug with `make logs` (subsystem `local.spaceglide.editor`). Permission problems show up in `log show --predicate 'process == "tccd"'`.
