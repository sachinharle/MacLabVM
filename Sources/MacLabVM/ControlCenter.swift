import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import VMCore

@MainActor
struct ControlCenter: View {
    @ObservedObject var manager: VMManager
    @State private var creating = false
    @State private var confirmForce = false
    @State private var forceTarget: VMRunTarget?
    @State private var editing: VMConfiguration?
    @State private var showArchive = false
    @State private var showRecovery = false
    private let recoveryTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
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
                            let state = manager.state(of: vm.id)
                            if manager.isActive(vm.id) || state == .recoveryRequired {
                                HStack(spacing: 4) {
                                    Circle().fill(stateColor(state)).frame(width: 7, height: 7)
                                    Text(state.rawValue).font(.caption2).foregroundStyle(.secondary)
                                }.accessibilityLabel(state.rawValue)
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
                Button {
                    showRecovery = true
                } label: {
                    HStack {
                        Image(systemName: "exclamationmark.shield")
                        Text("Recovery")
                        Spacer()
                        let count = manager.recoveryIssues.filter { $0.marker.blocksLaunch }.count
                        if count > 0 { Text("\(count)").foregroundStyle(.orange) }
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }.buttonStyle(.plain).disabled(!manager.isReady)
                Divider()
                hostCapacity
                    .padding(14)
                Text("MacLabVM · build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development")")
                    .font(.caption2).foregroundStyle(.secondary).padding(.bottom, 8)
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
        .onReceive(recoveryTimer) { _ in manager.refreshRecovery() }
        .sheet(isPresented: $showRecovery) { RecoveryView(manager: manager) }
        .sheet(isPresented: $creating) {
            CreateVMView(manager: manager)
        }
        .sheet(item: $editing) { vm in
            VMSettingsView(manager: manager, vm: vm)
        }
        .sheet(isPresented: $showArchive) {
            ArchiveView(manager: manager)
        }
        .alert("MacLabVM", isPresented: Binding(get: { manager.error != nil && !creating && editing == nil && !showArchive && !showRecovery },
                                                set: { if !$0 { manager.error = nil } })) {
            Button("OK") { manager.error = nil }
        } message: { Text(manager.error ?? "") }
        .confirmationDialog("Force power off?", isPresented: $confirmForce, titleVisibility: .visible,
                            presenting: forceTarget) { target in
            Button("Force stop \(target.name)", role: .destructive) { manager.forceStop(target) }
            Button("Cancel", role: .cancel) { }
        } message: { target in
            Text("Unsaved data in \(target.name) could be lost. Use only if a normal shutdown fails.")
        }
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

    private func stateColor(_ state: VMActivity) -> Color {
        switch state {
        case .running: return .green
        case .paused, .stopping, .changing, .unresponsive, .recoveryRequired: return .orange
        case .installing, .starting: return .teal
        case .stopped: return .secondary
        }
    }

    private var hostCapacity: some View {
        let budget = manager.hostBudget
        let used = manager.committedResources
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Host capacity", systemImage: "desktopcomputer")
                    .font(.caption.weight(.medium))
                Spacer()
                Text("\(manager.activeCount) active").font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Text("Allocated vCPUs")
                Spacer()
                Text("\(used.cpuCount)/\(budget.guestCPULimit)").monospacedDigit()
            }.font(.caption2).foregroundStyle(.secondary)
            ProgressView(value: Double(min(used.cpuCount, budget.guestCPULimit)),
                         total: Double(max(1, budget.guestCPULimit))).tint(.teal)
            HStack {
                Text("Allocated RAM")
                Spacer()
                Text(String(format: "%.1f/%.1f GiB", Double(used.memoryMiB) / 1024,
                            Double(budget.guestMemoryLimitMiB) / 1024)).monospacedDigit()
            }.font(.caption2).foregroundStyle(.secondary)
            ProgressView(value: Double(min(used.memoryMiB, budget.guestMemoryLimitMiB)),
                         total: Double(max(1, budget.guestMemoryLimitMiB))).tint(.teal)
            Text(String(format: "%@ · %.1f GiB reserved for host", Architecture.host.title,
                        Double(budget.hostReserveMiB) / 1024))
                .font(.caption2).foregroundStyle(.secondary)
        }.help("Configured guest allocations, not real-time CPU or memory usage.")
    }

    private func symbol(_ guest: GuestOS) -> String {
        switch guest {
        case .linux: return "terminal"
        case .windows: return "rectangle.split.2x2"
        case .macOS: return "desktopcomputer"
        }
    }

    private func details(_ vm: VMConfiguration) -> some View {
        let active = manager.isActive(vm.id)
        let state = manager.state(of: vm.id)
        let installationPending = vm.guest == .macOS && !manager.isInstalledMac(vm)
        let blocker = active ? nil : manager.startBlockReason(for: vm)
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
                            .foregroundStyle(stateColor(state))
                    }
                    Spacer()
                    Menu {
                        Button("Edit settings…", systemImage: "gearshape") { editing = vm }
                            .disabled(active)
                        if vm.guest == .linux && vm.backend == .apple {
                            Button("Clone…", systemImage: "plus.square.on.square") {
                                cloneTarget = vm
                                confirmClone = true
                            }.disabled(manager.hasActiveVM)
                        }
                        Button("Archive…", systemImage: "archivebox") {
                            archiveTarget = vm
                            confirmArchive = true
                        }.disabled(manager.hasActiveVM)
                    } label: {
                        Label("Manage", systemImage: "ellipsis.circle")
                    }.disabled(active)
                }
                HStack(spacing: 10) {
                    if active {
                        if [.running, .paused].contains(state) {
                            Button(vm.backend == .qemu ? "Bring display forward" : "Show display", systemImage: "display") { manager.showDisplay(vm.id) }
                                .buttonStyle(.borderedProminent).tint(.teal)
                        }
                        Button(state == .paused ? "Resume" : "Pause",
                               systemImage: state == .paused ? "play.fill" : "pause.fill") { manager.pauseOrResume(vm.id) }
                            .disabled(![.running, .paused].contains(state))
                        Button("Shut down", systemImage: "power") { manager.shutdown(vm.id) }
                            .disabled(state != .running)
                        Button("Force stop", systemImage: "stop.fill") {
                            if let target = manager.forceStopTarget(for: vm.id) {
                                forceTarget = target
                                confirmForce = true
                            }
                        }
                            .disabled(![.running, .paused, .unresponsive].contains(state))
                    } else {
                        Button(installationPending ? "Install macOS" : "Start", systemImage: "play.fill") { manager.start(vm) }
                            .buttonStyle(.borderedProminent).tint(.teal)
                            .disabled(blocker != nil || (installationPending && vm.mediaURL == nil))
                    }
                }
                if let blocker {
                    Label(blocker, systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.orange)
                    if !manager.recoveryIssues.isEmpty {
                        Button("Review recovery…") { showRecovery = true }
                    }
                }
                if active, vm.backend == .qemu {
                    Text("QEMU opens in a separate Cocoa window. QMP confirms emulator state, not guest OS readiness.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let message = manager.message(for: vm.id) {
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
                        if vm.backend == .qemu {
                            Divider()
                            info("Window scaling", vm.effectiveQEMUDisplay.zoomToFit ? "Fit to window" : "Native size")
                            if vm.windowsARM != nil {
                                info("Graphics", vm.effectiveQEMUDisplay.windowsGraphics.title)
                                if vm.effectiveQEMUDisplay.windowsGraphics == .virtio {
                                    info("Requested resolution", vm.effectiveQEMUDisplay.resolution.title)
                                }
                            }
                            Button("Display settings…") { editing = vm }.disabled(active)
                        }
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
                            Button("Edit sharing…") { editing = vm }.disabled(active)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    } label: { Text("Shared directory").font(.headline) }
                }
                if let profile = vm.windowsARM {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            info("TPM", "swtpm 2.0 · persistent")
                            info("TPM physical presence", "Disabled for HVF compatibility")
                            Divider()
                            info("UEFI", "Imported PV firmware + JSON variables")
                            Divider()
                            Text(profile.driverISOURL?.lastPathComponent ?? "No driver ISO attached")
                                .fontWeight(.medium)
                            HStack {
                                Button("Attach driver ISO…") {
                                    if let url = chooseMedia(guest: .windows) { manager.setDriverMedia(url, for: vm.id) }
                                }.disabled(active)
                                Button("Eject driver ISO") { manager.setDriverMedia(nil, for: vm.id) }
                                    .disabled(active || profile.driverISOURL == nil)
                            }
                            if let suggested = WindowsDriverGuide.suggestedISO, profile.driverISOURL == nil {
                                Button("Use Downloads/virtio-win.iso") { manager.setDriverMedia(suggested, for: vm.id) }
                                    .disabled(active)
                            }
                            WindowsDriverGuide()
                            Text("Secure Boot configuration and TPM detection must be verified inside the guest. Preserve the complete VM folder and any BitLocker recovery key.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(8)
                    } label: { Text("Windows 11 security and drivers").font(.headline) }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            info("Companion ISO", profile.hasGuestTools ? "Attached · read-only" : "Not attached")
                            HStack {
                                Button("Prepare & attach Guest Tools ISO") {
                                    manager.setGuestToolsAttached(true, for: vm.id)
                                }.disabled(active || profile.hasGuestTools || vm.mediaURL != nil)
                                Button("Eject Guest Tools ISO") {
                                    manager.setGuestToolsAttached(false, for: vm.id)
                                }.disabled(active || !profile.hasGuestTools)
                            }
                            if vm.mediaURL != nil {
                                Text("After Windows installation, eject the installer before attaching Guest Tools.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if profile.driverISOURL == nil {
                                Text("Attach the official ARM64-capable VirtIO driver ISO separately for driver or resolution setup.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text("After boot, find MACLABTOOLS in Windows File Explorer. Open README.txt and review the PowerShell scripts. Run Status.ps1 first on an existing installation.")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("No drivers are bundled. No scripts run automatically. Existing graphics settings, disk, TPM and UEFI state are unchanged by attachment.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(8)
                    } label: { Text("Windows Guest Tools · preview").font(.headline) }
                } else if vm.guest == .windows {
                    Label("Legacy Windows experiment: no TPM or protected Secure Boot variables.",
                          systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    if vm.requiresWindowsARMProfile() {
                        Text("Start is blocked because the stored configuration lacks the Windows 11 ARM64 security profile. Create a new VM; the old disk and configuration are preserved.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Create a new VM…") { creating = true }
                            .disabled(active)
                    }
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
