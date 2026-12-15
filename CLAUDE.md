# Space Glide

macOS menu bar app that finishes trackpad Space swipes on a custom curve. Swift 6 package, no Xcode project.

## Commands

- `make test`: unit tests (GlideCore only). Run after any change to curve or layout math.
- `make build`: release build and sign into `build/Space Glide.app`.
- `make dmg`: build `build/Space-Glide-<version>.dmg`. Releases: upload it with `gh release create vX.Y`, then update `version` and `sha256` in `Casks/space-glide.rb` of the `YaseenAlfaraj/homebrew-tap` repo. Always build releases on this Mac: the "Space Glide Local Signing" cert keeps users' Accessibility permission across updates.
- `make check`: run the built binary with `--check` (private APIs resolve, Space count).
- `make run`: rebuild and relaunch. This quits the user's running copy, so ask first.
- Use `xcrun swift …`, not bare `swift`: a swiftly toolchain earlier in PATH fails with this SDK.
- Always pass `--scratch-path .build.nosync` (the scripts do). The folder is in iCloud Documents.

## Layout

- `Sources/GlideCore`: pure, testable logic (`DockSpring`, `Bezier`, `CurveShape`, `Curve`, `SpaceLayout`, `adjustedVelocity`, `AdaptiveTiming`, `MouseDrag`, `KeyShortcut`). Uses `package` access. No AppKit, no private APIs.
- `Sources/SpaceGlide`: `AppDelegate` (event tap, `trackSwipe` finger logic, landing animation, mouse, menu), `HIDAccess` (private IOHIDEvent/SkyLight bridge), `SyntheticSwipe` (recorded swipe model for mouse swipes), `SpaceReader` (SkyLight Space list), `DockSwipe` (private CGEvent fields), `Settings` + `SettingsView` (shared settings, Settings window), `CurveEditor` (curve graph), `main.swift` (entry, `--check`, `--settings`).

## Versioning

- The version lives only in `VERSION`. Build number = git commit count.
- New versions are git commits and tags (`v0.9`), not new files. Bump `VERSION` and add a `CHANGELOG.md` entry for user-visible changes.
- `Archive/` holds the old single-file versions. It is gitignored; don't edit it.

## Gotchas

- The Accessibility permission is tied to the code signature. Ad-hoc builds lose it every rebuild; the "Space Glide Local Signing" cert (`make cert`) keeps it. Bundle ID `local.spaceglide.editor`: changing it resets permissions and saved settings.
- codesign fails inside iCloud ("resource fork … detritus"). `scripts/build.sh` signs in a temp dir and copies the app back with `ditto`.
- The event tap runs on the main thread. Keep work in `handle(_:event:proxy:)` and `tick` minimal; no WindowServer calls on the release path.
- Event recorder: `defaults write local.spaceglide.editor recordEvents -bool true`, relaunch, then every Dock gesture event is logged (phase, progress, velocity, tagged). Turn off with `defaults delete local.spaceglide.editor recordEvents`. Quartz strips the tag from posted progress frames (they log `tagged false`); only the release keeps it.
- Mouse tools that switch Spaces may post short synthetic swipes (~70 ms, ~5 ms apart, speed ~3). Those already go through the landing path.
- Mouse swipes replay the recorded trackpad swipe (`GestureTemplates`). Its events carry the recording's pointer location, and the Dock switches the display at an event's location, so every posted swipe event gets the real pointer location. A cancel must set phase 8 in field 132, field 134 and the HID payload, and clear field 59, or the Dock finishes the switch.
- Debug with `make logs` (subsystem `local.spaceglide.editor`). Permission problems show up in `log show --predicate 'process == "tccd"'`.
