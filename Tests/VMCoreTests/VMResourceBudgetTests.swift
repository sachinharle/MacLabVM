import XCTest
@testable import VMCore

final class VMResourceBudgetTests: XCTestCase {
    private let budget = VMResourceBudget(logicalCPUs: 14, physicalMemoryMiB: 24 * 1024)

    private func linux(cpu: Int = 4, memory: Int = 8192) -> VMConfiguration {
        VMConfiguration(guest: .linux, architecture: .arm64, backend: .apple,
                        cpuCount: cpu, memoryMiB: memory)
    }

    func testTwoUbuntuGuestsFitAndThirdEightGiBDoesNot() throws {
        let first = linux()
        let second = linux()
        XCTAssertEqual(budget.hostReserveMiB, 4915)
        XCTAssertEqual(budget.guestMemoryLimitMiB, 19661)
        XCTAssertNoThrow(try budget.validateAdmission(first, active: [], host: .arm64))
        XCTAssertNoThrow(try budget.validateAdmission(second, active: [first], host: .arm64))
        XCTAssertEqual(VMResourceAllocation.total([first, second]), .init(cpuCount: 8, memoryMiB: 16384))
        XCTAssertEqual(budget.available(after: [first, second]), .init(cpuCount: 6, memoryMiB: 3277))
        XCTAssertThrowsError(try budget.validateAdmission(linux(), active: [first, second], host: .arm64))
    }

    func testRejectDuplicateReservationAndCPUOvercommit() throws {
        let first = linux(cpu: 10, memory: 4096)
        XCTAssertThrowsError(try budget.validateAdmission(first, active: [first], host: .arm64))
        XCTAssertThrowsError(try budget.validateAdmission(linux(cpu: 5, memory: 1024),
                                                          active: [first], host: .arm64))
        XCTAssertNoThrow(try budget.validateAdmission(linux(cpu: 4, memory: 1024),
                                                       active: [first], host: .arm64))
    }

    func testReleasedSessionBecomesAvailable() throws {
        let first = linux()
        let second = linux()
        let third = linux()
        XCTAssertThrowsError(try budget.validateAdmission(third, active: [first, second], host: .arm64))
        XCTAssertNoThrow(try budget.validateAdmission(third, active: [second], host: .arm64))
    }

    func testQEMUAndMacOSMutuallyExclusiveWithNativeLinux() throws {
        let native = linux()
        let qemu = VMConfiguration(guest: .linux, architecture: .x86_64, backend: .qemu,
                                    cpuCount: 2, memoryMiB: 2048)
        let mac = VMConfiguration(guest: .macOS, architecture: .arm64, backend: .apple,
                                   cpuCount: 4, memoryMiB: 8192)
        for exclusive in [qemu, mac] {
            XCTAssertNoThrow(try budget.validateAdmission(exclusive, active: [], host: .arm64))
            XCTAssertThrowsError(try budget.validateAdmission(exclusive, active: [native], host: .arm64))
            XCTAssertThrowsError(try budget.validateAdmission(native, active: [exclusive], host: .arm64))
        }
    }

    func testLowMemoryAndInvalidConfigurations() {
        let small = VMResourceBudget(logicalCPUs: 2, physicalMemoryMiB: 1536)
        XCTAssertEqual(small.guestMemoryLimitMiB, 0)
        XCTAssertEqual(small.available(after: []).memoryMiB, 0)
        XCTAssertThrowsError(try small.validateAdmission(linux(cpu: 1, memory: 1024),
                                                           active: [], host: .arm64))
        XCTAssertThrowsError(try budget.validateAdmission(linux(cpu: 0), active: [], host: .arm64))
    }

    func testIntelNativeLinuxCanShare() throws {
        let first = VMConfiguration(guest: .linux, architecture: .x86_64, backend: .apple,
                                     cpuCount: 2, memoryMiB: 4096)
        let second = VMConfiguration(guest: .linux, architecture: .x86_64, backend: .apple,
                                      cpuCount: 2, memoryMiB: 4096)
        XCTAssertNoThrow(try budget.validateAdmission(second, active: [first], host: .x86_64))
    }
}
