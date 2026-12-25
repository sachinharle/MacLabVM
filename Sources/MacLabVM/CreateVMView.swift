import AppKit
import SwiftUI
import UniformTypeIdentifiers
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
                    draft.windowsARM = nil
                    if value == .macOS {
                        draft.architecture = .arm64; draft.backend = .apple
                        draft.memoryMiB = 8192; draft.diskGiB = 64
                    } else if value == .windows {
                        draft.architecture = .host; draft.backend = .qemu
                        draft.cpuCount = 4; draft.memoryMiB = 8192; draft.diskGiB = 80
                        if Architecture.host == .arm64 { draft.windowsARM = WindowsARMProfile() }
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
                    if draft.guest == .windows && value == .arm64 && Architecture.host == .arm64 {
                        if draft.windowsARM == nil { draft.windowsARM = WindowsARMProfile() }
                    } else { draft.windowsARM = nil }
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
                if let profile = draft.windowsARM {
                    Section("Windows 11 ARM64 security profile") {
                        HStack {
                            Text("EDK2 firmware")
                            Spacer()
                            Text(profile.firmwarePath.isEmpty ? "Required" : URL(fileURLWithPath: profile.firmwarePath).lastPathComponent)
                                .lineLimit(1).foregroundStyle(.secondary)
                            Button("Browse…") {
                                if let url = selectFile(message: "Select AArch64 EDK2 firmware built for QEMU PV variables, Secure Boot and TPM 2.0.") {
                                    draft.windowsARM?.firmwarePath = url.path
                                }
                            }
                        }
                        HStack {
                            Text("Enrolled UEFI variables")
                            Spacer()
                            Text(profile.variableTemplatePath.isEmpty ? "Required" : URL(fileURLWithPath: profile.variableTemplatePath).lastPathComponent)
                                .lineLimit(1).foregroundStyle(.secondary)
                            Button("Browse…") {
                                if let url = selectFile(message: "Select a QEMU v2 JSON template with trusted Secure Boot enrollment.", type: .json) {
                                    draft.windowsARM?.variableTemplatePath = url.path
                                }
                            }
                        }
                        HStack {
                            Text("Driver ISO")
                            Spacer()
                            Text(profile.driverISOURL?.lastPathComponent ?? "Optional").lineLimit(1).foregroundStyle(.secondary)
                            Button("Browse…") {
                                if let url = chooseMedia(guest: .windows) { draft.windowsARM?.driverISOPath = url.path }
                            }
                            Button("Remove") { draft.windowsARM?.driverISOPath = nil }
                                .disabled(profile.driverISOURL == nil)
                        }
                        Text("Requires swtpm and compatible firmware. Uses private persistent UEFI and TPM state. Secure Boot and Windows readiness must be confirmed in the guest.")
                            .font(.caption).foregroundStyle(.secondary)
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
        }.padding(24).frame(width: 640, height: draft.windowsARM == nil ? 560 : 740)
    }
    private func selectFile(message: String, type: UTType? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = message
        if let type { panel.allowedContentTypes = [type] }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private var validationError: String? {
        do { try draft.validate(); return nil }
        catch { return error.localizedDescription }
    }
}
