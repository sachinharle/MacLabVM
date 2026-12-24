import AppKit
import SwiftUI
import VMCore

@MainActor
struct VMSettingsView: View {
    @ObservedObject var manager: VMManager
    @Environment(\.dismiss) private var dismiss
    @State private var draft: VMConfiguration
    @State private var failure: String?

    init(manager: VMManager, vm: VMConfiguration) {
        self.manager = manager
        _draft = State(initialValue: vm)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Virtual machine settings").font(.title.bold())
            Form {
                Section("Hardware") {
                    TextField("Name", text: $draft.name)
                    Stepper("vCPUs: \(draft.cpuCount)", value: $draft.cpuCount, in: 1...64)
                    Stepper("Memory: \(draft.memoryMiB) MiB", value: $draft.memoryMiB,
                            in: 1024...131072, step: 1024)
                    LabeledContent("Disk capacity", value: "\(draft.diskGiB) GiB (unchanged)")
                    LabeledContent("Engine", value: draft.backend.title)
                    LabeledContent("Architecture", value: draft.architecture.title)
                }
                if draft.supportsSharedFolder {
                    Section("Host directory (read-only)") {
                        Text(draft.sharedFolderURL?.path ?? "Not shared")
                            .font(.callout).textSelection(.enabled)
                        HStack {
                            Button("Choose folder…") {
                                if let folder = chooseDirectory() { draft.sharedFolderPath = folder.path }
                            }
                            Button("Remove") { draft.sharedFolderPath = nil }
                                .disabled(draft.sharedFolderURL == nil)
                        }
                        Text("Choose only a dedicated folder containing files you want this guest to read. Do not share sensitive data or symlinks to sensitive data. Changes take effect on next boot.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.formStyle(.grouped)
            if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if manager.updateSettings(draft) { dismiss() }
                    else { failure = manager.error; manager.error = nil }
                }.keyboardShortcut(.defaultAction).disabled(manager.isActive(draft.id))
            }
        }.padding(24).frame(width: 580, height: 520)
    }

    private func chooseDirectory() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a dedicated directory to expose read-only to the Linux VM."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

@MainActor
struct ArchiveView: View {
    @ObservedObject var manager: VMManager
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Archived virtual machines").font(.title.bold())
            Text("Archived disks are preserved on this Mac and continue to occupy storage.")
                .foregroundStyle(.secondary).font(.callout)
            if manager.archivedMachines.isEmpty {
                ContentUnavailableView("No archived VMs", systemImage: "archivebox")
            } else {
                List(manager.archivedMachines) { vm in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.name).fontWeight(.medium)
                            Text(vm.guest.title + " · " + vm.architecture.title).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") {
                            manager.restoreArchived(vm.id)
                            failure = manager.error
                            manager.error = nil
                        }.disabled(manager.hasActiveVM)
                    }.padding(.vertical, 5)
                }
            }
            if let failure { Text(failure).foregroundStyle(.red).font(.callout) }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 520, height: 400)
    }
}
