# DeskHelper

A small Mac menu bar app for the keyboard, mouse, headset and displays of a Mac desk. It used to be called WinTab.

- **Cmd+Tab with window previews.** Instead of a row of app icons, you get a preview of every open window.
- **Snap layouts.** Drag a window to the top of the screen, drop it into a layout, and fill the other spots with your other windows.
- **Mouse wheel that works like on Windows.** Every external mouse scrolls the traditional way, smoothly, while the trackpad keeps Mac "natural" scrolling. Hold keys and mouse button actions are included.
- **Headset audio switching.** Sound moves to a SteelSeries Arctis Nova 5 headset when you turn it on, and back to the Mac speakers when you turn it off.
- **Display control** (the features of BetterDisplay that most people use): brightness for every display, DDC monitor control, resolutions and HiDPI, refresh rate, rotation, HDR, colour profiles, virtual displays, picture in picture, streaming, XDR extra brightness, disconnecting displays and more.
- **FPS overlay.** The true frame rate of anything on screen (games, video, VMs), with optional average, 1% lows, frame time, a graph, CPU, GPU, GPU memory and RAM.

It lives in the menu bar (a mouse, keyboard, headset and display icon). Click the icon to open the settings panel: a dark dashboard of cards with big values, chips and pill buttons. A click outside the panel or **Esc** closes it. The small **Classic look** switch at the bottom of the panel changes it to the standard macOS forms, and back. The tabs at the top are **Keyboard**, **Mouse**, **Headset** and **Display**.

## Keyboard tab

- **Cmd+Tab**: hold **Cmd** and press **Tab** to open the switcher. Keep pressing **Tab** to move (**Shift+Tab** goes back, arrow keys work too). Let go of **Cmd** to jump to that window. **Esc** cancels, or click a preview. Options: show minimised windows, show snapped windows as one group.
- **Brightness keys** change the display under the mouse pointer (or all displays together). The built-in display keeps the normal macOS keys. Hold **⇧⌥** for small steps.
- **Volume keys** change the speakers of a monitor through DDC, when that monitor is the sound output and macOS can't change its volume itself.
- **On-screen display** (OSD) shows the new level.
- **⌃⌥⌘F** shows or hides the FPS overlay.

## Mouse tab

DeskHelper tells a mouse wheel from a trackpad by the scroll events themselves (a trackpad always marks its scrolls as a gesture; a wheel never does), so it works with any mouse and needs no device list. The trackpad is never changed.

- **Reverse vertical / horizontal scrolling.** The wheel scrolls the opposite way to the trackpad. If you turn off Natural scrolling in System Settings, DeskHelper stops reversing, so the two always stay opposite.
- **Smooth vertical / horizontal scrolling**, smoothness, scroll distance, and "act like a trackpad" (bounce at the edges).
- **Hold while scrolling:** **Option** scrolls faster, **Shift** scrolls sideways, **Command** turns smoothing off for that scroll.
- **Mouse buttons**: actions for the middle and side buttons (Back, Forward, Mission Control, App windows, Show desktop).
- **Apps without smoothing.**
- **Snap layouts**: drag a window by its title bar to the **top middle** of the screen. A bar of layouts drops down. Drop the window on a spot. The other spots then show your other windows (Snap Assist). Windows you snap together become a **snap group**: Cmd+Tab shows the group as one item.

## Headset tab

DeskHelper asks the SteelSeries Arctis Nova 5 / 5X wireless dongle every few seconds whether the headset is on. When the headset turns on, sound moves to it. When it turns off, sound moves back to the Mac speakers, unless you picked another output yourself. The microphone is never changed.

## Display tab

The Display tab has four pages: **Display** (one display), **All displays**, **Virtual** and **FPS overlay**.

### One display

- **Brightness slider.** It uses the best control the display has:
  - **Native** for the built-in display and Apple displays.
  - **DDC** (hardware control over the cable) for other monitors. Some monitors take DDC commands but do not report their values ("write-only"); DeskHelper then remembers the last value it set.
  - **Software** for displays without hardware control (for example monitors with a G-SYNC module, TVs without DDC, virtual displays).
  - **Dim below the hardware minimum**: the bottom of the slider adds software dimming, almost to black.
  - **Software dimming method**: colour table (gamma) or a dark overlay. The overlay is left out of screenshots and recordings.
- **Extra brightness (XDR/HDR)** on displays with HDR headroom, such as the MacBook Pro XDR display. Up to twice the normal SDR brightness.
- **Monitor (DDC)**: contrast, volume, mute, input source, and red/green/blue colour gains.
- **Image (software)**: contrast, colour temperature, gamma, colour profile.
- **Resolution**: a list and a slider of every mode (HiDPI first), refresh rate, rotation, HDR, **hide the notch** on MacBooks, **flexible HiDPI scaling** for monitors without sharp HiDPI sizes, **keep this resolution and rotation** (puts them back if macOS changes them), and "show all modes".
- **Arrangement**: make the main display, mirror another display, picture in picture, stream this display to another display, disconnect the display without unplugging it.
- **About**: a custom display name, display information, and EDID export.

### All displays

- **Brightness sync**: external displays follow the built-in display's brightness (also when the light sensor changes it).
- **Keep displays awake.**
- **Turn off the built-in display while an external display is connected.**
- Reconnect displays that DeskHelper disconnected. They also come back when DeskHelper quits or the Mac restarts.

### Virtual displays

Make displays that only exist in macOS, from 1080p to 5K, ultrawide, 4:3 and portrait, with HiDPI and up to 144 Hz. Use them for screen sharing at a size you pick, a Mac without a monitor, or show one in picture in picture. Virtual displays belong to DeskHelper: they go away while it is not running and come back when it starts.

**Flexible HiDPI** (on the Display page) uses a virtual display too: the real monitor mirrors a HiDPI virtual display of the same shape, so macOS draws everything at twice the size and the monitor shows it scaled down, like a Retina display.

### FPS overlay

The overlay shows the number of **new pictures the display really shows each second**, from any source: a game, a video, a virtual machine in Parallels, VMware or UTM, a remote desktop or a browser. It does not need anything inside the game or the VM.

How it works: DeskHelper asks macOS's screen capture system for a small copy of the display many times a second, and compares each copy with the one before. Only a copy that differs is a new picture. DeskHelper counts the new pictures. `DeskHelper --probe --fps-test` checks this with a test window that changes 0, 30 and 60 times a second.

- It can't go above the display's refresh rate, because that is the most new pictures a display can show. A game that renders 300 frames per second on a 144 Hz display shows 144.
- **Everything on the display** counts a change anywhere on that display. **Front window only** counts only the window in front, so a clock or chat window elsewhere does not add frames.
- When nothing on screen moves, it shows 0.

Each item can be switched on by itself: FPS, average FPS, 1% low FPS, frame time, FPS graph (30 seconds), refresh rate, CPU load, GPU load, GPU memory (VRAM; on Apple silicon the GPU shares the main memory, so this is the part the GPU uses) and RAM. You can also pick the display, the corner, the text size and the background.

### BetterDisplay features that DeskHelper does not have

DeskHelper has the BetterDisplay features for a desk with a few monitors. These are **not** included:

- HDMI-CEC, and network control of TVs and receivers (LG, Samsung, Philips, Yamaha)
- Software volume, the audio equaliser and other audio processing
- 3D LUTs, sharpening, video filter windows, and making ICC profiles
- EDID overrides, colour mode selection (RGB/YCbCr, HDMI range), and XDR preset selection
- Picture in picture of single windows, cropping, and the teleprompter (flipped) stream
- Display groups, resolution syncing, and advanced layout tools
- Custom keyboard shortcuts (only ⌃⌥⌘F is built in), a command line tool, Shortcuts actions and a URL scheme
- DDC on Intel Macs and through DisplayLink adapters
- Brightness in nits, and per-display ambient light readings
- Sidecar rotation, Night Shift for TVs, and rounded screen corners

## Settings and logs

Settings are kept in `~/Library/Preferences/com.user.deskhelper.plist`. The first time DeskHelper starts, it copies your old WinTab settings. The log is in `~/Library/Logs/deskhelper.log` (**Show log** in the panel). **Quit DeskHelper** stops it until your next login. If DeskHelper ever crashes, it starts again by itself.

`DeskHelper --probe` (run the binary inside the app) prints what DeskHelper finds on your Mac: displays, modes, DDC, brightness, profiles, performance data and FPS counting. It changes nothing. Add `--virtual` to also test a virtual display for a moment, and `--fps-test` to check the FPS counter against a test window.

## What it's made with

It's a few Swift files using the built-in macOS frameworks (AppKit, SwiftUI, ScreenCaptureKit, CoreGraphics, CoreAudio, IOKit, ColorSync and Metal), with no other dependencies. Some display features use private macOS calls (the same ones BetterDisplay and similar apps use). Each one is looked up when DeskHelper starts, so if a macOS update removes one, only that control disappears.

| File | What it does |
|---|---|
| `main.swift` | Starts everything |
| `windows.swift` | Cmd+Tab switcher, snap layouts, Snap Assist, snap groups |
| `scroll.swift` | Mouse wheel reversal, smooth scrolling, hold keys, mouse buttons |
| `actions.swift` | What a mouse button can do |
| `headset.swift` | Headset audio switching |
| `displays.swift` | Display list, modes, rotation, HDR, colour profiles, mirroring, connection, protection |
| `brightness.swift` | Native, DDC and software brightness, image adjustments, sync, brightness and volume keys, OSD |
| `ddc.swift` | DDC/CI monitor control |
| `virtual.swift` | Virtual displays and flexible HiDPI |
| `stream.swift` | Picture in picture and streaming |
| `xdr.swift` | XDR/HDR extra brightness |
| `fps.swift` | FPS overlay and performance data |
| `settings.swift` | Saved settings |
| `ui.swift` | Menu bar icon and settings panel |
| `theme.swift` | The look of the settings panel: cards, chips, pills, sliders |
| `classicui.swift` | The classic look of the settings panel (standard macOS forms) |
| `probe.swift` | The `--probe` check |
| `bridge.h` | Declarations for macOS's virtual display classes |

`./selftest/run.sh` checks the mouse logic (wheel vs trackpad, reversal, smoothing) without touching the installed app.

## Install

You need the Swift tools that come with Xcode or the Xcode Command Line Tools. Then run:

```bash
./install.sh
```

This builds the app, puts it in `~/Applications`, sets it to start at login, and removes WinTab (the old name) if it is installed.

Optional: run `./setup-signing.sh` once first. It makes a private signing certificate on your Mac so every build has the same signature. Without it, macOS forgets DeskHelper's permissions each time you rebuild. A "WinTab Signing" certificate from before also works.

The first time it runs, macOS will ask for two permissions in System Settings → Privacy & Security. Because the app has a new name, you need to give them again even if WinTab had them:

- **Accessibility**, so it can catch Cmd+Tab, the brightness and volume keys, and change mouse scrolling
- **Screen & System Audio Recording**, for window previews, picture in picture, streaming and the FPS overlay

Quit BetterDisplay (and other display tools such as MonitorControl or Lunar) before you use the display features. Two apps that change the same brightness or colour table work against each other.

## Uninstall

```bash
./uninstall.sh
```

This removes the app and brings back the normal macOS Cmd+Tab and mouse scrolling. Virtual displays go away, and displays that DeskHelper disconnected come back.

## Notes

- Minimised windows show up in Cmd+Tab too, at the end of the list. Picking one un-minimises it.
- Windows on other desktops aren't shown in Cmd+Tab.
- Snap groups are forgotten when DeskHelper restarts.
- If macOS's own "Drag windows to menu bar to fill screen" setting is on, dragging all the way into the menu bar fills the screen instead of opening the layout bar.
- Don't run another scroll tool (such as Mos) at the same time: both would reverse the wheel.
- The headset feature only knows the SteelSeries Arctis Nova 5 / 5X dongle.
- DDC works on Apple silicon Macs. Some monitors (for example ones with an NVIDIA G-SYNC module) don't support DDC; DeskHelper uses software dimming for them.
- Needs macOS 14 or newer.
