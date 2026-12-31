import AppIntents
import AVFoundation
import Foundation
import WidgetKit

/// 小工具按鈕（iOS 17 互動小工具）。這個檔案同時編進 App 與小工具：
/// 發音用 AudioPlaybackIntent，系統會在 App 的程序裡執行（小工具擴充本身不能出聲）。
@available(iOS 17.0, *)
struct NextWordIntent: AppIntent {
  static var title: LocalizedStringResource = "Next word"
  func perform() async throws -> some IntentResult {
    WordGroup.defaults?.removeObject(forKey: "ew_msg")
    WordGroup.next()
    WidgetCenter.shared.reloadAllTimelines()
    if WordGroup.str("ew_autospeak") == "1" { await WordSpeaker.speakCurrent() }
    return .result()
  }
}

@available(iOS 17.0, *)
struct PrevWordIntent: AppIntent {
  static var title: LocalizedStringResource = "Previous word"
  func perform() async throws -> some IntentResult {
    WordGroup.defaults?.removeObject(forKey: "ew_msg")
    WordGroup.prev()
    WidgetCenter.shared.reloadAllTimelines()
    if WordGroup.str("ew_autospeak") == "1" { await WordSpeaker.speakCurrent() }
    return .result()
  }
}

@available(iOS 17.0, *)
struct ToggleWordModeIntent: AppIntent {
  static var title: LocalizedStringResource = "All / unfamiliar words"
  func perform() async throws -> some IntentResult {
    let d = WordGroup.defaults
    WordGroup.track()
    d?.set(WordGroup.starMode ? "review" : (WordGroup.reviewMode ? "all" : "star"), forKey: "ew_mode")
    d?.set(0, forKey: "ew_ofs")
    d?.removeObject(forKey: "ew_pin")
    d?.removeObject(forKey: "ew_fwd")
    d?.removeObject(forKey: "ew_msg")
    WordGroup.setOne("ew_cur", WordGroup.live(at: Date()))
    WidgetCenter.shared.reloadAllTimelines()
    return .result()
  }
}

/// v39：把目前的字加入／移出「不熟悉」（App 下次開啟時寫回同一份紀錄）。
@available(iOS 17.0, *)
struct ToggleStarIntent: AppIntent {
  static var title: LocalizedStringResource = "Mark as unfamiliar"
  func perform() async throws -> some IntentResult {
    WordGroup.track()
    if WordGroup.toggleStar() {
      WordGroup.defaults?.removeObject(forKey: "ew_msg")
    } else {
      WordGroup.defaults?.set(WordGroup.str("ew_star_full"), forKey: "ew_msg")
    }
    WidgetCenter.shared.reloadAllTimelines()
    return .result()
  }
}

/// v39：先藏翻譯時，點一下顯示。
@available(iOS 17.0, *)
struct RevealMeaningIntent: AppIntent {
  static var title: LocalizedStringResource = "Show meaning"
  func perform() async throws -> some IntentResult {
    if let w = WordGroup.current(Date()) { WordGroup.defaults?.set(w.w, forKey: "ew_reveal") }
    WidgetCenter.shared.reloadAllTimelines()
    return .result()
  }
}

@available(iOS 17.0, *)
struct SpeakWordIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Pronounce"
  /// 2026-12-31：由小工具帶入要念的字。沒有 App Group 時 App 程序看不到小工具目前顯示哪個字。
  @Parameter(title: "Word", default: "") var word: String
  @Parameter(title: "Language", default: "en-US") var lang: String

  init() {}
  init(word: String, lang: String) {
    self.word = word
    self.lang = lang
  }

  func perform() async throws -> some IntentResult {
    if word.isEmpty { await WordSpeaker.speakCurrent() } else { await WordSpeaker.shared.speak(word, lang: lang) }
    return .result()
  }
}

@available(iOS 17.0, *)
@MainActor
final class WordSpeaker: NSObject, AVSpeechSynthesizerDelegate {
  static let shared = WordSpeaker()
  private let synth = AVSpeechSynthesizer()
  private var cont: CheckedContinuation<Void, Never>?

  static func speakCurrent() async {
    guard let w = WordGroup.current(Date()), !w.w.isEmpty else { return }
    await shared.speak(w.w, lang: w.l)
  }

  func speak(_ text: String, lang: String) async {
    try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
    try? AVAudioSession.sharedInstance().setActive(true)
    synth.delegate = self
    if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    finish()
    let u = AVSpeechUtterance(string: text)
    u.voice = AVSpeechSynthesisVoice(language: lang)
    let rate = Float(WordGroup.str("ew_rate")) ?? 0.4
    u.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))
    await withCheckedContinuation { c in
      cont = c
      synth.speak(u)
      Task { @MainActor [weak self] in
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        self?.finish()
      }
    }
  }

  private func finish() {
    cont?.resume()
    cont = nil
  }

  nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
    Task { @MainActor in self.finish() }
  }

  nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
    Task { @MainActor in self.finish() }
  }
}
