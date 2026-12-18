import Flutter
import UIKit
import GoogleMaps

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GMSServices.provideAPIKey("AIzaSyAaOOqMc-olUujNMiZqCXeLlE6GX8ovfhk")
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // UIScene lifecycle (required when building with Xcode 27 / iOS 27 SDK):
  // plugins register once the implicit Flutter engine exists.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

// Under UIScene the window belongs to the scene, so AppDelegate.window is nil.
// Older plugins (google_mobile_ads consent form, image_cropper) present from
// UIApplication.shared.delegate.window, so point it at the scene's window.
class SceneDelegate: FlutterSceneDelegate {
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    if let appDelegate = UIApplication.shared.delegate as? FlutterAppDelegate,
       appDelegate.window == nil {
      appDelegate.window = self.window
    }
  }
}
