// The classic look of the settings panel: the standard macOS grouped forms in a popover.
// The "Classic look" switch at the bottom of the dark dashboard (ui.swift) opens this look, and
// the same switch here goes back. Both looks use the same settings, UIModel and bind().

import AppKit
import SwiftUI

struct ClassicRootView: View {
    @ObservedObject var m = UIModel.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases) { t in
                    Button { m.tab = t } label: {
                        VStack(spacing: 3) {
                            Image(systemName: t.symbol).font(.system(size: 17, weight: .medium)).frame(height: 22)
                            Text(t.title).font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(m.tab == t ? Color.accentColor.opacity(0.18) : .clear))
                        .foregroundStyle(m.tab == t ? Color.accentColor : .primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ClassicWarnings()
            Divider()

            Group {
                switch m.tab {
                case .keyboard: ClassicKeyboardTab()
                case .mouse: ClassicMouseTab()
                case .headset: ClassicHeadsetTab()
                case .display: ClassicDisplayTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            HStack {
                Button("Show log") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/deskhelper.log"))
                }
                Spacer()
                Toggle("Classic look", isOn: Binding(get: { true }, set: { MenuController.shared?.setClassic($0) }))
                    .toggleStyle(.switch).controlSize(.mini)
                    .help("Turn off to use the dark dashboard look")
                Button("Quit DeskHelper") { NSApp.terminate(nil) }
                    .help("Stops DeskHelper until your next login")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 440, height: 640)
    }
}

struct ClassicWarnings: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !AXIsProcessTrusted() {
                Button("⚠️ Allow Accessibility to turn on DeskHelper…") { openPrivacySettings("Privacy_Accessibility") }
            }
            if Previews.shared.blocked {
                Button("⚠️ Allow Screen Recording for previews, PiP and FPS…") { openPrivacySettings("Privacy_ScreenCapture") }
            }
        }
        .buttonStyle(.link)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }
}

/// A picker for a CaseIterable setting.
struct ClassicEnumPicker<T: CaseIterable & Hashable>: View where T.AllCases: RandomAccessCollection {
    let label: String
    let get: () -> T
    let set: (T) -> Void
    let title: (T) -> String
    var body: some View {
        Picker(label, selection: bind(get, set)) {
            ForEach(Array(T.allCases), id: \.self) { Text(title($0)).tag($0) }
        }
    }
}

struct ClassicNote: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

// MARK: - Keyboard

struct ClassicKeyboardTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        Form {
            Section("Cmd+Tab") {
                Toggle("Windows-style Cmd+Tab with previews", isOn: bind({ Settings.cmdTab }, { Settings.cmdTab = $0; applyCmdTabSetting() }))
                Toggle("Show minimised windows", isOn: bind({ Settings.showMinimised }, { Settings.showMinimised = $0 }))
                Toggle("Show snapped windows as one group", isOn: bind({ Settings.snapGroups }, { Settings.snapGroups = $0 }))
            }
            Section("Brightness and volume keys") {
                Toggle("Brightness keys change the display under the pointer", isOn: bind({ Settings.brightnessKeys }, { Settings.brightnessKeys = $0 }))
                Toggle("Brightness keys change all displays together", isOn: bind({ Settings.brightnessKeysAll }, { Settings.brightnessKeysAll = $0 }))
                    .disabled(!Settings.brightnessKeys)
                Toggle("Volume keys change monitor speakers (DDC)", isOn: bind({ Settings.volumeKeys }, { Settings.volumeKeys = $0 }))
                Toggle("Show the on-screen display", isOn: bind({ Settings.showOSD }, { Settings.showOSD = $0 }))
                ClassicNote("Hold ⇧⌥ for small steps. The built-in display keeps the normal macOS brightness keys. Volume keys only go to a monitor when it is the sound output and macOS can't change its volume.")
            }
            Section("Shortcuts") {
                Toggle("⌃⌥⌘F shows or hides the FPS overlay", isOn: bind({ Settings.fpsHotkey }, { Settings.fpsHotkey = $0 }))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Mouse

struct ClassicMouseTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        Form {
            Section("Mouse wheel") {
                Toggle("Reverse vertical scrolling", isOn: bind({ Settings.reverseVertical }, { Settings.reverseVertical = $0 }))
                Toggle("Reverse horizontal scrolling", isOn: bind({ Settings.reverseHorizontal }, { Settings.reverseHorizontal = $0 }))
                Toggle("Smooth vertical scrolling", isOn: bind({ Settings.smoothVertical }, { Settings.smoothVertical = $0 }))
                Toggle("Smooth horizontal scrolling", isOn: bind({ Settings.smoothHorizontal }, { Settings.smoothHorizontal = $0 }))
                ClassicEnumPicker(label: "Smoothness", get: { Settings.smoothness }, set: { Settings.smoothness = $0 }, title: { $0.title })
                ClassicEnumPicker(label: "Scroll distance", get: { Settings.distance }, set: { Settings.distance = $0 }, title: { $0.title })
                Toggle("Act like a trackpad (bounce at edges)", isOn: bind({ Settings.simulateTrackpad }, { Settings.simulateTrackpad = $0 }))
            }
            Section("Hold while scrolling") {
                Toggle("⌥ Option: scroll faster", isOn: bind({ Settings.holdFast }, { Settings.holdFast = $0 }))
                ClassicEnumPicker(label: "Option key speed", get: { Settings.fastSpeed }, set: { Settings.fastSpeed = $0 }, title: { $0.title })
                    .disabled(!Settings.holdFast)
                Toggle("⇧ Shift: scroll sideways", isOn: bind({ Settings.holdSideways }, { Settings.holdSideways = $0 }))
                Toggle("⌘ Command: no smoothing", isOn: bind({ Settings.holdNoSmooth }, { Settings.holdNoSmooth = $0 }))
            }
            Section("Mouse buttons") {
                ClassicEnumPicker(label: "Middle button", get: { Settings.buttonMiddle }, set: { Settings.buttonMiddle = $0 }, title: { $0.title })
                ClassicEnumPicker(label: "Button 4 (side, back)", get: { Settings.button4 }, set: { Settings.button4 = $0 }, title: { $0.title })
                ClassicEnumPicker(label: "Button 5 (side, front)", get: { Settings.button5 }, set: { Settings.button5 = $0 }, title: { $0.title })
            }
            Section("Apps without smoothing") {
                if let id = frontAppID {
                    Toggle("No smoothing in \(appName(id))", isOn: bind({ Settings.noSmoothApps.contains(id) }, { on in
                        if on { Settings.noSmoothApps.append(id) } else { Settings.noSmoothApps.removeAll { $0 == id } }
                    }))
                }
                ForEach(Settings.noSmoothApps.filter { $0 != frontAppID }, id: \.self) { id in
                    HStack {
                        Text(appName(id))
                        Spacer()
                        Button("Remove") { Settings.noSmoothApps.removeAll { $0 == id }; m.bump() }.buttonStyle(.borderless)
                    }
                }
            }
            Section("Snap layouts") {
                Toggle("Snap layouts (drag a window to the top of the screen)", isOn: bind({ Settings.snapLayouts }, { Settings.snapLayouts = $0 }))
                Toggle("Snap Assist (fill the other spots)", isOn: bind({ Settings.snapAssist }, { Settings.snapAssist = $0 }))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Headset

struct ClassicHeadsetTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        Form {
            Section("SteelSeries Arctis Nova 5") {
                Toggle("Switch sound to the headset when it turns on", isOn: bind({ Settings.headsetSwitch }, { Settings.headsetSwitch = $0 }))
                LabeledContent("Status", value: dongle == nil ? "Dongle not connected" : headsetOn == true ? "Headset is on" : "Headset is off")
                LabeledContent("Sound output", value: name(currentOutput()))
                ClassicNote("When the headset turns off, sound goes back to the Mac speakers, unless you picked another output yourself. The microphone is never changed.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Display

struct ClassicDisplayTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $m.page) {
                ForEach(DisplayPage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.top, 10)
            switch m.page {
            case .one: ClassicOneDisplayPage()
            case .all: ClassicAllDisplaysPage()
            case .virtual: ClassicVirtualPage()
            case .fps: ClassicFPSPage()
            }
        }
    }
}

struct ClassicOneDisplayPage: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let list = Displays.shared.list
        Form {
            Section {
                Picker("Display", selection: $m.selected) {
                    ForEach(list) { Text(displayLabel($0)).tag($0.id) }
                }
            }
            if let d = list.first(where: { $0.id == m.selected }) ?? list.first {
                ClassicBrightnessSection(d: d)
                if DDC.shared.available(d.id) { ClassicMonitorSection(d: d) }
                ClassicImageSection(d: d)
                ClassicResolutionSection(d: d)
                ClassicArrangementSection(d: d)
                ClassicAboutSection(d: d)
            }
        }
        .formStyle(.grouped)
    }
}

struct ClassicBrightnessSection: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let b = Brightness.shared
        Section("Brightness") {
            HStack {
                Image(systemName: "sun.min")
                Slider(value: bind({ b.level(d.id) }, { b.setLevel(d.id, $0) }), in: 0...1)
                Image(systemName: "sun.max.fill")
            }
            ClassicNote("Control: \(b.method(d.id).rawValue)\(Prefs[d.uuid].combined && b.method(d.id) != .software ? ", and software dimming at the bottom of the slider" : "")")
            if XDR.shared.supported(d.id) {
                LabeledContent("Extra brightness (XDR/HDR)") {
                    Slider(value: bind({ Prefs[d.uuid].xdrBoost }, { XDR.shared.set(d.id, $0) }), in: 0...1)
                }
                ClassicNote("Uses the display's HDR headroom for everything on screen. Uses more power.")
            }
            Toggle("Dim below the hardware minimum", isOn: bind({ Prefs[d.uuid].combined }, { v in Brightness.shared.update(d.id) { $0.combined = v } }))
                .disabled(b.method(d.id) == .software)
            Picker("Brightness control", selection: bind({ Prefs[d.uuid].control ?? .automatic }, { v in
                Brightness.shared.update(d.id) { $0.control = v == .automatic ? nil : v; $0.software = 1 }
            })) {
                ForEach(BrightnessControl.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if DDC.shared.isWriteOnly(d.id) {
                ClassicNote("This monitor takes DDC commands but does not report its values, so Automatic uses software brightness. Pick Hardware if the monitor obeys DDC.")
            }
            Picker("Software dimming", selection: bind({ Prefs[d.uuid].dimMethod }, { v in Brightness.shared.update(d.id) { $0.dimMethod = v } })) {
                ForEach(DimMethod.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if Settings.syncBrightness && !d.builtIn {
                Toggle("Follow the built-in display (brightness sync)", isOn: bind({ Prefs[d.uuid].syncBrightness }, { v in Brightness.shared.update(d.id) { $0.syncBrightness = v } }))
            }
        }
        .task(id: d.id) {
            DDC.shared.load(d.id, [.brightness, .contrast, .volume, .mute, .input, .redGain, .greenGain, .blueGain]) { MainActor.assumeIsolated { UIModel.shared.bump() } }
        }
    }
}

struct ClassicMonitorSection: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let ddc = DDC.shared
        Section("Monitor (DDC)") {
            LabeledContent("Contrast") {
                Slider(value: bind({ ddc.fraction(d.id, .contrast) ?? 0.5 }, { ddc.setFraction(d.id, .contrast, $0) }), in: 0...1)
            }
            LabeledContent("Volume") {
                HStack {
                    Slider(value: bind({ ddc.fraction(d.id, .volume) ?? 0.5 }, { ddc.setFraction(d.id, .volume, $0) }), in: 0...1)
                    Toggle("Mute", isOn: bind({ ddc.cached(d.id, .mute)?.current == 1 }, { ddc.set(d.id, .mute, $0 ? 1 : 2); DisplayVolume.muted[d.id] = $0 }))
                        .toggleStyle(.checkbox)
                }
            }
            let current = ddc.cached(d.id, .input).map { $0.current & 0xFF }
            let options = ddcInputs + (current.map { c in ddcInputs.contains { $0.value == c } ? [] : [("Input 0x" + String(c, radix: 16), c)] } ?? [])
            Picker("Input", selection: bind({ current ?? 0 }, { ddc.set(d.id, .input, $0) })) {
                if current == nil { Text("Unknown").tag(UInt16(0)) }
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
            }
            DisclosureGroup("Colour gains") {
                ForEach([("Red", VCP.redGain), ("Green", VCP.greenGain), ("Blue", VCP.blueGain)], id: \.0) { item in
                    LabeledContent(item.0) {
                        Slider(value: bind({ ddc.fraction(d.id, item.1) ?? 0.5 }, { ddc.setFraction(d.id, item.1, $0) }), in: 0...1)
                    }
                }
            }
            if ddc.isWriteOnly(d.id) {
                ClassicNote("This monitor takes DDC commands but does not report its values, so the sliders start from the last values DeskHelper set.")
            }
            ClassicNote("Some monitors don't answer every DDC command. A switch to another input can't be undone from here if that input has no signal.")
        }
    }
}

struct ClassicImageSection: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let p = Prefs[d.uuid]
        Section("Image (software)") {
            LabeledContent("Contrast") {
                Slider(value: bind({ Prefs[d.uuid].contrast }, { v in Brightness.shared.update(d.id) { $0.contrast = v } }), in: 0.5...1.5)
            }
            LabeledContent("Colour temperature") {
                HStack {
                    Text("Cool").font(.caption)
                    Slider(value: bind({ Prefs[d.uuid].temperature }, { v in Brightness.shared.update(d.id) { $0.temperature = v } }), in: -1...1)
                    Text("Warm").font(.caption)
                }
            }
            LabeledContent("Gamma") {
                Slider(value: bind({ Prefs[d.uuid].gamma }, { v in Brightness.shared.update(d.id) { $0.gamma = v } }), in: 0.5...2)
            }
            Picker("Colour profile", selection: bind({ Displays.shared.currentProfile(d.id) }, { if let u = $0 { Displays.shared.setProfile(d.id, u) } })) {
                if Displays.shared.currentProfile(d.id) == nil { Text("Unknown").tag(URL?.none) }
                ForEach(Displays.shared.profiles, id: \.url) { Text($0.name).tag(Optional($0.url)) }
            }
            if !p.neutral || p.software < 0.999 {
                Button("Reset image adjustments") {
                    Brightness.shared.update(d.id) { $0.contrast = 1; $0.temperature = 0; $0.gamma = 1; $0.software = 1 }
                    m.bump()
                }
            }
        }
    }
}

struct ClassicResolutionSection: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    @State private var sliderIndex: Double = -1

    var body: some View {
        let dm = Displays.shared
        let res = dm.resolutions(d.id)
        let curKey = d.current?.key ?? ""
        let curIndex = Double(res.firstIndex { $0.key == curKey } ?? 0)
        Section("Resolution") {
            Picker("Looks like", selection: bind({ curKey }, { k in if let r = res.first(where: { $0.key == k }) { dm.setMode(d.id, r) } })) {
                if !res.contains(where: { $0.key == curKey }) { Text(d.current?.title ?? "Unknown").tag(curKey) }
                ForEach(res, id: \.key) { Text($0.title).tag($0.key) }
            }
            if res.count > 1 {
                HStack {
                    Text("More space").font(.caption)
                    Slider(value: Binding(get: { sliderIndex < 0 ? curIndex : sliderIndex }, set: { sliderIndex = $0.rounded() }),
                           in: 0...Double(res.count - 1), step: 1) { editing in
                        if !editing, sliderIndex >= 0 {
                            let r = res[Int(sliderIndex)]
                            sliderIndex = -1
                            if r.key != curKey { dm.setMode(d.id, r) }
                        }
                    }
                    Text("Larger text").font(.caption)
                }
                if sliderIndex >= 0 { ClassicNote("Let go to use \(res[Int(sliderIndex)].title)") }
            }
            let rates = dm.refreshRates(d.id)
            if rates.count > 1 {
                Picker("Refresh rate", selection: bind({ Int((d.current?.refresh ?? 0) * 100) }, { v in
                    if let r = rates.first(where: { Int($0.refresh * 100) == v }) { dm.setMode(d.id, r) }
                })) {
                    ForEach(rates, id: \.refresh) { Text($0.refreshTitle).tag(Int($0.refresh * 100)) }
                }
            }
            if d.canRotate {
                Picker("Rotation", selection: bind({ d.rotation }, { dm.setRotation(d.id, $0) })) {
                    ForEach([0, 90, 180, 270], id: \.self) { Text($0 == 0 ? "Standard" : "\($0)°").tag($0) }
                }
            }
            if d.hasHDR {
                Toggle("High dynamic range (HDR)", isOn: bind({ d.hdrOn }, { dm.setHDR(d.id, $0) }))
            }
            if d.hasNotch {
                Toggle("Hide the notch", isOn: bind({ dm.notchHidden(d.id) }, { dm.setNotchHidden(d.id, $0) }))
            }
            if !d.builtIn && !d.virtual {
                Toggle("Flexible HiDPI scaling", isOn: bind({ VirtualDisplays.shared.hiDPISpec(for: d.uuid) != nil }, { VirtualDisplays.shared.setFlexibleHiDPI(d.id, $0) }))
                ClassicNote("Gives this monitor sharp HiDPI sizes through a virtual display that it mirrors. Turn it off to go back.")
            }
            Toggle("Keep this resolution and rotation", isOn: bind({ Prefs[d.uuid].protectMode != nil }, { dm.setProtect(d.id, $0) }))
            Toggle("Show all modes", isOn: bind({ Settings.showAllModes }, { Settings.showAllModes = $0 }))
        }
    }
}

struct ClassicArrangementSection: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let dm = Displays.shared
        let others = dm.list.filter { $0.id != d.id && $0.active }
        Section("Arrangement") {
            Button(d.main ? "This is the main display" : "Make this the main display") { dm.setMain(d.id) }
                .disabled(d.main || d.mirrorOf != nil)
            Picker("Mirror", selection: bind({ d.mirrorOf ?? 0 }, { dm.mirror(d.id, of: $0 == 0 ? nil : $0) })) {
                Text("Off (extended desktop)").tag(CGDirectDisplayID(0))
                ForEach(others.filter { $0.mirrorOf == nil }) { Text("Show a copy of \($0.name)").tag($0.id) }
            }
            Button("Open picture in picture") { PictureInPicture.shared.show(d.id) }
            Menu("Stream this display to…") {
                ForEach(others) { t in Button(t.name) { PictureInPicture.shared.startStream(from: d.id, to: t.id); m.bump() } }
            }
            ForEach(others.filter { PictureInPicture.shared.streamSource(to: $0.id) == d.id }) { t in
                Button("Stop streaming to \(t.name)") { PictureInPicture.shared.stopStream(to: t.id); m.bump() }
            }
            ForEach(dm.list.filter { PictureInPicture.shared.streamSource(to: d.id) == $0.id }) { s in
                Button("Stop showing \(s.name) here") { PictureInPicture.shared.stopStream(to: d.id); m.bump() }
            }
            if dm.canDisconnect {
                Button("Disconnect this display") { dm.setConnected(d.id, false) }
                    .disabled(dm.list.filter { $0.active && $0.mirrorOf == nil }.count < 2)
            }
        }
    }
}

struct ClassicAboutSection: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    @State private var name = ""
    var body: some View {
        Section("About") {
            HStack {
                TextField("Name", text: $name, prompt: Text(systemName(d.id)))
                    .onSubmit { saveName() }
                Button("Save") { saveName() }
            }
            DisclosureGroup("Display information") {
                ForEach(Displays.shared.details(d.id), id: \.0) { row in
                    LabeledContent(row.0) { Text(row.1).textSelection(.enabled) }
                }
                if DDC.shared.edid(d.id) != nil {
                    Button("Export EDID…") { Displays.shared.exportEDID(d.id) }
                }
            }
        }
        .onAppear { name = Prefs[d.uuid].name ?? "" }
        .onChange(of: d.id) { _, _ in name = Prefs[d.uuid].name ?? "" }
    }
    private func saveName() {
        Prefs[d.uuid].name = name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name
        Displays.shared.refresh()
    }
}

struct ClassicAllDisplaysPage: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let dm = Displays.shared
        Form {
            Section("Brightness") {
                Toggle("Sync brightness with the built-in display", isOn: bind({ Settings.syncBrightness }, { Settings.syncBrightness = $0; Brightness.shared.applySync() }))
                ClassicNote("External displays follow the built-in display's brightness, also when macOS changes it with the light sensor.")
                Button("Reset image adjustments on all displays") {
                    for d in dm.list { Brightness.shared.update(d.id) { $0.contrast = 1; $0.temperature = 0; $0.gamma = 1; $0.software = 1 } }
                    m.bump()
                }
            }
            Section("Connection and power") {
                Toggle("Keep displays awake", isOn: bind({ Settings.keepAwake }, { Settings.keepAwake = $0; dm.applyKeepAwake() }))
                if dm.canDisconnect {
                    Toggle("Turn off the built-in display while an external display is connected", isOn: bind({ Settings.autoDisconnectBuiltIn }, { Settings.autoDisconnectBuiltIn = $0; dm.applyAutoDisconnect() }))
                }
                ForEach(dm.disconnected.sorted { $0.key < $1.key }, id: \.key) { item in
                    HStack {
                        Text(item.value)
                        Spacer()
                        Button("Reconnect") { dm.setConnected(item.key, true) }
                    }
                }
                ClassicNote("Displays that DeskHelper disconnects come back when DeskHelper quits or the Mac restarts.")
            }
            Section("Displays") {
                ForEach(dm.list) { d in
                    HStack {
                        Text(displayLabel(d))
                        Spacer()
                        Text(verbatim: d.current.map { "\($0.width)×\($0.height) · \($0.refreshTitle)" } ?? "").foregroundStyle(.secondary)
                        Button("Open") { m.selected = d.id; m.page = .one }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ClassicVirtualPage: View {
    @ObservedObject var m = UIModel.shared
    @State private var preset = VirtualPreset.all[1]
    @State private var hiDPI = true
    @State private var refresh = 60.0
    @State private var name = ""

    var body: some View {
        let vd = VirtualDisplays.shared
        Form {
            Section("Virtual displays") {
                if vd.specs.isEmpty { ClassicNote("No virtual displays yet.") }
                ForEach(vd.specs) { s in
                    HStack {
                        Toggle(isOn: bind({ vd.isOn(s) }, { vd.setOn(s, $0) })) {
                            VStack(alignment: .leading) {
                                Text(s.name)
                                Text(verbatim: "\(s.width) × \(s.height)\(s.hiDPI ? " HiDPI" : "") · \(Int(s.refresh)) Hz\(s.mirrorFor != nil ? " · flexible HiDPI" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let id = vd.displayID(s) {
                            Button { PictureInPicture.shared.show(id) } label: { Image(systemName: "pip") }
                                .help("Open picture in picture")
                        }
                        Button { vd.remove(s); m.bump() } label: { Image(systemName: "trash") }
                            .help("Remove")
                    }
                    .buttonStyle(.borderless)
                }
            }
            Section("New virtual display") {
                TextField("Name", text: $name, prompt: Text("Virtual \(preset.name)"))
                Picker("Size", selection: $preset) {
                    ForEach(VirtualPreset.all, id: \.self) { Text(verbatim: "\($0.name) · \($0.width)×\($0.height)").tag($0) }
                }
                Toggle("HiDPI (sharp, Retina style)", isOn: $hiDPI)
                Picker("Refresh rate", selection: $refresh) {
                    ForEach([30.0, 60, 75, 120, 144], id: \.self) { Text("\(Int($0)) Hz").tag($0) }
                }
                Button("Create") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    vd.add(VirtualSpec(name: n.isEmpty ? "Virtual \(preset.name)" : n, width: preset.width, height: preset.height, hiDPI: hiDPI, refresh: refresh))
                    name = ""
                    m.bump()
                }
                ClassicNote("A virtual display acts like a real one: use it for screen sharing, a Mac without a monitor, or show it in picture in picture. It goes away while DeskHelper is not running.")
            }
        }
        .formStyle(.grouped)
    }
}

struct ClassicFPSPage: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let apply: () -> Void = { FPSOverlay.shared.apply() }
        Form {
            Section {
                Toggle("Show the FPS overlay", isOn: bind({ Settings.fpsOverlay }, { Settings.fpsOverlay = $0; apply() }))
                Picker("Display", selection: bind({ Settings.fpsDisplay }, { Settings.fpsDisplay = $0; apply() })) {
                    Text("Main display").tag("")
                    ForEach(Displays.shared.list) { Text($0.name).tag($0.uuid) }
                }
                ClassicEnumPicker(label: "Count frames from", get: { Settings.fpsSource }, set: { Settings.fpsSource = $0; FPSOverlay.shared.restartCounter() }, title: { $0.title })
                ClassicNote("Counts the new frames that the display really shows, from any app, game or virtual machine (Parallels, VMware, UTM). It can't go above the refresh rate. Needs Screen Recording permission.")
            }
            Section("Show") {
                Toggle("FPS", isOn: bind({ Settings.fpsShowFPS }, { Settings.fpsShowFPS = $0; apply() }))
                Toggle("Average FPS", isOn: bind({ Settings.fpsShowAverage }, { Settings.fpsShowAverage = $0; apply() }))
                Toggle("1% low FPS", isOn: bind({ Settings.fpsShowLows }, { Settings.fpsShowLows = $0; apply() }))
                Toggle("Frame time", isOn: bind({ Settings.fpsShowFrameTime }, { Settings.fpsShowFrameTime = $0; apply() }))
                Toggle("FPS graph", isOn: bind({ Settings.fpsShowGraph }, { Settings.fpsShowGraph = $0; apply() }))
                Toggle("Refresh rate", isOn: bind({ Settings.fpsShowRefresh }, { Settings.fpsShowRefresh = $0; apply() }))
                Toggle("CPU load", isOn: bind({ Settings.fpsShowCPU }, { Settings.fpsShowCPU = $0; apply() }))
                Toggle("GPU load", isOn: bind({ Settings.fpsShowGPU }, { Settings.fpsShowGPU = $0; apply() }))
                Toggle("GPU memory (VRAM)", isOn: bind({ Settings.fpsShowVRAM }, { Settings.fpsShowVRAM = $0; apply() }))
                Toggle("RAM", isOn: bind({ Settings.fpsShowRAM }, { Settings.fpsShowRAM = $0; apply() }))
                Button("Reset the average") { FPSOverlay.shared.resetAverage() }
            }
            Section("Look") {
                ClassicEnumPicker(label: "Position", get: { Settings.fpsPosition }, set: { Settings.fpsPosition = $0; apply() }, title: { $0.title })
                ClassicEnumPicker(label: "Text size", get: { Settings.fpsSize }, set: { Settings.fpsSize = $0; apply() }, title: { $0.title })
                LabeledContent("Background") {
                    Slider(value: bind({ Settings.fpsOpacity }, { Settings.fpsOpacity = $0; apply() }), in: 0...1)
                }
            }
        }
        .formStyle(.grouped)
    }
}
