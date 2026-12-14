# Changelog

## 0.11

- Rapid trackpad swipes and mouse drags keep using your animation when Space Glide knows where the previous switch will land on the same display.
- Rapid swipes release from the last animated position and shed momentum near the destination to reduce snapping and overshoot at the first and last Spaces.

## 0.9

- Works with multiple monitors. Each display has its own Spaces, and Space Glide now finishes swipes on the display under the pointer instead of giving up.
- The landing animation runs at the refresh rate of the display being swiped.
- Swipes past the first or last Space are left to macOS. While the screen is still moving, Space Glide no longer trusts the reported Space, which used to let it push past the last one.
- `make run` and `make install` quit every running copy.

## 0.8

- Restructured as a Swift package with a build script, unit tests and git history.
- Lighter animation frames: the encode/decode check runs once per swipe instead of on every frame.
- The Space layout is read when a swipe begins, not when the finger lifts, which removes a WindowServer round trip from the release.
- The version shown in the menu comes from the `VERSION` file.

## 0.7 and earlier

Single-file prototypes, kept locally in `Archive/`.
