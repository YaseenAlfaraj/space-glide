import SwiftUI
import ServiceManagement
import GlideCore

/// Things the Settings window asks the app to do.
struct SettingsActions {
    let requestPermission: () -> Void
    let revealApp: () -> Void
}

struct SettingsView: View {
    @Bindable var settings: GlideSettings
    let status: GlideStatus
    let actions: SettingsActions

    var body: some View {
        TabView {
            Tab("Swipe", systemImage: "hand.draw") { SwipeTab(settings: settings) }
            Tab("Curve", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { CurveTab(settings: settings) }
            Tab("Mouse", systemImage: "computermouse") { MouseTab(settings: settings, status: status) }
            Tab("Keyboard", systemImage: "keyboard") { KeyboardTab(settings: settings, status: status) }
            Tab("Status", systemImage: "gauge.with.needle") { StatusTab(settings: settings, status: status, actions: actions) }
        }
        .frame(width: 540, height: 560)
    }
}

// MARK: Swipe

private enum Finish: Hashable { case curve, smooth, quick, short, release }

private struct SwipeTab: View {
    @Bindable var settings: GlideSettings

    private var finish: Binding<Finish> {
        Binding {
            switch settings.mode {
            case GlideSettings.appleMode: .curve
            case GlideSettings.smoothFinish: .smooth
            case GlideSettings.quickFinish: .quick
            case GlideSettings.shortFinish: .short
            case 1...: .release
            default: .curve
            }
        } set: { choice in
            switch choice {
            case .curve: settings.mode = GlideSettings.appleMode
            case .smooth: settings.mode = GlideSettings.smoothFinish
            case .quick: settings.mode = GlideSettings.quickFinish
            case .short: settings.mode = GlideSettings.shortFinish
            case .release: if settings.mode <= 0 { settings.mode = 150 }
            }
        }
    }

    private var duration: Binding<Double> {
        Binding { Double(settings.durationMS) } set: { settings.durationMS = Int(($0 / 10).rounded()) * 10 }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Speed up Space switching", isOn: $settings.enabled)
            } footer: {
                Text("When off, macOS handles every swipe as usual.")
            }

            Section("Finish") {
                Picker("Finish", selection: finish) {
                    Text("Your curve").tag(Finish.curve)
                    Text("Smooth (280 ms)").tag(Finish.smooth)
                    Text("Quick (220 ms)").tag(Finish.quick)
                    Text("Short (145 ms)").tag(Finish.short)
                    Text("Faster macOS release").tag(Finish.release)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text(caption(for: finish.wrappedValue))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .disabled(!settings.enabled)

            if finish.wrappedValue == .release {
                Section {
                    Picker("Release speed", selection: $settings.mode) {
                        ForEach(GlideSettings.releaseSpeeds, id: \.self) { Text("\($0)").tag($0) }
                    }
                }
                .disabled(!settings.enabled)
            } else {
                Section("Timing") {
                    if finish.wrappedValue == .curve {
                        LabeledContent("Duration") {
                            HStack {
                                Slider(value: duration, in: 180...900, step: 10)
                                Text("\(settings.durationMS) ms")
                                    .monospacedDigit()
                                    .frame(width: 60, alignment: .trailing)
                            }
                        }
                    }
                    Toggle(isOn: $settings.matchSwipeSpeed) {
                        Text("Match swipe speed")
                        Text("Fast flicks land up to 45% sooner with a sharper start. Slow swipes ease away and land up to 35% later.")
                    }
                }
                .disabled(!settings.enabled)
            }
        }
        .formStyle(.grouped)
    }

    private func caption(for finish: Finish) -> String {
        switch finish {
        case .curve: "Finishes along the curve from the Curve tab, in the time you set below."
        case .smooth, .quick, .short: "Finishes in a fixed time, starting at your finger's speed."
        case .release: "Doesn't animate. Tells macOS your fingers moved faster, so its own finish is quicker."
        }
    }
}

// MARK: Curve

private struct CurveTab: View {
    @Bindable var settings: GlideSettings
    @State private var playToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CurveEditor(shape: $settings.shape, curve: $settings.curve, milliseconds: settings.durationMS,
                        graphHeight: 250, playToken: $playToken)

            if settings.mode != GlideSettings.appleMode {
                HStack {
                    Image(systemName: "info.circle")
                    Text("The curve is used when Finish is set to Your curve.")
                    Spacer()
                    Button("Use My Curve") { settings.mode = GlideSettings.appleMode }
                }
                .font(.callout)
            }

            Spacer(minLength: 0)

            HStack {
                Button("Restore Apple-style") { settings.shape = .apple }
                Spacer()
                Button("Preview") { playToken += 1 }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

/// Shape picker, graph and handle sliders for one curve.
private struct CurveEditor: View {
    @Binding var shape: CurveShape
    @Binding var curve: Bezier
    let milliseconds: Int
    let graphHeight: CGFloat
    @Binding var playToken: Int

    private var shown: Bezier { shape.bezier(curve) ?? curve }

    private func axis(_ index: Int) -> Binding<Double> {
        Binding {
            shown.values[index]
        } set: { value in
            var values = shown.values
            values[index] = value
            curve = Bezier(values)
            shape = .custom
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Curve shape", selection: $shape) {
                ForEach(CurveShape.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            CurveGraphView(apple: shape == .apple, controls: shown, milliseconds: milliseconds, playToken: playToken) {
                curve = $0
                shape = .custom
            }
            .frame(height: graphHeight)

            Text(shape == .apple
                 ? "Apple-style copies macOS's own spring and adapts to each swipe. Pick Custom to shape it yourself."
                 : "Drag the blue handle for the start and the orange one for the landing. Across is time, up is progress.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if shape != .apple {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        handleSlider("Start time", 0, .blue)
                        handleSlider("End time", 2, .orange)
                    }
                    GridRow {
                        handleSlider("Start progress", 1, .blue)
                        handleSlider("End progress", 3, .orange)
                    }
                }
            }
        }
        .onChange(of: shape) { playToken += 1 }
    }

    private func handleSlider(_ title: String, _ index: Int, _ tint: Color) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(tint)
                .frame(width: 100, alignment: .leading)
            Slider(value: axis(index), in: 0...1) { editing in
                if !editing { playToken += 1 }
            }
            .accessibilityLabel(title)
            Text(String(format: "%.2f", axis(index).wrappedValue))
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }
}

/// The interactive AppKit graph inside SwiftUI.
private struct CurveGraphView: NSViewRepresentable {
    let apple: Bool
    let controls: Bezier
    let milliseconds: Int
    let playToken: Int
    let changed: (Bezier) -> Void

    final class Coordinator { var lastToken = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> CurveGraph { CurveGraph(frame: .zero) }

    func updateNSView(_ graph: CurveGraph, context: Context) {
        graph.changed = changed
        graph.apple = apple
        graph.controls = controls
        graph.milliseconds = milliseconds
        graph.needsDisplay = true
        if context.coordinator.lastToken != playToken {
            context.coordinator.lastToken = playToken
            graph.play()
        }
    }
}

// MARK: Mouse

private struct MouseTab: View {
    @Bindable var settings: GlideSettings
    let status: GlideStatus
    private static let buttons = [("Right button", 1), ("Middle button", 2), ("Back button", 3), ("Forward button", 4)]

    var body: some View {
        Form {
            Section {
                Picker("Switch Spaces with the mouse", selection: $settings.mouseMode) {
                    ForEach(MouseMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
            } footer: {
                if settings.mouseMode == .click {
                    Text("Back goes to the next Space, Forward to the previous one.")
                }
            }

            if settings.mouseMode == .drag {
                Section {
                    Picker("Hold", selection: $settings.dragButton) {
                        ForEach(Self.buttons, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    LabeledContent("Start after") {
                        HStack {
                            Slider(value: $settings.dragDistance, in: 5...150, step: 5)
                            Text("\(Int(settings.dragDistance)) px")
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                    LabeledContent("Drag for one Space") {
                        HStack {
                            Slider(value: $settings.dragPerSpace, in: 150...1200, step: 50)
                            Text("\(Int(settings.dragPerSpace)) px")
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                } header: {
                    Text("Hold and drag")
                } footer: {
                    Text("Works like four fingers on the trackpad: the Space follows the mouse both ways while you hold, so you can peek and change your mind. Let go moving forward to finish on your curve, moving back to return. Let go still and it goes on past halfway. Drag left for the next Space. A press without a drag still clicks normally.")
                }
            }

            if settings.mouseMode != .off {
                Section {
                    Toggle("Swap directions", isOn: $settings.swapMouse)
                    if status.hasSwipeModel {
                        Label("Ready. Space Glide has learned your swipe.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Swipe the trackpad once so Space Glide can learn your swipe.", systemImage: "hand.draw")
                            .foregroundStyle(.orange)
                    }
                } footer: {
                    Text("If another app, like LinearMouse, also switches Spaces with the same button, turn that off there.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Keyboard

private struct KeyboardTab: View {
    @Bindable var settings: GlideSettings
    let status: GlideStatus
    @State private var playToken = 0

    private var shortcutDuration: Binding<Double> {
        Binding { Double(settings.shortcutDurationMS) } set: { settings.shortcutDurationMS = Int($0) }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Previous Space") { ShortcutField(shortcut: $settings.previousShortcut, settings: settings) }
                LabeledContent("Next Space") { ShortcutField(shortcut: $settings.nextShortcut, settings: settings) }
            } footer: {
                Text("Click a field, then press any key combination. Esc cancels. The switch happens on the display under the pointer. Press again to add Spaces, or the other shortcut to go back.")
            }
            Section {
                Picker("Curve", selection: $settings.shortcutOwnCurve) {
                    Text("Same as swiping").tag(false)
                    Text("Its own").tag(true)
                }
                .pickerStyle(.segmented)
                if settings.shortcutOwnCurve {
                    LabeledContent("Duration") {
                        HStack {
                            Slider(value: shortcutDuration, in: 120...900, step: 10) { editing in
                                if !editing { playToken += 1 }
                            }
                            Text("\(settings.shortcutDurationMS) ms")
                                .monospacedDigit()
                                .frame(width: 60, alignment: .trailing)
                        }
                    }
                    CurveEditor(shape: $settings.shortcutShape, curve: $settings.shortcutCurve,
                                milliseconds: settings.shortcutDurationMS, graphHeight: 200, playToken: $playToken)
                    HStack {
                        Spacer()
                        Button("Preview") { playToken += 1 }
                    }
                }
            } header: {
                Text("Animation")
            } footer: {
                Text(settings.shortcutOwnCurve
                     ? "Shortcuts finish along this curve in exactly this time. Swipes keep the Swipe and Curve tab settings."
                     : "Shortcuts use the Swipe and Curve tab settings, timed like a quick flick.")
            }
            if settings.hasShortcuts {
                Section {
                    if !status.hasSwipeModel {
                        Label("Swipe the trackpad once so Space Glide can learn your swipe.", systemImage: "hand.draw")
                            .foregroundStyle(.orange)
                    }
                } footer: {
                    Text("If macOS already uses the same keys (such as ⌃← and ⌃→ for Mission Control), turn them off in System Settings → Keyboard → Keyboard Shortcuts → Mission Control.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Click, then press a key combination to set it.
private struct ShortcutField: View {
    @Binding var shortcut: KeyShortcut?
    let settings: GlideSettings
    @State private var monitor: Any?

    private var recording: Bool { monitor != nil }

    var body: some View {
        HStack(spacing: 6) {
            Button(recording ? "Press keys…" : shortcut?.title ?? "Record Shortcut") {
                recording ? stop() : start()
            }
            .frame(minWidth: 130)
            if shortcut != nil && !recording {
                Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear shortcut")
                    .accessibilityLabel("Clear shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        settings.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = UInt64(event.modifierFlags.rawValue) & KeyShortcut.relevant
            if event.keyCode != 53 || flags != 0 {
                let code = Int(event.keyCode)
                let key = KeyShortcut.keyNames[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
                shortcut = KeyShortcut(keyCode: code, modifiers: flags, key: key)
            }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        settings.isRecordingShortcut = false
    }
}

// MARK: Status

private struct StatusTab: View {
    @Bindable var settings: GlideSettings
    let status: GlideStatus
    let actions: SettingsActions
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private func ms(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "—" }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Circle()
                        .fill(status.connected ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    Text(status.connection)
                    Spacer()
                    if !status.connected && settings.enabled {
                        Button("Open Accessibility Settings") { actions.requestPermission() }
                    }
                }
            }

            Section("Last Space change") {
                LabeledContent("With Space Glide", value: ms(status.boostedTime))
                LabeledContent("macOS on its own", value: ms(status.normalTime))
                LabeledContent("Swipes seen", value: "\(status.releases)")
                LabeledContent("Sped up", value: "\(status.spedUp)")
            }

            Section {
                Toggle("Open at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            openAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError {
                    Text(loginError).font(.callout).foregroundStyle(.red)
                }
                LabeledContent("Version", value: AppInfo.version)
                Button("Show App in Finder") { actions.revealApp() }
            }
        }
        .formStyle(.grouped)
    }
}
