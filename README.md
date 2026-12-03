# WinTab

A small Mac app that brings two Windows 11 features to macOS:

- **Cmd+Tab with window previews.** Instead of a row of app icons, you get a preview of every open window, so it's easy to tell what's what when you've got a lot open.
- **Snap layouts.** Drag a window to the top of the screen, drop it into a layout, and fill the other spots with your other windows.

It runs quietly in the background and uses next to no resources. It sits at 0% CPU when you're not using it and only grabs window previews while the switcher or Snap Assist is open.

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

## What it's made with

It's a single Swift file using the built-in macOS frameworks (AppKit and ScreenCaptureKit), with no other dependencies. It runs as a background app with no Dock icon, and starts automatically when you log in.

## Install

You need the Swift tools that come with Xcode or the Xcode Command Line Tools. Then run:

```bash
./install.sh
```

This builds the app, puts it in `~/Applications`, and sets it to start at login.

Optional: run `./setup-signing.sh` once first. It makes a private signing certificate on your Mac so every build has the same signature. Without it, macOS forgets WinTab's permissions each time you rebuild.

The first time it runs, macOS will ask for two permissions in System Settings → Privacy & Security:

- **Accessibility**, so it can catch Cmd+Tab
- **Screen & System Audio Recording**, so it can show window previews

## Uninstall

```bash
./uninstall.sh
```

This removes the app and brings back the normal macOS Cmd+Tab.

## Notes

- Minimised windows show up too, at the end of the list. Picking one un-minimises it. macOS doesn't draw minimised windows, so they show the last preview WinTab saw (or the app icon if it never saw one).
- Windows on other desktops aren't shown.
- Snap groups are forgotten when WinTab restarts.
- If macOS's own "Drag windows to menu bar to fill screen" setting is on (System Settings → Desktop & Dock), dragging all the way into the menu bar fills the screen instead. The WinTab bar sits just below the menu bar, so this only matters if you overshoot.
- Needs macOS 14 or newer.
