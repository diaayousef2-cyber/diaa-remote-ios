import CryptoKit
import Foundation
import UIKit
import UniformTypeIdentifiers
import UserNotifications

extension Session {
  /// The app's session on this phone's own links.
  @MainActor static func live() -> Session {
    UserDefaults.standard.register(defaults: Pref.defaults)
    #if DEBUG
      if CommandLine.arguments.contains("-demo") { return DemoCar.session(timers: LiveTimers()) }
    #endif
    let session = Session(
      Services(
        timers: LiveTimers(),
        storage: FileStorage(),
        wifi: WifiLinks(),
        radio: RadioLinks(),
        deviceName: UIDevice.current.name,
        sign: { key, message in
          HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(key.utf8)))
            .map { String(format: "%02x", $0) }.joined()
        },
        preference: { UserDefaults.standard.bool(forKey: $0) },
        notify: Notices.show,
        voice: { PhoneVoice() }, expand: ShortLinks.expand))
    session.companion.writeClipboard = { text in
      // Only for this device: the car's clipboard has no business on the owner's other ones.
      UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
      ClipWatch.own()
    }
    Notices.present()
    return session
  }
}

/// Notices on this phone when charging ends (only while the app is open: nothing of it lives in
/// the background).
private enum Notices {
  /// Shows notices also while the app is in front.
  private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
      _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
      withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
    ) { done([.list, .sound]) }
  }

  private static let presenter = Presenter()
  static func present() { UNUserNotificationCenter.current().delegate = presenter }

  static func show(_ title: String, _ text: String) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    content.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "charge", content: content, trigger: nil))
  }
}
