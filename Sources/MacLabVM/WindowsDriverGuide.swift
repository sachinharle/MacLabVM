import Foundation
import SwiftUI
import VMCore

/// Links to the upstream distribution rather than bundling unverified drivers.
@MainActor
struct WindowsDriverGuide: View {
    static var suggestedISO: URL? {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads/virtio-win.iso")
        guard FileManager.default.isReadableFile(atPath: path.path),
              (try? path.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return path
    }

    var body: some View {
        DisclosureGroup("ARM64 driver installation") {
            VStack(alignment: .leading, spacing: 8) {
                Link("Download official VirtIO ISO",
                     destination: URL(string: "https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/latest-virtio/virtio-win.iso")!)
                Text("Attach the ISO while Windows is stopped. At first-time network setup, select NetKVM → w11 → ARM64.")
                Text("For experimental VirtIO graphics, stage the signed ARM64 viogpudo driver while still in compatibility mode. From Administrator Command Prompt (change D: to the driver disc):")
                Text("pnputil /add-driver D:\\viogpudo\\w11\\ARM64\\*.inf /subdirs")
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Text("Check the reported installation result; never disable driver-signature enforcement or Secure Boot. Driver availability and high-resolution graphics depend on the ISO and guest build.")
            }.font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        }
    }
}
