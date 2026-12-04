// The menu bar icon and its settings menu. The menu is rebuilt each time it opens,
// so every tick always shows the current setting.

import AppKit

/// A menu item that runs a closure when clicked.
final class ActionItem: NSMenuItem {
    private var handler: () -> Void = {}
    convenience init(_ title: String, on: Bool? = nil, _ handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
        self.handler = handler
        if let on { state = on ? .on : .off }
    }
    @objc private func fire() { handler() }
}

func infoItem(_ title: String) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.isEnabled = false; return i
}

func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let m = NSMenu(title: title); items.forEach(m.addItem); i.submenu = m
    return i
}

/// A ticked list of choices where only one can be on.
func radio<T: CaseIterable & Equatable>(_ current: T, title: (T) -> String, set: @escaping (T) -> Void) -> [NSMenuItem] {
    T.allCases.map { c in ActionItem(title(c), on: c == current) { set(c) } }
}

func appName(_ bundleID: String) -> String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}

func openPrivacySettings(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
}

/// The menu bar icon: a mouse, a keyboard and a headset side by side.
/// It is a template image, so macOS colours it for light and dark menu bars.
func statusIcon() -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
    let parts = ["computermouse", "keyboard", "headphones"].compactMap {
        NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }
    let gap: CGFloat = 3, height: CGFloat = 18
    let width = ceil(parts.reduce(0) { $0 + $1.size.width } + gap * CGFloat(max(parts.count - 1, 0)))
    let icon = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
        var x: CGFloat = 0
        for p in parts {
            p.draw(in: NSRect(x: x, y: ((height - p.size.height) / 2).rounded(), width: p.size.width, height: p.size.height))
            x += p.size.width + gap
        }
        return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "WinTab"
    return icon
}

@MainActor
final class MenuController: NSObject, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()

    override init() {
        super.init()
        statusItem.button?.image = statusIcon()
        statusItem.button?.toolTip = "WinTab"
        statusItem.autosaveName = "WinTab"
        statusItem.behavior = [] // cannot be dragged off the menu bar by accident
        menu.delegate = self
        statusItem.menu = menu

        // Track the frontmost app for "No smoothing in this app".
        let ws = NSWorkspace.shared
        frontAppID = ws.frontmostApplication?.bundleIdentifier
        updateFrontApp()
        ws.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let id = app?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
            frontAppID = id
            updateFrontApp()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        allItems().forEach(menu.addItem)
    }

    private func allItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        // Permission warnings
        if !AXIsProcessTrusted() {
            items.append(ActionItem("⚠️ Allow Accessibility to turn on WinTab…") { openPrivacySettings("Privacy_Accessibility") })
        }
        if Previews.shared.blocked {
            items.append(ActionItem("⚠️ Allow Screen Recording for window previews…") { openPrivacySettings("Privacy_ScreenCapture") })
        }
        if !items.isEmpty { items.append(.separator()) }

        // Windows
        items.append(.sectionHeader(title: "Windows"))
        items.append(ActionItem("Windows-style Cmd+Tab", on: Settings.cmdTab) {
            Settings.cmdTab.toggle()
            applyCmdTabSetting()
        })
        items.append(ActionItem("Snap layouts (drag to top of screen)", on: Settings.snapLayouts) { Settings.snapLayouts.toggle() })
        items.append(ActionItem("Snap Assist (fill the other spots)", on: Settings.snapAssist) { Settings.snapAssist.toggle() })

        // Headset
        items.append(.separator())
        items.append(.sectionHeader(title: "Headset"))
        items.append(ActionItem("Switch audio with headset", on: Settings.headsetSwitch) { Settings.headsetSwitch.toggle() })
        if Settings.headsetSwitch {
            let status = dongle == nil ? "Dongle not connected" : headsetOn == true ? "Headset is on" : "Headset is off"
            items.append(infoItem("    \(status)"))
        }

        // Mouse wheel
        items.append(.separator())
        items.append(.sectionHeader(title: "Mouse wheel"))
        items.append(ActionItem("Reverse vertical scrolling", on: Settings.reverseVertical) { Settings.reverseVertical.toggle() })
        items.append(ActionItem("Reverse horizontal scrolling", on: Settings.reverseHorizontal) { Settings.reverseHorizontal.toggle() })
        items.append(ActionItem("Smooth vertical scrolling", on: Settings.smoothVertical) { Settings.smoothVertical.toggle() })
        items.append(ActionItem("Smooth horizontal scrolling", on: Settings.smoothHorizontal) { Settings.smoothHorizontal.toggle() })

        // Hold keys
        items.append(.separator())
        items.append(.sectionHeader(title: "Hold while scrolling"))
        items.append(ActionItem("⌥ Option: scroll faster", on: Settings.holdFast) { Settings.holdFast.toggle() })
        items.append(ActionItem("⇧ Shift: scroll sideways", on: Settings.holdSideways) { Settings.holdSideways.toggle() })
        items.append(ActionItem("⌘ Command: no smoothing", on: Settings.holdNoSmooth) { Settings.holdNoSmooth.toggle() })

        // More
        items.append(.separator())
        items.append(submenu("More", moreItems()))
        items.append(.separator())
        items.append(ActionItem("Quit WinTab (starts again at login)") { NSApp.terminate(nil) })
        return items
    }

    private func moreItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        items.append(submenu("Cmd+Tab", [
            ActionItem("Show minimised windows", on: Settings.showMinimised) { Settings.showMinimised.toggle() },
            ActionItem("Show snapped windows as one group", on: Settings.snapGroups) { Settings.snapGroups.toggle() },
        ]))

        items.append(.separator())
        items.append(submenu("Smoothness", radio(Settings.smoothness, title: { $0.title }) { Settings.smoothness = $0 }))
        items.append(submenu("Scroll distance", radio(Settings.distance, title: { $0.title }) { Settings.distance = $0 }))
        items.append(submenu("Option key speed", radio(Settings.fastSpeed, title: { $0.title }) { Settings.fastSpeed = $0 }))
        items.append(ActionItem("Act like a trackpad (bounce at edges)", on: Settings.simulateTrackpad) { Settings.simulateTrackpad.toggle() })

        items.append(.separator())
        items.append(submenu("Mouse buttons", [
            submenu("Middle button", radio(Settings.buttonMiddle, title: { $0.title }) { Settings.buttonMiddle = $0 }),
            submenu("Button 4 (side, back)", radio(Settings.button4, title: { $0.title }) { Settings.button4 = $0 }),
            submenu("Button 5 (side, front)", radio(Settings.button5, title: { $0.title }) { Settings.button5 = $0 }),
        ]))

        var appItems: [NSMenuItem] = []
        if let id = frontAppID {
            let off = Settings.noSmoothApps.contains(id)
            appItems.append(ActionItem("No smoothing in \(appName(id))", on: off) {
                if off { Settings.noSmoothApps.removeAll { $0 == id } } else { Settings.noSmoothApps.append(id) }
            })
        }
        let others = Settings.noSmoothApps.filter { $0 != frontAppID }
        if !others.isEmpty {
            appItems.append(.separator())
            appItems.append(infoItem("Click an app to turn smoothing on again:"))
            for id in others {
                appItems.append(ActionItem(appName(id), on: true) { Settings.noSmoothApps.removeAll { $0 == id } })
            }
        }
        items.append(submenu("Apps without smoothing", appItems))

        items.append(.separator())
        items.append(ActionItem("Show log") {
            NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/wintab.log"))
        })
        return items
    }
}
