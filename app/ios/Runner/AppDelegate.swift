import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var bridge: DeviceBridge?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      bridge = DeviceBridge(controller: controller)
      if let url = launchOptions?[.url] as? URL { _ = bridge?.open(url) }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ app: UIApplication, open url: URL,
                            options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    if bridge?.open(url) == true { return true }
    return super.application(app, open: url, options: options)
  }
}
