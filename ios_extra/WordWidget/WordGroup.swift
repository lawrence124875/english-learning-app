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
    guard let s = defaults?.string(forKey: key), let d = s.data(using: .utf8),
          let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
    return arr.map { Word($0) }
  }

  static func save(_ key: String, _ words: [Word]) {
    let arr = words.map { $0.json }
    if let d = try? JSONSerialization.data(withJSONObject: arr), let s = String(data: d, encoding: .utf8) {
      defaults?.set(s, forKey: key)
    }
  }

  static func one(_ key: String) -> Word? {
    guard let s = defaults?.string(forKey: key), let d = s.data(using: .utf8),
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
  static func str(_ k: String) -> String { defaults?.string(forKey: k) ?? "" }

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
