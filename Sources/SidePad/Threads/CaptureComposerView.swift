import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CaptureDraft: ObservableObject {
    @Published var text = ""
}

/// The text remains a native multiline field. Window observation only changes its
/// focus appearance; it never activates the panel or changes auto-hide behavior.
@MainActor
struct CaptureComposerView: View {
    @Environment(\.workspaceFieldEditor) private var fieldEditor
    @ObservedObject var draft: CaptureDraft
    @ObservedObject var settings: AISettingsStore
    @ObservedObject var attachments: AttachmentStore
    let isLoading: Bool
    let hasPendingPlan: Bool
    let submit: () -> Void
    let cancel: () -> Void
    @Binding var requestFocus: Bool
    @FocusState private var focused: Bool
    @State private var isKeyWindow = false
    @State private var showFilePicker = false
    @State private var dropTargeted = false
    @State private var importError: String?

    private var highlighted: Bool { (focused && isKeyWindow) || dropTargeted }
    private var disabled: Bool { isLoading || attachments.isImporting || attachments.isCaptureActive }
    private var canSubmit: Bool {
        settings.canUseAICapture && !disabled && !hasPendingPlan && !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let importError {
                HStack(alignment: .top, spacing: 5) {
                    Text(displayMessage(importError)).font(PadStyle.secondary).foregroundStyle(PadStyle.error).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button { self.importError = nil } label: { Image(systemName: "xmark").font(PadStyle.metadata) }
                        .buttonStyle(.plain).accessibilityLabel(tr("Dismiss file import error"))
                }
            }
            if !attachments.pending.isEmpty { attachmentChips }
            HStack(alignment: .center, spacing: 5) {
                attachButton
                TextField(tr("Describe a task or update…"), text: $draft.text, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4).font(PadStyle.body)
                    .focused($focused).disabled(isLoading)
                    .padding(.horizontal, 4).padding(.vertical, 4)
                    .accessibilityLabel(tr("Add a task or update progress"))
                    .onExitCommand { focused = false }
                    .onKeyPress(.return, phases: [.down, .repeat]) { press in
                        handleReturn(press)
                    }
                    .onPasteCommand(of: [.fileURL, .image]) { _ in
                        guard !disabled && !hasPendingPlan else { return }
                        Task { _ = await attachments.pasteFromClipboard() }
                    }
                submitButton
            }
            .padding(.horizontal, 5).padding(.vertical, 5)
            .padField(focused: highlighted)
            .background(CaptureWindowObserver { isKeyWindow = $0 }.frame(width: 0, height: 0))
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: importDroppedFiles)
            if focused || !draft.text.isEmpty || isLoading || !settings.canUseAICapture {
                HStack(spacing: 6) {
                    providerMenu
                    Spacer(minLength: 0)
                    if isLoading { ProgressView().controlSize(.small) }
                    if !settings.canUseAICapture {
                        Button(tr("Set up AI"), action: openSettings).font(PadStyle.metadata).buttonStyle(.link)
                            .help(displayMessage(settings.captureAvailabilityMessage)).accessibilityLabel(displayMessage(settings.captureAvailabilityMessage))
                    }
                }
                .padding(.horizontal, 5)
            }
            if !attachments.pending.isEmpty {
                Text(tr("Extracted text is sent to the selected provider only when you submit."))
                    .font(PadStyle.metadata).foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: AttachmentStore.allowedContentTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls):
                importError = nil
                Task { await attachments.importFiles(urls) }
            case let .failure(error):
                let value = error as NSError
                if value.domain != NSCocoaErrorDomain || value.code != NSUserCancelledError {
                    importError = "Could not open the selected files: \(error.localizedDescription)"
                }
            }
        }
        .task(id: requestFocus) {
            guard requestFocus else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            focused = true
            requestFocus = false
        }
    }

    private var attachButton: some View {
        Menu {
            Button(tr("Attach Files…")) { showFilePicker = true }
            Button(tr("Paste File or Image")) { Task { _ = await attachments.pasteFromClipboard() } }
            Divider()
            Button(tr("Configure AI Providers…"), action: openSettings)
        } label: {
            Image(systemName: "paperclip").font(PadStyle.icon)
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 36, height: 36)
        .disabled(disabled || hasPendingPlan)
        .help(tr("Attach up to five files or images")).accessibilityLabel(tr("Attachments and capture options"))
    }

    @ViewBuilder private var submitButton: some View {
        if isLoading {
            Button(action: cancel) {
                Image(systemName: "stop.circle").font(.system(size: 21)).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(PadRowStyle()).help(tr("Cancel capture")).accessibilityLabel(tr("Cancel capture"))
        } else {
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 23))
                    .foregroundStyle(canSubmit ? Color.accentColor : Color.secondary.opacity(0.55))
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(PadRowStyle()).disabled(!canSubmit)
            .keyboardShortcut(focused ? KeyboardShortcut(.return, modifiers: .command) : nil)
            .help(tr("Review proposed changes (Command-Return)")).accessibilityLabel(tr("Review proposed changes"))
        }
    }

    private var providerMenu: some View {
        Menu {
            Button { selectProvider(.deepSeek) } label: {
                if settings.provider == .deepSeek { Label(deepSeekLabel, systemImage: "checkmark") }
                else { Text(deepSeekLabel) }
            }
            Button { selectProvider(.codexCLI) } label: {
                if settings.provider == .codexCLI { Label("Codex CLI", systemImage: "checkmark") }
                else { Text("Codex CLI") }
            }
            Divider()
            Button(tr("Configure Providers…"), action: openSettings)
        } label: {
            HStack(spacing: 4) {
                Text(providerLabel).font(PadStyle.secondary).lineLimit(1)
                Image(systemName: "chevron.down").font(PadStyle.metadata)
            }
            .foregroundStyle(.secondary).padding(.horizontal, 3).frame(height: 25)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(disabled || hasPendingPlan || settings.isTesting)
        .help(settings.provider == .deepSeek ? tr("DeepSeek model: {0}", settings.model) : tr("Choose an AI provider or configure it in Settings"))
        .accessibilityLabel(tr("AI model: {0}", providerLabel))
        .accessibilityValue(settings.provider == .deepSeek ? settings.model : tr(settings.provider.title))
    }

    private var deepSeekLabel: String {
        settings.model.localizedCaseInsensitiveContains("flash") ? "DeepSeek Flash" : "DeepSeek"
    }
    private var providerLabel: String {
        switch settings.provider {
        case .deepSeek: deepSeekLabel
        case .codexCLI: "Codex CLI"
        case .offline: tr("Choose model")
        }
    }
    private func selectProvider(_ provider: AIProviderKind) {
        guard provider != settings.provider else { return }
        settings.provider = provider
        if provider == .deepSeek { settings.refreshCredentialStatus() }
    }

    private var attachmentChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(attachments.pending) { attachment in
                    HStack(spacing: 5) {
                        Image(systemName: attachment.extractionLabel.localizedCaseInsensitiveContains("ocr") ? "photo" : "doc")
                            .font(PadStyle.secondary).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(attachment.name).font(PadStyle.metadata).lineLimit(1).truncationMode(.middle)
                            Text(tr(attachment.extractionLabel)).font(PadStyle.metadata).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: 125, alignment: .leading)
                        Button { attachments.remove(id: attachment.id) } label: {
                            Image(systemName: "xmark").font(PadStyle.metadata).frame(width: 17, height: 22)
                        }
                        .buttonStyle(.plain).disabled(disabled || hasPendingPlan)
                        .accessibilityLabel(tr("Remove {0}", attachment.name))
                    }
                    .padding(.leading, 6).padding(.trailing, 3).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                    .help([attachment.name, attachment.typeLabel, attachment.warning].compactMap { $0 }.joined(separator: " · "))
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func importDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        guard !disabled && !hasPendingPlan else { return false }
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        importError = nil
        Task {
            var urls: [URL] = []
            for provider in files {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let url = item as? URL { continuation.resume(returning: url) }
                        else if let data = item as? Data { continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil)) }
                        else { continuation.resume(returning: nil) }
                    }
                }
                if let url { urls.append(url) }
            }
            if !urls.isEmpty { await attachments.importFiles(urls) }
            if urls.count != files.count {
                importError = "Some dropped files could not be read. Try Attach Files to select them again."
            }
        }
        return true
    }
    private func handleReturn(_ press: KeyPress) -> KeyPress.Result {
        guard let editor = fieldEditor(),
              !editor.hasMarkedText() else { return .ignored }
        if press.modifiers.contains(.command) {
            if canSubmit { submit() }
            return .handled
        }
        // SwiftUI's vertical TextField is still backed by an AppKit field editor.
        // Bypass its Return-to-commit action, preserving native cursor/selection,
        // undo, and multiline editing. Marked text stays with the input method.
        editor.insertNewlineIgnoringFieldEditor(nil)
        return .handled
    }

    private func openSettings() {
        NSApp.sendAction(#selector(SidePadApp.showAISettings), to: NSApp.delegate, from: nil)
    }
}

private struct CaptureWindowObserver: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> WindowView { WindowView(changed: changed) }
    func updateNSView(_ view: WindowView, context: Context) { view.changed = changed }

    final class WindowView: NSView {
        var changed: (Bool) -> Void
        private var observations: [NSObjectProtocol] = []
        init(changed: @escaping (Bool) -> Void) { self.changed = changed; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observations.forEach(NotificationCenter.default.removeObserver)
            observations.removeAll()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in self?.changed(window?.isKeyWindow == true) }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observations.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                    self?.changed(window?.isKeyWindow == true)
                })
            }
        }
        deinit { observations.forEach(NotificationCenter.default.removeObserver) }
    }
}
