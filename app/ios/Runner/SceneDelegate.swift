import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // Scene-based launches carry the notification response in connectionOptions.
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    if let response = connectionOptions.notificationResponse {
      (UIApplication.shared.delegate as? AppDelegate)?.push.open(response.notification.request.content.userInfo)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  // iOS cannot block screenshots. Cover the window before UIKit snapshots it
  // for the app switcher, even if Flutter has stopped drawing.
  private let privacyCover = UIView()

  override init() {
    super.init()
    // Observe transitions without intercepting Flutter's plugin callbacks.
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(coverScene(_:)),
                       name: UIScene.willDeactivateNotification, object: nil)
    center.addObserver(self, selector: #selector(uncoverScene(_:)),
                       name: UIScene.didActivateNotification, object: nil)
  }

  @objc private func coverScene(_ notification: Notification) {
    guard let window = window, let scene = notification.object as? UIWindowScene,
          window.windowScene === scene else { return }
    let prefs = UserDefaults.standard
    guard prefs.bool(forKey: "flutter.screenshotProtection") ||
          prefs.bool(forKey: "flutter.biometricLock") else { return }
    privacyCover.backgroundColor = .systemBackground
    privacyCover.frame = window.bounds
    privacyCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(privacyCover)
  }

  @objc private func uncoverScene(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene, window?.windowScene === scene else { return }
    privacyCover.removeFromSuperview()
  }
}
