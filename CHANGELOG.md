# Changelog

## 0.8

- Restructured as a Swift package with a build script, unit tests and git history.
- Lighter animation frames: the encode/decode check runs once per swipe instead of on every frame.
- The Space layout is read when a swipe begins, not when the finger lifts, which removes a WindowServer round trip from the release.
- The version shown in the menu comes from the `VERSION` file.

## 0.7 and earlier

Single-file prototypes, kept locally in `Archive/`.
