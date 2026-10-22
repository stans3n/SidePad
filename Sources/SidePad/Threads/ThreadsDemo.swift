import Foundation

/// Only the explicitly built --demo app uses this disposable, offline sample library.
@MainActor
enum ThreadsDemo {
    static func makeController() -> PanelController {
        // The --demo bundle has its own identifier. Foundation may reject a named suite
        // equal to the current application's domain; standard already owns that domain.
        let defaults = UserDefaults.standard
        let workspace = WorkspaceStore(defaults: defaults)
        let directory = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Threads Demo Data")
        let threads = ThreadStore(directory: directory)
        let settings = AISettingsStore(defaults: defaults)
        settings.provider = .offline
        if threads.threads.isEmpty && workspace.tasks.isEmpty && !threads.isReadOnly && !workspace.isReadOnly {
            do {
                let now = Date()
                let project = ThreadRecord(title: "SidePad Demo", createdAt: now.addingTimeInterval(-7_200),
                    summary: "Synthetic examples for trying project memory without changing your real library.")
                var child = ThreadRecord(title: "Progress Memory", parentID: project.id, createdAt: now.addingTimeInterval(-7_200),
                    currentState: "Historical snapshots are ready.", nextAction: "Try logging a new milestone.",
                    resumePoint: "Click the task, then select an earlier station.")
                let task = TaskItem(title: "Build the task timeline", createdAt: now.addingTimeInterval(-7_200),
                                    todayDate: now, sortOrder: 0, threadID: child.id)
                child.progressEvents = [
                    ProgressEvent(timestamp: now.addingTimeInterval(-3_600), summary: "Defined the event format", taskID: task.id,
                        taskTitle: task.title, taskCompleted: false, snapshot: .init(currentState: "Format drafted", nextAction: "Build stations"),
                        rawInput: "Keep a snapshot at every milestone."),
                    ProgressEvent(timestamp: now.addingTimeInterval(-1_800), summary: "Added clickable stations", taskID: task.id,
                        taskTitle: task.title, taskCompleted: false, snapshot: ProgressSnapshot(thread: child),
                        rawInput: "Select a timestamp to see the state at that moment.")
                ]
                try threads.commit([project, child])
                try workspace.replaceTasks([task, TaskItem(title: "A standalone note also works", sortOrder: 1)])
            } catch { threads.errorMessage = error.localizedDescription }
        }
        workspace.selection = .threads
        workspace.autoHide = false
        workspace.setSize(CGSize(width: 460, height: 850), for: .threads)
        let controller = PanelController(loadPage: false, store: workspace, threads: threads, aiSettings: settings)
        controller.threadsCoordinator.selectedThreadID = threads.threads.first { $0.title == "Progress Memory" }?.id
        controller.threadsViewState.expandedIDs = Set(threads.threads.map(\.id))
        return controller
    }
}
