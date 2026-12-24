import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VMCore

@MainActor
struct ControlCenter: View {
    @ObservedObject var manager: VMManager
    @State private var creating = false
    @State private var confirmForce = false
    @State private var editing: VMConfiguration?
    @State private var showArchive = false
    @State private var confirmArchive = false
    @State private var confirmClone = false
    @State private var archiveTarget: VMConfiguration?
    @State private var cloneTarget: VMConfiguration?

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "square.stack.3d.up.fill").foregroundStyle(.teal)
                    Text("Machines").font(.headline)
                    Spacer()
                    Button { creating = true } label: { Image(systemName: "plus") }
                        .help("New virtual machine")
                        .disabled(!manager.isReady)
                }.padding(14)
                List(selection: $manager.selection) {
                    ForEach(manager.machines) { vm in
                        HStack(spacing: 10) {
                            Image(systemName: symbol(vm.guest))
                                .font(.system(size: 20))
                                .foregroundStyle(.teal)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(vm.name).fontWeight(.medium).lineLimit(1)
                                Text(vm.guest.title + " · " + vm.architecture.title)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if manager.activeID == vm.id {
                                Circle().fill(.green).frame(width: 8, height: 8)
                                    .accessibilityLabel(manager.activity.rawValue)
                            }
                        }.padding(.vertical, 6).tag(vm.id)
                    }
                }.listStyle(.sidebar)
                Divider()
                Button {
                    showArchive = true
                } label: {
                    HStack {
                        Image(systemName: "archivebox")
                        Text("Archive")
                        Spacer()
                        Text("\(manager.archivedMachines.count)").foregroundStyle(.secondary)
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }.buttonStyle(.plain).disabled(!manager.isReady)
                Divider()
                HStack {
                    Image(systemName: "desktopcomputer")
                    Text("Host: " + Architecture.host.title)
                    Spacer()
                }.font(.caption).foregroundStyle(.secondary).padding(14)
            }.navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if let vm = manager.selected {
                details(vm)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 58, weight: .light)).foregroundStyle(.teal)
                    Text("Your virtual lab").font(.largeTitle.bold())
                    Text("Create a Linux, Windows, or macOS virtual machine.")
                        .foregroundStyle(.secondary)
                    Button("Create a virtual machine") { creating = true }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .disabled(!manager.isReady)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $creating) {
            CreateVMView(manager: manager)
        }
        .sheet(item: $editing) { vm in
            VMSettingsView(manager: manager, vm: vm)
        }
        .sheet(isPresented: $showArchive) {
            ArchiveView(manager: manager)
        }
        .alert("MacLabVM", isPresented: Binding(get: { manager.error != nil && !creating && editing == nil && !showArchive },
                                                set: { if !$0 { manager.error = nil } })) {
            Button("OK") { manager.error = nil }
        } message: { Text(manager.error ?? "") }
        .confirmationDialog("Force power off?", isPresented: $confirmForce, titleVisibility: .visible) {
            Button("Force stop", role: .destructive) { manager.forceStop() }
            Button("Cancel", role: .cancel) { }
        } message: { Text("Unsaved guest data could be lost. Use only if a normal shutdown fails.") }
        .confirmationDialog("Archive virtual machine?", isPresented: $confirmArchive, titleVisibility: .visible,
                            presenting: archiveTarget) { vm in
            Button("Archive \(vm.name)") { manager.archive(vm.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The VM and its disk are moved to Archive, not deleted. Make sure the guest is fully powered off.")
        }
        .confirmationDialog("Clone Linux VM?", isPresented: $confirmClone, titleVisibility: .visible,
                            presenting: cloneTarget) { vm in
            Button("Create independent disk clone") { manager.cloneLinux(vm) }
            Button("Cancel", role: .cancel) {}
        } message: { vm in
            Text("Create a copy of \(vm.name) using APFS copy-on-write. Installer media and shared folders are detached. The clone retains the guest OS hostname, accounts and machine ID; change them as appropriate.")
        }
    }

    private func symbol(_ guest: GuestOS) -> String {
        switch guest {
        case .linux: return "terminal"
        case .windows: return "rectangle.split.2x2"
        case .macOS: return "desktopcomputer"
        }
    }

    private func details(_ vm: VMConfiguration) -> some View {
        let active = manager.activeID == vm.id
        let state = manager.state(of: vm.id)
        let installationPending = vm.guest == .macOS && !manager.isInstalledMac(vm)
        return ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                HStack(alignment: .center, spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 17).fill(Color.teal.opacity(0.12))
                        Image(systemName: symbol(vm.guest)).font(.system(size: 35, weight: .medium)).foregroundStyle(.teal)
                    }.frame(width: 76, height: 76)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(vm.name).font(.largeTitle.bold()).lineLimit(2)
                        Text(vm.guest.title + " / " + vm.architecture.title).foregroundStyle(.secondary)
                        Label(state.rawValue, systemImage: "circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(active ? Color.green : Color.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("Edit settings…", systemImage: "gearshape") { editing = vm }
                        if vm.guest == .linux && vm.backend == .apple {
                            Button("Clone…", systemImage: "plus.square.on.square") {
                                cloneTarget = vm
                                confirmClone = true
                            }
                        }
                        Button("Archive…", systemImage: "archivebox") {
                            archiveTarget = vm
                            confirmArchive = true
                        }
                    } label: {
                        Label("Manage", systemImage: "ellipsis.circle")
                    }.disabled(manager.hasActiveVM)
                }
                HStack(spacing: 10) {
                    if active {
                        if vm.backend == .apple && [.running, .paused].contains(state) {
                            Button("Show display", systemImage: "display") { manager.showDisplay() }
                                .buttonStyle(.borderedProminent).tint(.teal)
                        }
                        Button(state == .paused ? "Resume" : "Pause",
                               systemImage: state == .paused ? "play.fill" : "pause.fill") { manager.pauseOrResume() }
                            .disabled(![.running, .paused].contains(state))
                        Button("Shut down", systemImage: "power") { manager.shutdown() }
                            .disabled(state != .running)
                        Button("Force stop", systemImage: "stop.fill") { confirmForce = true }
                            .disabled(![.running, .paused].contains(state))
                    } else {
                        Button(installationPending ? "Install macOS" : "Start", systemImage: "play.fill") { manager.start(vm) }
                            .buttonStyle(.borderedProminent).tint(.teal)
                            .disabled(manager.hasActiveVM || (installationPending && vm.mediaURL == nil))
                    }
                }
                if active, vm.backend == .qemu {
                    Text("QEMU opens in a separate Cocoa window. Status reflects monitor requests, not verified guest readiness.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let message = manager.message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    metric("CPU", "\(vm.cpuCount)", "vCPUs", "cpu")
                    metric("Memory", String(format: "%.1f", Double(vm.memoryMiB) / 1024), "GiB RAM", "memorychip")
                    metric("Disk capacity", "\(vm.diskGiB)", "GiB (sparse)", "internaldrive")
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        info("Engine", vm.backend.title)
                        Divider()
                        info("Execution", vm.accelerationTitle)
                        Divider()
                        info("Networking", "NAT · outbound internet")
                    }.padding(8)
                } label: { Text("Virtual hardware").font(.headline) }
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(vm.mediaURL?.lastPathComponent ?? "No installation media attached")
                            .fontWeight(.medium).lineLimit(2)
                        if let media = vm.mediaURL {
                            Text(media.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        HStack {
                            Button("Attach " + (vm.guest == .macOS ? "IPSW" : "ISO") + "…") {
                                if let url = chooseMedia(guest: vm.guest) { manager.setMedia(url, for: vm.id) }
                            }.disabled(active)
                            Button("Eject") { manager.setMedia(nil, for: vm.id) }
                                .disabled(active || vm.mediaURL == nil)
                            Spacer()
                        }
                        Text("After guest installation, shut down and eject the installer before booting from the virtual disk.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                } label: { Text("Installation media").font(.headline) }
                if vm.supportsSharedFolder {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(vm.sharedFolderURL?.path ?? "No shared directory")
                                .font(.callout).textSelection(.enabled)
                            if vm.sharedFolderURL != nil {
                                Text("Read-only VirtioFS share · maclabshare").font(.caption).foregroundStyle(.secondary)
                                Text("sudo mkdir -p /mnt/maclabshare\nsudo mount -t virtiofs -o ro maclabshare /mnt/maclabshare")
                                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            }
                            Button("Edit sharing…") { editing = vm }.disabled(manager.hasActiveVM)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    } label: { Text("Shared directory").font(.headline) }
                }
                if vm.guest == .windows {
                    Label("Windows is experimental. Windows 11 TPM, Secure Boot and guest drivers are not fully supported.",
                          systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
                Button("Open VM folder in Finder", systemImage: "folder") {
                    if let folder = manager.vmFolder(vm.id) { NSWorkspace.shared.open(folder) }
                }.buttonStyle(.link)
            }.padding(28)
        }
    }
    private func info(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
    }
    private func metric(_ label: String, _ value: String, _ unit: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 30, weight: .semibold, design: .rounded))
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}

@MainActor
func chooseMedia(guest: GuestOS) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false; panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    let ext = guest == .macOS ? "ipsw" : "iso"
    if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
    panel.message = "Select a local .\(ext) installer matching the guest CPU architecture."
    return panel.runModal() == .OK ? panel.url : nil
}
