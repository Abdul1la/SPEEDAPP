import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Google Maps key is stored in Info.plist under "GMSApiKey" (set
    // MAPS_API_KEY in ios/Flutter/Secrets.xcconfig). The Maps SDK crashes the
    // app as soon as a map is shown if it never got a key, so without one a
    // placeholder is used: the app runs and only the map stays grey.
    let key = (Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if key.isEmpty {
      NSLog("Speed Alert: no Google Maps API key. Set MAPS_API_KEY in ios/Flutter/Secrets.xcconfig; the map is grey until then.")
    }
    GMSServices.provideAPIKey(key.isEmpty ? "MISSING_MAPS_API_KEY" : key)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
