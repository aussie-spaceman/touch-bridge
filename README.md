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
| 2-finger pinch | zoom in or out |
| 2-finger twist | rotate |
| Quick swipe into the screen from a corner | that corner's hot corner action (System Settings > Desktop & Dock > Hot Corners) |
| Quick swipe up from the bottom edge | show the auto-hidden Dock |

### Corner swipes

- **Start area:** a swipe must start within 200 pt of a corner. Any quick movement into
  the screen counts: diagonally, straight in from the side, or straight down or up from
  the top or bottom. A movement back towards the corner doesn't count.
- **Speed:** the finger must move 20 pt within 0.15 s. Slower movement stays a normal
  drag, so you can still drag a window by its title bar near a corner. Taps still click,
  and a short flick never turns into a click on a window's buttons.
- **Timing:** the action runs when the finger lifts.
- **How the action runs:** TouchBridge reads the corner's setting from System Settings
  at the moment you swipe and asks the Dock to run it directly (`HotCorners.swift`).
  Mission Control, Application Windows, Desktop, Screen Saver, Display Sleep, Lock
  Screen and Launchpad/Apps work this way. Notification Center and Quick Note have no
  direct trigger, so for those TouchBridge moves the pointer into the corner instead.
  Modifier-key requirements are ignored for touch.
- **Why not move the pointer?** Moving the pointer into the corner worked at first, but
  after a couple of swipes macOS stopped responding to it. Asking the Dock directly
  worked every time in testing.
- **Private API:** asking the Dock uses `CoreDockSendNotification`, which is private. If
  a macOS update removes it, TouchBridge falls back to moving the pointer.

### Dock swipe

The swipe must start within 90 pt of the bottom edge (about 6% of the screen), which
catches a swipe that starts off the glass. It moves the pointer to the bottom edge,
where an auto-hidden Dock appears, and leaves it there until you tap an app. A steep
swipe up that starts at the left or right edge of a bottom corner counts as that
corner's hot corner instead.

You can switch each swipe off from the menu bar icon.

### Pinch to zoom and twist to rotate

When two fingers touch, the pointer moves to the point between them, so the pinch,
and two-finger scrolling too, goes to the window you're touching. If the gap between
the fingers changes by more than 20 pt before they move together, the touch is a pinch.
If they turn around each other by more than 15° first, it's a rotate. If they move
together first, it's a scroll. A touch stays locked to whichever of these it starts
as, so a pinch with a slight twist only zooms.

TouchBridge posts the same pinch and rotate events a trackpad sends, so any app that
supports trackpad pinch or rotate responds. macOS has no public API for this. `Pinch.swift` uses private
CGEvent gesture fields: event type 29, gesture type field 110 set to 8 (zoom), zoom
value field 113, and phase field 132. Rotation sets field 110 to 5 and puts the
angle in field 114. A plain magnify event (type 30) didn't reach
apps in testing. `--pinch-test` opens a window and checks that a pinch and a rotate
both reach it.

You can switch Pinch to Zoom and Twist to Rotate off separately from the menu bar icon.

## Build

```bash
./build-app.sh
```

This creates `build/TouchBridge.app`, a menu-bar-only app.

```bash
./build-app.sh --install
```

This also moves the app to `~/Applications`, restarts it from there, and turns on
Launch at Login the first time it runs. You can switch that off from the menu bar
icon or in System Settings > General > Login Items.

### Signing

macOS ties the Input Monitoring and Accessibility permissions to the app's signature.
With ad-hoc signing every rebuild looks like a new app, so you have to grant the
permissions again after each build. To avoid that, create a self-signed code-signing
certificate called **TouchBridge Local Signing** in your login keychain. In Keychain
Access, use Certificate Assistant > Create a Certificate, with Certificate Type set to
Code Signing. `build-app.sh` signs with that certificate when it finds it, and falls
back to ad-hoc signing otherwise. Set `TOUCHBRIDGE_SIGN_IDENTITY` to use a different
name. The certificate doesn't need to be trusted.

## First run

1. `./build-app.sh --install`. A hand icon appears in the menu bar.
2. Allow TouchBridge in **System Settings > Privacy & Security > Input
   Monitoring** (needed to read the touchscreen) and **Accessibility** (needed to post clicks).
3. Quit it from the menu bar icon and open it again.

The menu shows "Permissions: OK" or names what's missing. Clicking that line opens
the right page in System Settings.

## Debugging

TouchBridge writes to `~/Library/Logs/TouchBridge.log`. The log records each launch,
the permissions it has, and every swipe near an edge: where it started, how fast it
went, whether it counted, and what it did.

```bash
~/Applications/TouchBridge.app/Contents/MacOS/TouchBridge --diagnose   # device, display, permissions
~/Applications/TouchBridge.app/Contents/MacOS/TouchBridge --dry-run    # log touches, post nothing
~/Applications/TouchBridge.app/Contents/MacOS/TouchBridge --selftest   # parser and gesture checks
open -n ~/Applications/TouchBridge.app --args --corner-test            # toggles Mission Control 6 times by pointer
open -n ~/Applications/TouchBridge.app --args --pinch-test             # checks a synthetic pinch and rotate reach a window
```

When it's run from a terminal, macOS checks the terminal app's permissions instead of
TouchBridge's. `open -n` runs it with TouchBridge's own permissions.

Other flags: `--log` prints every touch while posting events. `--seize` takes the touchscreen exclusively, for when macOS also reacts to touches. `--display NAME` targets a different screen.

## How it works

- `TouchDevice.swift` matches HID usage page 0x0D / usage 0x04 with IOHIDManager and receives raw input reports.
- `TouchReport.swift` parses report ID 1: ten 5-byte finger slots (tip switch, contact ID, X, Y from 0 to 32767), then scan time and contact count. It also handles hybrid-mode frames that are split across reports.
- `DisplayMapper.swift` scales the touch coordinates onto the screen whose name contains "T272HUL", using the live display bounds.
- `GestureEngine.swift` and `EventPoster.swift` turn touches into gestures and post them as CGEvents.
- `HotCorners.swift` runs a corner's hot corner action through the Dock.
- `Pinch.swift` posts trackpad-style pinch and rotate gestures.

## Known limits

- It uses the Acer's report layout. Other touchscreens need a different parser, or a general-purpose report descriptor parser.
- It ignores screen rotation and mirroring.
- If Apple turns on its own external-touch support (the private `SupportExternalTouchscreen` flag), quit this app so input isn't handled twice.

## License

MIT. See [LICENSE](LICENSE).
