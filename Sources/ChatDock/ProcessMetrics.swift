import Darwin
import Foundation

/// Memory and CPU time of one process, readable for any process of the same user.
struct ProcessUsage: Equatable {
    /// Bytes; what Activity Monitor shows as Memory.
    let footprint: UInt64
    /// User plus system time, in seconds.
    let cpuTime: TimeInterval

    static func read(_ pid: pid_t) -> ProcessUsage? {
        guard pid > 0 else { return nil }
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        return ProcessUsage(footprint: info.ri_phys_footprint, cpuTime: Double(info.ri_user_time + info.ri_system_time) * secondsPerTick)
    }

    /// rusage times count Mach absolute time units, which are not nanoseconds on Apple silicon.
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
    }()

    /// Percent of one core used between two readings.
    static func cpuPercent(from old: (time: Date, cpu: TimeInterval), to new: (time: Date, cpu: TimeInterval)) -> Double? {
        let wall = new.time.timeIntervalSince(old.time)
        guard wall > 0.5, new.cpu >= old.cpu else { return nil }
        return (new.cpu - old.cpu) / wall * 100
    }
}

/// WebKit's GPU and network processes, shared by every page of the app.
enum WebKitProcesses {
    enum Kind: String { case gpu, network }

    static func shared() -> [(pid: pid_t, kind: Kind)] {
        guard let responsible else { return [] }
        let owner = getpid()
        let size = proc_listallpids(nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var result: [(pid: pid_t, kind: Kind)] = []
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let name = String(cString: path)
            let kind: Kind? = name.hasSuffix("/com.apple.WebKit.GPU") ? .gpu : name.hasSuffix("/com.apple.WebKit.Networking") ? .network : nil
            guard let kind, responsible(pid) == owner else { continue }
            result.append((pid, kind))
        }
        return result
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// Private but long-standing libSystem call (Activity Monitor groups helper processes with it).
    /// Without it the shared processes are simply not measured.
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
}

/// Notices when the main thread stops answering: a background thread keeps posting a block to it
/// and times how long the block waits.
final class HangWatchdog: @unchecked Sendable {
    /// Shorter stalls are not counted (Apple counts 250 ms and up as a hang; half a second is what
    /// people notice while typing or switching).
    static let threshold: TimeInterval = 0.5
    /// Pause between probes. A hang is timed from the probe that caught it, so it reads at most
    /// this much short.
    static let probeInterval: TimeInterval = 0.25

    /// After this long a hang is reported while still going on (`ongoing`), in case it never ends;
    /// it is reported again once over.
    private let ongoingAfter: TimeInterval
    private let lock = NSLock()
    private var running = false
    private var operation: String?
    private let onHang: @Sendable (_ seconds: TimeInterval, _ operation: String?, _ ongoing: Bool) -> Void

    init(ongoingAfter: TimeInterval = 10,
         onHang: @escaping @Sendable (_ seconds: TimeInterval, _ operation: String?, _ ongoing: Bool) -> Void) {
        self.ongoingAfter = ongoingAfter
        self.onHang = onHang
    }

    /// What the main thread is doing, reported with a hang that starts meanwhile.
    var currentOperation: String? {
        get { lock.withLock { operation } }
        set { lock.withLock { operation = newValue } }
    }

    func start() {
        let alreadyRunning = lock.withLock { () -> Bool in
            defer { running = true }
            return running
        }
        guard !alreadyRunning else { return }
        let thread = Thread { [weak self] in self?.loop() }
        thread.name = "ChatDock hang watchdog"
        thread.qualityOfService = .utility
        thread.start()
    }

    func stop() { lock.withLock { running = false } }

    private func loop() {
        while lock.withLock({ running }) {
            let answered = DispatchSemaphore(value: 0)
            // DispatchTime stops while the Mac sleeps, so sleeping is never counted as a hang.
            let sent = DispatchTime.now()
            DispatchQueue.main.async { answered.signal() }
            if answered.wait(timeout: sent + Self.threshold) == .timedOut {
                let operation = currentOperation
                if answered.wait(timeout: sent + ongoingAfter) == .timedOut {
                    onHang(ongoingAfter, operation, true)
                    answered.wait()
                }
                let seconds = Double(DispatchTime.now().uptimeNanoseconds - sent.uptimeNanoseconds) / 1e9
                onHang(seconds, operation, false)
            }
            Thread.sleep(forTimeInterval: Self.probeInterval)
        }
    }
}

/// Crash reports macOS wrote for ChatDock, or for a WebKit process working for it.
struct CrashReport: Equatable {
    let time: Date
    let process: String
    let exception: String
    let reason: String
    let frames: [String]

    private static let appName = "ChatDock"

    /// `.ips`: one JSON header line, then the JSON report.
    static func parse(_ text: String) -> CrashReport? {
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let header = try? JSONSerialization.jsonObject(with: Data(parts[0].utf8)) as? [String: Any],
              header["bug_type"] as? String == "309",
              let body = try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? [String: Any]
        else { return nil }
        let process = body["procName"] as? String ?? header["name"] as? String ?? ""
        let ours = process == appName || (process.hasPrefix("com.apple.WebKit") && body["responsibleProc"] as? String == appName)
        guard ours else { return nil }
        let exception = body["exception"] as? [String: Any] ?? [:]
        let termination = body["termination"] as? [String: Any] ?? [:]
        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        let threads = body["threads"] as? [[String: Any]] ?? []
        let faulting = body["faultingThread"] as? Int ?? 0
        let frames = (threads.indices.contains(faulting) ? threads[faulting]["frames"] as? [[String: Any]] ?? [] : [])
            .prefix(8)
            .map { frame -> String in
                let index = frame["imageIndex"] as? Int ?? -1
                let image = images.indices.contains(index) ? images[index] : "?"
                return "\(frame["symbol"] as? String ?? "0x\(String(frame["imageOffset"] as? Int ?? 0, radix: 16))") (\(image))"
            }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        let time = (header["timestamp"] as? String).flatMap(formatter.date(from:)) ?? Date()
        return CrashReport(
            time: time, process: process,
            exception: [exception["type"] as? String, exception["signal"] as? String].compactMap { $0 }.joined(separator: " "),
            reason: termination["indicator"] as? String ?? "",
            frames: Array(frames)
        )
    }
}
