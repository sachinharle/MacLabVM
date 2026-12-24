import SwiftUI
import VMCore

@MainActor
struct CreateVMView: View {
    @ObservedObject var manager: VMManager
    @Environment(\.dismiss) private var dismiss
    @State private var draft = VMConfiguration()
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New virtual machine").font(.title.bold())
            Form {
                TextField("Name", text: $draft.name)
                Picker("Operating system", selection: $draft.guest) {
                    ForEach(GuestOS.allCases) { Text($0.title).tag($0) }
                }.onChange(of: draft.guest) { _, value in
                    if value == .macOS {
                        draft.architecture = .arm64; draft.backend = .apple
                        draft.memoryMiB = 8192; draft.diskGiB = 64
                    } else if value == .windows {
                        draft.architecture = .host; draft.backend = .qemu
                        draft.memoryMiB = 4096; draft.diskGiB = 64
                    } else {
                        draft.architecture = .host; draft.backend = .apple
                    }
                    draft.name = value.title + " VM"
                    draft.mediaPath = nil
                }
                Picker("CPU architecture", selection: $draft.architecture) {
                    ForEach(Architecture.allCases) { Text($0.title).tag($0) }
                }.disabled(draft.guest == .macOS)
                 .onChange(of: draft.architecture) { _, value in
                    if value != .host && draft.guest != .macOS { draft.backend = .qemu }
                    if draft.guest != .macOS { draft.mediaPath = nil }
                }
                Picker("Virtualization engine", selection: $draft.backend) {
                    ForEach(Backend.allCases) { Text($0.title).tag($0) }
                }.disabled(draft.guest != .linux || draft.architecture != .host)
                Stepper("vCPUs: \(draft.cpuCount)", value: $draft.cpuCount, in: 1...64)
                Stepper("Memory: \(draft.memoryMiB) MiB", value: $draft.memoryMiB, in: 1024...131072, step: 1024)
                Stepper("Disk: \(draft.diskGiB) GiB", value: $draft.diskGiB, in: 16...2048, step: 8)
                HStack {
                    Text("Installer")
                    Spacer()
                    Text(draft.mediaURL?.lastPathComponent ?? "Optional").lineLimit(1).foregroundStyle(.secondary)
                    Button("Browse…") {
                        if let url = chooseMedia(guest: draft.guest) { draft.mediaPath = url.path }
                    }
                }
            }.formStyle(.grouped)
            if let validation = validationError {
                Label(validation, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            } else if draft.architecture != .host {
                Label("Cross-architecture CPU emulation is significantly slower than native virtualization.",
                      systemImage: "tortoise").font(.callout).foregroundStyle(.secondary)
            }
            if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    if manager.create(draft) { dismiss() }
                    else { failure = manager.error; manager.error = nil }
                }.keyboardShortcut(.defaultAction).disabled(validationError != nil)
            }
        }.padding(24).frame(width: 580, height: 560)
    }
    private var validationError: String? {
        do { try draft.validate(); return nil }
        catch { return error.localizedDescription }
    }
}
