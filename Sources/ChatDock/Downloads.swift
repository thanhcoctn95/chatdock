import AppKit
import Combine
import WebKit

/// One file a web page is downloading or has downloaded during this run of the app.
@MainActor
final class DownloadItem: ObservableObject, Identifiable {
    enum State: Equatable { case starting, running, finished, failed, cancelled }

    let id = UUID()
    let accountID: UUID
    let started = Date()
    @Published private(set) var filename: String
    @Published private(set) var destination: URL?
    @Published private(set) var fraction: Double = 0
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var state = State.starting

    private weak var download: WKDownload?
    private var observation: NSKeyValueObservation?

    init(download: WKDownload, accountID: UUID) {
        self.download = download
        self.accountID = accountID
        filename = download.originalRequest?.url?.lastPathComponent ?? "Tệp"
        observation = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            let total = progress.totalUnitCount
            Task { @MainActor in
                self?.fraction = fraction
                if total > 0 { self?.totalBytes = total }
            }
        }
    }

    var isActive: Bool { state == .starting || state == .running }

    func begin(at url: URL) {
        destination = url
        filename = url.lastPathComponent
        state = .running
    }

    func finish() {
        state = .finished
        fraction = 1
        observation = nil
        if let destination, let size = try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            totalBytes = Int64(size)
        }
    }

    func fail(cancelled: Bool) {
        state = cancelled ? .cancelled : .failed
        observation = nil
    }

    func cancel() {
        download?.cancel { _ in }
    }

    func reveal() {
        guard let destination, FileManager.default.fileExists(atPath: destination.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([destination])
    }

    func open() {
        guard let destination, FileManager.default.fileExists(atPath: destination.path) else { return }
        NSWorkspace.shared.open(destination)
    }
}

@MainActor
final class DownloadCenter: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    private var changes: [UUID: AnyCancellable] = [:]

    var activeCount: Int { items.filter(\.isActive).count }

    /// Average progress of running downloads, nil when nothing is running.
    var activeFraction: Double? {
        let active = items.filter(\.isActive)
        guard !active.isEmpty else { return nil }
        return active.map(\.fraction).reduce(0, +) / Double(active.count)
    }

    func track(_ download: WKDownload, accountID: UUID) -> DownloadItem {
        let item = DownloadItem(download: download, accountID: accountID)
        items.insert(item, at: 0)
        if items.count > 50 {
            for old in items[50...] { changes[old.id] = nil }
            items.removeLast(items.count - 50)
        }
        // Rows observe their own item; this keeps the toolbar button's ring and count current.
        changes[item.id] = item.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return item
    }

    func discard(_ item: DownloadItem) {
        changes[item.id] = nil
        items.removeAll { $0 === item }
    }

    func clearFinished() {
        for item in items where !item.isActive { changes[item.id] = nil }
        items.removeAll { !$0.isActive }
    }
}
