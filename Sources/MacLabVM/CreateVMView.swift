import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VMCore

@MainActor
struct CreateVMView: View {
    @ObservedObject var manager: VMManager
    @Environment(\.dismiss) private var dismiss
    @State private var draft = VMConfiguration()
    @State private var windowsProfile = WindowsARMProfile()
    @State private var failure: String?
    @State private var installerNote: String?

    // Derive the requirement from the actual selections, not from an
    // asynchronously updated optional field on the draft.
    private var requiresProfile: Bool { draft.requiresWindowsARMProfile() }
    private var effectiveDraft: VMConfiguration {
        var result = draft
        result.windowsARM = requiresProfile ? windowsProfile : nil
        return result
    }

    private var guestSelection: Binding<GuestOS> {
        Binding(get: { draft.guest }, set: { value in
            guard value != draft.guest else { return }
            draft.guest = value
            draft.mediaPath = nil
            installerNote = nil
            failure = nil
            draft.name = value.title + " VM"
            draft.windowsARM = nil
            windowsProfile = WindowsARMProfile()
            switch value {
            case .macOS:
                draft.architecture = .arm64; draft.backend = .apple
                draft.memoryMiB = 8192; draft.diskGiB = 64
            case .windows:
                draft.architecture = .host; draft.backend = .qemu
                draft.cpuCount = 4; draft.memoryMiB = 8192; draft.diskGiB = 80
                suggestFirmwareFiles()
            case .linux:
                draft.architecture = .host; draft.backend = .apple
            }
        })
    }

    private var architectureSelection: Binding<Architecture> {
        Binding(get: { draft.architecture }, set: { value in
            guard value != draft.architecture else { return }
            draft.architecture = value
            if draft.guest != .macOS { draft.mediaPath = nil; installerNote = nil; failure = nil }
            if draft.guest == .windows || value != .host { draft.backend = .qemu }
            if requiresProfile { suggestFirmwareFiles() }
            else { windowsProfile = WindowsARMProfile() }
        })
    }

    private func suggestFirmwareFiles() {
        guard requiresProfile, windowsProfile.firmwarePath.isEmpty,
              windowsProfile.variableTemplatePath.isEmpty else { return }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("MacLabVM-Firmware")
        let code = folder.appendingPathComponent("QEMU_EFI.qemuvars.fd")
        let vars = folder.appendingPathComponent("vars.secboot.json")
        if FileManager.default.isReadableFile(atPath: code.path),
           FileManager.default.isReadableFile(atPath: vars.path) {
            windowsProfile.firmwarePath = code.path
            windowsProfile.variableTemplatePath = vars.path
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New virtual machine").font(.title.bold())
            Form {
                TextField("Name", text: $draft.name)
                Picker("Operating system", selection: guestSelection) {
                    ForEach(GuestOS.allCases) { Text($0.title).tag($0) }
                }
                Picker("CPU architecture", selection: architectureSelection) {
                    ForEach(Architecture.allCases) { Text($0.title).tag($0) }
                }.disabled(draft.guest == .macOS)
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
                        if let url = chooseMedia(guest: draft.guest) {
                            do {
                                if draft.guest != .macOS {
                                    let result = InstallerArchitecture.inspect(url)
                                    try result.validate(for: draft.architecture)
                                    installerNote = result.summary
                                } else { installerNote = nil }
                                draft.mediaPath = url.path
                                failure = nil
                            } catch { failure = error.localizedDescription }
                        }
                    }
                    if draft.mediaURL != nil {
                        Button("Remove") { draft.mediaPath = nil; installerNote = nil; failure = nil }
                    }
                }
                if let installerNote {
                    Text(installerNote).font(.caption).foregroundStyle(.secondary)
                }
                if requiresProfile {
                    let profile = windowsProfile
                    Section("Windows 11 ARM64 security profile") {
                        HStack {
                            Text("EDK2 firmware")
                            Spacer()
                            Text(profile.firmwarePath.isEmpty ? "Required" : URL(fileURLWithPath: profile.firmwarePath).lastPathComponent)
                                .lineLimit(1).foregroundStyle(.secondary)
                            Button("Browse…") {
                                if let url = selectFile(message: "Select AArch64 EDK2 firmware built for QEMU PV variables, Secure Boot and TPM 2.0.") {
                                    windowsProfile.firmwarePath = url.path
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
                                    windowsProfile.variableTemplatePath = url.path
                                }
                            }
                        }
                        HStack {
                            Text("Driver ISO")
                            Spacer()
                            Text(profile.driverISOURL?.lastPathComponent ?? "Optional").lineLimit(1).foregroundStyle(.secondary)
                            Button("Browse…") {
                                if let url = chooseMedia(guest: .windows) { windowsProfile.driverISOPath = url.path }
                            }
                            Button("Remove") { windowsProfile.driverISOPath = nil }
                                .disabled(profile.driverISOURL == nil)
                        }
                        if let suggested = WindowsDriverGuide.suggestedISO, profile.driverISOURL == nil {
                            Button("Use Downloads/virtio-win.iso") { windowsProfile.driverISOPath = suggested.path }
                        }
                        WindowsDriverGuide()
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
                    if manager.create(effectiveDraft) { dismiss() }
                    else { failure = manager.error; manager.error = nil }
                }.keyboardShortcut(.defaultAction).disabled(validationError != nil)
            }
        }.padding(24).frame(width: 640, height: requiresProfile ? 740 : 560)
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
        do { try effectiveDraft.validateForCreationOrLaunch(); return nil }
        catch { return error.localizedDescription }
    }
}
