import XCTest
@testable import ChatDock

final class SettingsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return calendar
    }()

    /// 2024-06-03 is a Monday (weekday 2).
    private func date(day: Int = 3, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2024, month: 6, day: day, hour: hour, minute: minute))!
    }

    private func quiet(_ date: Date, _ start: Int, _ end: Int, _ days: Set<Int> = Set(1...7)) -> Bool {
        AppSettings.isQuiet(at: date, start: start, end: end, days: days, calendar: calendar)
    }

    func testSameDayWindow() {
        XCTAssertFalse(quiet(date(11, 59), 12 * 60, 13 * 60))
        XCTAssertTrue(quiet(date(12, 0), 12 * 60, 13 * 60))
        XCTAssertTrue(quiet(date(12, 59), 12 * 60, 13 * 60))
        XCTAssertFalse(quiet(date(13, 0), 12 * 60, 13 * 60))
        XCTAssertFalse(quiet(date(12, 30), 12 * 60, 13 * 60, [1, 3, 4, 5, 6, 7]), "Monday not selected")
    }

    func testOvernightWindowBelongsToStartDay() {
        let weekdays: Set = [2, 3, 4, 5, 6]
        XCTAssertTrue(quiet(date(23, 0), 22 * 60, 7 * 60, weekdays), "Monday night")
        XCTAssertTrue(quiet(date(day: 4, 6, 59), 22 * 60, 7 * 60, weekdays), "Tuesday morning, started Monday")
        XCTAssertFalse(quiet(date(day: 4, 7, 0), 22 * 60, 7 * 60, weekdays))
        XCTAssertFalse(quiet(date(day: 3, 6, 0), 22 * 60, 7 * 60, weekdays), "Monday morning, started Sunday")
        XCTAssertFalse(quiet(date(day: 8, 23, 0), 22 * 60, 7 * 60, weekdays), "Saturday night")
        XCTAssertTrue(quiet(date(day: 8, 3, 0), 22 * 60, 7 * 60, weekdays), "Saturday morning, started Friday")
        XCTAssertFalse(quiet(date(21, 59), 22 * 60, 7 * 60, weekdays))
    }

    func testEqualStartAndEndMeansWholeDay() {
        XCTAssertTrue(quiet(date(0, 0), 9 * 60, 9 * 60, [2]))
        XCTAssertTrue(quiet(date(23, 59), 9 * 60, 9 * 60, [2]))
        XCTAssertFalse(quiet(date(day: 4, 12, 0), 9 * 60, 9 * 60, [2]))
    }

    func testQuietHoursNeedTheSwitch() {
        var settings = AppSettings()
        settings.quietStart = 0
        settings.quietEnd = 0
        XCTAssertFalse(settings.isQuiet(at: date(12, 0)))
        settings.quietHoursEnabled = true
        XCTAssertTrue(settings.isQuiet(at: date(12, 0)))
    }

    func testOldProfileDecodesWithDefaults() throws {
        let json = #"{"notificationsEnabled":false,"sleepAfterMinutes":10}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertFalse(settings.notificationsEnabled)
        XCTAssertEqual(settings.sleepAfterMinutes, 10)
        XCTAssertTrue(settings.menuBarIcon)
        XCTAssertFalse(settings.confirmQuit)
        XCTAssertTrue(settings.notificationPreview)
        XCTAssertFalse(settings.quietHoursEnabled)
        XCTAssertEqual(settings.quietStart, 22 * 60)
        XCTAssertEqual(settings.quietEnd, 7 * 60)
        XCTAssertEqual(settings.quietDays, Set(1...7))
        XCTAssertFalse(settings.lockEnabled)
        XCTAssertEqual(settings.autoLockMinutes, 15)
        XCTAssertTrue(settings.lockWithScreen)
    }

    func testSettingsRoundTrip() throws {
        var settings = AppSettings()
        settings.quietHoursEnabled = true
        settings.quietDays = [1, 7]
        settings.lockEnabled = true
        settings.autoLockMinutes = 0
        settings.blurWhenInactive = true
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    func testStorageUsageSplitsCacheFromData() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chatdock-storage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let store = StorageMeter.folder(for: id, in: root)
        XCTAssertEqual(store.lastPathComponent, id.uuidString.lowercased())

        func write(_ path: String, bytes: Int) throws {
            let file = store.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: bytes).write(to: file)
        }
        try write("NetworkCache/Version 17/Records/a", bytes: 200_000)
        try write("MediaCache/b", bytes: 100_000)
        try write("IndexedDB/c/d.sqlite3", bytes: 300_000)
        try write("Cookies.binarycookies", bytes: 10_000)

        let usage = StorageMeter.usage(of: store)
        XCTAssertGreaterThanOrEqual(usage.cache, 300_000)
        XCTAssertLessThan(usage.cache, 340_000)
        XCTAssertGreaterThanOrEqual(usage.data, 310_000)
        XCTAssertLessThan(usage.data, 350_000)
        XCTAssertEqual(usage.total, usage.cache + usage.data)

        XCTAssertEqual(StorageMeter.usage(of: root.appendingPathComponent("missing")), StorageUsage())
    }

    func testStorageMeasureMatchesUsage() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chatdock-storage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let present = UUID(), missing = UUID()
        let store = StorageMeter.folder(for: present, in: root)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 50_000).write(to: store.appendingPathComponent("LocalStorage"))
        let result = await StorageMeter.measure([present, missing], in: root)
        XCTAssertEqual(result[present], StorageMeter.usage(of: store))
        XCTAssertGreaterThan(result[present]?.data ?? 0, 0)
        XCTAssertEqual(result[missing], StorageUsage())
    }

    func testDraggingReordersAccounts() {
        let list = (0..<4).map { Account(serviceID: "zalo", name: "\($0)") }
        let names = { (accounts: [Account]) in accounts.map(\.name).joined() }
        XCTAssertEqual(names(AppModel.reordered(list, moving: list[0].id, to: list[2].id)), "1203")
        XCTAssertEqual(names(AppModel.reordered(list, moving: list[3].id, to: list[1].id)), "0312")
        XCTAssertEqual(names(AppModel.reordered(list, moving: list[1].id, to: list[3].id, after: true)), "0231")
        XCTAssertEqual(names(AppModel.reordered(list, moving: list[1].id, to: list[1].id)), "0123")
        XCTAssertEqual(names(AppModel.reordered(list, moving: UUID(), to: list[1].id)), "0123")
    }

    func testSidebarLayoutFitsItsWidth() {
        let normal = SidebarLayout(width: 84, icon: 44, names: true)
        XCTAssertEqual([normal.columns, Int(normal.tile)], [1, 44])
        XCTAssertTrue(normal.names)
        let small = SidebarLayout(width: 60, icon: 44, names: true)
        XCTAssertEqual([small.columns, Int(small.tile)], [1, 38])
        XCTAssertFalse(small.names)
        XCTAssertEqual(SidebarLayout(width: 136, icon: 44, names: true).columns, 2)
        XCTAssertEqual(SidebarLayout(width: 200, icon: 44, names: true).columns, 3)
        // Smaller icons fit two a row in about the default width.
        let twoSmall = SidebarLayout(width: SidebarLayout.width(columns: 2, icon: 28, names: false), icon: 28, names: false)
        XCTAssertEqual([twoSmall.columns, Int(twoSmall.tile)], [2, 28])
        XCTAssertLessThanOrEqual(SidebarLayout.width(columns: 2, icon: 28, names: false), 96)
        for icon in stride(from: 20.0, through: 56.0, by: 4.0) {
            for names in [false, true] {
                for columns in 1...SidebarLayout.maxColumns {
                    // Every grid the layout controls offer fits the narrow sidebar.
                    let width = SidebarLayout.width(columns: columns, icon: icon, names: names)
                    XCTAssertLessThanOrEqual(width, SidebarLayout.narrowWidths.upperBound)
                    let layout = SidebarLayout(width: width, icon: icon, names: names)
                    XCTAssertEqual(layout.columns, columns, "\(icon) \(names) \(columns)")
                    XCTAssertEqual(layout.tile, icon, "\(icon) \(names) \(columns)")
                    XCTAssertEqual(layout.names, names, "\(icon) \(names) \(columns)")
                }
            }
        }
        for width in stride(from: 40.0, through: 400.0, by: 2.0) {
            for icon in [20.0, 28, 44, 56] {
                let layout = SidebarLayout(width: width, icon: icon, names: true)
                XCTAssertTrue((16...icon).contains(layout.tile), "\(width)")
                XCTAssertLessThanOrEqual(layout.columns, SidebarLayout.maxColumns)
                // An icon with its selection ring always fits its column.
                XCTAssertLessThanOrEqual(layout.tile + 8, layout.cell, "\(width)")
                XCTAssertLessThanOrEqual(CGFloat(layout.columns) * layout.cell + 2 * SidebarLayout.inset, SidebarLayout.clamp(width, expanded: false) + 0.5)
            }
        }
        XCTAssertEqual(SidebarLayout.clamp(10, expanded: false), 56)
        XCTAssertEqual(SidebarLayout.clamp(900, expanded: true), 360)
    }
}
