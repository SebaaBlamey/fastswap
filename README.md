# FastSwap

Instant Space switching on macOS, from the menu bar. Native (Swift + AppKit), a
single ~220 KB binary, no dependencies.

It started from [noswoosh](https://github.com/mmathys/noswoosh), which nails the
hard part but is a command-line daemon only. FastSwap adds what was missing:

- **A real settings menu**: menu bar item, settings window, separate toggles.
- **No black flash.** noswoosh's glitch has a known, measured cause: a synthetic
  swipe with near-zero travel commits the switch with nothing having moved, and
  WindowServer sometimes never composites the destination Space (not even its
  wallpaper). With `±0.1` travel the switch lands in a single frame (~17 ms) and
  stops failing (0 in 40 measured switches on 27).
- **One process**: hotkey and three-finger swipe in the same app that is already
  running.

## How it works

Switching posts the same swipe gesture the Dock uses, with minimal travel: it
runs through the Dock's own pipeline, so Mission Control, focus, wallpaper and
Dock state stay consistent, but there is no animation left to see. On macOS 27 a
synthetic swipe also needs a serialized IOHID payload and a companion gesture
event per phase.

Two input sources feed one core: a Carbon hotkey (`⌃←` / `⌃→`) and an event tap
that intercepts real horizontal three-finger swipes and replaces them. Vertical
swipes (Mission Control, App Exposé) are left untouched.

The switch applies to the display under the pointer, like the native one, and it
stops at the first and last Space (no rubber-band bounce).

## Install

### Homebrew (recommended)

```sh
brew install --cask sebaablamey/tap/fastswap
```

### From source

```sh
./scripts/build.sh                 # builds build/FastSwap.app (ad-hoc signed)
cp -R build/FastSwap.app /Applications/
open /Applications/FastSwap.app
```

On first launch it asks for **Accessibility** (System Settings → Privacy &
Security → Accessibility). Without it the app cannot post events or watch the
trackpad, and neither input does anything. The swipe starts working as soon as
the permission is granted.

To launch it at login: System Settings → General → Login Items → `+` → FastSwap.

> The app is ad-hoc signed because this machine has no signing certificate. Every
> rebuild changes the signature and macOS invalidates the grant, so you have to
> grant it again. With a Developer ID signature the grant would survive rebuilds.

## Usage

| Action | How |
|---|---|
| Previous / next Space | `⌃←` / `⌃→` |
| Switch with the trackpad | horizontal three-finger swipe |
| Configure | menu bar → Settings… |
| Test without the keyboard | menu bar → Previous Space / Next Space |

Settings: the swipe and the hotkey toggle independently, plus the Accessibility
status and a shortcut to the right System Settings pane.

## Command line

```sh
FastSwap.app/Contents/MacOS/FastSwap left     # one Space left
FastSwap.app/Contents/MacOS/FastSwap right    # one Space right
FastSwap.app/Contents/MacOS/FastSwap version
```

## Advanced tuning

If black landings ever come back on a future macOS, raise the travel (do not
lower it: moving it toward zero is what breaks compositing):

```sh
defaults write com.sebablamey.fastswap switchTravel -float 0.12
```

`0.1` is the measured value that does not fail and still cuts in one frame. The
lowest value measured without failures is `0.03`; below `0.02` the black Spaces
return.

Back to the default: `defaults delete com.sebablamey.fastswap switchTravel`.

## Known limitations

- **It does not coexist with noswoosh.** Its daemon intercepts every Dock event
  and swallows FastSwap's (it was uninstalled to test this).
- On quit, FastSwap hands `⌃←`/`⌃→` back to the system (native animated switching
  returns). If you `kill -9` it, those shortcuts stay disabled: reopen and quit
  from the menu, or restore them with
  `defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 79 '{enabled = 1; value = { parameters = (65535, 123, 8650752); type = standard; };}' && killall Dock`.
- No jump to a specific Space number, and no wrap-around from last to first.
- It does not prevent macOS from yanking you to another Space when you land on an
  empty one (macOS activates some app and follows its window). That is native
  behaviour; noswoosh patches it by activating itself, which leaves its name in
  the menu bar.
- Tested on macOS 27.2.1 (Apple Silicon). A separate macOS 26 code path is
  included, untested on hardware.

## Layout

```
Sources/FastSwapCore/   # synthetic gesture, IOHID payload, Space math
Sources/FastSwap/       # app: menu, settings, event tap, hotkey, SkyLight
Tests/                  # payload byte layout, direction mapping, clamping
```

`swift test` runs the 10 core tests (no permissions needed).

## Attribution

The synthetic swipe technique, the macOS 27 IOHID payload layout and the measured
travel constants come from earlier projects. See `THIRD_PARTY_NOTICES.md`.
