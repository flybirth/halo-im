import Flutter
import UIKit
import UserNotifications

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    if let response = connectionOptions.notificationResponse,
       response.actionIdentifier != UNNotificationDismissActionIdentifier {
      LinkxNotifications.shared.clicked(response.notification.request.content.userInfo, deliveredAt: response.notification.date)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
