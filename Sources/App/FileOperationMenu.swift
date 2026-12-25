import SwiftUI

struct FileOperationMenu: View {
    let operations: FileOperations
    let language: AppLanguage

    var body: some View {
        if !operations.jobs.isEmpty || operations.pending != nil {
            Divider()
            ForEach(operations.jobs) { job in
                let size = ByteCountFormatter.string(fromByteCount: job.bytes, countStyle: .file)
                let title = language.text(job.title)
                Text(verbatim: "\(title) · \(job.done)/\(job.total) · \(size)")
                if job.stopping {
                    Text("Stopping…")
                } else if job.canStopWithinFile {
                    Button("Cancel", systemImage: "xmark.circle") { job.cancel() }
                } else if job.total > 1 {
                    Button("Stop After Current Item", systemImage: "stop.circle") { job.cancel() }
                }
            }
            if let pending = operations.pending {
                Text("Clipboard changed")
                Button {
                    do { try operations.copyPending(pending) } catch {
                        ErrorPresenter.show(error, title: "Could Not Perform Finder Action")
                    }
                } label: {
                    Label {
                        Text(
                            verbatim: String(
                                format: language.text("Copy %@ Result"), pending.format.title))
                    } icon: {
                        Image(systemName: "doc.on.doc")
                    }
                }
                Button("Discard Result", systemImage: "xmark.circle") {
                    operations.dismiss(pending.id)
                }
                .onDisappear { operations.dismiss(pending.id) }
            }
        }
    }
}
