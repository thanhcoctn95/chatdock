@testable import ChatDock
import XCTest

final class PerformanceTests: XCTestCase {
    func testReadsMemoryAndCPUOfOwnProcess() {
        let usage = ProcessUsage.read(getpid())
        XCTAssertNotNil(usage)
        XCTAssertGreaterThan(usage?.footprint ?? 0, 1_000_000)
        XCTAssertGreaterThan(usage?.cpuTime ?? 0, 0)
        XCTAssertNil(ProcessUsage.read(0))
        let start = Date()
        XCTAssertEqual(ProcessUsage.cpuPercent(from: (start, 1), to: (start.addingTimeInterval(10), 3)) ?? 0, 20, accuracy: 0.001)
        XCTAssertNil(ProcessUsage.cpuPercent(from: (start, 1), to: (start.addingTimeInterval(0.1), 3)))
        XCTAssertNil(ProcessUsage.cpuPercent(from: (start, 3), to: (start.addingTimeInterval(10), 1)))
    }

    func testCrashReportKeepsOnlyChatDockAndItsWebKitProcesses() throws {
        func ips(_ process: String, responsible: String) -> String {
            let header = #"{"bug_type":"309","timestamp":"2026-12-09 10:11:12.00 +0700","name":"\#(process)"}"#
            let body: [String: Any] = [
                "procName": process, "responsibleProc": responsible, "faultingThread": 0,
                "exception": ["type": "EXC_BAD_ACCESS", "signal": "SIGSEGV"],
                "termination": ["indicator": "Segmentation fault: 11"],
                "usedImages": [["name": "ChatDock"], ["name": "WebKit"]],
                "threads": [["frames": [["imageIndex": 0, "symbol": "AppModel.select"], ["imageIndex": 1, "imageOffset": 255]]]],
            ]
            let data = try! JSONSerialization.data(withJSONObject: body)
            return header + "\n" + String(decoding: data, as: UTF8.self)
        }
        let app = try XCTUnwrap(CrashReport.parse(ips("ChatDock", responsible: "ChatDock")))
        XCTAssertEqual(app.process, "ChatDock")
        XCTAssertEqual(app.exception, "EXC_BAD_ACCESS SIGSEGV")
        XCTAssertEqual(app.reason, "Segmentation fault: 11")
        XCTAssertEqual(app.frames, ["AppModel.select (ChatDock)", "0xff (WebKit)"])
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 9; parts.hour = 10; parts.minute = 11; parts.second = 12
        parts.timeZone = TimeZone(secondsFromGMT: 7 * 3600)
        XCTAssertEqual(app.time, Calendar(identifier: .gregorian).date(from: parts))
        XCTAssertNotNil(CrashReport.parse(ips("com.apple.WebKit.WebContent", responsible: "ChatDock")))
        XCTAssertNil(CrashReport.parse(ips("com.apple.WebKit.WebContent", responsible: "Safari")))
        XCTAssertNil(CrashReport.parse(ips("Safari", responsible: "Safari")))
        XCTAssertNil(CrashReport.parse("not a report"))
    }

    func testStoreSummarisesAndPrunes() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("metrics-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = MetricsStore(url: url)
        let now = Date()
        let account = UUID()
        let mb: UInt64 = 1_048_576
        store.add([
            PerfSample(time: now.addingTimeInterval(-9 * 86_400), process: "app", memory: 999 * mb, cpu: 90),
            PerfSample(time: now.addingTimeInterval(-120), process: account.uuidString, memory: 100 * mb, cpu: nil),
            PerfSample(time: now.addingTimeInterval(-60), process: account.uuidString, memory: 300 * mb, cpu: 10),
            PerfSample(time: now.addingTimeInterval(-60), process: "app", memory: 50 * mb, cpu: 2),
            PerfSample(time: now.addingTimeInterval(-7200), process: "gpu", memory: 80 * mb, cpu: 1),
        ])
        store.add(PerfEvent(time: now.addingTimeInterval(-40 * 86_400), kind: .hang, duration: 9))
        store.add(PerfEvent(time: now.addingTimeInterval(-30), kind: .hang, name: "switch", duration: 1.5))
        store.add(PerfEvent(time: now.addingTimeInterval(-20), kind: .hang, duration: 0.7))
        store.add(PerfEvent(time: now.addingTimeInterval(-10), kind: .webCrash, account: account))
        for (index, seconds) in [1.0, 2, 3, 4, 10].enumerated() {
            store.add(PerfEvent(time: now.addingTimeInterval(-Double(index)), kind: .timing, account: account, name: "pageLoad", duration: seconds))
        }
        store.prune(now: now)
        XCTAssertFalse(store.knowsCrashFile("x.ips"))
        store.rememberCrashFile("x.ips")
        store.rememberCrashFile("x.ips")
        XCTAssertTrue(store.knowsCrashFile("x.ips"))

        let report = PerformanceReport.build(
            samples: store.samples(since: now.addingTimeInterval(-30 * 86_400)),
            events: store.events(since: now.addingTimeInterval(-60 * 86_400)),
            from: now.addingTimeInterval(-86_400), to: now
        )
        XCTAssertEqual(report.processes.map(\.process), [account.uuidString, "gpu", "app"])
        let page = report.processes[0]
        XCTAssertEqual([page.latest, page.average, page.peak], [300 * mb, 200 * mb, 300 * mb])
        XCTAssertEqual(page.cpuAverage, 10)
        XCTAssertEqual(page.series.count, 1)
        // The old 999 MB sample was pruned; the GPU sample is two hours old, so not current.
        XCTAssertEqual(report.processes.first { $0.process == "app" }?.peak, 50 * mb)
        XCTAssertEqual(report.memoryNow, 350 * mb)
        XCTAssertEqual(report.counts[.hang], 2)
        XCTAssertEqual(report.counts[.webCrash], 1)
        XCTAssertNil(report.counts[.timing])
        XCTAssertEqual(report.longestHang, 1.5)
        XCTAssertEqual(report.events.first?.kind, .webCrash)
        let overall = report.timings.first { $0.name == "pageLoad" && $0.account == nil }
        XCTAssertEqual(overall?.count, 5)
        XCTAssertEqual(overall?.median, 3)
        XCTAssertEqual(overall?.p95, 10)
        XCTAssertEqual(report.timings.first { $0.account == account }?.max, 10)

        let zalo = Account(id: account, serviceID: "zalo", name: "Zalo")
        let json = report.json(hours: 24, accounts: [zalo])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(json))
        XCTAssertEqual((json["incidentCounts"] as? [String: Int])?["hang"], 2)
        XCTAssertEqual((json["processes"] as? [[String: Any]])?.first?["account"] as? String, "Zalo")
        let hiddenReport = PerformanceReport.build(
            samples: store.samples(since: now.addingTimeInterval(-30 * 86_400)),
            events: store.events(since: now.addingTimeInterval(-60 * 86_400)),
            from: now.addingTimeInterval(-86_400), to: now, hiding: [account]
        )
        XCTAssertTrue(hiddenReport.timings.isEmpty)
        let hidden = hiddenReport.json(hours: 24, accounts: [zalo])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(hidden))
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: hidden), as: UTF8.self)
        XCTAssertFalse(text.contains("Zalo"))
        XCTAssertEqual((hidden["incidentCounts"] as? [String: Int])?["webCrash"], 0)
        XCTAssertEqual(hidden["memoryNowMB"] as? Double, 50)

        let open = store.add(PerfEvent(time: now, kind: .hang, duration: 10, detail: "ongoing"))
        XCTAssertGreaterThan(open, 0)
        store.finish(row: open, duration: 42)
        XCTAssertEqual(store.events(since: now.addingTimeInterval(-1)).first { $0.kind == .hang }?.duration, 42)
        XCTAssertEqual(store.events(since: now.addingTimeInterval(-1)).first { $0.kind == .hang }?.detail, "")

        store.delete(account: account)
        XCTAssertFalse(store.samples(since: .distantPast).contains { $0.process == account.uuidString })
        XCTAssertFalse(store.events(since: .distantPast).contains { $0.account == account })
        XCTAssertTrue(store.samples(since: .distantPast).contains { $0.process == "app" })

        store.deleteAll()
        XCTAssertTrue(store.samples(since: .distantPast).isEmpty)
        XCTAssertTrue(store.knowsCrashFile("x.ips"))
    }

    func testPercentileUsesNearestRank() {
        XCTAssertEqual(PerformanceReport.percentile([], 0.5), 0)
        XCTAssertEqual(PerformanceReport.percentile([4], 0.95), 4)
        XCTAssertEqual(PerformanceReport.percentile([1, 2, 3, 4], 0.5), 2)
        XCTAssertEqual(PerformanceReport.percentile(Array(1...100).map(Double.init), 0.95), 95)
    }

    func testWatchdogReportsABlockedMainThread() {
        let hang = expectation(description: "hang")
        let lock = NSLock()
        var reported: [(Double, String?)] = []
        let watchdog = HangWatchdog { seconds, operation, ongoing in
            XCTAssertFalse(ongoing)
            lock.withLock { reported.append((seconds, operation)) }
            hang.fulfill()
        }
        watchdog.start()
        defer { watchdog.stop() }
        // Let the watchdog get going, then block the main thread past the threshold.
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        watchdog.currentOperation = "switch"
        Thread.sleep(forTimeInterval: 1.2)
        watchdog.currentOperation = nil
        wait(for: [hang], timeout: 3)
        let first = lock.withLock { reported.first }
        XCTAssertGreaterThanOrEqual(first?.0 ?? 0, 0.5)
        XCTAssertEqual(first?.1, "switch")
    }

    func testWatchdogReportsAHangStillGoingOn() {
        let ended = expectation(description: "ended")
        let lock = NSLock()
        var calls: [(Double, Bool)] = []
        let watchdog = HangWatchdog(ongoingAfter: 1) { seconds, _, ongoing in
            lock.withLock { calls.append((seconds, ongoing)) }
            if !ongoing { ended.fulfill() }
        }
        watchdog.start()
        defer { watchdog.stop() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        Thread.sleep(forTimeInterval: 1.6)
        wait(for: [ended], timeout: 3)
        let seen = lock.withLock { calls }
        XCTAssertEqual(seen.map(\.1), [true, false])
        XCTAssertEqual(seen.first?.0, 1)
        XCTAssertGreaterThanOrEqual(seen.last?.0 ?? 0, 1.3)
    }

    func testScanFindsNewCrashReportsOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crashes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = #"{"bug_type":"309","timestamp":"2026-12-09 10:11:12.00 +0700"}"#
        let body = #"{"procName":"ChatDock","exception":{"type":"EXC_CRASH","signal":"SIGABRT"},"threads":[],"usedImages":[]}"#
        try (header + "\n" + body).write(to: folder.appendingPathComponent("ChatDock-2026-12-09-101112.ips"), atomically: true, encoding: .utf8)
        try "ignored".write(to: folder.appendingPathComponent("Safari-2026.ips"), atomically: true, encoding: .utf8)
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let monitor = await PerformanceMonitor(
            url: support.appendingPathComponent("metrics.sqlite"), log: DiagnosticsLog(url: support.appendingPathComponent("d.jsonl")),
            crashFolder: folder
        )
        await monitor.scanCrashReports()
        await monitor.scanCrashReports()
        let report = await monitor.report(hours: 24 * 365 * 10)
        XCTAssertEqual(report.counts[.crash], 1)
        XCTAssertEqual(report.events.first?.name, "ChatDock")
        XCTAssertEqual(report.events.first?.detail, "EXC_CRASH SIGABRT")
    }
}
