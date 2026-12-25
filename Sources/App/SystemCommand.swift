import Foundation

enum SystemCommand {
    @discardableResult
    static func run(
        _ path: String, _ arguments: [String], capture: Bool = false,
        diagnostics: Bool = false, timeoutAfter: Duration = .seconds(60)
    ) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        let readOutput = capture || diagnostics
        process.standardOutput = readOutput ? output : FileHandle.nullDevice
        process.standardError = diagnostics ? output : FileHandle.nullDevice
        // Register before launching so even a process that exits immediately signals completion.
        let exit = DispatchGroup()
        exit.enter()
        process.terminationHandler = { _ in exit.leave() }
        do { try process.run() } catch {
            exit.leave()
            throw error
        }
        let timeout = deadline(for: process, after: timeoutAfter)
        let data = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result =
                        readOutput ? drain(output.fileHandleForReading, process: process) : Data()
                    exit.notify(queue: .global(qos: .userInitiated)) {
                        continuation.resume(returning: result)
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        timeout.cancel()
        let expired = await timeout.value
        try Task.checkCancellation()
        if expired {
            let message = String(localized: "Command timed out")
            let info: [String: Any] = ["timedOut": true, NSLocalizedDescriptionKey: message]
            throw CocoaError(.executableLoad, userInfo: info)
        }
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            guard diagnostics, !data.isEmpty,
                let message = String(bytes: data.prefix(4096), encoding: .utf8)
            else { throw CocoaError(.executableLoad) }
            throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return data
    }

    private static func deadline(for process: Process, after duration: Duration) -> Task<
        Bool, Never
    > {
        Task {
            do { try await Task.sleep(for: duration) } catch { return false }
            guard process.isRunning else { return false }
            process.terminate()
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return true
        }
    }

    private static let limit = 1_048_576

    // A launcher may leave a descendant holding the pipe open after it exits.
    private static func drain(_ handle: FileHandle, process: Process) -> Data {
        defer { try? handle.close() }
        var data = Data()
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            let ready = poll(&descriptor, 1, 100)
            if ready == 0 {
                if process.isRunning { continue }
                break
            }
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { break }
            let count = read(descriptor.fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
            if data.count > limit {
                if process.isRunning { process.terminate() }
                break
            }
        }
        return data
    }
}
