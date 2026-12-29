import Flutter
import Foundation

/// Dart 端 WordWidgetService._ensureGroup() 用：回傳實際的 App Group 名稱。
enum AppGroupChannel {
  static func register(_ registrar: FlutterPluginRegistrar?) {
    guard let registrar = registrar else { return }
    let ch = FlutterMethodChannel(name: "englishapp/appgroup", binaryMessenger: registrar.messenger())
    ch.setMethodCallHandler { call, result in
      if call.method == "groupId" { result(WordGroup.id) } else { result(FlutterMethodNotImplemented) }
    }
  }
}
