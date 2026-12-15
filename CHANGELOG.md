# Changelog

## 0.12

- A Liquid Glass indicator stays fixed at the bottom of the display while its dot follows the swipe, then fades after landing. Turn it off in Settings → Swipe.
- Redesigned Settings with illustrated navigation and side-by-side swipe finishes.
- Curve previews now fly a little rocket along the selected timing in both Curve and Keyboard.
- Very slow swipes now start their landing at a minimum speed, so they never crawl away. Set it in Settings → Swipe → Minimum speed.

## 0.11

- Rapid trackpad swipes and mouse drags keep using your animation when Space Glide knows where the previous switch will land on the same display.
- Rapid swipes release from the last animated position and shed momentum near the destination to reduce snapping and overshoot at the first and last Spaces.

## 0.10

- **Settings window** (Glide → Settings…, or ⌘,) with four tabs: Swipe (on/off, finish, duration, Match Swipe Speed), Curve (live graph with draggable handles, sliders and Preview), Mouse (mode, button, start distance, drag per Space), and Status (connection, timings, Open at login). The menu is now just status, Enabled, Settings and Quit.
- **Match Swipe Speed** (on by default): the landing time follows how fast you swipe. Fast flicks land up to 45% sooner and slow swipes up to 35% more gently, compared with the duration you set.
- With Match Swipe Speed on, custom curves also change shape: a fast swipe gives a steeper takeoff and a slow swipe a softer one. The landing stays as designed. Apple-style already did this.
- **Mouse** settings (off by default): switch Spaces with the mouse using your curve. Either click the back/forward buttons, or hold a button (right, middle, back or forward) and drag left or right past a start distance (5–150 px). Hold-and-drag works like four fingers on the trackpad: the Space follows the mouse both ways while you hold ("Drag for one Space" sets how far, 400 px by default), so you can peek. Let go moving forward to land on your curve, moving back to return; a pause before letting go goes on only past halfway. Works on the monitor under the pointer. Button clicks are timed as the fastest flick. A held button that doesn't drag still clicks normally. Space Glide learns from one real trackpad swipe and builds its own swipe from it. A quick second switch waits for the first to land.
- **Keyboard shortcuts** (Settings → Keyboard): set any key combination for Previous Space and Next Space. The switch uses your curve on the display under the pointer. The keyboard is only watched while a shortcut is set.
- **Change your mind mid-switch**: pressing the opposite shortcut (or Back/Forward button) while a switch is animating slides it back to where it started and cancels it; pressing the original one again sends it on.
- **Presses add momentum**: pressing a shortcut (or Back/Forward button) again mid-switch extends the same motion to the next Space. It follows your curve across the whole move, leaving at the speed the screen already had, so two presses feel like one bigger swipe, never past your first or last Space. An opposite press takes a Space back off the move, then turns it around; more opposite presses carry it straight back through the start without stopping.
- **Shortcut curve**: Settings → Keyboard → Animation can give shortcuts their own curve and duration, separate from swipes.
- **Sturdier shortcuts**: overlapping key presses never leak a key to the app; presses made while macOS finishes a swipe all count instead of only the last; a press on another display switches that display; shortcuts wait while a finger or mouse drag is moving a Space; and a trackpad swipe started during a shortcut switch takes over cleanly.
- Very short gestures (under 120 ms) are timed as the fastest flick.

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
