import Foundation

/// Configured capacity, not a measurement of live guest CPU or RAM usage.
public struct VMResourceAllocation: Equatable {
    public let cpuCount: Int
    public let memoryMiB: Int

    public init(cpuCount: Int, memoryMiB: Int) {
        self.cpuCount = cpuCount
        self.memoryMiB = memoryMiB
    }

    public static func total(_ configurations: [VMConfiguration]) -> Self {
        configurations.reduce(Self(cpuCount: 0, memoryMiB: 0)) { total, vm in
            Self(cpuCount: total.cpuCount + vm.cpuCount, memoryMiB: total.memoryMiB + vm.memoryMiB)
        }
    }
}

/// Pure admission policy. Active includes every reservation: startup, restore,
/// running, paused, transitions and force-stop until confirmed exit.
public struct VMResourceBudget: Equatable {
    public let logicalCPUs: Int
    public let physicalMemoryMiB: Int
    public let hostReserveMiB: Int

    public var guestCPULimit: Int { logicalCPUs }
    public var guestMemoryLimitMiB: Int { max(0, physicalMemoryMiB - hostReserveMiB) }

    public init(logicalCPUs: Int, physicalMemoryMiB: Int) {
        self.logicalCPUs = max(0, logicalCPUs)
        self.physicalMemoryMiB = max(0, physicalMemoryMiB)
        // Approximate headroom, not a live free-memory estimate.
        self.hostReserveMiB = max(2048, self.physicalMemoryMiB / 5)
    }

    public static var currentHost: Self {
        let host = ProcessInfo.processInfo
        return Self(logicalCPUs: host.activeProcessorCount,
                    physicalMemoryMiB: Int(host.physicalMemory / 1_048_576))
    }

    public func available(after active: [VMConfiguration]) -> VMResourceAllocation {
        let allocated = VMResourceAllocation.total(active)
        return VMResourceAllocation(cpuCount: max(0, guestCPULimit - allocated.cpuCount),
                                    memoryMiB: max(0, guestMemoryLimitMiB - allocated.memoryMiB))
    }

    /// QEMU remains exclusive even with confirmed emulator state. macOS guests/restores
    /// also remain exclusive. Concurrent execution is deliberately restricted
    /// to Apple-native Linux guests in this preview.
    public func validateAdmission(_ candidate: VMConfiguration,
                                  active: [VMConfiguration],
                                  host: Architecture = .host) throws {
        try candidate.validate(host: host)
        guard !active.contains(where: { $0.id == candidate.id }) else {
            throw VMError("This virtual machine already has an active reservation.")
        }
        let candidateCanShare = candidate.guest == .linux && candidate.backend == .apple
        let existingCanShare = active.allSatisfy { $0.guest == .linux && $0.backend == .apple }
        if !active.isEmpty && (!candidateCanShare || !existingCanShare) {
            throw VMError("Concurrent sessions are supported only for Apple-native Linux. Stop the other VM(s) before starting a QEMU or macOS guest.")
        }
        let remaining = available(after: active)
        guard candidate.cpuCount <= remaining.cpuCount else {
            throw VMError("Not enough unallocated vCPUs: requested \(candidate.cpuCount), available \(remaining.cpuCount). Stop another VM or reduce its configured CPU count.")
        }
        guard candidate.memoryMiB <= remaining.memoryMiB else {
            throw VMError("Not enough memory budget: requested \(candidate.memoryMiB) MiB, available \(remaining.memoryMiB) MiB. The host reserve is \(hostReserveMiB) MiB.")
        }
    }
}
