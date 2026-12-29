import Foundation

/// App 與小工具共用的 App Group（同奇門 QimenGroup）。側載工具用免費 Apple ID 簽章時會把
/// group.tw.bcc.englishapp 改成 group.tw.bcc.englishapp.<TeamID>，所以從 embedded.mobileprovision 讀實際名稱。
enum WordGroup {
  static let base = "group.tw.bcc.englishapp"

  static let id: String = {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let text = String(data: data, encoding: .isoLatin1),
          let start = text.range(of: "<?xml"),
          let end = text.range(of: "</plist>", range: start.upperBound..<text.endIndex),
          let plistData = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
          let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
          let ent = plist["Entitlements"] as? [String: Any],
          let groups = ent["com.apple.security.application-groups"] as? [String]
    else { return base }
    let mine = groups.filter { $0 == base || $0.hasPrefix(base + ".") }
      .filter { !$0.hasPrefix(base + ".WordWidget") }
    return mine.min(by: { $0.count < $1.count }) ?? base
  }()

  static var defaults: UserDefaults? { UserDefaults(suiteName: id) }

  struct Word {
    let w: String, m: String, e: String, t: String, l: String
  }

  static let slot: TimeInterval = 30 * 60

  static func list(_ key: String) -> [Word] {
    guard let s = defaults?.string(forKey: key), let d = s.data(using: .utf8),
          let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
    return arr.map {
      Word(w: $0["w"] as? String ?? "", m: $0["m"] as? String ?? "", e: $0["e"] as? String ?? "",
           t: $0["t"] as? String ?? "", l: $0["l"] as? String ?? "en-US")
    }
  }

  static var starMode: Bool { defaults?.string(forKey: "ew_mode") == "star" }
  static var offset: Int { defaults?.integer(forKey: "ew_ofs") ?? 0 }

  /// 某個時間點要顯示的字；第二個值＝只顯示不熟悉但還沒有 ★ 時的提示。
  static func word(at date: Date) -> (Word?, String) {
    let star = list("ew_star")
    let useStar = starMode && !star.isEmpty
    let arr = useStar ? star : list("ew_all")
    let hint = (starMode && !useStar) ? (defaults?.string(forKey: "ew_hint") ?? "") : ""
    if arr.isEmpty { return (nil, hint) }
    let s = Int(date.timeIntervalSince1970 / slot) + offset
    let n = arr.count
    return (arr[((s % n) + n) % n], hint)
  }
}
