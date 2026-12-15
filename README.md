# Space Glide

A tiny macOS menu bar app that makes switching Spaces with a trackpad swipe feel faster.

**The problem it solves:** on a Mac, swiping between desktops (Spaces) with three or four fingers feels slow. After you lift your fingers, macOS keeps playing a long spring animation before you can use the next desktop, and there is no setting to shorten it. Turning on Reduce Motion swaps the slide for a fade, which many people don't want. Space Glide keeps the slide and makes it finish sooner.

When you lift your fingers mid-swipe, macOS plays its own spring animation to finish the switch. Space Glide picks up the swipe exactly where your fingers left it and finishes it on a curve you choose, so the Space lands sooner without a jump. You can adjust the curve and its duration in a live editor.

> **Heads up:** Space Glide uses private macOS APIs (the Dock's gesture events, IOHIDEvent and SkyLight). It checks that each one exists at launch and hands the gesture back to macOS whenever anything looks unfamiliar. A future macOS update can still break it.

## Features

- **Apple-style finish.** A model of the Dock's own spring, compressed into the duration you pick (180–900 ms).
- **Match Swipe Speed.** Fast flicks land sooner with a punchier takeoff; slow swipes ease away and land gently.
- **Mouse.** Click back/forward to switch Spaces, or hold a button and drag: the Space follows the mouse like four fingers on the trackpad, so you can peek and change your mind.
- **Keyboard shortcuts.** Pick any key combination for the previous and next Space.
- **Curve editor.** Ease out, ease in-out, linear, or a custom Bezier you drag by hand, with a live preview.
- **Fixed finishes.** Smooth, Quick and Short presets.
- **Release speed.** Instead of animating, rewrites the velocity macOS sees when you let go.
- **Measurements.** The Status tab in Settings shows how long the Space change took, with and without the boost.
- **Multiple monitors.** Finishes the swipe on the display under the pointer, using that display's own Spaces.
- **Safe fallbacks.** Swipes at the first or last Space, displays with a single Space, and unexpected events are all left to macOS.

## Install

With [Homebrew](https://brew.sh) (newer Homebrew asks you to trust a tap before installing from it):

```bash
brew tap yaseenalfaraj/tap && brew trust --cask yaseenalfaraj/tap/space-glide && brew install --cask space-glide
```

Or download the DMG from [Releases](https://github.com/YaseenAlfaraj/space-glide/releases) and drag Space Glide to Applications. The app isn't notarized by Apple, so the first time you open it macOS blocks it: go to **System Settings → Privacy & Security** and click **Open Anyway**.

Then open **Glide → Settings…**, go to **Status**, click **Open Accessibility Settings** and turn on Space Glide.

## Requirements

- macOS 27 or later
- A trackpad (or Magic Trackpad) with the horizontal Spaces swipe turned on
- Xcode 27 command line tools to build

## Build from source

```bash
make cert   # one time: creates a local signing certificate (see below)
make run    # build, quit any running copy, launch
```

Then open **Glide → Settings…**, go to **Status**, click **Open Accessibility Settings** and turn on Space Glide in **System Settings → Privacy & Security → Accessibility**.

| Command        | What it does                                              |
| -------------- | --------------------------------------------------------- |
| `make build`   | Builds and signs `build/Space Glide.app`                  |
| `make run`     | Builds, quits the running copy, launches the new one      |
| `make test`    | Runs the unit tests for the curve and layout math         |
| `make check`   | Confirms the private APIs resolve on this macOS build     |
| `make dmg`     | Builds `build/Space-Glide-<version>.dmg` for a release    |
| `make install` | Copies the app to `~/Applications`                        |
| `make logs`    | Streams the app's timing log                              |
| `make clean`   | Removes build products                                    |

### Why `make cert`?

macOS ties the Accessibility permission to an app's code signature. Without a certificate the build is signed ad-hoc, which produces a new signature every time, so macOS asks for permission after every build. `make cert` creates a self-signed certificate called "Space Glide Local Signing" in your login keychain. Builds signed with it keep the permission. To remove it, delete it in Keychain Access.

## How it works

1. An event tap watches the Dock's private swipe events and remembers the last finger position.
2. When you lift your fingers, Space Glide holds back the release event.
3. A display link posts progress frames along the selected curve until the swipe reaches the next Space.
4. It then sends the release with a high velocity so the Dock completes the switch at once.

Every edited event is checked once by encoding and decoding it before anything is held back. If any check fails, the original event passes through untouched.

## Project layout

```
Sources/GlideCore/     Pure math: spring model, Bezier curves, layout rules (unit-tested)
Sources/SpaceGlide/    The app: event tap, private API bridge, menu, Settings window
Tests/GlideCoreTests/  Swift Testing suite for GlideCore
Resources/Info.plist   Bundle template; version comes from VERSION
scripts/               Build and signing scripts
```

## FAQ

**How do I make switching desktops faster on macOS?**
macOS has no setting for the speed of the Spaces animation. Space Glide finishes the trackpad swipe on a shorter curve you choose, from 180 to 900 ms.

**Can I speed up the swipe between full-screen apps?**
Yes. Full-screen apps are Spaces too, so the same swipe gets faster.

**Does it turn the animation off?**
No. The slide stays and finishes sooner, so you still see where you're going. Reduce Motion is the built-in option if you want a fade instead.

**Can I switch Spaces with a mouse or the keyboard?**
Yes. Use the mouse back/forward buttons, hold a mouse button and drag, or set your own keyboard shortcuts. These use the same faster finish.

**Does it work with multiple monitors?**
Yes. It switches the Spaces of the display under the pointer.

**Is it safe?**
It doesn't need to disable System Integrity Protection. It needs the Accessibility permission to watch the swipe. It uses private macOS APIs, checks them at launch, and leaves the gesture to macOS when anything looks unfamiliar.

## Credits

The Dock spring model is based on measurements published at [SpaceSwitchSpeed](https://bisak.github.io/SpaceSwitchSpeed/high-refresh-rate/).

## License

MIT. See [LICENSE](LICENSE).
