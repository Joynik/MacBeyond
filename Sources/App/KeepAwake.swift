import Foundation
import IOKit.pwr_mgt

@MainActor @Observable
final class KeepAwake {
    private var assertion: IOPMAssertionID?
    private var timer: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    private let acquire: () throws -> IOPMAssertionID
    private let release: (IOPMAssertionID) -> Bool
    private let now: () -> ContinuousClock.Instant
    private(set) var remainingMinutes: Int?
    var active: Bool { assertion != nil }

    init(
        acquire: @escaping () throws -> IOPMAssertionID = {
            var token: IOPMAssertionID = 0
            guard
                IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn), "MacBeyond Keep Awake" as CFString,
                    &token) == kIOReturnSuccess
            else { throw QuickActionError.failed }
            return token
        },
        release: @escaping (IOPMAssertionID) -> Bool = {
            IOPMAssertionRelease($0) == kIOReturnSuccess
        },
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.acquire = acquire
        self.release = release
        self.now = now
    }

    func start(minutes: Int? = nil) throws {
        if assertion == nil { assertion = try acquire() }
        timer?.cancel()
        timer = nil
        remainingMinutes = minutes
        deadline = minutes.map { now() + .seconds($0 * 60) }
        guard deadline != nil else { return }
        schedule()
    }

    private func schedule() {
        guard let deadline, let remainingMinutes else { return }
        let next = deadline - .seconds((remainingMinutes - 1) * 60)
        timer = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            guard !Task.isCancelled, let self else { return }
            do { try refresh() } catch {
                ErrorLog.record("Release Keep Awake", error)
                self.timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    guard !Task.isCancelled else { return }
                    self?.schedule()
                }
            }
        }
    }

    func refresh() throws {
        guard let deadline else { return }
        let instant = now()
        guard instant < deadline else {
            try stop()
            return
        }
        let delta = (deadline - instant).components
        let seconds = Int(delta.seconds) + (delta.attoseconds > 0 ? 1 : 0)
        remainingMinutes = (seconds + 59) / 60
        schedule()
    }

    func stop() throws {
        if let assertion, !release(assertion) { throw QuickActionError.failed }
        timer?.cancel()
        timer = nil
        assertion = nil
        deadline = nil
        remainingMinutes = nil
    }
}
