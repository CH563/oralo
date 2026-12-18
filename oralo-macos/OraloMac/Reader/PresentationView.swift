import AppKit
import SwiftUI
import OraloServices

@MainActor private extension PresentationMode {
    var content: MacReaderContent {
        switch self {
        case .live(let session): .init(session: session)
        case .preview(let preview): .init(snapshot: preview.layout.snapshot, position: preview.position)
        }
    }

    var error: String? {
        switch self {
        case .live(let session): session.error
        case .preview(let preview): preview.player.error
        }
    }

    var busy: Bool {
        switch self {
        case .live(let session): session.busy
        case .preview(let preview): preview.player.state == .playing
        }
    }

    var playing: Bool {
        switch self {
        case .live(let session): session.recording || session.playing
        case .preview(let preview): preview.player.state == .playing
        }
    }

    var endTitle: String {
        switch self {
        case .live: MacCopy.text("结束演讲", "End presentation")
        case .preview: MacCopy.text("关闭试听", "Close")
        }
    }
}

struct PresentationView: View {
    let mode: PresentationMode
    let windows: PresentationWindows
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var controls = true
    @State private var settings = false
    @State private var overControls = false
    @State private var hideTask: Task<Void, Never>?
    var body: some View {
        ZStack {
            MacStyle.canvas(scheme).ignoresSafeArea()
            MacReader(content: mode.content, preferences: windows.preferences)
                .overlay(alignment: .top) { edge(.top, .bottom, height: 68) }
                .overlay(alignment: .bottom) { edge(.bottom, .top, height: controls ? 90 : 20) }
                .padding(.top, 28)
            VStack {
                PromptGlassGroup {
                    HStack(alignment: .top) {
                        PromptButton(title: mode.endTitle, symbol: "chevron.down", identifier: "reader-end", action: windows.finish)
                            .foregroundStyle(scheme == .dark ? Color.white : MacStyle.accent)
                            .oraloActionStyle().buttonBorderShape(.circle)
                        Spacer(minLength: 16)
                        status.padding(.horizontal, 16).padding(.vertical, 8)
                            .promptControlSurface()
                        Spacer(minLength: 16)
                        PromptButton(title: controls ? MacCopy.text("隐藏操作", "Hide controls") : MacCopy.text("显示操作", "Show controls"),
                            symbol: controls ? "eye.slash" : "eye", identifier: "reader-controls") {
                            hideTask?.cancel(); controls.toggle()
                        }
                        .foregroundStyle(scheme == .dark ? Color.white : MacStyle.accent)
                        .oraloActionStyle().buttonBorderShape(.circle)
                    }
                }
                Spacer()
                if let error = mode.error {
                    switch mode {
                    case .live(let session): SpeechErrorView(session: session, error: error)
                    case .preview: Text(error).foregroundStyle(.red).padding(12).promptControlSurface()
                    }
                }
                ReaderToolbar(mode: mode, windows: windows, settings: $settings)
                    .opacity(controls ? 1 : 0)
                    .allowsHitTesting(controls)
                    .accessibilityHidden(!controls)
                    .onHover { inside in overControls = inside; if !inside { scheduleHide() } }
            }.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 24)
        }
        .preferredColorScheme(windows.preferences.colorScheme)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: controls)
        .onContinuousHover { phase in if case .active = phase { reveal() } }
        .onAppear { scheduleHide() }
        .onChange(of: mode.busy) { reveal() }
        .onChange(of: settings) { reveal() }
        .onDisappear { hideTask?.cancel() }
    }

    // Overlay the scroll edges so showing the toolbar never shifts the reading line.
    private func edge(_ start: UnitPoint, _ end: UnitPoint, height: CGFloat) -> some View {
        let canvas = MacStyle.canvas(scheme)
        return LinearGradient(stops: [
            .init(color: canvas, location: 0),
            .init(color: canvas, location: reduceTransparency ? 0.99 : 0.44),
            .init(color: canvas.opacity(0), location: 1)
        ], startPoint: start, endPoint: end)
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var status: some View {
        switch mode {
        case .live(let session): PromptStatus(session: session)
        case .preview(let preview): PreviewStatus(preview: preview)
        }
    }

    private func reveal() { controls = true; scheduleHide() }
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if !overControls && !settings && !voiceOver && mode.error == nil && mode.playing { controls = false }
        }
    }
}

private struct PreviewStatus: View {
    let preview: ReadAloudPreview
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 8) {
            Label {
                Text(MacCopy.text("试听", "Read aloud"))
            } icon: {
                Image(systemName: "headphones").foregroundStyle(scheme == .dark ? Color.white : MacStyle.accent)
            }
            Text("\(preview.position.cueIndex + 1) / \(preview.layout.snapshot.cues.count)")
                .monospacedDigit().foregroundStyle(.secondary)
            if preview.player.state == .paused {
                Text(MacCopy.text("已暂停", "Paused")).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("read-aloud-status")
        .onChange(of: preview.player.highlight) { preview.updatePosition() }
        .onChange(of: preview.player.state) { preview.updatePosition() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            preview.player.pause()
        }
    }
}

private struct ReaderToolbar: View {
    let mode: PresentationMode
    let windows: PresentationWindows
    @Binding var settings: Bool
    var body: some View {
        PromptGlassGroup {
            HStack(spacing: 10) {
                switch mode {
                case .live(let session): liveControls(session)
                case .preview(let preview): PreviewControls(preview: preview)
                }
                HStack(spacing: 4) {
                    if case .live = mode {
                        PromptButton(title: MacCopy.text("悬浮提词", "Floating prompt"), symbol: "pip.enter", identifier: "show-floating", action: windows.showFloating)
                    }
                    PromptButton(title: MacCopy.text("切换全屏", "Toggle full screen"), symbol: "arrow.up.left.and.arrow.down.right", identifier: "reader-fullscreen", action: windows.toggleFullScreen)
                    PromptButton(title: MacCopy.text("阅读设置", "Reading settings"), symbol: "slider.horizontal.3", identifier: "reader-settings") { settings.toggle() }
                        .popover(isPresented: $settings) { ReadingSettings(preferences: windows.preferences, mode: mode) }
                }.buttonStyle(.borderless).padding(8).promptControlSurface()
            }.foregroundStyle(.primary)
        }
    }

    @ViewBuilder private func liveControls(_ session: MacSpeechSession) -> some View {
        HStack(spacing: 4) {
            PromptButton(title: MacCopy.text("上一句", "Back"), symbol: "backward.end", identifier: "reader-back") {
                session.select(index: session.currentIndex - 1, reason: .previous)
            }.disabled(session.currentIndex == 0).keyboardShortcut(.leftArrow, modifiers: [])
            PromptButton(title: session.busy ? MacCopy.text("暂停", "Pause") : MacCopy.text("继续", "Resume"),
                         symbol: session.busy ? "pause.fill" : "play.fill", identifier: "reader-toggle", action: session.toggle)
                .keyboardShortcut(.space, modifiers: [])
            PromptButton(title: MacCopy.text("下一句", "Next"), symbol: "forward.end", identifier: "reader-next") {
                session.select(index: session.currentIndex + 1, reason: .next)
            }.disabled(session.currentIndex + 1 == session.snapshot.cues.count).keyboardShortcut(.rightArrow, modifiers: [])
        }.buttonStyle(.borderless).padding(8).promptControlSurface()
        PromptButton(title: MacCopy.text("接稿", "Pick up"), symbol: "arrow.uturn.backward", identifier: "reader-pick-up", showsTitle: true, action: session.pickUp)
            .oraloActionStyle().controlSize(.large)
    }
}

private struct PreviewControls: View {
    let preview: ReadAloudPreview
    @Environment(\.colorScheme) private var scheme
    private var title: String {
        switch preview.player.state {
        case .playing: MacCopy.text("暂停", "Pause")
        case .paused: MacCopy.text("继续", "Continue")
        case .stopped, .finished: MacCopy.text("朗读整篇", "Read entire script")
        }
    }
    var body: some View {
        HStack(spacing: 4) {
            PromptButton(title: title, symbol: preview.player.state == .playing ? "pause.fill" : "play.fill",
                         identifier: preview.active ? "read-aloud-pause" : "read-aloud-whole", action: preview.toggle)
                .foregroundStyle(scheme == .dark ? Color.white : MacStyle.accent)
                .keyboardShortcut(.space, modifiers: [])
            if preview.active {
                PromptButton(title: MacCopy.text("停止", "Stop"), symbol: "stop.fill", identifier: "read-aloud-stop",
                             action: preview.player.stop)
            } else {
                if preview.selection.length > 0 {
                    PromptButton(title: MacCopy.text("朗读选区", "Read selection"), symbol: "selection.pin.in.out",
                                 identifier: "read-aloud-selection", showsTitle: true) {
                        preview.play(.selection(preview.selection))
                    }
                }
                if preview.selection.location > 0 && preview.selection.location < preview.document.text.utf16.count {
                    PromptButton(title: MacCopy.text("从光标处朗读", "Read from cursor"), symbol: "text.cursor",
                                 identifier: "read-aloud-cursor", showsTitle: true) {
                        preview.play(.fromCursor(preview.selection.location))
                    }
                }
            }
        }.buttonStyle(.borderless).padding(8).promptControlSurface()
    }
}

struct SpeechErrorView: View {
    let session: MacSpeechSession
    let error: String
    var body: some View {
        VStack(spacing: 8) {
            Text(error).font(.callout).textSelection(.enabled)
            if session.needsModel {
                Button(MacCopy.text("下载模型并继续", "Download model and resume")) { session.start(downloadModels: true) }
                    .oraloActionStyle()
            }
            Text(MacCopy.text("位置已保留，仍可手动选句。", "Your position is held. Manual selection remains available.")).font(.caption).foregroundStyle(.secondary)
        }.padding(14).frame(maxWidth: 600).background(.regularMaterial, in: .rect(cornerRadius: 16))
    }
}

private struct ReadingSettings: View {
    @Bindable var preferences: MacPreferences
    let mode: PresentationMode
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(MacCopy.text("阅读设置", "Reading settings")).font(.headline)
                Spacer()
                PromptButton(title: MacCopy.text("关闭阅读设置", "Close reading settings"), symbol: "xmark", identifier: "close-reading-settings") { dismiss() }
                    .buttonStyle(.borderless)
            }
            switch mode {
            case .live(let session): PromptModeControl(preferences: preferences, session: session)
            case .preview(let preview): PreviewVoiceOptions(preview: preview)
            }
            PromptSlider(title: MacCopy.text("字号", "Text size"), valueText: "\(Int(preferences.fontSize)) pt", value: $preferences.fontSize,
                         range: 24...72, step: 2, identifier: "reader-font-size")
            PromptSlider(title: MacCopy.text("行距", "Line spacing"), valueText: "\(Int(preferences.lineSpacing)) pt", value: $preferences.lineSpacing,
                         range: 0...24, step: 1, identifier: "reader-line-spacing")
            FloatingHighlightPicker(preferences: preferences)
            Divider()
            PromptAppearanceControls(preferences: preferences)
            if case .live(let session) = mode {
                Divider()
                Toggle(MacCopy.text("兼容识别模式", "Compatibility recognition"), isOn: Binding(get: { session.compatibility }, set: {
                    preferences.compatibility = $0
                    session.compatibility = $0
                })).disabled(session.busy).accessibilityIdentifier("compatibility-recognition")
                    .help(MacCopy.text("暂停后可切换识别模式", "Pause listening to change recognition mode"))
            }
        }.padding(20).frame(width: 340).tint(nil)
            .preferredColorScheme(preferences.colorScheme)
    }
}

private struct PreviewVoiceOptions: View {
    let preview: ReadAloudPreview
    var body: some View {
        @Bindable var player = preview.player
        VStack(alignment: .leading, spacing: 12) {
            Picker(MacCopy.text("声音", "Voice"), selection: $player.voiceID) {
                Text(MacCopy.text("系统默认", "System default")).tag("")
                ForEach(player.voices(localeID: preview.document.localeID), id: \.identifier) { voice in
                    Text(voice.name).tag(voice.identifier)
                }
            }
            .accessibilityIdentifier("read-aloud-voice")
            PromptSlider(title: MacCopy.text("朗读速度", "Reading speed"),
                         valueText: player.rate.formatted(.number.precision(.fractionLength(2))) + "×",
                         value: $player.rate, range: 0.5...1.5, step: 0.05, identifier: "read-aloud-speed")
        }
        .disabled(preview.active)
    }
}

struct PromptAppearanceControls: View {
    @Bindable var preferences: MacPreferences
    var body: some View {
        HStack {
            ThemePicker(preferences: preferences).fixedSize()
            Spacer(minLength: 8)
            Toggle(MacCopy.text("镜像", "Mirror"), isOn: $preferences.mirror).fixedSize()
                .accessibilityLabel(MacCopy.text("水平镜像", "Mirror text")).accessibilityIdentifier("mirror-text")
        }.controlSize(.small)
    }
}

struct ThemePicker: View {
    @Bindable var preferences: MacPreferences
    var body: some View {
        Picker(MacCopy.text("外观", "Appearance"), selection: $preferences.theme) {
            Text(MacCopy.text("跟随系统", "System")).tag(MacPreferences.Theme.system)
            Text(MacCopy.text("浅色", "Light")).tag(MacPreferences.Theme.light)
            Text(MacCopy.text("深色", "Dark")).tag(MacPreferences.Theme.dark)
        }.accessibilityIdentifier("theme-picker")
    }
}
