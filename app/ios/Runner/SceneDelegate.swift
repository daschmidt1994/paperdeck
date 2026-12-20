import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // iOS cannot block screenshots. Cover the window synchronously before
  // UIKit snapshots it for the app switcher, even if Flutter stops drawing.
  private let privacyCover = UIView()

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    let prefs = UserDefaults.standard
    guard prefs.bool(forKey: "flutter.screenshotProtection") || prefs.bool(forKey: "flutter.biometricLock"),
          let window = window else { return }
    privacyCover.backgroundColor = .systemBackground
    privacyCover.frame = window.bounds
    privacyCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(privacyCover)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    privacyCover.removeFromSuperview()
  }
}
