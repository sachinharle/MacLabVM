import Foundation
import VMCore

enum VMActivity: String {
    case stopped = "Stopped"
    case starting = "Starting"
    case installing = "Installing macOS"
    case running = "Running"
    case paused = "Paused"
    case changing = "Working"
    case stopping = "Stopping"
    case unresponsive = "Unverified state"
    case recoveryRequired = "Recovery required"
}

@MainActor
protocol VMSession: AnyObject {
    var onExit: ((String?) -> Void)? { get set }
    func start() async throws -> VMActivity
    func pause() async throws
    func resume() async throws
    func shutdown() async throws
    func forceStop() async throws
    func showDisplay()
}
