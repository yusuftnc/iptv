import AVFoundation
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
    let messenger = engineBridge.applicationRegistrar.messenger()
    let deviceChannel = FlutterMethodChannel(
      name: "iptv.device/info",
      binaryMessenger: messenger
    )
    deviceChannel.setMethodCallHandler { call, result in
      if call.method == "describe" {
        result(self.describeDevice())
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    let channel = FlutterMethodChannel(
      name: "iptv.playback/control",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "restorePlaybackAudio" {
        self.restorePlaybackAudio(result: result)
      } else if call.method == "setKeepScreenOn" {
        let args = call.arguments as? [String: Any]
        UIApplication.shared.isIdleTimerDisabled = (args?["on"] as? Bool) ?? false
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// App Store fişi mağaza. TestFlight, simülatör ve gömülü profil elle kurulum.
  private func describeDevice() -> [String: Any] {
    let receipt = Bundle.main.appStoreReceiptURL?.path ?? ""
    let sideload = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
    let installer: String
    if receipt.contains("CoreSimulator") {
      installer = "com.apple.simulator"
    } else if sideload {
      installer = "com.apple.developer"
    } else if receipt.contains("sandboxReceipt") {
      installer = "com.apple.testflight"
    } else {
      installer = "com.apple"
    }
    let version = UIDevice.current.systemVersion.split(separator: ".").first ?? "0"
    return [
      "id": UIDevice.current.identifierForVendor?.uuidString ?? "",
      "brand": "Apple",
      "model": machineIdentifier(),
      "sdk": Int(version) ?? 0,
      "installer": installer,
    ]
  }

  private func machineIdentifier() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    let machine = withUnsafePointer(to: &systemInfo.machine) {
      $0.withMemoryRebound(to: CChar.self, capacity: 1) {
        String(validatingUTF8: $0)
      }
    }
    if let machine, !machine.isEmpty {
      return machine
    }
    return UIDevice.current.model
  }

  /// Cast kapanınca medya ses oturumunu yeniden açar. setActive(false) çağrılmaz;
  /// o çağrı VLC görüntüsünü de kesiyordu.
  private func restorePlaybackAudio(result: @escaping FlutterResult) {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback, mode: .moviePlayback)
      try session.setActive(true)
      result(nil)
    } catch {
      result(
        FlutterError(
          code: "audio",
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }
}
