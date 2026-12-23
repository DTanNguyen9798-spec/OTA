import AudioToolbox
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Chuông đơn mới khi app đang mở (lib/alarm/alarm_device.dart).
    let alarm = FlutterMethodChannel(
      name: "vn.ota.partner_app/alarm",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    alarm.setMethodCallHandler { call, result in
      guard call.method == "play" else {
        result(FlutterMethodNotImplemented)
        return
      }
      AudioServicesPlayAlertSound(SystemSoundID(1007))
      result(nil)
    }
  }
}
