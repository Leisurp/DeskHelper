# WinTab

A small Mac menu bar app that makes a Mac desk work more like a Windows desk:

- **Cmd+Tab with window previews.** Instead of a row of app icons, you get a preview of every open window, so it's easy to tell what's what when you've got a lot open.
- **Snap layouts.** Drag a window to the top of the screen, drop it into a layout, and fill the other spots with your other windows.
- **Mouse wheel that works like on Windows.** Every external mouse (USB, Bluetooth or wireless dongle) scrolls the traditional way, smoothly, while the trackpad keeps Mac "natural" scrolling. Hold keys and mouse button actions are included.
- **Headset audio switching.** Sound moves to a SteelSeries Arctis Nova 5 headset when you turn it on, and back to the Mac speakers when you turn it off.

It lives in the menu bar (a mouse, keyboard and headset icon). Click the icon to switch any feature on or off. It uses next to no resources: it sits at 0% CPU when you're not using it, only grabs window previews while the switcher or Snap Assist is open, and only runs the smooth-scrolling timer while a scroll is moving.

## How to use it

- Hold **Cmd** and press **Tab** to open it
- Keep pressing **Tab** to move along (**Shift+Tab** goes back, arrow keys work too)
- Let go of **Cmd** to jump to that window
- **Esc** cancels, or just click a preview

## Snap layouts

- Drag a window by its title bar to the **top middle** of the screen. A bar of layouts drops down.
- Move onto a spot in one of the layouts. An outline shows where the window will go. Let go to snap it there.
- The other empty spots then show your other windows (Snap Assist). Click one to put it in that spot. **Esc** or a click somewhere else stops it.
- Windows you snap together become a **snap group**. Cmd+Tab shows the group as one item, and picking it brings the whole layout back. Move or resize a window in the group and it leaves the group.

## Mouse wheel

WinTab tells a mouse wheel from a trackpad by the scroll events themselves (a trackpad always marks its scrolls as a gesture; a wheel never does), so it works with any mouse and needs no device list. The trackpad is never changed.

- **Reverse vertical / horizontal scrolling.** The wheel scrolls the opposite way to the trackpad. If you turn off Natural scrolling in System Settings, WinTab stops reversing, so the two always stay opposite.
- **Smooth vertical / horizontal scrolling.** Each wheel notch glides instead of jumping. Mice with free-spin or hi-res wheels already send smooth scrolls, so WinTab leaves those alone.
- **Hold while scrolling:** **Option** scrolls faster, **Shift** scrolls sideways (in every app), **Command** turns smoothing off for that scroll.
- **More** in the menu: smoothness, scroll distance, Option speed, "act like a trackpad" (rubber-band bounce at the edges), actions for the middle and side mouse buttons (Back, Forward, Mission Control, App windows, Show desktop), and a list of apps where smoothing is off.

## Headset

WinTab asks the SteelSeries Arctis Nova 5 / 5X wireless dongle every few seconds whether the headset is on (the dongle stays plugged in, so macOS never sees the headset come and go). When the headset turns on, sound moves to it. When it turns off, sound moves back to the Mac speakers, unless you picked another output yourself. The microphone is never changed.

## Menu

Everything can be switched on and off from the menu bar icon. Settings are kept in `~/Library/Preferences/com.user.wintab.plist`. **Quit WinTab** stops it until your next login. If WinTab ever crashes, it starts again by itself.

## What it's made with

It's a few Swift files using the built-in macOS frameworks (AppKit, ScreenCaptureKit, CoreAudio and IOKit), with no other dependencies. It runs as a menu bar app with no Dock icon, and starts automatically when you log in.

| File | What it does |
|---|---|
| `main.swift` | Starts everything |
| `wintab.swift` | Cmd+Tab switcher, snap layouts, Snap Assist, snap groups |
| `scroll.swift` | Mouse wheel reversal, smooth scrolling, hold keys, mouse buttons |
| `actions.swift` | What a mouse button can do |
| `headset.swift` | Headset audio switching |
| `settings.swift` | Saved settings |
| `menu.swift` | Menu bar icon and menu |

`./selftest/run.sh` checks the mouse logic (wheel vs trackpad, reversal, smoothing) without touching the installed app.

## Install

You need the Swift tools that come with Xcode or the Xcode Command Line Tools. Then run:

```bash
./install.sh
```

This builds the app, puts it in `~/Applications`, and sets it to start at login.

Optional: run `./setup-signing.sh` once first. It makes a private signing certificate on your Mac so every build has the same signature. Without it, macOS forgets WinTab's permissions each time you rebuild.

The first time it runs, macOS will ask for two permissions in System Settings → Privacy & Security:

- **Accessibility**, so it can catch Cmd+Tab and change mouse scrolling
- **Screen & System Audio Recording**, so it can show window previews

## Uninstall

```bash
./uninstall.sh
```

This removes the app and brings back the normal macOS Cmd+Tab and mouse scrolling.

## Notes

- Minimised windows show up too, at the end of the list. Picking one un-minimises it. macOS doesn't draw minimised windows, so they show the last preview WinTab saw (or the app icon if it never saw one).
- Windows on other desktops aren't shown.
- Snap groups are forgotten when WinTab restarts.
- If macOS's own "Drag windows to menu bar to fill screen" setting is on (System Settings → Desktop & Dock), dragging all the way into the menu bar fills the screen instead. The WinTab bar sits just below the menu bar, so this only matters if you overshoot.
- Don't run another scroll tool (such as Mos) at the same time: both would reverse the wheel, and it would end up scrolling the natural way again.
- The headset feature only knows the SteelSeries Arctis Nova 5 / 5X dongle. With other headsets it does nothing.
- Needs macOS 14 or newer.
