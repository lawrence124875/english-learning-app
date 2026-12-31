import Flutter
import Foundation

/// Dart 端 WordWidgetService._ensureGroup() 用：回傳實際的 App Group 名稱。
enum AppGroupChannel {
  static func register(_ registrar: FlutterPluginRegistrar?) {
    guard let registrar = registrar else { return }
    let ch = FlutterMethodChannel(name: "englishapp/appgroup", binaryMessenger: registrar.messenger())
    ch.setMethodCallHandler { call, result in
      switch call.method {
      case "groupId": result(WordGroup.id)
      case "publish":  // 沒有 App Group 時把剛存的資料經鑰匙圈轉交小工具
        WordShared.publish()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}
