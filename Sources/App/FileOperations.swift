import AppKit

// Each worker owns its counter and sends only snapshots to the UI.
struct FileCounter {
    var completed = 0
    var bytes: Int64 = 0
    private let report: (Int, Int64) -> Void
    private var next = ContinuousClock.now

    init(report: @escaping (Int, Int64) -> Void = { _, _ in }) { self.report = report }

    mutating func advance(bytes count: Int64 = 0, file: Bool = false) {
        bytes += count
        if file { completed += 1 }
        guard ContinuousClock.now >= next else { return }
        next = .now + .milliseconds(120)
        report(completed, bytes)
    }
}

@MainActor @Observable
final class FileOperations {
    @MainActor @Observable
    final class Job: Identifiable {
        let id = UUID()
        let title: String
        let total: Int
        let canStopWithinFile: Bool
        var done = 0
        var bytes: Int64 = 0
        var stopping = false
        var cancelWork: (() -> Void)?

        init(title: String, total: Int, streaming: Bool) {
            self.title = title
            self.total = total
            self.canStopWithinFile = streaming
        }

        func cancel() {
            stopping = true
            cancelWork?()
        }
    }

    struct Result: Identifiable {
        let id = UUID()
        let format: FileFormat
        let text: String
    }

    private(set) var jobs: [Job] = []
    private(set) var pending: Result?

    func offer(_ text: String, format: FileFormat) {
        pending = Result(format: format, text: text)
    }

    func dismiss(_ id: UUID? = nil) {
        if id == nil || pending?.id == id { pending = nil }
    }

    func copyPending(_ selected: Result? = nil, to board: NSPasteboard = .general) throws {
        guard let result = selected ?? pending else { return }
        try FinderClipboardItem.copyText(result.text, to: board)
        dismiss(result.id)
    }

    func run<Value: Sendable>(
        _ title: String, total: Int, streaming: Bool = false,
        work: @escaping @Sendable (inout FileCounter) throws -> Value
    ) async throws -> Value {
        let job = Job(title: title, total: total, streaming: streaming)
        jobs.append(job)
        defer {
            job.cancelWork = nil
            jobs.removeAll { $0 === job }
        }
        let task = Task.detached(priority: .userInitiated) { [weak job] in
            var counter = FileCounter { [weak job] count, bytes in
                DispatchQueue.main.async { [weak job] in
                    job?.done = count
                    job?.bytes = bytes
                }
            }
            try Task.checkCancellation()
            return try work(&counter)
        }
        job.cancelWork = { task.cancel() }
        return try await withTaskCancellationHandler {
            let value = try await task.value
            if streaming && task.isCancelled { throw CancellationError() }
            return value
        } onCancel: {
            task.cancel()
        }
    }
}
