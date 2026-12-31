import AppIntents
import SwiftUI
import WidgetKit

/// 桌面小工具（iOS 私人版）：單字＋翻譯＋例句，每 30 分鐘換一個。
/// v38：喇叭、下一個、全部／只顯示不熟悉。v39：上一個、標 ★、先藏翻譯、連續天數。
/// 資料由 App 寫入 App Group（word_widget_service.dart）。
struct WordEntry: TimelineEntry {
  let date: Date
  let word: WordGroup.Word?
  let hint: String
  let starMode: Bool
  let starred: Bool
  let hidden: Bool
  let revealText: String
  let canPrev: Bool
  var reviewMode: Bool = false
}

struct WordProvider: TimelineProvider {
  func entry(_ date: Date) -> WordEntry {
    let w = WordGroup.current(date)
    let (shown, noStar) = WordGroup.words()
    let msg = WordGroup.str("ew_msg")
    let hint: String
    if !msg.isEmpty { hint = msg }
    else if WordGroup.starMode && noStar { hint = WordGroup.str("ew_hint") }
    else if WordGroup.reviewMode { hint = noStar ? WordGroup.str("ew_review_none") : "\(WordGroup.str("ew_review_lbl")) · \(shown.count)" }
    else if WordGroup.source == "bundle" { hint = "內建單字（W1：讀不到 App 資料）" }
    else { hint = WordGroup.streakText(date) }
    let hidden = WordGroup.str("ew_hide") == "1" && WordGroup.str("ew_reveal") != (w?.w ?? "")
    return WordEntry(date: date, word: w, hint: hint, starMode: WordGroup.starMode,
                     starred: w.map { WordGroup.isStarred($0) } ?? false, hidden: hidden,
                     revealText: WordGroup.str("ew_reveal_txt"), canPrev: WordGroup.hasHistory,
                     reviewMode: WordGroup.reviewMode)
  }

  func placeholder(in context: Context) -> WordEntry {
    WordEntry(date: Date(), word: .init(w: "cruise", m: "巡航", e: "", t: "", l: "en-US"), hint: "", starMode: false,
              starred: false, hidden: false, revealText: "", canPrev: false)
  }

  func getSnapshot(in context: Context, completion: @escaping (WordEntry) -> Void) {
    completion(entry(Date()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<WordEntry>) -> Void) {
    let now = Date()
    let first = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / WordGroup.slot).rounded(.down) * WordGroup.slot)
    var entries = [entry(now)]
    for k in 1...24 { entries.append(entry(first.addingTimeInterval(Double(k) * WordGroup.slot))) }
    completion(Timeline(entries: entries, policy: .atEnd))
  }
}

let accent = Color(red: 0.31, green: 0.49, blue: 0.40)
let starColor = Color(red: 0.69, green: 0.46, blue: 0.16)

struct WordWidgetView: View {
  @Environment(\.widgetFamily) var family
  let entry: WordEntry

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .firstTextBaseline) {
        Text(entry.word?.w ?? "打開 App 開始")
          .font(.system(size: family == .systemSmall ? 20 : 24, weight: .bold))
          .lineLimit(1).minimumScaleFactor(0.6)
        Spacer(minLength: 4)
        if #available(iOS 17.0, *) {
          if entry.word?.key != nil && WordGroup.canStar {
            Button(intent: ToggleStarIntent()) {
              Image(systemName: entry.starred ? "star.fill" : "star").foregroundStyle(entry.starred ? starColor : .secondary)
            }.buttonStyle(.plain)
          }
          Button(intent: SpeakWordIntent(word: entry.word?.w ?? "", lang: entry.word?.l ?? "en-US")) { Image(systemName: "speaker.wave.2.fill").foregroundStyle(accent) }
            .buttonStyle(.plain)
        }
      }
      if let w = entry.word {
        if entry.hidden {
          if #available(iOS 17.0, *) {
            Button(intent: RevealMeaningIntent()) {
              Text(entry.revealText).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }.buttonStyle(.plain)
          }
        } else {
          Text(w.m).font(.system(size: 15)).foregroundStyle(accent).lineLimit(2)
        }
        if family != .systemSmall && !w.e.isEmpty {
          Text(w.e).font(.system(size: 13)).italic().lineLimit(2).padding(.top, 2)
          if !w.t.isEmpty && !entry.hidden { Text(w.t).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) }
        }
      }
      Spacer(minLength: 0)
      HStack {
        if #available(iOS 17.0, *) {
          Button(intent: ToggleWordModeIntent()) {
            Image(systemName: entry.reviewMode ? "arrow.triangle.2.circlepath.circle.fill"
                  : (entry.starMode ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"))
              .foregroundStyle(entry.starMode || entry.reviewMode ? starColor : .secondary)
          }.buttonStyle(.plain)
        }
        if !entry.hint.isEmpty && family != .systemSmall {
          Text(entry.hint).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer()
        if #available(iOS 17.0, *) {
          if entry.canPrev && family != .systemSmall {
            Button(intent: PrevWordIntent()) { Image(systemName: "backward.end.fill").foregroundStyle(accent) }
              .buttonStyle(.plain)
            Spacer().frame(width: 14)
          }
          Button(intent: NextWordIntent()) { Image(systemName: "forward.end.fill").foregroundStyle(accent) }
            .buttonStyle(.plain)
        }
      }
    }
    .containerBackground(for: .widget) { Color(.systemBackground) }
  }
}

@main
struct WordWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "WordWidget", provider: WordProvider()) { entry in
      WordWidgetView(entry: entry)
    }
    .configurationDisplayName("智慧聽覺巡航")
    .description("單字、翻譯和例句，每 30 分鐘換一個")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
