import SwiftUI

enum CreationKind: CaseIterable {
    case task, website
    var title: String { self == .task ? tr("Add Task…") : tr("Add Website…") }
    var symbol: NSImage? {
        let image = NSImage(systemSymbolName: self == .task ? "checklist" : "globe", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.size = NSSize(width: 16, height: 16)
        return image
    }
}

/// Created synchronously at the menu action, before the sheet or midnight
/// can change the current day. Only the labels follow the clock.
@MainActor
final class CreationRequest: Identifiable {
    let kind: CreationKind
    let day: PlanDay
    private weak var owner: NSWindow?
    private let focus: WorkspaceFocus
    private let selection: WorkspaceSelection
    private let displayedDay: PlanDay
    var committed = false

    init(_ kind: CreationKind, store: WorkspaceStore, window: NSWindow, focus: WorkspaceFocus?) {
        self.kind = kind
        day = store.defaultCaptureDay
        displayedDay = store.displayedDay
        selection = store.selection
        owner = window
        self.focus = focus ?? WorkspaceFocus(window)
    }

    func restoreAfterDismissal(_ store: WorkspaceStore, settings: SettingsPresenter) {
        guard !committed else { return }
        // SwiftUI can deliver onDismiss before AppKit detaches the sheet.
        // Wait only for this sheet. Never activate a window or steal focus
        // after the user moves to another editor, window or a newer dialog.
        let sheet = owner?.attachedSheet
        Task { @MainActor [self] in
            for _ in 0..<24 {
                try? await Task.sleep(for: .milliseconds(16))
                guard let owner, owner.isVisible, NSApp.modalWindow == nil, !owner.hasMarkedInput,
                      !settings.isOpen, store.selection == selection,
                      selection != .today || displayedDay == store.displayedDay else { return }
                if let attached = owner.attachedSheet {
                    guard attached === sheet else { return }
                    continue
                }
                if !owner.isKeyWindow {
                    if NSApp.keyWindow != nil && NSApp.keyWindow !== sheet { return }
                    continue
                }
                owner.contentView?.layoutSubtreeIfNeeded()
                focus.restore(in: owner, respectingCurrentEditor: true)
                return
            }
        }
    }
}

struct WebsiteDraft: Equatable {
    static let invalid = "Enter a full domain, such as example.com."
    var name = ""
    var address = ""
    var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    var item: WebItem? {
        let text = trimmed
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let lower = text.lowercased()
        let explicit = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        if !explicit {
            // A colon in a bare authority introduces a port. Reject schemes such
            // as mailto: before URLComponents can interpret them as a login.
            let authority = text.prefix { !"/?#".contains($0) }
            if let colon = authority.firstIndex(of: ":") {
                let port = authority[authority.index(after: colon)...]
                guard let number = UInt16(port), number > 0 else { return nil }
            }
        }
        let candidate = explicit ? text : "https://" + text
        guard let parts = URLComponents(string: candidate),
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, host.contains("."), !host.contains(where: \.isWhitespace),
              !host.split(separator: ".", omittingEmptySubsequences: false).contains(where: \.isEmpty),
              let url = parts.url else { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return WebItem(name: title.isEmpty ? host : title, url: url)
    }

    func validation(blurred: Bool) -> String? {
        blurred && !trimmed.isEmpty && item == nil ? Self.invalid : nil
    }
}

private struct FormField: View {
    let label: String
    var placeholder: String = ""
    @Binding var text: String
    var url = false
    let focus: FocusState<Bool>.Binding
    var body: some View {
        VStack(alignment: .leading, spacing: PadStyle.smallGap) {
            Text(label).font(PadStyle.body.weight(.medium))
            TextField(placeholder, text: $text)
                .textContentType(url ? .URL : nil).textFieldStyle(.plain)
                .focused(focus).font(PadStyle.body)
                .padding(.horizontal, 10).frame(minHeight: 32)
                .padField(focused: focus.wrappedValue)
                .accessibilityLabel(label)
        }
    }
}

private struct FormActions: View {
    let action: String
    let enabled: Bool
    let submit: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: PadStyle.rowInset) {
            Spacer()
            Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(action, action: submit).keyboardShortcut(.defaultAction).disabled(!enabled)
        }
    }
}

struct AddTaskView: View {
    @ObservedObject var store: WorkspaceStore
    let request: CreationRequest
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var target: CaptureDestination
    @State private var calendar = false
    @FocusState private var titleFocused: Bool

    init(store: WorkspaceStore, request: CreationRequest) {
        self.store = store
        self.request = request
        _target = State(initialValue: .day(request.day))
    }

    private var enabled: Bool { !store.isReadOnly && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Add Task")).font(PadStyle.title)
            FormField(label: tr("Task title"), text: $title, focus: $titleFocused)
                .onSubmit(add)
            SettingsRow(title: tr("Place in")) {
                SettingsValueMenu(title: tr("Place in"), selection: $target,
                    choices: target.options(initial: request.day, today: store.today),
                    extra: (tr("Choose Date…"), { calendar = true }))
                .popover(isPresented: $calendar) {
                    DatePicker(tr("Plan date"), selection: Binding(
                        get: { (target.date ?? request.day).localNoon },
                        set: { target = .day(PlanDay($0)); calendar = false }),
                        displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().padding()
                }
            }
            if let error = store.persistenceError ?? store.taskError { PadNotice(message: error) }
            FormActions(action: tr("Add Task"), enabled: enabled, submit: add)
        }
        .padDialog()
        .onAppear { titleFocused = true }
    }

    private func add() {
        guard enabled, !calendar, !request.committed, NSApp.keyWindow?.hasMarkedInput != true else { return }
        if store.capture(title, kind: .task, day: target.date) {
            request.committed = true
            dismiss()
        }
    }
}

struct WebsiteFields: View {
    @Binding var draft: WebsiteDraft
    @Binding var error: String?
    var editable = true
    @FocusState private var addressFocused: Bool
    @FocusState private var nameFocused: Bool
    @State private var blurred = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FormField(label: tr("URL"), placeholder: "example.com", text: $draft.address,
                      url: true, focus: $addressFocused)
            FormField(label: tr("Name (optional)"), placeholder: tr("Defaults to the domain"),
                      text: $draft.name, focus: $nameFocused)
            if editable {
                HStack(spacing: PadStyle.rowInset) {
                    if let message = error ?? draft.validation(blurred: blurred) {
                        PadNotice(message: message)
                    } else if let preview = draft.item {
                        FaviconView(item: preview)
                        Text(verbatim: preview.url.host ?? "").lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(tr("HTTP or HTTPS. The scheme is optional."))
                    }
                }
                .frame(minHeight: RailMetrics.iconSize, alignment: .leading)
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
        .disabled(!editable)
        .onChange(of: addressFocused) { _, active in if !active { blurred = true } }
        .onChange(of: draft) { _, new in
            if new.trimmed.isEmpty || new.item != nil { blurred = false }
            error = nil
        }
        .task {
            // The popover first replaces the controls with its form. Request
            // focus once the new fields are in the window's key-view loop.
            await Task.yield()
            if editable && !Task.isCancelled && !nameFocused { addressFocused = true }
        }
    }
}

struct AddWebsiteView: View {
    @ObservedObject var store: WorkspaceStore
    let request: CreationRequest
    @Environment(\.dismiss) private var dismiss
    @State private var draft = WebsiteDraft()
    @State private var error: String?
    private var enabled: Bool { !store.isReadOnly && draft.item != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Add Website")).font(PadStyle.title)
            WebsiteFields(draft: $draft, error: $error).onSubmit(add)
            FormActions(action: tr("Add Website"), enabled: enabled, submit: add)
        }.padDialog()
    }

    private func add() {
        guard enabled, !request.committed, NSApp.keyWindow?.hasMarkedInput != true else { return }
        error = store.addWebsite(name: draft.name, urlText: draft.address)
        if error == nil { request.committed = true; dismiss() }
    }
}
