import AppKit
import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum PerfEventKind: String, CaseIterable {
    case hang, crash, webCrash, pageError, scriptError, reload, timing

    var title: String {
        switch self {
        case .hang: "Giao diện bị treo"
        case .crash: "Crash"
        case .webCrash: "Trang web bị dừng"
        case .pageError: "Lỗi tải trang"
        case .scriptError: "Lỗi script của trang"
        case .reload: "Tự tải lại trang"
        case .timing: "Thời gian thao tác"
        }
    }
}

struct PerfSample: Equatable {
    let time: Date
    /// `app`, `gpu`, `network`, or an account id.
    let process: String
    let memory: UInt64
    /// Percent of one core since the previous sample; nil for the first one.
    let cpu: Double?
}

struct PerfEvent: Equatable {
    var time = Date()
    let kind: PerfEventKind
    var account: UUID?
    var name = ""
    /// Seconds.
    var duration: Double?
    var detail = ""
}

/// Measurements kept on this Mac only (metrics.sqlite): samples for a week, events for a month.
/// Not thread-safe: PerformanceMonitor uses it from one serial queue.
final class MetricsStore: @unchecked Sendable {
    static let sampleDays = 7.0
    static let eventDays = 30.0

    private var db: OpaquePointer?

    init(url: URL) {
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
            return
        }
        run("PRAGMA journal_mode=WAL")
        run("CREATE TABLE IF NOT EXISTS samples (time REAL NOT NULL, process TEXT NOT NULL, memory INTEGER NOT NULL, cpu REAL)")
        run("CREATE INDEX IF NOT EXISTS samples_time ON samples(time)")
        run("""
            CREATE TABLE IF NOT EXISTS events (
              time REAL NOT NULL, kind TEXT NOT NULL, account TEXT NOT NULL DEFAULT '',
              name TEXT NOT NULL DEFAULT '', duration REAL, detail TEXT NOT NULL DEFAULT ''
            )
            """)
        run("CREATE INDEX IF NOT EXISTS events_time ON events(time)")
        run("CREATE TABLE IF NOT EXISTS crash_files (file TEXT PRIMARY KEY)")
    }

    deinit { sqlite3_close(db) }

    func add(_ samples: [PerfSample]) {
        guard !samples.isEmpty else { return }
        run("BEGIN")
        for sample in samples {
            run("INSERT INTO samples (time, process, memory, cpu) VALUES (?, ?, ?, ?)",
                [sample.time.timeIntervalSince1970, sample.process, Int64(clamping: sample.memory), sample.cpu as Any])
        }
        run("COMMIT")
    }

    func add(_ event: PerfEvent) {
        run("INSERT INTO events (time, kind, account, name, duration, detail) VALUES (?, ?, ?, ?, ?, ?)",
            [event.time.timeIntervalSince1970, event.kind.rawValue, event.account?.uuidString ?? "", event.name,
             event.duration as Any, event.detail])
    }

    func samples(since: Date) -> [PerfSample] {
        var result: [PerfSample] = []
        run("SELECT time, process, memory, cpu FROM samples WHERE time >= ? ORDER BY time", [since.timeIntervalSince1970]) { stmt in
            result.append(PerfSample(
                time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                process: Self.text(stmt, 1),
                memory: UInt64(max(0, sqlite3_column_int64(stmt, 2))),
                cpu: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 3)
            ))
        }
        return result
    }

    /// Newest first.
    func events(since: Date, limit: Int = 20_000) -> [PerfEvent] {
        var result: [PerfEvent] = []
        run("SELECT time, kind, account, name, duration, detail FROM events WHERE time >= ? ORDER BY time DESC LIMIT ?",
            [since.timeIntervalSince1970, limit]) { stmt in
            guard let kind = PerfEventKind(rawValue: Self.text(stmt, 1)) else { return }
            result.append(PerfEvent(
                time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                kind: kind,
                account: UUID(uuidString: Self.text(stmt, 2)),
                name: Self.text(stmt, 3),
                duration: sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 4),
                detail: Self.text(stmt, 5)
            ))
        }
        return result
    }

    func knowsCrashFile(_ name: String) -> Bool {
        var found = false
        run("SELECT 1 FROM crash_files WHERE file = ?", [name]) { _ in found = true }
        return found
    }

    func rememberCrashFile(_ name: String) {
        run("INSERT OR IGNORE INTO crash_files (file) VALUES (?)", [name])
    }

    func prune(now: Date = Date()) {
        run("DELETE FROM samples WHERE time < ?", [now.addingTimeInterval(-Self.sampleDays * 86_400).timeIntervalSince1970])
        run("DELETE FROM events WHERE time < ?", [now.addingTimeInterval(-Self.eventDays * 86_400).timeIntervalSince1970])
    }

    /// Crash files stay remembered so old reports are not counted again.
    func deleteAll() {
        run("DELETE FROM samples")
        run("DELETE FROM events")
    }

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        guard let raw = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: raw)
    }

    @discardableResult
    private func run(_ sql: String, _ binds: [Any] = [], row: ((OpaquePointer) -> Void)? = nil) -> Bool {
        guard let db else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
            sqlite3_finalize(statement)
            return false
        }
        defer { sqlite3_finalize(stmt) }
        for (offset, value) in binds.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
            case let value as Double: sqlite3_bind_double(stmt, index, value)
            case let value as Int64: sqlite3_bind_int64(stmt, index, value)
            case let value as Int: sqlite3_bind_int64(stmt, index, Int64(value))
            default: sqlite3_bind_null(stmt, index)
            }
        }
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_ROW {
                row?(stmt)
            } else {
                return code == SQLITE_DONE
            }
        }
    }
}

/// Summary of a period of measurements, for Settings › Hiệu năng and AI assistants.
struct PerformanceReport {
    struct ProcessStats {
        let process: String
        let latest: UInt64
        let latestTime: Date
        let average: UInt64
        let peak: UInt64
        let cpuAverage: Double?
        let cpuPeak: Double?
        /// Average memory per slice of the period, oldest first.
        let series: [UInt64]
    }

    struct Timing {
        let name: String
        let account: UUID?
        let count: Int
        let median: Double
        let p95: Double
        let max: Double
    }

    let from: Date
    let to: Date
    /// Most memory first.
    let processes: [ProcessStats]
    /// Everything except timings, newest first.
    let events: [PerfEvent]
    let counts: [PerfEventKind: Int]
    let timings: [Timing]
    let longestHang: Double

    /// Processes measured in the last three minutes (sampling runs every minute).
    var current: [ProcessStats] { processes.filter { to.timeIntervalSince($0.latestTime) < 180 } }
    var memoryNow: UInt64 { current.reduce(0) { $0 + $1.latest } }
    var cpuNow: Double? {
        let values = current.compactMap(\.cpuAverage)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    static func build(samples: [PerfSample], events: [PerfEvent], from: Date, to: Date, slices: Int = 48) -> PerformanceReport {
        let span = max(to.timeIntervalSince(from), 1)
        let processes = Dictionary(grouping: samples, by: \.process).map { process, list -> ProcessStats in
            let sorted = list.sorted { $0.time < $1.time }
            let memories = sorted.map { Double($0.memory) }
            let cpus = sorted.compactMap(\.cpu)
            var buckets = [(sum: Double, count: Int)](repeating: (0, 0), count: slices)
            for sample in sorted {
                let index = min(slices - 1, max(0, Int(sample.time.timeIntervalSince(from) / span * Double(slices))))
                buckets[index].sum += Double(sample.memory)
                buckets[index].count += 1
            }
            return ProcessStats(
                process: process,
                latest: sorted.last?.memory ?? 0,
                latestTime: sorted.last?.time ?? from,
                average: UInt64(memories.reduce(0, +) / Double(max(memories.count, 1))),
                peak: sorted.map(\.memory).max() ?? 0,
                cpuAverage: cpus.isEmpty ? nil : cpus.reduce(0, +) / Double(cpus.count),
                cpuPeak: cpus.max(),
                series: buckets.filter { $0.count > 0 }.map { UInt64($0.sum / Double($0.count)) }
            )
        }
        .sorted { ($0.average, $0.process) > ($1.average, $1.process) }

        let timed = events.filter { $0.kind == .timing && $0.duration != nil }
        var timings = Dictionary(grouping: timed, by: \.name).map { name, list in
            timing(name, account: nil, list.compactMap(\.duration))
        }
        // Page loads also per account: one slow service should not hide in the overall figure.
        for (account, list) in Dictionary(grouping: timed.filter { $0.name == "pageLoad" && $0.account != nil }, by: { $0.account! }) {
            timings.append(timing("pageLoad", account: account, list.compactMap(\.duration)))
        }
        timings.sort { ($0.name, $0.account?.uuidString ?? "") < ($1.name, $1.account?.uuidString ?? "") }

        let incidents = events.filter { $0.kind != .timing }.sorted { $0.time > $1.time }
        return PerformanceReport(
            from: from, to: to, processes: processes, events: incidents,
            counts: Dictionary(grouping: incidents, by: \.kind).mapValues(\.count),
            timings: timings,
            longestHang: incidents.filter { $0.kind == .hang }.compactMap(\.duration).max() ?? 0
        )
    }

    private static func timing(_ name: String, account: UUID?, _ durations: [Double]) -> Timing {
        let sorted = durations.sorted()
        return Timing(name: name, account: account, count: sorted.count,
                      median: percentile(sorted, 0.5), p95: percentile(sorted, 0.95), max: sorted.last ?? 0)
    }

    /// Nearest-rank percentile of an ascending list.
    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let rank = Int((fraction * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    // MARK: Names

    static func processTitle(_ process: String, accountName: (UUID) -> String?) -> String {
        switch process {
        case "app": "ChatDock"
        case "gpu": "Đồ hoạ WebKit (dùng chung)"
        case "network": "Mạng WebKit (dùng chung)"
        default: UUID(uuidString: process).flatMap(accountName) ?? "Tài khoản đã xoá"
        }
    }

    static func timingTitle(_ name: String) -> String {
        switch name {
        case "launch": return "Mở app tới khi trang đầu tiên tải xong"
        case "pageLoad": return "Tải trang"
        default:
            if name.hasPrefix("control.") {
                let method = String(name.dropFirst("control.".count))
                return "Trình AI: " + (RemoteControl.methods[method]?.label ?? method)
            }
            return name
        }
    }

    static func operationTitle(_ operation: String) -> String {
        switch operation {
        case "switch": "khi chuyển tài khoản"
        case "wake": "khi đánh thức tài khoản"
        case "timer": "lúc kiểm tra định kỳ"
        case "notification": "khi nhận thông báo"
        default: operation.isEmpty ? "" : "khi \(operation)"
        }
    }

    // MARK: JSON (MCP and export)

    /// `name` gives an account's name and service; accounts in `hidden` are left out entirely.
    func json(hours: Int, hidden: Set<UUID> = [], name: (UUID) -> (name: String, service: String)?) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        let mb = { (bytes: UInt64) in (Double(bytes) / 1_048_576).rounded() }
        let round1 = { (value: Double) in (value * 10).rounded() / 10 }
        func visible(_ account: UUID?) -> Bool { account.map { !hidden.contains($0) } ?? true }
        func describe(_ account: UUID?) -> [String: Any] {
            guard let account else { return [:] }
            if let info = name(account) { return ["account": info.name, "service": info.service] }
            return ["account": "(deleted account)"]
        }

        let shown = processes.filter { visible(UUID(uuidString: $0.process)) }
        let currentShown = current.filter { visible(UUID(uuidString: $0.process)) }
        let processList: [[String: Any]] = shown.map { stats in
            var item: [String: Any] = [
                "memoryMB": ["average": mb(stats.average), "peak": mb(stats.peak),
                             "now": to.timeIntervalSince(stats.latestTime) < 180 ? mb(stats.latest) as Any : NSNull()],
            ]
            if let average = stats.cpuAverage, let peak = stats.cpuPeak {
                item["cpuPercent"] = ["average": round1(average), "peak": round1(peak)]
            }
            if let account = UUID(uuidString: stats.process) {
                item["kind"] = "account page"
                item.merge(describe(account)) { $1 }
            } else {
                item["kind"] = ["app": "ChatDock app", "gpu": "WebKit GPU (shared by all pages)",
                                "network": "WebKit networking (shared by all pages)"][stats.process] ?? stats.process
            }
            return item
        }
        let shownEvents = events.filter { visible($0.account) }
        let eventList: [[String: Any]] = shownEvents.prefix(60).map { event in
            var item: [String: Any] = ["time": formatter.string(from: event.time), "kind": event.kind.rawValue]
            if !event.name.isEmpty { item["name"] = event.name }
            if let duration = event.duration { item["seconds"] = round1(duration) }
            if !event.detail.isEmpty { item["detail"] = event.detail }
            item.merge(describe(event.account)) { $1 }
            return item
        }
        let timingList: [[String: Any]] = timings.filter { visible($0.account) }.map { timing in
            var item: [String: Any] = [
                "name": timing.name, "count": timing.count,
                "medianSeconds": round1(timing.median), "p95Seconds": round1(timing.p95),
                "maxSeconds": round1(timing.max),
            ]
            item.merge(describe(timing.account)) { $1 }
            return item
        }
        var counts: [String: Int] = [:]
        for kind in PerfEventKind.allCases where kind != .timing {
            counts[kind.rawValue] = shownEvents.filter { $0.kind == kind }.count
        }
        return [
            "period": ["from": formatter.string(from: from), "to": formatter.string(from: to), "hours": hours],
            "memoryNowMB": mb(currentShown.reduce(0) { $0 + $1.latest }),
            "processes": processList,
            "incidentCounts": counts,
            "longestHangSeconds": round1(longestHang),
            "incidents": eventList,
            "timings": timingList,
            "notes": [
                "Memory is each process's footprint (what Activity Monitor shows); CPU is percent of one core, sampled every minute.",
                "hang: ChatDock's window stopped responding for at least 0.5 s. crash: a macOS crash report of ChatDock or one of its WebKit processes. webCrash: an account's web page process died and was reloaded. pageError: a page failed to load. scriptError: an uncaught JavaScript error in a service's own page (usually harmless). reload: ChatDock reloaded a page by itself (stuck, lost connection, network back).",
                "Timings: launch = from opening the app until the first page finished loading; pageLoad = one page load; control.* = AI requests.",
            ],
        ]
    }
}

/// Measures ChatDock while it runs. Writes go to a background queue; nothing leaves the Mac.
@MainActor
final class PerformanceMonitor {
    static let sampleInterval: TimeInterval = 60

    private let store: MetricsStore
    private let queue = DispatchQueue(label: "chatdock.performance", qos: .utility)
    private let log: DiagnosticsLog
    private let launchedAt = Date()
    private var launchRecorded = false
    private var timer: Timer?
    private var ticks = 0
    private var sessions: () -> [(account: UUID, pid: pid_t)] = { [] }
    private lazy var watchdog = HangWatchdog { [weak self, log] seconds, operation in
        log.write("hang", ["seconds": (seconds * 10).rounded() / 10, "operation": operation ?? ""])
        let event = PerfEvent(kind: .hang, name: operation ?? "", duration: seconds)
        Task { @MainActor in self?.record(event) }
    }

    /// Only touched on `queue`.
    private final class SamplerState: @unchecked Sendable {
        var lastCPU: [pid_t: (time: Date, cpu: TimeInterval)] = [:]
        var shared: [(pid: pid_t, kind: WebKitProcesses.Kind)] = []
        var sharedFoundAt = Date.distantPast
    }

    private let state = SamplerState()

    init(url: URL, log: DiagnosticsLog) {
        store = MetricsStore(url: url)
        self.log = log
    }

    func start(sessions: @escaping () -> [(account: UUID, pid: pid_t)]) {
        self.sessions = sessions
        watchdog.start()
        queue.async { [store] in store.prune() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.sampleNow()
            self?.scanCrashReports()
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 5
    }

    func stop() {
        timer?.invalidate()
        watchdog.stop()
    }

    private func tick() {
        ticks += 1
        sampleNow()
        if ticks % 60 == 0 {
            queue.async { [store] in store.prune() }
            scanCrashReports()
        }
    }

    // MARK: Recording

    func record(_ event: PerfEvent) {
        queue.async { [store] in store.add(event) }
    }

    func timing(_ name: String, account: UUID? = nil, seconds: TimeInterval) {
        guard seconds >= 0 else { return }
        record(PerfEvent(kind: .timing, account: account, name: name, duration: seconds))
    }

    /// The first page load after launch also gives the launch time.
    func pageLoaded(_ account: UUID, seconds: TimeInterval) {
        timing("pageLoad", account: account, seconds: seconds)
        if !launchRecorded {
            launchRecorded = true
            timing("launch", seconds: Date().timeIntervalSince(launchedAt))
        }
    }

    /// Names what the main thread is doing, so a hang meanwhile says where it happened. Hand the
    /// result to `endOperation` when done.
    func beginOperation(_ operation: String) -> String? {
        let previous = watchdog.currentOperation
        watchdog.currentOperation = operation
        return previous
    }

    func endOperation(_ previous: String?) { watchdog.currentOperation = previous }

    // MARK: Sampling

    func sampleNow() {
        let pages = sessions()
        let state = state
        queue.async { [store] in
            let now = Date()
            if now.timeIntervalSince(state.sharedFoundAt) > 300 || state.shared.contains(where: { ProcessUsage.read($0.pid) == nil }) {
                state.shared = WebKitProcesses.shared()
                state.sharedFoundAt = now
            }
            var targets: [(process: String, pid: pid_t)] = [("app", getpid())]
            targets += state.shared.map { ($0.kind.rawValue, $0.pid) }
            targets += pages.map { ($0.account.uuidString, $0.pid) }
            var seen = Set<pid_t>()
            var samples: [PerfSample] = []
            for target in targets where target.pid > 0 && seen.insert(target.pid).inserted {
                guard let usage = ProcessUsage.read(target.pid) else { continue }
                let cpu = state.lastCPU[target.pid].flatMap {
                    ProcessUsage.cpuPercent(from: $0, to: (now, usage.cpuTime))
                }
                state.lastCPU[target.pid] = (now, usage.cpuTime)
                samples.append(PerfSample(time: now, process: target.process, memory: usage.footprint, cpu: cpu))
            }
            state.lastCPU = state.lastCPU.filter { seen.contains($0.key) }
            store.add(samples)
        }
    }

    // MARK: Crash reports

    nonisolated static let crashFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports")

    func scanCrashReports(folder: URL = PerformanceMonitor.crashFolder) {
        let log = log
        queue.async { [store] in
            let manager = FileManager.default
            let cutoff = Date().addingTimeInterval(-MetricsStore.eventDays * 86_400)
            guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            for file in files where file.pathExtension == "ips" {
                let name = file.lastPathComponent
                guard name.hasPrefix("ChatDock") || name.hasPrefix("com.apple.WebKit"), !store.knowsCrashFile(name) else { continue }
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                guard modified > cutoff else { continue }
                store.rememberCrashFile(name)
                guard let text = try? String(contentsOf: file, encoding: .utf8),
                      let report = CrashReport.parse(text, file: name) else { continue }
                var detail = [report.exception, report.reason].filter { !$0.isEmpty }.joined(separator: " · ")
                if !report.frames.isEmpty { detail += "\n" + report.frames.joined(separator: "\n") }
                store.add(PerfEvent(time: report.time, kind: .crash, name: report.process, detail: detail))
                log.write("crash.found", ["process": report.process, "file": name])
            }
        }
    }

    // MARK: Reading

    func report(hours: Int) async -> PerformanceReport {
        let to = Date()
        let from = to.addingTimeInterval(-Double(hours) * 3600)
        return await withCheckedContinuation { continuation in
            queue.async { [store] in
                continuation.resume(returning: PerformanceReport.build(
                    samples: store.samples(since: from), events: store.events(since: from), from: from, to: to
                ))
            }
        }
    }

    func clear() {
        queue.async { [store] in store.deleteAll() }
    }
}
