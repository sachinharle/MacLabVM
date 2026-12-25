import AppKit
import SwiftUI

@MainActor
struct RecoveryView: View {
    @ObservedObject var manager: VMManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VM recovery").font(.title.bold())
            Text("Unmanaged QEMU or swtpm processes can still own a disk or TPM state. A PID alone does not establish ownership.")
                .font(.callout).foregroundStyle(.secondary)
            if manager.recoveryIssues.isEmpty {
                ContentUnavailableView("No process markers need review", systemImage: "checkmark.shield")
            } else {
                List(manager.recoveryIssues) { issue in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(issue.vmName + (issue.archived ? " (archived)" : "")).fontWeight(.medium)
                            Spacer()
                            Text(issue.marker.state.rawValue).foregroundStyle(issue.marker.blocksLaunch ? Color.orange : Color.secondary)
                        }
                        Text(issue.vmID.uuidString + " · " + issue.marker.url.lastPathComponent)
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if let pid = issue.marker.pid {
                            Text("ps -p \(pid) -o pid,ppid,command")
                                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                        Button("Open folder in Finder") {
                            NSWorkspace.shared.open(issue.marker.url.deletingLastPathComponent())
                        }.buttonStyle(.link)
                    }.padding(.vertical, 6)
                }
            }
            Text("For a live marker, verify its process command and shut down the guest normally. Do not delete a live or invalid marker. MacLabVM never signals an unmanaged process. Exited markers can be cleared only after a fresh liveness check.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = manager.error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Refresh") { manager.refreshRecovery() }
                Button("Clear exited markers") { manager.clearExitedMarkers() }
                    .disabled(!manager.canClearExitedMarkers)
                Spacer()
                Button("Done") { manager.error = nil; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 660, height: 475)
            .onAppear { manager.refreshRecovery() }
    }
}
