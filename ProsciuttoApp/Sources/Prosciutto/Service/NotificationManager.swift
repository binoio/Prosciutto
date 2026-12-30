import Foundation
import ProsciuttoCore
import UserNotifications

/// Delivers native macOS notifications for newly received inbox messages.
@MainActor
final class NotificationManager {
    static let shared = NotificationManager()

    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    func requestAuthorizationIfNeeded() {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func postNewMailNotification(for message: MailMessageSummary) {
        guard isBundledApp else { return }
        let content = UNMutableNotificationContent()
        content.title = message.senderDisplayName
        content.subtitle = message.displaySubject
        content.body = message.snippet
        content.sound = .default
        content.userInfo = [
            "accountID": message.accountID.uuidString,
            "messageID": message.id
        ]

        let request = UNNotificationRequest(
            identifier: "prosciutto.mail.\(message.id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
