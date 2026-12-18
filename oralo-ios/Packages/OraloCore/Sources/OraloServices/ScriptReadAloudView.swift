import OraloCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The platform supplies its presentation reader. Playback owns only the voice
/// and manuscript position, with no recognition session or speech matching.
public struct ScriptReadAloudView<Reader: View>: View {
    private let document: ScriptDocument
    private let selection: NSRange
    private let layout: ScriptReadAloudLayout
    private let canvas: Color
    private let beforePlaying: () -> Void
    private let reader: (ScriptSnapshot, ReadingCursor.Position) -> Reader
    @State private var player = ScriptReadAloud()
    @State private var position = ReadingCursor.Position(cueIndex: 0, characterCount: 0)
    @State private var showingVoiceOptions = false
    #if os(iOS)
    @State private var keepingAwake = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(document: ScriptDocument, selection: NSRange = NSRange(location: 0, length: 0),
                canvas: Color, beforePlaying: @escaping () -> Void = {},
                @ViewBuilder reader: @escaping (ScriptSnapshot, ReadingCursor.Position) -> Reader) {
        self.document = document
        self.selection = selection
        self.canvas = canvas
        self.beforePlaying = beforePlaying
        self.reader = reader
        layout = ScriptReadAloudLayout(document: document)
    }

    private var active: Bool { player.state == .playing || player.state == .paused }
    private var compact: Bool {
        #if os(iOS)
        verticalSizeClass == .compact || typeSize.isAccessibilitySize
        #else
        false
        #endif
    }
    private func t(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .module) }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if layout.snapshot.cues.isEmpty {
                    ContentUnavailableView(t("Read aloud"), systemImage: "doc.text",
                                           description: Text(t("Select text or place the cursor in the manuscript, then try again.")))
                } else {
                    reader(layout.snapshot, position)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .top) { fade }
                }
                // Keep the reader's viewport fixed when playback replaces the setup buttons.
                VStack(spacing: 10) {
                    if active { playbackControls } else { setupControls }
                }
                .frame(maxWidth: 680)
                .padding(.horizontal).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(canvas, ignoresSafeAreaEdges: .bottom)
                .background(alignment: .top) { fade.rotationEffect(.degrees(180)).offset(y: -32) }
                .animation(OraloMotion.transition(reduceMotion: reduceMotion), value: active)
            }
            .background(canvas.ignoresSafeArea())
            .navigationTitle(t("Read aloud"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Done"), systemImage: "xmark") { player.stop(); dismiss() }
                        .labelStyle(.iconOnly).help(t("Done"))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 560, idealHeight: 720)
        #endif
        .onChange(of: player.highlight) { _, range in
            // Separators, pauses and natural completion keep the current line in place.
            if let range, let next = layout.position(for: range) { position = next }
        }
        .onChange(of: player.state) { _, state in
            if state == .stopped { position = .init(cueIndex: 0, characterCount: 0) }
            keepScreenAwake(state == .playing && scenePhase == .active)
        }
        .onChange(of: document.text) { _, _ in reset() }
        .onChange(of: document.localeID) { _, _ in reset() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player.pause() }
            keepScreenAwake(phase == .active && player.state == .playing)
        }
        .onDisappear { player.stop(); keepScreenAwake(false) }
    }

    @ViewBuilder private var fade: some View {
        if !reduceTransparency {
            LinearGradient(colors: [canvas, canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 32).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func keepScreenAwake(_ playing: Bool) {
        #if os(iOS)
        if playing && !UIApplication.shared.isIdleTimerDisabled {
            UIApplication.shared.isIdleTimerDisabled = true
            keepingAwake = true
        } else if !playing && keepingAwake {
            UIApplication.shared.isIdleTimerDisabled = false
            keepingAwake = false
        }
        #endif
    }

    private var voiceOptions: some View {
        VStack(spacing: 10) {
            Picker(t("Voice"), selection: $player.voiceID) {
                Text(t("System default")).tag("")
                ForEach(player.voices(localeID: document.localeID), id: \.identifier) { voice in
                    Text(voice.name).tag(voice.identifier)
                }
            }
            HStack {
                Text(t("Speed"))
                Slider(value: $player.rate, in: 0.5...1.5, step: 0.05)
                    .accessibilityLabel(t("Reading speed"))
                Text(rateLabel).monospacedDigit()
            }
        }
    }

    @ViewBuilder private var setupControls: some View {
        if !compact { voiceOptions }
        HStack(spacing: 12) {
            if compact {
                Button(t("Voice"), systemImage: "slider.horizontal.3") { showingVoiceOptions = true }
                    .labelStyle(.iconOnly).buttonStyle(.bordered)
                    .popover(isPresented: $showingVoiceOptions) {
                        voiceOptions.padding().frame(idealWidth: 340).presentationCompactAdaptation(.popover)
                    }
            }
            ViewThatFits(in: .horizontal) {
                HStack { readEntire; otherScopes }
                VStack { readEntire; HStack { otherScopes } }
            }
            .disabled(layout.snapshot.cues.isEmpty)
        }
        .controlSize(.large)
        if let error = player.error { Text(error).foregroundStyle(.red) }
    }

    private var rateLabel: String { player.rate.formatted(.number.precision(.fractionLength(2))) + "×" }

    private var playbackControls: some View {
        HStack(spacing: 18) {
            transportButton(player.state == .paused ? t("Continue") : t("Pause"),
                            symbol: player.state == .paused ? "play.fill" : "pause.fill",
                            id: "read-aloud-pause") {
                if player.state == .paused { beforePlaying(); player.resume() } else { player.pause() }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityValue([player.actualVoiceName, rateLabel].compactMap { $0 }.joined(separator: ", "))
            transportButton(t("Stop"), symbol: "stop.fill", id: "read-aloud-stop") { player.stop() }
                .buttonStyle(.bordered)
        }
        .controlSize(.large)
    }

    private func transportButton(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(minWidth: 28, minHeight: 28)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(title).accessibilityIdentifier(id).help(title)
    }

    private var readEntire: some View {
        transportButton(t("Read entire script"), symbol: "play.fill", id: "read-aloud-whole") { play(.whole) }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder private var otherScopes: some View {
        if selection.length > 0 {
            Button(t("Read selection")) { play(.selection(selection)) }.accessibilityIdentifier("read-aloud-selection")
        }
        if selection.location > 0, selection.location < document.text.utf16.count {
            Button(t("Read from cursor")) { play(.fromCursor(selection.location)) }.accessibilityIdentifier("read-aloud-cursor")
        }
    }

    private func reset() {
        player.stop()
        position = .init(cueIndex: 0, characterCount: 0)
    }

    private func play(_ scope: ScriptReadAloudPlan.Scope) {
        beforePlaying()
        player.play(text: document.text, localeID: document.localeID, scope: scope)
    }
}
