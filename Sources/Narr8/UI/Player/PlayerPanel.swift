import SwiftUI
import AppKit

struct PlaybackMark: View {
    let level: Double
    let playing: Bool
    var loading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Keep the original silhouette while showing the speech level inside it.
        Narr8Logo()
            .environment(\.colorScheme, .dark)
            .mask {
                if reduceMotion || !(playing || loading) {
                    Color.white
                } else if loading {
                    Color.white.phaseAnimator([false, true]) { content, bright in
                        content.opacity(bright ? 1 : 0.5)
                    } animation: { _ in .easeInOut(duration: 0.7) }
                } else {
                    GeometryReader { geometry in
                        Color.white.opacity(0.55).overlay(alignment: .bottom) {
                            Color.white.frame(height: geometry.size.height * min(1, max(0, level)))
                                .animation(.linear(duration: 0.08), value: level)
                        }
                    }
                }
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
    }
}

struct SeekBar: View {
    let progress: Double
    let seek: (Double) -> Void
    @State private var draft: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let filled = width * min(1, max(0, draft ?? progress))
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.34)).frame(height: 3)
                Capsule().frame(width: filled, height: 3)
                Circle().frame(width: 8, height: 8).offset(x: filled - 4)
                    .opacity(hovering || draft != nil ? 1 : 0)
            }
            .frame(height: 3)
            .frame(height: geometry.size.height)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { draft = min(1, max(0, $0.location.x / width)) }
                .onEnded {
                    seek(min(1, max(0, $0.location.x / width)))
                    draft = nil
                })
        }
        .frame(height: 13)
        .accessibilityElement()
        .accessibilityLabel("Reading position")
        .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            seek(min(1, max(0, progress + (direction == .increment ? 0.05 : -0.05))))
        }
    }
}

/// Rendering and playback share the same space. Seeking is only available
/// after the recording has finished rendering.
struct PlaybackTrack: View {
    let model: ReaderModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            if model.state.busy {
                renderBar
                    .accessibilityHidden(true)
                Text(model.playbackStatus)
                    .fixedSize()
                    .accessibilityLabel("Preparing reading")
                    .accessibilityValue(model.playbackStatus)
            } else {
                SeekBar(progress: model.progress, seek: model.seek)
                    .disabled(model.document == nil || model.state.busy)
                if !model.durationLabel.isEmpty, model.document != nil {
                    Text(model.durationLabel)
                        .fixedSize()
                        .opacity(0.85)
                        .accessibilityLabel("Total duration")
                        .accessibilityValue(model.durationLabel)
                }
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .frame(height: 13)
    }

    private var renderBar: some View {
        let fraction = min(1, max(0, model.renderProgress))
        return GeometryReader { geometry in
            let width = geometry.size.width
            let filled = width * fraction
            ZStack(alignment: .leading) {
                Capsule().opacity(0.19)
                Capsule().frame(width: filled)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: fraction)
                // Keep the completed fraction truthful. A pulse on the remaining
                // track signals activity even when there is only one section.
                if !reduceMotion, fraction < 1 {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                        let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        let remaining = width - filled
                        Capsule().opacity(0.65).frame(width: remaining * 0.25)
                            .offset(x: filled + phase * remaining * 0.75)
                    }
                }
            }
        }
        .frame(height: 4)
    }
}

extension Double {
    var speedLabel: String { formatted(.number.precision(.fractionLength(0...2))) + "×" }
}

private final class PlayerHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor @Observable
final class PlayerPanel {
    private let model: ReaderModel
    static let expandedWidth: CGFloat = 402
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: PlayerPanel.expandedWidth, height: 68),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var collapseTask: Task<Void, Never>?
    private var hovering = false
    private var menuTracking = false
    private(set) var expanded = true
    var speedOpen = false { didSet { resize() } }

    init(model: ReaderModel) {
        self.model = model
        panel.title = "Narr8 Player"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.acceptsMouseMovedEvents = true
        let host = PlayerHost(rootView: MiniPlayer(model: model, player: self))
        host.sizingOptions = []
        panel.contentView = host
        center()
    }

    func center() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: (frame.midX - panel.frame.width / 2).rounded(), y: frame.minY + 24))
    }

    func show(_ visible: Bool) {
        if visible {
            if !model.overlayVisible {
                expanded = true
                speedOpen = false
                center()
            }
            panel.orderFrontRegardless()
            scheduleCollapse()
        } else {
            collapseTask?.cancel()
            hovering = false
            panel.orderOut(nil)
        }
        model.overlayVisible = visible
    }

    func hover(_ inside: Bool) {
        hovering = inside
        collapseTask?.cancel()
        if inside { expand() } else { scheduleCollapse() }
    }

    // Moving into the native dropdown leaves the panel's hover area. Keep
    // the controls in place while the menu is tracking the pointer.
    func trackMenu(_ tracking: Bool) {
        if tracking {
            guard expanded, panel.isVisible else { return }
            menuTracking = true
            collapseTask?.cancel()
        } else if menuTracking {
            menuTracking = false
            hover(panel.frame.contains(NSEvent.mouseLocation))
        }
    }

    func expand() {
        collapseTask?.cancel()
        expanded = true
        resize()
    }

    func refresh() {
        if keepExpanded { expand(); return }
        if !model.settings.compact { expand() }
        resize()
        scheduleCollapse()
    }

    private var keepExpanded: Bool {
        if case .failed = model.state { return true }
        return model.state.busy
    }

    func move(_ delta: CGSize, start: CGPoint) {
        panel.setFrameOrigin(CGPoint(x: start.x + delta.width, y: start.y - delta.height))
    }

    var origin: CGPoint { panel.frame.origin }

    private func scheduleCollapse() {
        collapseTask?.cancel()
        guard model.settings.compact, !hovering, !menuTracking, !keepExpanded else { return }
        collapseTask = Task {
            try? await Task.sleep(for: .milliseconds(1700))
            guard !Task.isCancelled, !hovering, !menuTracking, !keepExpanded else { return }
            expanded = false
            speedOpen = false
        }
    }

    private func resize() {
        let previous = panel.frame
        let height: CGFloat
        if case .failed = model.state { height = 149 }
        else { height = speedOpen ? 106 : 68 }
        let size = expanded ? CGSize(width: Self.expandedWidth, height: height) : CGSize(width: 76, height: 40)
        var frame = CGRect(origin: CGPoint(x: (previous.midX - size.width / 2).rounded(), y: previous.minY), size: size)
        if let bounds = panel.screen?.visibleFrame {
            frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
            frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }
}

private struct MiniPlayer: View {
    @Bindable var model: ReaderModel
    let player: PlayerPanel
    @State private var dragStart: CGPoint?
    @State private var initialMouse: CGPoint?
    private var failed: Bool {
        if case .failed = model.state { return true }
        return false
    }
    private var playSymbol: String {
        switch model.state {
        case .playing: "pause.fill"
        case .finished: "arrow.counterclockwise"
        case .capture, .focus, .loading: "stop.fill"
        default: "play.fill"
        }
    }

    var body: some View {
        Group {
            if player.expanded {
                VStack(spacing: 0) {
                    if case let .failed(message) = model.state {
                        Button {
                            if model.speechError && model.currentProvider == .chatGPT {
                                model.open(.voices)
                            } else if message.contains("Accessibility") || message.contains("Screen") || message.contains("access") {
                                model.settingsTab = 1
                                model.open(.settings)
                            } else {
                                model.connectionTab = model.settings.focus != .off ? 0 : 1
                                model.open(.accounts)
                            }
                        } label: {
                            Text(message).font(.system(size: 12, weight: .medium)).lineLimit(4)
                                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 80)
                    } else if player.speedOpen {
                        HStack {
                            Text("0.5×")
                            Slider(value: $model.settings.speed, in: 0.5...2, step: 0.05)
                                .tint(.white).accessibilityLabel("Reading speed")
                            Text("2×")
                        }
                        .font(.system(size: 11, weight: .medium)).frame(height: 38)
                    }
                    controls
                    PlaybackTrack(model: model).padding(.horizontal, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 3)
            } else {
                Button { model.togglePlayback() } label: {
                    mark.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Capsule())
                }
                .accessibilityLabel(playAction)
                .accessibilityValue(model.playbackStatus)
                .help(playAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.036), in: RoundedRectangle(cornerRadius: player.expanded ? 25 : 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: player.expanded ? 25 : 20, style: .continuous)
            .strokeBorder(.white.opacity(0.12)))
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onHover(perform: player.hover)
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            player.trackMenu(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            player.trackMenu(false)
        }
        .onChange(of: model.state) { _, _ in player.refresh() }
        .onChange(of: model.settings.compact) { _, _ in player.refresh() }
    }

    private var mark: some View {
        PlaybackMark(level: model.meter, playing: model.state == .playing, loading: model.state.busy)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            mark.frame(width: 40, height: 38)
                .contentShape(Rectangle())
                .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                    if dragStart == nil {
                        dragStart = player.origin
                        initialMouse = NSEvent.mouseLocation
                    }
                    guard let initialMouse, let dragStart else { return }
                    let pointer = NSEvent.mouseLocation
                    player.move(CGSize(width: pointer.x - initialMouse.x, height: initialMouse.y - pointer.y), start: dragStart)
                }.onEnded { _ in dragStart = nil })
                .help("Drag to move")
            Spacer()
            readingControl
            Spacer()
            highlightControl
            Spacer()
            Button(action: model.state.busy ? model.stop : model.togglePlayback) {
                Image(systemName: playSymbol).font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.black).frame(width: 32, height: 32).background(.white, in: Circle())
            }
            .help(playAction)
            .accessibilityLabel(playAction)
            Spacer()
            Button { player.speedOpen.toggle() } label: {
                Text(model.settings.speed.speedLabel).monospacedDigit()
                    .font(.system(size: 13, weight: .semibold)).frame(width: 45, height: 28)
            }
            .help(player.speedOpen ? "Hide speed slider" : "Adjust speed")
            .accessibilityLabel("Reading speed")
            .accessibilityValue(model.settings.speed.speedLabel)
            .disabled(failed)
            Spacer()
            if !model.state.busy && (model.state.active || model.document != nil) {
                icon("stop.fill", "Stop and clear", action: model.stop)
            } else {
                icon("gearshape", "Open settings") { model.open(.settings) }
            }
            Spacer()
            icon("xmark", "Hide player") { player.show(false) }
        }
        .frame(height: 38)
    }

    private var playAction: String {
        switch model.state {
        case .loading: "Cancel rendering"
        case .capture, .focus: "Cancel"
        case .playing: "Pause"
        case .paused: "Resume"
        case .finished: "Replay"
        default: model.settings.readingMode.action
        }
    }

    private var readingControl: some View {
        let mode = model.settings.readingMode
        return HStack(spacing: 0) {
            Button(action: model.readScreen) {
                Image(systemName: mode.symbol).font(.system(size: 14, weight: .semibold))
                    .frame(width: 33, height: 29).contentShape(Rectangle())
            }.help(mode.action).accessibilityLabel(mode.action)
            Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 13)
            Menu {
                ReadingModePicker(mode: $model.settings.readingMode)
                    .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Text(mode.compactTitle).font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
                .padding(.horizontal, 10)
                .frame(height: 29)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Reading mode · " + mode.rawValue)
            .accessibilityLabel("Reading mode")
            .accessibilityValue(mode.rawValue)
        }
        .background(.white.opacity(0.12), in: Capsule())
    }

    private var highlightControl: some View {
        let enabled = model.settings.highlight
        return Button { model.settings.highlight.toggle() } label: {
            Image(systemName: "highlighter")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(enabled ? Color.black : Color.white)
                .frame(width: 28, height: 28)
                .background(enabled ? Color.mint : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .help(enabled ? "Turn off text highlighting" : "Turn on text highlighting")
        .accessibilityRepresentation {
            Toggle("Highlight text", isOn: $model.settings.highlight)
        }
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .frame(width: 26, height: 28).contentShape(Rectangle())
        }.help(label).accessibilityLabel(label)
    }
}
