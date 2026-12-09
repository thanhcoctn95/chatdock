import SQLite3
import XCTest
@testable import ChatDock

final class InboxStoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chatdock-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeStore() -> InboxStore {
        InboxStore(url: folder.appendingPathComponent("inbox.sqlite"))
    }

    @discardableResult
    private func add(_ store: InboxStore, _ title: String, _ body: String, account: UUID = UUID(), read: Bool = false) -> Int64 {
        store.insert(accountID: account, serviceID: "zalo", title: title, body: body, notificationID: "n", isRead: read)
    }

    func testFoldRemovesVietnameseDiacriticsAndCase() {
        XCTAssertEqual(InboxStore.fold("Xin CHÀO bạn, Đặng Đức"), "xin chao ban, dang duc")
        XCTAssertEqual(InboxStore.fold("Ｆｕｌｌwidth"), "fullwidth")
    }

    func testCursorReadsNewEntriesInOrderAndNeverGoesBack() {
        let store = makeStore()
        XCTAssertEqual(store.latestID(), 0)
        let first = add(store, "Nhóm A", "một")
        let cursor = store.latestID()
        XCTAssertEqual(cursor, first)
        let second = add(store, "Nhóm B", "hai")
        let third = add(store, "Nhóm A", "ba")
        XCTAssertEqual(store.entries(after: cursor, limit: 10).map(\.id), [second, third])
        XCTAssertEqual(store.entries(after: cursor, limit: 1).map(\.body), ["hai"])
        store.deleteAll()
        XCTAssertEqual(store.latestID(), 0)
        XCTAssertGreaterThan(add(store, "Nhóm C", "bốn"), third)
    }

    func testRecentTitlesAreDistinctPerAccountNewestFirst() {
        let store = makeStore()
        let one = UUID(), two = UUID()
        store.insert(accountID: one, serviceID: "zalo", title: "Nhóm A", body: "", notificationID: "", isRead: false, time: Date(timeIntervalSince1970: 100))
        store.insert(accountID: one, serviceID: "zalo", title: "Nhóm B", body: "", notificationID: "", isRead: false, time: Date(timeIntervalSince1970: 200))
        store.insert(accountID: one, serviceID: "zalo", title: "Nhóm A", body: "", notificationID: "", isRead: false, time: Date(timeIntervalSince1970: 300))
        store.insert(accountID: two, serviceID: "zalo", title: "Nhóm A", body: "", notificationID: "", isRead: false, time: Date(timeIntervalSince1970: 250))
        store.insert(accountID: two, serviceID: "zalo", title: "", body: "", notificationID: "", isRead: false, time: Date(timeIntervalSince1970: 400))
        let titles = store.recentTitles(limit: 10)
        XCTAssertEqual(titles.map(\.title), ["Nhóm A", "Nhóm A", "Nhóm B"])
        XCTAssertEqual(titles.map(\.accountID), [one, two, one])
        let since = store.recentTitles(limit: 10, since: Date(timeIntervalSince1970: 220))
        XCTAssertEqual(since.map(\.title), ["Nhóm A", "Nhóm A"])
        XCTAssertEqual(since.map(\.accountID), [one, two])
    }

    func testUsesFullTextSearch() {
        XCTAssertTrue(makeStore().hasFullTextSearch)
    }

    func testSearchIgnoresAccentsAndWordOrder() {
        let store = makeStore()
        add(store, "Nguyễn Văn Anh", "Chiều nay họp lúc 3 giờ nhé")
        add(store, "Shop Hoa", "Đơn hàng đã được giao")
        add(store, "Trần Bình", "ok")

        XCTAssertEqual(store.list(search: "hop chieu", unreadOnly: false).map(\.title), ["Nguyễn Văn Anh"])
        XCTAssertEqual(store.list(search: "DON HANG", unreadOnly: false).map(\.title), ["Shop Hoa"])
        XCTAssertEqual(store.list(search: "nguyen", unreadOnly: false).count, 1)
        XCTAssertEqual(store.list(search: "", unreadOnly: false).count, 3)
        XCTAssertTrue(store.list(search: "khong co", unreadOnly: false).isEmpty)
    }

    func testShortWordsAndSubstringsStillMatch() {
        let store = makeStore()
        add(store, "Trần Bình", "ok")
        add(store, "Lan", "Hẹn 3 giờ")

        XCTAssertEqual(store.list(search: "ok", unreadOnly: false).map(\.title), ["Trần Bình"])
        XCTAssertEqual(store.list(search: "3", unreadOnly: false).map(\.title), ["Lan"])
        XCTAssertEqual(store.list(search: "inh", unreadOnly: false).map(\.title), ["Trần Bình"])
        XCTAssertEqual(store.list(search: "lan gio", unreadOnly: false).map(\.title), ["Lan"])
    }

    func testSpecialCharactersAreLiteral() {
        let store = makeStore()
        add(store, "Giảm 50%", "mã \"SALE_1\"")
        add(store, "Khác", "500 đồng")

        XCTAssertEqual(store.list(search: "50%", unreadOnly: false).map(\.title), ["Giảm 50%"])
        XCTAssertEqual(store.list(search: "\"sale_1\"", unreadOnly: false).map(\.title), ["Giảm 50%"])
        XCTAssertEqual(store.list(search: "_", unreadOnly: false).map(\.title), ["Giảm 50%"])
        XCTAssertEqual(store.list(search: "AND OR NOT", unreadOnly: false).count, 0)
    }

    func testUnreadFilterAndMarkRead() {
        let store = makeStore()
        let account = UUID()
        let first = add(store, "A", "tin một", account: account)
        add(store, "B", "tin hai", account: account)
        add(store, "C", "tin ba", read: true)

        XCTAssertEqual(store.unreadCount(), 2)
        XCTAssertEqual(store.unreadCounts(), [account: 2])
        XCTAssertEqual(store.list(search: "tin", unreadOnly: true).count, 2)
        store.markRead(id: first)
        XCTAssertEqual(store.unreadCounts(), [account: 1])
        XCTAssertEqual(store.list(search: "tin", unreadOnly: true).map(\.title), ["B"])
        store.markRead(account: account)
        XCTAssertEqual(store.unreadCount(), 0)
        XCTAssertEqual(store.unreadCounts(), [:])
    }

    func testDeletedEntriesLeaveTheIndex() {
        let store = makeStore()
        let account = UUID()
        let id = add(store, "Một", "xoá tôi đi", account: account)
        add(store, "Hai", "giữ lại")
        store.delete(id: id)
        XCTAssertTrue(store.list(search: "xoa toi", unreadOnly: false).isEmpty)

        add(store, "Ba", "xoá theo tài khoản", account: account)
        store.delete(account: account)
        XCTAssertTrue(store.list(search: "tai khoan", unreadOnly: false).isEmpty)
        store.deleteAll()
        XCTAssertTrue(store.list(search: "giu lai", unreadOnly: false).isEmpty)
    }

    /// Inbox files written by v0.1.0 have no FTS table; the index must be built from existing rows.
    func testIndexesRowsFromOlderDatabase() throws {
        let url = folder.appendingPathComponent("inbox.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let schema = """
            CREATE TABLE entries (
              id INTEGER PRIMARY KEY AUTOINCREMENT, account_id TEXT NOT NULL, service_id TEXT NOT NULL,
              time REAL NOT NULL, title TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '',
              folded TEXT NOT NULL DEFAULT '', notification_id TEXT NOT NULL DEFAULT '',
              is_read INTEGER NOT NULL DEFAULT 0);
            INSERT INTO entries (account_id, service_id, time, title, body, folded)
              VALUES ('\(UUID().uuidString)', 'zalo', 1, 'Cũ', 'Tin nhắn cũ', 'cu
            tin nhan cu');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let store = InboxStore(url: url)
        XCTAssertEqual(store.list(search: "nhan cu", unreadOnly: false).map(\.title), ["Cũ"])
        add(store, "Mới", "tin nhắn mới")
        XCTAssertEqual(InboxStore(url: url).list(search: "tin nhan", unreadOnly: false).count, 2)
    }

    func testPruneRemovesOldEntries() {
        let store = makeStore()
        add(store, "Hôm nay", "mới")
        store.prune(keepDays: 1)
        XCTAssertEqual(store.list(search: "", unreadOnly: false).count, 1)
    }
}
