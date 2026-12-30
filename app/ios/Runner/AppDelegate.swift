import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Native APNs only. Keep the delegate alive while the Dart engine starts.
  let push = PushDelegate()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = push
    excludeAppDataFromBackup()
    if let info = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
      push.open(info)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Offline document copies and pending uploads live in Application Support and are re-downloadable app data.
  /// iOS backs that directory up to iCloud and copies it to a new device by default, so both folders are marked
  /// as excluded. Android does the same with allowBackup=false and its data extraction rules (CWE-530).
  private func excludeAppDataFromBackup() {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return }
    for name in ["offline", "uploads"] {
      let dir = support.appendingPathComponent(name, isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var url = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
      } catch {
        // Best effort: the app works without the attribute, data still follows at-rest encryption.
      }
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    push.attach(engineBridge.applicationRegistrar.messenger())
  }

  override func application(
    _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    push.registered(deviceToken)
  }

  override func application(
    _ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    push.failed("apns_registration_failed")
  }
}

final class PushDelegate: NSObject, UNUserNotificationCenterDelegate {
  private var channel: FlutterMethodChannel?
  private var pending: FlutterResult?
  private var ready = false
  private var launch: [AnyHashable: Any]?
  private var lastTap: String?
  private var presented = [String]()

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paperdeck/push", binaryMessenger: messenger)
    self.channel = channel
    UNUserNotificationCenter.current().delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "launchPayload":
        self.ready = true
        result(self.launch)
        self.launch = nil
      case "renew":
        UIApplication.shared.registerForRemoteNotifications()
        result(nil)
      case "register":
        self.pending?(FlutterError(code: "cancelled", message: nil, details: nil))
        self.pending = result
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
          granted, error in
          DispatchQueue.main.async {
            guard granted, error == nil else {
              self.failed("authorization_denied")
              return
            }
            UIApplication.shared.registerForRemoteNotifications()
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func registered(_ token: Data) {
    #if DEBUG
    let environment = "sandbox"
    #else
    let environment = "production"
    #endif
    let fields = [
      "apns_token": token.map { String(format: "%02x", $0) }.joined(),
      "apns_environment": environment
    ]
    pending?(fields)
    pending = nil
    channel?.invokeMethod("token", arguments: fields)
  }

  func failed(_ code: String) {
    pending?(FlutterError(code: code, message: nil, details: nil))
    pending = nil
  }

  func open(_ info: [AnyHashable: Any]) {
    guard let id = info["id"] as? String, id != lastTap else { return }
    lastTap = id
    if ready {
      channel?.invokeMethod("tap", arguments: info)
    } else {
      launch = info
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      self.open(response.notification.request.content.userInfo)
      completionHandler()
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    DispatchQueue.main.async {
      if let id = notification.request.content.userInfo["id"] as? String {
        guard !self.presented.contains(id) else { completionHandler([]); return }
        self.presented.append(id)
        if self.presented.count > 512 { self.presented.removeFirst() }
      }
      if #available(iOS 14.0, *) {
        completionHandler([.banner, .list, .sound])
      } else {
        completionHandler([.alert, .sound])
      }
    }
  }
}
