import Foundation
import Security

/// App 與小工具共用的 App Group（同奇門 QimenGroup）。側載工具用免費 Apple ID 簽章時會把
/// group.tw.bcc.englishapp 改成 group.tw.bcc.englishapp.<TeamID>，所以從 embedded.mobileprovision 讀實際名稱。
enum WordGroup {
  static let base = "group.tw.bcc.englishapp"

  /// embedded.mobileprovision 整份內容（側載才有；App Store 版沒有）。
  static let profile: [String: Any] = {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let text = String(data: data, encoding: .isoLatin1),
          let start = text.range(of: "<?xml"),
          let end = text.range(of: "</plist>", range: start.upperBound..<text.endIndex),
          let plistData = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
          let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
    else { return [:] }
    return plist
  }()

  static var entitlements: [String: Any] { profile["Entitlements"] as? [String: Any] ?? [:] }

  /// 簽章真的有權限、系統也給了容器的 App Group；nil＝這次安裝沒有 App Group
  /// （2026-12-31：Sideloadly＋免費 Apple ID 完全不給，App 與小工具各寫各的）。
  static let granted: String? = {
    let groups = entitlements["com.apple.security.application-groups"] as? [String] ?? []
    let mine = groups.filter { $0 == base || $0.hasPrefix(base + ".") }
      .filter { !$0.hasPrefix(base + ".WordWidget") }
      .sorted { $0.count < $1.count }
    return (mine + [base]).first {
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
    }
  }()

  /// 沒有 App Group 時仍用原名當一般 suite（各自程序內的本機資料）。
  static var id: String { granted ?? base }

  /// 小工具自己寫的 key（沒有 App Group 時留在小工具本機）；其餘是 App 寫的，改從鑰匙圈讀。
  static let widgetKeys: Set<String> = ["ew_mode", "ew_ofs", "ew_cur", "ew_pin", "ew_pin_slot", "ew_hist",
                                        "ew_fwd", "ew_msg", "ew_reveal", "ew_star_ops"]

  /// 資料來源：group＝App Group；keychain＝共用鑰匙圈；bundle＝讀不到 App 資料，改用內建單字（W1）。
  static var source: String {
    if granted != nil { return "group" }
    return WordShared.load() != nil ? "keychain" : "bundle"
  }

  /// 沒有 App Group 時不能把 ★ 傳回 App，小工具上不顯示 ★ 按鈕。
  static var canStar: Bool { granted != nil }

  static var defaults: UserDefaults? { UserDefaults(suiteName: id) }

  struct Word: Equatable {
    let w: String, m: String, e: String, t: String, l: String
    /// v39：教材 id、教材內 index（標 ★ 用）；舊資料沒有就是 ""／-1。
    var d: String = ""
    var i: Int = -1

    var key: String? { d.isEmpty || i < 0 ? nil : "\(d):\(i)" }

    var json: [String: Any] {
      var o: [String: Any] = ["w": w, "m": m, "e": e, "t": t, "l": l]
      if !d.isEmpty { o["d"] = d }
      if i >= 0 { o["i"] = i }
      return o
    }

    init(w: String, m: String, e: String, t: String, l: String, d: String = "", i: Int = -1) {
      self.w = w; self.m = m; self.e = e; self.t = t; self.l = l; self.d = d; self.i = i
    }

    init(_ o: [String: Any]) {
      self.init(w: o["w"] as? String ?? "", m: o["m"] as? String ?? "", e: o["e"] as? String ?? "",
                t: o["t"] as? String ?? "", l: o["l"] as? String ?? "en-US",
                d: o["d"] as? String ?? "", i: (o["i"] as? NSNumber)?.intValue ?? -1)
    }
  }

  static let slot: TimeInterval = 30 * 60
  static let histMax = 20

  static func slotOf(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / slot) }

  static func list(_ key: String) -> [Word] {
    let fallback = key == "ew_all" && granted == nil
    guard let d = str(key).data(using: .utf8),
          let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else {
      return fallback ? WordBundled.words : []
    }
    let out = arr.map { Word($0) }
    return out.isEmpty && fallback ? WordBundled.words : out
  }

  static func save(_ key: String, _ words: [Word]) {
    let arr = words.map { $0.json }
    if let d = try? JSONSerialization.data(withJSONObject: arr), let s = String(data: d, encoding: .utf8) {
      defaults?.set(s, forKey: key)
    }
  }

  static func one(_ key: String) -> Word? {
    guard let d = str(key).data(using: .utf8),
          let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
    return Word(o)
  }

  static func setOne(_ key: String, _ w: Word?) {
    guard let w = w, let d = try? JSONSerialization.data(withJSONObject: w.json),
          let s = String(data: d, encoding: .utf8) else { defaults?.removeObject(forKey: key); return }
    defaults?.set(s, forKey: key)
  }

  static var starMode: Bool { defaults?.string(forKey: "ew_mode") == "star" }
  /// v40：智慧複習模式（全部 → 不熟悉 → 智慧複習）。
  static var reviewMode: Bool { defaults?.string(forKey: "ew_mode") == "review" }
  static var offset: Int { defaults?.integer(forKey: "ew_ofs") ?? 0 }
  static func str(_ k: String) -> String {
    if granted == nil && !widgetKeys.contains(k), let v = WordShared.load()?[k] as? String { return v }
    return defaults?.string(forKey: k) ?? ""
  }

  // ---- ★（App 的「不熟悉」；小工具只排隊 ew_star_ops，App 讀取後寫回）----
  static var applied: Int64 { Int64(str("ew_star_applied")) ?? 0 }

  static func ops() -> [[String: Any]] {
    guard let d = str("ew_star_ops").data(using: .utf8),
          let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
    return arr
  }

  static func pending() -> [String: Bool] {
    let a = applied
    var m: [String: Bool] = [:]
    for o in ops() {
      let q = (o["q"] as? NSNumber)?.int64Value ?? 0
      guard q > a, let d = o["d"] as? String, let i = (o["i"] as? NSNumber)?.intValue else { continue }
      m["\(d):\(i)"] = ((o["a"] as? NSNumber)?.intValue ?? 0) == 1
    }
    return m
  }

  static func baseSet() -> Set<String> {
    let ds = str("ew_ds")
    guard let d = str("ew_star_set").data(using: .utf8),
          let arr = try? JSONSerialization.jsonObject(with: d) as? [NSNumber] else { return [] }
    return Set(arr.map { "\(ds):\($0.intValue)" })
  }

  static func isStarred(_ w: Word, base: Set<String>? = nil, pend: [String: Bool]? = nil) -> Bool {
    guard let k = w.key else { return false }
    return (pend ?? pending())[k] ?? (base ?? baseSet()).contains(k)
  }

  /// 切換目前字的 ★；免費版滿了回傳 false（顯示提示）。
  static func toggleStar() -> Bool {
    guard let cur = current(Date()), cur.key != nil else { return true }
    let base = baseSet(), pend = pending()
    let add = !isStarred(cur, base: base, pend: pend)
    if add {
      var net = 0
      for (pk, v) in pend {
        if v && !base.contains(pk) { net += 1 }
        if !v && base.contains(pk) { net -= 1 }
      }
      let room = Int(str("ew_star_room")) ?? Int.max
      if net + 1 > room { return false }
    }
    let a = applied
    var arr = ops().filter { ((($0["q"] as? NSNumber)?.int64Value) ?? 0) > a }
    let last = (arr.last?["q"] as? NSNumber)?.int64Value ?? 0
    let q = max(Int64(Date().timeIntervalSince1970 * 1000), last + 1, a + 1)
    arr.append(["d": cur.d, "i": cur.i, "a": add ? 1 : 0, "q": q])
    if let d = try? JSONSerialization.data(withJSONObject: arr), let s = String(data: d, encoding: .utf8) {
      defaults?.set(s, forKey: "ew_star_ops")
    }
    return true
  }

  // ---- 顯示的字 ----
  /// 第二個值＝只顯示不熟悉但還沒有 ★（改顯示全部）。
  static func words() -> ([Word], Bool) {
    let all = list("ew_all")
    if reviewMode {
      let rv = list("ew_review")
      return rv.isEmpty ? (all, true) : (rv, false)
    }
    if !starMode { return (all, false) }
    let base = baseSet(), pend = pending()
    var seen = Set<String>(), out: [Word] = []
    for w in list("ew_star") + all {
      if seen.insert(w.key ?? w.w).inserted && isStarred(w, base: base, pend: pend) { out.append(w) }
    }
    return out.isEmpty ? (all, true) : (out, false)
  }

  static func live(at date: Date) -> Word? {
    let arr = words().0
    if arr.isEmpty { return nil }
    let n = arr.count
    return arr[(((slotOf(date) + offset) % n) + n) % n]
  }

  /// 某個時間點要顯示的字（停在「上一個」時顯示那個字，到下個時段才回到輪播）。
  static func current(_ date: Date) -> Word? {
    if let pin = one("ew_pin"), defaults?.integer(forKey: "ew_pin_slot") == slotOf(date) { return pin }
    return live(at: date)
  }

  static func push(_ key: String, _ w: Word) {
    var arr = list(key)
    if arr.last == w { return }
    arr.append(w)
    if arr.count > histMax { arr.removeFirst(arr.count - histMax) }
    save(key, arr)
  }

  static func pop(_ key: String) -> Word? {
    var arr = list(key)
    guard let w = arr.popLast() else { return nil }
    save(key, arr)
    return w
  }

  /// 按鈕前先記下：自動換掉的字也能用「上一個」看回來。
  static func track(_ now: Date = Date()) {
    let pinOK = one("ew_pin") != nil && defaults?.integer(forKey: "ew_pin_slot") == slotOf(now)
    if !pinOK {
      if one("ew_pin") != nil { defaults?.removeObject(forKey: "ew_pin"); defaults?.removeObject(forKey: "ew_fwd") }
      guard let now0 = live(at: now) else { return }
      let prev = one("ew_cur")
      if let prev = prev, prev != now0 { push("ew_hist", prev) }
      if let before = live(at: now.addingTimeInterval(-slot)), before != now0, before != prev { push("ew_hist", before) }
      setOne("ew_cur", now0)
    }
  }

  static func next() {
    track()
    let cur = current(Date())
    if let f = pop("ew_fwd") {
      if let c = cur { push("ew_hist", c) }
      setOne("ew_pin", f); defaults?.set(slotOf(Date()), forKey: "ew_pin_slot"); setOne("ew_cur", f)
    } else {
      if let c = cur { push("ew_hist", c) }
      defaults?.removeObject(forKey: "ew_pin")
      defaults?.set(offset + 1, forKey: "ew_ofs")
      setOne("ew_cur", live(at: Date()))
    }
  }

  static func prev() {
    track()
    guard let h = pop("ew_hist") else { return }
    if let c = current(Date()) { push("ew_fwd", c) }
    setOne("ew_pin", h); defaults?.set(slotOf(Date()), forKey: "ew_pin_slot"); setOne("ew_cur", h)
  }

  static var hasHistory: Bool { !list("ew_hist").isEmpty }

  /// 連續學習天數（App 寫入；最後學習日是今天或昨天才顯示）。
  static func streakText(_ date: Date) -> String {
    let n = Int(str("ew_streak")) ?? 0
    let tpl = str("ew_streak_txt")
    if n < 1 || tpl.isEmpty { return "" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    let today = f.string(from: date)
    let yesterday = f.string(from: date.addingTimeInterval(-86400))
    let last = str("ew_streak_last")
    if last != today && last != yesterday { return "" }
    return "🔥 " + tpl.replacingOccurrences(of: "987654321", with: "\(n)")
  }
}

/// 沒有 App Group 時的備援（比照奇門 QimenShared）：App 把 ew_* 資料壓縮放進同一開發者帳號共用的鑰匙圈，小工具從那裡讀。
/// 只放小工具顯示用的副本；「不熟悉」紀錄仍只在 App 的 shared_preferences，不受影響。
enum WordShared {
  static let service = "tw.bcc.englishapp.widget"

  /// 鑰匙圈群組候選：描述檔的 keychain-access-groups（萬用字元換成固定名稱）＋TeamID 前綴。
  static var accessGroups: [String] {
    let name = "tw.bcc.englishapp.shared"
    var out: [String] = []
    for g in WordGroup.entitlements["keychain-access-groups"] as? [String] ?? [] {
      out.append(g.hasSuffix("*") ? String(g.dropLast()) + name : g)
    }
    for p in WordGroup.profile["ApplicationIdentifierPrefix"] as? [String] ?? [] { out.append("\(p).\(name)") }
    var seen = Set<String>()
    return out.filter { seen.insert($0).inserted }
  }

  private static var base: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service,
     kSecAttrAccount as String: "data"]
  }

  /// App 端：把 App Group 名稱那個 suite 裡 App 寫的 ew_* 複製進鑰匙圈。有 App Group 就不用做。
  static func publish() {
    guard WordGroup.granted == nil, let d = UserDefaults(suiteName: WordGroup.id) else { return }
    var values: [String: Any] = [:]
    for (k, v) in d.dictionaryRepresentation() where k.hasPrefix("ew_") && !WordGroup.widgetKeys.contains(k) {
      values[k] = v
    }
    guard !values.isEmpty,
          let plist = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0),
          let packed = try? (plist as NSData).compressed(using: .zlib) as Data
    else { return }
    SecItemDelete(base as CFDictionary)
    var item = base
    item[kSecValueData as String] = packed
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock  // 鎖定時小工具也要能讀
    for g in accessGroups {
      item[kSecAttrAccessGroup as String] = g
      if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return }
    }
    item.removeValue(forKey: kSecAttrAccessGroup as String)
    SecItemAdd(item as CFDictionary, nil)
  }

  private static var cache: (Date, [String: Any]?)?

  /// 小工具端：nil＝鑰匙圈也沒有共用到。快取 2 秒（一次畫面會讀很多 key）。
  static func load() -> [String: Any]? {
    if let c = cache, Date().timeIntervalSince(c.0) < 2 { return c.1 }
    var q = base
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    var r: [String: Any]? = nil
    if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let packed = out as? Data,
       let plist = try? (packed as NSData).decompressed(using: .zlib) as Data {
      r = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
    }
    cache = (Date(), r)
    return r
  }
}

/// 最後備援：完全拿不到 App 資料時，直接讀 App 內建的 NGSL 單字表（小工具在 Runner.app/PlugIns 裡，可讀上層 App 的檔案），
/// 翻譯用手機語言。沒有例句、沒有 ★。
enum WordBundled {
  static let words: [WordGroup.Word] = {
    let me = Bundle.main.bundleURL
    let app = me.pathExtension == "appex" ? me.deletingLastPathComponent().deletingLastPathComponent() : me
    let url = app.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/data/ngsl_2809.json")
    guard let data = try? Data(contentsOf: url),
          let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let items = o["items"] as? [[String: Any]] else { return [] }
    let lang = locale
    return items.compactMap { it in
      guard let w = it["w"] as? String, !w.isEmpty else { return nil }
      let m = it["m"] as? [String: String] ?? [:]
      return WordGroup.Word(w: w, m: m[lang] ?? m["zh-TW"] ?? "", e: "", t: "", l: "en-US")
    }
  }()

  static var locale: String {
    let p = Locale.preferredLanguages.first ?? "zh-TW"
    if p.hasPrefix("zh") { return p.contains("Hans") || p.hasSuffix("CN") || p.hasSuffix("SG") ? "zh-CN" : "zh-TW" }
    if p.hasPrefix("pt") { return "pt-BR" }
    return String(p.prefix(while: { $0 != "-" && $0 != "_" }))
  }
}
