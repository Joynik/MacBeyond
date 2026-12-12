import Foundation

enum SystemCommand {
    @discardableResult
    static func run(
        _ path: String, _ arguments: [String], capture: Bool = false,
        timeoutAfter: Duration = .seconds(60)
    ) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = capture ? output : FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = Task {
            try await Task.sleep(for: timeoutAfter)
            if process.isRunning { process.terminate() }
            try await Task.sleep(for: .seconds(2))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        defer { timeout.cancel() }
        let data = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result =
                        capture ? output.fileHandleForReading.readDataToEndOfFile() : Data()
                    process.waitUntilExit()
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        return data
    }
}
