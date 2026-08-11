import SwiftUI
import AppKit

/// The settings UI: a single window with grouped sections. Intentionally spare —
/// this is a personal tool, so it exposes exactly the knobs worth changing.
///   • General    — show-preview toggle, summon + delete-item keybindings
///   • Appearance — a uniform UI scale for the picker
struct SettingsView: View {
    let prefs: Preferences
    let onHotKeyChange: (KeyCombo) -> Void
    let onRetentionChange: (Int) -> Void

    @State private var showPreview: Bool
    @State private var launchAtLogin: Bool
    @State private var combo: KeyCombo
    @State private var recording = false
    @State private var deleteCombo: KeyCombo
    @State private var recordingDelete = false
    @State private var uiScale: Double
    @State private var fileMode: FileCaptureMode
    @State private var retentionDays: Int
    @State private var wrapPreset: WrapPreset
    @State private var wrapPrefix: String
    @State private var wrapSuffix: String
    private var recorderMonitor = RecorderMonitor()
    private var deleteRecorderMonitor = RecorderMonitor()

    init(prefs: Preferences,
         onHotKeyChange: @escaping (KeyCombo) -> Void,
         onRetentionChange: @escaping (Int) -> Void) {
        self.prefs = prefs
        self.onHotKeyChange = onHotKeyChange
        self.onRetentionChange = onRetentionChange
        _showPreview = State(initialValue: prefs.showPreview)
        // The login-item registration itself is the source of truth, so the toggle
        // reflects the system's actual state rather than a possibly-stale pref.
        _launchAtLogin = State(initialValue: LaunchAtLogin.isEnabled)
        _combo = State(initialValue: prefs.hotKeyCombo)
        _deleteCombo = State(initialValue: prefs.deleteItemHotKey)
        _uiScale = State(initialValue: prefs.uiScale)
        _fileMode = State(initialValue: prefs.fileCaptureMode)
        _retentionDays = State(initialValue: prefs.retentionDays)
        let pfx = prefs.wrapPrefix, sfx = prefs.wrapSuffix
        _wrapPrefix = State(initialValue: pfx)
        _wrapSuffix = State(initialValue: sfx)
        _wrapPreset = State(initialValue: WrapPreset.matching(prefix: pfx, suffix: sfx))
    }

    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Show preview") {
                    Toggle("", isOn: $showPreview)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: showPreview) { prefs.showPreview = $0 }
                }
                LabeledContent("Launch at login") {
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: launchAtLogin) { enabled in
                            LaunchAtLogin.set(enabled)
                            prefs.launchAtLogin = enabled
                            // Re-read the actual status: registration can silently
                            // fail (unsigned build, MDM policy), so don't leave the
                            // switch showing a state the system didn't accept.
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                }
                LabeledContent("Keybinding") {
                    Button(recording ? "Press keys…" : combo.display) {
                        toggleRecording()
                    }
                    .frame(minWidth: 110)
                }
                LabeledContent("Delete item") {
                    Button(recordingDelete ? "Press keys…" : deleteCombo.display) {
                        toggleDeleteRecording()
                    }
                    .frame(minWidth: 110)
                }
            }

            Section("Clipboard") {
                Picker("When you copy a file", selection: $fileMode) {
                    Text("Keep the file").tag(FileCaptureMode.keepFile)
                    Text("Keep its path").tag(FileCaptureMode.keepPath)
                    Text("Ignore").tag(FileCaptureMode.ignore)
                }
                .onChange(of: fileMode) { prefs.fileCaptureMode = $0 }

                Picker("Keep history for", selection: $retentionDays) {
                    Text("Forever").tag(0)
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                .onChange(of: retentionDays) { onRetentionChange($0) }

                Picker("Wrap ⌘⏎ paste in", selection: $wrapPreset) {
                    ForEach(WrapPreset.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: wrapPreset) { preset in
                    // A concrete preset sets both sides; "Custom" leaves the fields
                    // for the user to fill in below.
                    if let pair = preset.pair {
                        wrapPrefix = pair.0
                        wrapSuffix = pair.1
                        prefs.wrapPrefix = pair.0
                        prefs.wrapSuffix = pair.1
                    }
                }
                if wrapPreset == .custom {
                    LabeledContent("Around text") {
                        HStack(spacing: 6) {
                            TextField("start", text: $wrapPrefix)
                                .frame(width: 56)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: wrapPrefix) { prefs.wrapPrefix = $0 }
                            Text("text").foregroundStyle(.secondary)
                            TextField("end", text: $wrapSuffix)
                                .frame(width: 56)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: wrapSuffix) { prefs.wrapSuffix = $0 }
                        }
                    }
                }
            }

            Section("Appearance") {
                LabeledContent("UI scale") {
                    HStack(spacing: 10) {
                        Slider(value: $uiScale,
                               in: Preferences.uiScaleRange,
                               step: 0.05)
                            .frame(width: 160)
                            .onChange(of: uiScale) { prefs.uiScale = $0 }
                        Text("\(Int((uiScale * 100).rounded()))%")
                            .font(.system(.body, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                scalePreview
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Live scale preview

    /// The design-size width and viewport height of the sample. The sample lays
    /// out at `previewBaseWidth`, is scaled by `uiScale`, then clipped to a fixed
    /// viewport so the Settings window never has to grow — the rows just render
    /// larger/smaller in place, exactly as the picker will.
    private static let previewBaseWidth: CGFloat = 300
    private static let previewViewportH: CGFloat = 96

    private var scalePreview: some View {
        let s = CGFloat(uiScale)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Preview")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                PickerRow(text: "Q3 roadmap — meeting notes", meta: "clipboard", active: true)
                PickerRow(text: "https://example.com/design/specs", active: false)
            }
            .frame(width: Self.previewBaseWidth, alignment: .topLeading)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: Self.previewBaseWidth, height: Self.previewViewportH, alignment: .topLeading)
            .clipped()
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.neutral500.opacity(0.4), lineWidth: 1)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func toggleRecording() {
        if recording {
            recorderMonitor.stop()
            recording = false
            return
        }
        recording = true
        recorderMonitor.start { captured in
            recording = false
            recorderMonitor.stop()
            if let captured {
                combo = captured
                prefs.hotKeyCombo = captured
                onHotKeyChange(captured)
            }
        }
    }

    private func toggleDeleteRecording() {
        if recordingDelete {
            deleteRecorderMonitor.stop()
            recordingDelete = false
            return
        }
        recordingDelete = true
        deleteRecorderMonitor.start { captured in
            recordingDelete = false
            deleteRecorderMonitor.stop()
            guard let captured else { return }
            // ⌘⌫ (and every Backspace-key combo) is reserved for editing the search,
            // so it can't be re-bound to delete — the exact trap this setting fixes.
            if captured.isReservedForSearch {
                NoticePresenter.shared.show("⌘⌫ clears the search and ⌫ edits it — pick a different key for Delete.")
                return
            }
            deleteCombo = captured
            prefs.deleteItemHotKey = captured
            // Read live by the picker from Preferences — no re-registration needed.
        }
    }
}

/// The preset surrounds offered for ⌘⏎ wrap-paste, plus a custom escape hatch.
/// Stored as a `(prefix, suffix)` pair in Preferences; the picker maps to/from
/// these presets, falling back to `.custom` for any pair it doesn't recognise.
enum WrapPreset: String, CaseIterable, Identifiable {
    case none, double, single, backtick, paren, bracket, brace, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none:     return "None"
        case .double:   return "Double quotes  \"…\""
        case .single:   return "Single quotes  '…'"
        case .backtick: return "Backticks  `…`"
        case .paren:    return "Parentheses  (…)"
        case .bracket:  return "Brackets  […]"
        case .brace:    return "Braces  {…}"
        case .custom:   return "Custom…"
        }
    }

    /// The open/close pair, or nil for `.custom` (which keeps the user's fields).
    var pair: (String, String)? {
        switch self {
        case .none:     return ("", "")
        case .double:   return ("\"", "\"")
        case .single:   return ("'", "'")
        case .backtick: return ("`", "`")
        case .paren:    return ("(", ")")
        case .bracket:  return ("[", "]")
        case .brace:    return ("{", "}")
        case .custom:   return nil
        }
    }

    /// The preset whose pair matches the stored strings, else `.custom`.
    static func matching(prefix: String, suffix: String) -> WrapPreset {
        for preset in allCases where preset != .custom {
            if let pair = preset.pair, pair.0 == prefix, pair.1 == suffix { return preset }
        }
        return .custom
    }
}

/// Captures a single key combo via a local event monitor while recording.
private final class RecorderMonitor {
    private var monitor: Any?
    func start(_ completion: @escaping (KeyCombo?) -> Void) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == UInt16(53) { completion(nil); return nil } // Escape cancels
            completion(KeyCombo.from(event: event))
            return nil
        }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }
}
