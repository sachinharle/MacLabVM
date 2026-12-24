import AppKit
import Darwin
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var manager: VMManager?
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A monitor command sent just as QEMU exits should return EPIPE, not kill the app.
        signal(SIGPIPE, SIG_IGN)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard manager?.hasActiveVM == true else { return .terminateNow }
        let alert = NSAlert()
        let count = manager?.activeCount ?? 0
        alert.messageText = count == 1 ? "A virtual machine is active" : "\(count) virtual machines are active"
        alert.informativeText = "Shut down every guest or wait for installation to finish before quitting MacLabVM."
        alert.addButton(withTitle: "Continue")
        alert.runModal()
        return .terminateCancel
    }
}

@main
@MainActor
struct MacLabVMApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var manager = VMManager()
    var body: some Scene {
        WindowGroup("MacLabVM") {
            ControlCenter(manager: manager)
                .onAppear { delegate.manager = manager }
                .frame(minWidth: 850, minHeight: 520)
        }
        .defaultSize(width: 980, height: 650)
    }
}
