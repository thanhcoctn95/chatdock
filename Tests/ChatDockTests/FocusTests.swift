import Carbon.HIToolbox
import Network
import XCTest
@testable import ChatDock

final class FocusTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return calendar
    }()

    /// 2024-06-03 is a Monday (weekday 2).
    private func date(day: Int = 3, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2024, month: 6, day: day, hour: hour, minute: minute))!
    }

    // MARK: Do not disturb

    func testDoNotDisturbPresetsEnd() {
        let now = date(14, 10)
        XCTAssertEqual(DoNotDisturbPreset.oneHour.endDate(from: now, calendar: calendar), date(15, 10))
        XCTAssertEqual(DoNotDisturbPreset.untilMorning.endDate(from: now, calendar: calendar), date(day: 4, 8, 0))
        XCTAssertEqual(DoNotDisturbPreset.untilMorning.endDate(from: date(6, 30), calendar: calendar), date(8, 0),
                       "before 8:00 it ends the same morning")
        XCTAssertEqual(DoNotDisturbPreset.untilMorning.endDate(from: date(8, 0), calendar: calendar), date(day: 4, 8, 0))
        XCTAssertNil(DoNotDisturbPreset.untilOff.endDate(from: now, calendar: calendar))
    }

    func testDoNotDisturbDescription() {
        let now = date(14, 10)
        XCTAssertEqual(DoNotDisturbPreset.describe(until: date(15, 10), now: now, calendar: calendar), "Đến 15:10")
        XCTAssertEqual(DoNotDisturbPreset.describe(until: date(day: 4, 8, 0), now: now, calendar: calendar), "Đến 08:00 ngày mai")
        XCTAssertEqual(DoNotDisturbPreset.describe(until: date(day: 6, 9, 5), now: now, calendar: calendar), "Đến 09:05 06/06")
    }

    // MARK: Focus schedules

    func testFocusScheduleHidesOnlyDuringItsHours() {
        let zalo = UUID(), tiktok = UUID(), discord = UUID()
        var work = FocusSchedule()
        work.start = 8 * 60
        work.end = 17 * 60
        work.days = [2, 3, 4, 5, 6]
        work.hiddenAccounts = [tiktok, discord]
        var night = FocusSchedule()
        night.start = 22 * 60
        night.end = 7 * 60
        night.days = Set(1...7)
        night.hiddenAccounts = [zalo]

        XCTAssertEqual(FocusSchedule.hidden(by: [work, night], at: date(10, 0), calendar: calendar), [tiktok, discord])
        XCTAssertEqual(FocusSchedule.hidden(by: [work, night], at: date(17, 0), calendar: calendar), [])
        XCTAssertEqual(FocusSchedule.hidden(by: [work, night], at: date(day: 4, 6, 0), calendar: calendar), [zalo])
        XCTAssertEqual(FocusSchedule.hidden(by: [work, night], at: date(day: 8, 10, 0), calendar: calendar), [],
                       "Saturday is not a work day")

        work.enabled = false
        XCTAssertFalse(work.isActive(at: date(10, 0), calendar: calendar))
        var empty = FocusSchedule()
        empty.days = Set(1...7)
        empty.start = 0
        empty.end = 0
        XCTAssertFalse(empty.isActive(at: date(10, 0), calendar: calendar), "a schedule hiding nothing is not active")
    }

    func testFocusScheduleDecodesWithDefaults() throws {
        let id = UUID()
        let json = #"{"name":"Tối","hiddenAccounts":["\#(id.uuidString)"]}"#
        let schedule = try JSONDecoder().decode(FocusSchedule.self, from: Data(json.utf8))
        XCTAssertEqual(schedule.name, "Tối")
        XCTAssertTrue(schedule.enabled)
        XCTAssertEqual(schedule.start, 8 * 60)
        XCTAssertEqual(schedule.end, 17 * 60 + 30)
        XCTAssertEqual(schedule.days, [2, 3, 4, 5, 6])
        XCTAssertEqual(schedule.hiddenAccounts, [id])
    }

    // MARK: Settings

    func testOldSettingsGetNewDefaults() throws {
        let json = #"{"doNotDisturb":true,"sleepAfterMinutes":10}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.doNotDisturb)
        XCTAssertNil(settings.doNotDisturbUntil)
        XCTAssertTrue(settings.focusSchedules.isEmpty)
        XCTAssertTrue(settings.customShortcuts.isEmpty)
        XCTAssertTrue(settings.disabledShortcuts.isEmpty)
        XCTAssertTrue(settings.autoReconnect)
        XCTAssertEqual(settings.shortcut(.reload), ShortcutAction.reload.defaultCombo)
    }

    func testNewSettingsRoundTrip() throws {
        var settings = AppSettings()
        settings.doNotDisturb = true
        settings.doNotDisturbUntil = Date(timeIntervalSince1970: 1_800_000_000)
        var schedule = FocusSchedule()
        schedule.hiddenAccounts = [UUID()]
        settings.focusSchedules = [schedule]
        settings.customShortcuts = [ShortcutAction.reload.rawValue: HotKeyCombo(keyCode: UInt16(kVK_F5), modifiers: [], key: "F5")]
        settings.disabledShortcuts = [ShortcutAction.lock.rawValue]
        settings.autoReconnect = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    func testImportingKeepsThisMacsShortcutsFocusAndDoNotDisturb() {
        var local = AppSettings()
        local.customShortcuts = [ShortcutAction.find.rawValue: HotKeyCombo(keyCode: UInt16(kVK_ANSI_F), modifiers: [.command, .shift], key: "F")]
        local.disabledShortcuts = [ShortcutAction.lock.rawValue]
        var schedule = FocusSchedule()
        schedule.hiddenAccounts = [UUID()]
        local.focusSchedules = [schedule]
        var other = AppSettings()
        other.doNotDisturb = true
        other.doNotDisturbUntil = Date()
        other.focusSchedules = [FocusSchedule()]
        other.autoReconnect = false
        let merged = local.importing(other)
        XCTAssertEqual(merged.customShortcuts, local.customShortcuts)
        XCTAssertEqual(merged.disabledShortcuts, local.disabledShortcuts)
        XCTAssertEqual(merged.focusSchedules, local.focusSchedules)
        XCTAssertFalse(merged.doNotDisturb)
        XCTAssertNil(merged.doNotDisturbUntil)
        XCTAssertFalse(merged.autoReconnect, "auto reconnect is an ordinary preference")
    }

    // MARK: Shortcuts

    func testDefaultShortcutsAreDistinctAndFree() {
        let settings = AppSettings()
        for action in ShortcutAction.allCases {
            XCTAssertNil(ShortcutAction.conflict(action.defaultCombo, for: action, in: settings), action.rawValue)
            XCTAssertTrue(ShortcutAction.groups.contains(action.group))
        }
    }

    func testCustomAndRemovedShortcuts() {
        var settings = AppSettings()
        let f5 = HotKeyCombo(keyCode: UInt16(kVK_F5), modifiers: [], key: "F5")
        settings.customShortcuts[ShortcutAction.reload.rawValue] = f5
        settings.disabledShortcuts.insert(ShortcutAction.lock.rawValue)
        XCTAssertEqual(settings.shortcut(.reload), f5)
        XCTAssertNil(settings.shortcut(.lock))
        XCTAssertEqual(settings.shortcut(.find), ShortcutAction.find.defaultCombo)
    }

    func testShortcutConflicts() {
        var settings = AppSettings()
        let commandR = ShortcutAction.reload.defaultCombo
        XCTAssertEqual(ShortcutAction.conflict(commandR, for: .find, in: settings), "Tải lại trang")
        XCTAssertNil(ShortcutAction.conflict(commandR, for: .reload, in: settings), "its own shortcut is not a conflict")

        let commandQ = HotKeyCombo(keyCode: UInt16(kVK_ANSI_Q), modifiers: .command, key: "Q")
        XCTAssertEqual(ShortcutAction.conflict(commandQ, for: .find, in: settings), "Thoát")
        let commandTwo = HotKeyCombo(keyCode: UInt16(kVK_ANSI_2), modifiers: .command, key: "2")
        XCTAssertEqual(ShortcutAction.conflict(commandTwo, for: .find, in: settings), "Chuyển tới tài khoản 2")

        // A removed shortcut frees its keys; a moved one frees the old keys and takes the new ones.
        settings.disabledShortcuts.insert(ShortcutAction.reload.rawValue)
        XCTAssertNil(ShortcutAction.conflict(commandR, for: .find, in: settings))
        let f5 = HotKeyCombo(keyCode: UInt16(kVK_F5), modifiers: [], key: "F5")
        settings.customShortcuts[ShortcutAction.home.rawValue] = f5
        XCTAssertEqual(ShortcutAction.conflict(f5, for: .reload, in: settings), "Về trang chủ")
        XCTAssertNil(ShortcutAction.conflict(ShortcutAction.home.defaultCombo, for: .reload, in: settings))

        settings.globalHotKey = HotKeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command, .option], key: "Space")
        XCTAssertEqual(ShortcutAction.conflict(settings.globalHotKey!, for: .find, in: settings), "Hiện/ẩn ChatDock")
    }

    func testMenuKeyEquivalents() {
        XCTAssertEqual(ShortcutAction.find.defaultCombo.menuKeyEquivalent, "f")
        XCTAssertEqual(ShortcutAction.back.defaultCombo.menuKeyEquivalent, "[")
        XCTAssertEqual(ShortcutAction.nextAccount.defaultCombo.menuKeyEquivalent,
                       String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)))
        let f5 = HotKeyCombo(keyCode: UInt16(kVK_F5), modifiers: [], key: "F5")
        XCTAssertEqual(f5.menuKeyEquivalent, String(Character(UnicodeScalar(NSF5FunctionKey)!)))
    }

    // MARK: Connection watch

    func testRealtimeLostOnlyAfterGraceWithoutSockets() {
        let now = Date()
        let closed = now.addingTimeInterval(-ConnectionWatch.realtimeGrace)
        XCTAssertTrue(ConnectionWatch.realtimeLost(hadSocket: true, openSockets: 0, closedSince: closed, now: now))
        XCTAssertFalse(ConnectionWatch.realtimeLost(hadSocket: true, openSockets: 0, closedSince: now.addingTimeInterval(-30), now: now),
                       "a quick reconnect is the page's own business")
        XCTAssertFalse(ConnectionWatch.realtimeLost(hadSocket: true, openSockets: 1, closedSince: closed, now: now))
        XCTAssertFalse(ConnectionWatch.realtimeLost(hadSocket: false, openSockets: 0, closedSince: closed, now: now),
                       "pages that never used a WebSocket are never reloaded for it")
        XCTAssertFalse(ConnectionWatch.realtimeLost(hadSocket: true, openSockets: 0, closedSince: nil, now: now))
    }

    func testReloadCooldown() {
        let now = Date()
        XCTAssertTrue(ConnectionWatch.mayReload(lastReload: .distantPast, now: now))
        XCTAssertFalse(ConnectionWatch.mayReload(lastReload: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(ConnectionWatch.mayReload(lastReload: now.addingTimeInterval(-ConnectionWatch.reloadCooldown), now: now))
        XCTAssertTrue(ConnectionWatch.mayReload(lastReload: now.addingTimeInterval(-130), now: now, cooldown: ConnectionWatch.failedRetry))
    }

    func testOnlyFirstStuckReloadKeepsTheProcess() {
        XCTAssertFalse(ConnectionWatch.restartsProcess(attempt: 1))
        XCTAssertTrue(ConnectionWatch.restartsProcess(attempt: 2))
        XCTAssertTrue(ConnectionWatch.restartsProcess(attempt: ConnectionWatch.forgetAfterStuckReloads))
    }

    func testStuckPageIsReloadedWithBackoff() {
        let now = Date()
        func stuck(loadedAgo: TimeInterval, reloadedAgo: TimeInterval? = nil, socket: Bool = false, attempts: Int = 0) -> Bool {
            ConnectionWatch.stuck(finishedAt: now.addingTimeInterval(-loadedAgo),
                                  lastReload: reloadedAgo.map { now.addingTimeInterval(-$0) } ?? .distantPast,
                                  hadSocket: socket, attempts: attempts, now: now)
        }
        XCTAssertFalse(stuck(loadedAgo: 60), "still starting")
        XCTAssertTrue(stuck(loadedAgo: 90))
        XCTAssertFalse(stuck(loadedAgo: 600, socket: true), "came to life")
        XCTAssertFalse(ConnectionWatch.stuck(finishedAt: nil, lastReload: .distantPast, hadSocket: false, attempts: 0, now: now),
                       "never finished loading: the failed-load retry handles it")
        // After a reload the wait counts from the reload, even if that reload never finished.
        XCTAssertFalse(stuck(loadedAgo: 1000, reloadedAgo: 120, attempts: 1))
        XCTAssertTrue(stuck(loadedAgo: 1000, reloadedAgo: 180, attempts: 1))
        XCTAssertFalse(stuck(loadedAgo: 5000, reloadedAgo: 500, attempts: 5), "capped at 10 minutes")
        XCTAssertTrue(stuck(loadedAgo: 5000, reloadedAgo: ConnectionWatch.reloadCooldown, attempts: 5))
    }

    // MARK: Proxy probe

    func testProxyProbe() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.cancel()
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        var port = 0
        for _ in 0..<100 {
            if let value = listener.port?.rawValue, value != 0 { port = Int(value); break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotEqual(port, 0)
        let up = await ProxyProbe.reachable(host: "127.0.0.1", port: port)
        XCTAssertTrue(up)

        listener.cancel()
        try await Task.sleep(for: .milliseconds(200))
        let down = await ProxyProbe.reachable(host: "127.0.0.1", port: port, timeout: 3)
        XCTAssertFalse(down)
        let invalid = await ProxyProbe.reachable(host: " ", port: 8080)
        XCTAssertFalse(invalid)
        let badPort = await ProxyProbe.reachable(host: "127.0.0.1", port: 0)
        XCTAssertFalse(badPort)
    }
}
