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

    enum Page: String, CaseIterable {
        case swipe = "Swipe", curve = "Curve", mouse = "Mouse", keyboard = "Keyboard", status = "Status"

        var symbol: String {
            switch self {
            case .swipe: "hand.draw.fill"
            case .curve: "point.topleft.down.to.point.bottomright.curvepath"
            case .mouse: "computermouse.fill"
            case .keyboard: "keyboard"
            case .status: "gauge.with.needle"
            }
        }

        var detail: String {
            switch self {
            case .swipe: "Choose how your swipe lands."
            case .curve: "Shape the journey between Spaces."
            case .mouse: "Switch Spaces with a click or a drag."
            case .keyboard: "Jump between Spaces with your own shortcuts."
            case .status: "Check your connection and last landing."
            }
        }
    }

    @State var page = Page.swipe

    var body: some View {
        VStack(spacing: 0) {
            FlightBanner(title: page.rawValue, detail: page.detail)
            HStack(spacing: 4) {
                ForEach(Page.allCases, id: \.self) { destination in
                    Button {
                        page = destination
                    } label: {
                        Label(destination.rawValue, systemImage: destination.symbol)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ChoiceStyle(selected: page == destination))
                    .accessibilityAddTraits(page == destination ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            Group {
                switch page {
                case .swipe: SwipeTab(settings: settings)
                case .curve: CurveTab(settings: settings)
                case .mouse: MouseTab(settings: settings, status: status)
                case .keyboard: KeyboardTab(settings: settings, status: status)
                case .status: StatusTab(settings: settings, status: status, actions: actions)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .fontDesign(.rounded)
        .tint(.indigo)
        .frame(width: 650, height: 636)
    }
}

private struct ChoiceStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color.white : .primary)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? Color(red: 0.31, green: 0.28, blue: 0.77)
                          : Color.primary.opacity(hovered && enabled ? 0.10 : 0.04))
            }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.5)
            .onHover { hovered = $0 }
    }
}

// MARK: Swipe

@MainActor private enum Finish: String, CaseIterable {
    case curve = "Your curve", smooth = "Smooth", quick = "Quick", short = "Short", release = "macOS"

    var symbol: String {
        switch self {
        case .curve: "point.topleft.down.to.point.bottomright.curvepath"
        case .smooth: "wind"
        case .quick: "hare.fill"
        case .short: "bolt.fill"
        case .release: "speedometer"
        }
    }

    func timing(_ duration: Int) -> String {
        switch self {
        case .curve: "\(duration) ms"
        case .smooth: "\(-GlideSettings.smoothFinish) ms"
        case .quick: "\(-GlideSettings.quickFinish) ms"
        case .short: "\(-GlideSettings.shortFinish) ms"
        case .release: "Faster release"
        }
    }
}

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

    /// The minimum speed as a percentage of a normal swipe.
    private var minimumSpeed: Binding<Double> {
        Binding { (settings.minimumSpeed / AdaptiveTiming.referenceSpeed * 100).rounded() }
            set: { settings.minimumSpeed = $0 / 100 * AdaptiveTiming.referenceSpeed }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.enabled) {
                    Text("Speed up Space switching").fontWeight(.semibold)
                    Text(settings.enabled ? "Space Glide takes over when you lift your fingers." : "macOS handles every swipe.")
                }
                Toggle("Show Space indicator while switching", isOn: $settings.showSpaceIndicator)
            }

            Section {
                HStack(spacing: 7) {
                    ForEach(Finish.allCases, id: \.self) { choice in
                        Button {
                            finish.wrappedValue = choice
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: choice.symbol)
                                    .font(.system(size: 18, weight: .medium))
                                    .frame(height: 24)
                                Text(choice.rawValue).fontWeight(.semibold)
                                Text(choice.timing(settings.durationMS)).font(.callout).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity, minHeight: 82)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ChoiceStyle(selected: finish.wrappedValue == choice))
                        .accessibilityAddTraits(finish.wrappedValue == choice ? .isSelected : [])
                    }
                }
            } header: { Text("Finish") } footer: {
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
                        Text("Fast flicks land up to 45% sooner. Slow swipes take up to 35% longer.")
                    }
                    LabeledContent {
                        HStack {
                            Slider(value: minimumSpeed, in: 0...100, step: 5)
                            Text(minimumSpeed.wrappedValue == 0 ? "Off" : "\(Int(minimumSpeed.wrappedValue))%")
                                .monospacedDigit()
                                .frame(width: 60, alignment: .trailing)
                        }
                    } label: {
                        Text("Minimum speed")
                        Text("Slower swipes start their landing at this speed, as a share of a normal swipe.")
                    }
                }
                .disabled(!settings.enabled)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }

    private func caption(for finish: Finish) -> String {
        switch finish {
        case .curve: "Edit the shape in Curve and set the duration below."
        case .smooth, .quick, .short: "Starts at your finger’s speed and eases to a stop."
        case .release: "macOS finishes the swipe using a higher release speed."
        }
    }
}

// MARK: Curve

private struct CurveTab: View {
    @Bindable var settings: GlideSettings
    @State private var playToken = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                CurveEditor(shape: $settings.shape, curve: $settings.curve, milliseconds: settings.durationMS,
                            graphHeight: 216, playToken: $playToken)

                if settings.mode != GlideSettings.appleMode {
                    HStack {
                        Image(systemName: "info.circle")
                        Text("The curve is used when Finish is set to Your curve.")
                        Spacer()
                        Button("Use My Curve") { settings.mode = GlideSettings.appleMode }
                    }
                    .font(.callout)
                }

                HStack {
                    Button("Restore Apple-style") { settings.shape = .apple }
                    Spacer()
                    Button("Preview", systemImage: "play.fill") { playToken += 1 }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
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
            HStack {
                Picker("Curve shape", selection: $shape) {
                    ForEach(CurveShape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Spacer()
                Text("\(milliseconds) ms")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            CurveGraphView(apple: shape == .apple, controls: shown, milliseconds: milliseconds, playToken: playToken) {
                curve = $0
                shape = .custom
            }
            .frame(height: graphHeight)

            Text(shape == .apple
                 ? "Apple-style copies macOS's own spring and adapts to each swipe. Pick Custom to shape it yourself."
                 : "Drag the cyan handle for the start and the orange one for the landing. Across is time, up is progress.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if shape != .apple {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        handleSlider("Start time", 0, .cyan)
                        handleSlider("End time", 2, .orange)
                    }
                    GridRow {
                        handleSlider("Start progress", 1, .cyan)
                        handleSlider("End progress", 3, .orange)
                    }
                }
            }
        }
        .onChange(of: shape) {
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { playToken += 1 }
        }
    }

    private func handleSlider(_ title: String, _ index: Int, _ tint: Color) -> some View {
        HStack {
            Text(title)
                .frame(width: 100, alignment: .leading)
            Slider(value: axis(index), in: 0...1) { editing in
                if !editing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { playToken += 1 }
            }
            .tint(tint)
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
                HStack(spacing: 8) {
                    ForEach(MouseMode.allCases) { mode in
                        Button {
                            settings.mouseMode = mode
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: mode == .off ? "power" : mode == .click ? "computermouse.fill" : "arrow.left.and.right")
                                    .font(.title2)
                                Text(mode.title).fontWeight(.medium)
                            }
                            .frame(maxWidth: .infinity, minHeight: 70)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ChoiceStyle(selected: settings.mouseMode == mode))
                        .accessibilityAddTraits(settings.mouseMode == mode ? .isSelected : [])
                    }
                }
            } header: {
                Text("Switch Spaces with the mouse")
            } footer: {
                switch settings.mouseMode {
                case .off: Text("Your mouse buttons keep their usual actions.")
                case .click: Text(settings.swapMouse ? "Forward goes to the next Space, Back to the previous one." : "Back goes to the next Space, Forward to the previous one.")
                case .drag: Text(settings.swapMouse ? "Drag right for the next Space." : "Drag left for the next Space.")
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
                    Text("Drag to peek. Release while moving forward to switch or pull back to return. If you stop first, crossing halfway decides. A press without a drag still clicks.")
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
                    }
                } footer: {
                    Text("If another app, like LinearMouse, also switches Spaces with the same button, turn that off there.")
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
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
                LabeledContent {
                    ShortcutField(shortcut: $settings.previousShortcut, settings: settings)
                } label: { Label("Previous Space", systemImage: "arrow.left.square.fill") }
                LabeledContent {
                    ShortcutField(shortcut: $settings.nextShortcut, settings: settings)
                } label: { Label("Next Space", systemImage: "arrow.right.square.fill") }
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
                                if !editing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { playToken += 1 }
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
                        Button("Preview", systemImage: "play.fill") { playToken += 1 }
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
                    }
                } footer: {
                    Text("If macOS already uses the same keys (such as ⌃← and ⌃→ for Mission Control), turn them off in System Settings → Keyboard → Keyboard Shortcuts → Mission Control.")
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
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
            .controlSize(.large)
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

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
            Text(title).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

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
                HStack {
                    metric("Space Glide", ms(status.boostedTime))
                    Divider()
                    metric("macOS alone", ms(status.normalTime))
                    Divider()
                    metric("Swipes seen", "\(status.releases)")
                    Divider()
                    metric("Sped up", "\(status.spedUp)")
                }
                .padding(.vertical, 8)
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
        .toggleStyle(.switch)
    }
}
