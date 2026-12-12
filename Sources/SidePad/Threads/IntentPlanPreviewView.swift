import SwiftUI

struct IntentPlanPreviewView: View {
    let plan: IntentPlan
    let items: [IntentPreviewItem]
    @State private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let clarification = plan.clarification, !clarification.isEmpty {
                Label(clarification, systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 7) {
                    if item.depth > 0 {
                        Text("└").font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Image(systemName: symbol(item.kind)).font(.caption)
                        .foregroundStyle(item.kind == .completedTask ? Color.green : Color.accentColor)
                        .frame(width: 15).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(label(item.kind)).font(PadStyle.metadata).foregroundStyle(.secondary)
                        Text(item.kind == .progress ? tr("Progress update") : item.title).font(PadStyle.body.weight(.medium)).textSelection(.enabled)
                        if !item.breadcrumb.isEmpty {
                            Text(item.breadcrumb).font(PadStyle.metadata).foregroundStyle(.secondary)
                        }
                        let details = item.displayDetails
                        if !details.isEmpty && details != label(item.kind) { Text(details).font(PadStyle.metadata).foregroundStyle(.secondary).textSelection(.enabled) }
                        ForEach(item.contextChanges) { change in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr(change.label)).font(PadStyle.metadata.weight(.medium))
                                Text(tr("Before: {0}", change.before.isEmpty ? tr("Not recorded") : change.before))
                                    .foregroundStyle(.secondary)
                                Text(tr("After: {0}", change.after.isEmpty ? tr("Cleared") : change.after))
                            }
                            .font(PadStyle.metadata).textSelection(.enabled).padding(.top, 2)
                        }
                    }
                }
                .padding(.leading, CGFloat(min(item.depth, 4)) * 9)
            }
            DisclosureGroup(tr("Advanced Details"), isExpanded: $showAdvanced) {
                if showAdvanced {
                    Text(json).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(PadStyle.metadata).foregroundStyle(.secondary)
        }
    }

    private var json: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(plan)).map { String(decoding: $0, as: UTF8.self) } ?? tr("Plan unavailable")
    }
    private func symbol(_ kind: IntentPreviewItem.Kind) -> String {
        switch kind {
        case .newThread: "folder.badge.plus"
        case .newTask: "circle"
        case .completedTask: "checkmark.circle.fill"
        case .reopenedTask: "arrow.uturn.backward.circle"
        case .progress: "text.bubble"
        case .context: "text.alignleft"
        case .threadStatus: "circle.dotted"
        }
    }
    private func label(_ kind: IntentPreviewItem.Kind) -> String {
        switch kind {
        case .newThread: tr("New Project")
        case .newTask: tr("New Task")
        case .completedTask: tr("Completed")
        case .reopenedTask: tr("Reopened")
        case .progress: tr("Progress")
        case .context: tr("Context")
        case .threadStatus: tr("Status")
        }
    }
}
