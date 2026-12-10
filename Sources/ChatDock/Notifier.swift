import AppKit
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func start() {
        guard let center else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// nil when running unsigned (no bundle id): notifications are not available.
    func authorizationStatus() async -> UNAuthorizationStatus? {
        guard let center else { return nil }
        return await center.notificationSettings().authorizationStatus
    }

    /// Asks macOS for the permission again (only the first time shows the system dialog).
    @discardableResult
    func requestAuthorization() async -> UNAuthorizationStatus? {
        guard let center else { return nil }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return await authorizationStatus()
    }

    func post(account: Account, notificationID: String, entryID: Int64, title: String, body: String, sound: Bool, picture: Data? = nil) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = heading.isEmpty ? account.name : heading
        if !heading.isEmpty, heading != account.name {
            content.subtitle = account.name
        }
        content.body = body
        if sound { content.sound = .default }
        content.threadIdentifier = account.id.uuidString
        if let picture, let attachment = Self.attachment(picture) { content.attachments = [attachment] }
        content.userInfo = [
            "account": account.id.uuidString,
            "notification": notificationID,
            "entry": NSNumber(value: entryID),
        ]
        // Without an id from the page, each notification stands alone instead of replacing the last.
        let request = UNNotificationRequest(
            identifier: notificationID.isEmpty ? UUID().uuidString : Self.identifier(account.id, notificationID),
            content: content, trigger: nil
        )
        center.add(request)
    }

    /// `file`: shown selected in Finder when the notification is clicked.
    func postInfo(title: String, body: String, file: URL? = nil) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let file { content.userInfo = ["file": file.path] }
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func remove(accountID: UUID, notificationID: String) {
        center?.removeDeliveredNotifications(withIdentifiers: [Self.identifier(accountID, notificationID)])
    }

    func removeAll(accountID: UUID) {
        guard let center else { return }
        let thread = accountID.uuidString
        center.getDeliveredNotifications { delivered in
            let ids = delivered
                .filter { $0.request.content.threadIdentifier == thread }
                .map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    /// UNNotificationAttachment moves the file into the notification store, so each gets a fresh copy.
    private static func attachment(_ png: Data) -> UNNotificationAttachment? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chatdock-pictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(UUID().uuidString + ".png")
        guard (try? png.write(to: file)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "picture", url: file)
    }

    private static func identifier(_ account: UUID, _ notification: String) -> String {
        "\(account.uuidString)/\(notification)"
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let account = (info["account"] as? String).flatMap(UUID.init(uuidString:))
        let notification = info["notification"] as? String
        let entry = (info["entry"] as? NSNumber)?.int64Value
        if let path = info["file"] as? String, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        if let account {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    AppModel.shared.openFromNotification(accountID: account, notificationID: notification, entryID: entry)
                }
            }
        }
        completionHandler()
    }
}
