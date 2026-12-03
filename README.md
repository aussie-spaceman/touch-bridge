# TouchBridge (prototype)

Makes the Acer T272HUL's built-in touchscreen usable on macOS 27. macOS
recognises the monitor's touch controller (Weida "CoolTouchR", USB
`0x2575:0x0109`) but doesn't link it to the screen, so touches do nothing.
TouchBridge reads the touches itself and posts mouse and scroll events.

| Gesture | Result |
|---|---|
| 1-finger tap | left click (double/triple tap = double/triple click) |
| 1-finger drag | click-and-drag |
| 1-finger hold (0.6 s) | right click |
| 2-finger drag | smooth scroll |
| 2-finger tap | right click |

Pinch and rotate aren't supported: macOS has no public way for an app to post those gestures.

## Build

```bash
./build-app.sh
```

This creates `build/TouchBridge.app`, a menu-bar-only app with an ad-hoc signature.

```bash
./build-app.sh --install
```

This also copies the app to `~/Applications`, restarts it from there, and turns on
Launch at Login the first time it runs. You can switch that off from the menu bar
icon or in System Settings > General > Login Items.

## First run

1. `open build/TouchBridge.app`. A hand icon appears in the menu bar.
2. Allow TouchBridge in **System Settings > Privacy & Security > Input
   Monitoring** (needed to read the touchscreen) and **Accessibility** (needed to post clicks).
3. Quit it from the menu bar icon and open it again.

Each rebuild changes the ad-hoc signature, so macOS may ask for both permissions again.

## Debugging

```bash
build/TouchBridge.app/Contents/MacOS/TouchBridge --diagnose   # device, display, permissions
build/TouchBridge.app/Contents/MacOS/TouchBridge --dry-run    # log touches, post nothing
build/TouchBridge.app/Contents/MacOS/TouchBridge --selftest   # report parser checks
```

When it's run from a terminal, macOS checks the terminal app's permissions instead of TouchBridge's.

Other flags: `--log` prints every touch while posting events. `--seize` takes the touchscreen exclusively, for when macOS also reacts to touches. `--display NAME` targets a different screen.

## How it works

- `TouchDevice.swift` matches HID usage page 0x0D / usage 0x04 with IOHIDManager and receives raw input reports.
- `TouchReport.swift` parses report ID 1: ten 5-byte finger slots (tip switch, contact ID, X, Y from 0 to 32767), then scan time and contact count. It also handles hybrid-mode frames that are split across reports.
- `DisplayMapper.swift` scales the touch coordinates onto the screen whose name contains "T272HUL", using the live display bounds.
- `GestureEngine.swift` and `EventPoster.swift` turn touches into gestures and post them as CGEvents.

## Known limits

- It uses the Acer's report layout. Other touchscreens need a different parser, or a general-purpose report descriptor parser.
- It ignores screen rotation and mirroring.
- If Apple turns on its own external-touch support (the private `SupportExternalTouchscreen` flag), quit this app so input isn't handled twice.

## License

MIT. See [LICENSE](LICENSE).
