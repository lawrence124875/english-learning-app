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
    let d = WordGroup.defaults
    d?.set(WordGroup.offset + 1, forKey: "ew_ofs")
    WidgetCenter.shared.reloadAllTimelines()
    if d?.string(forKey: "ew_autospeak") == "1" { await WordSpeaker.speakCurrent() }
    return .result()
  }
}

@available(iOS 17.0, *)
struct ToggleWordModeIntent: AppIntent {
  static var title: LocalizedStringResource = "All / unfamiliar words"
  func perform() async throws -> some IntentResult {
    let d = WordGroup.defaults
    d?.set(WordGroup.starMode ? "all" : "star", forKey: "ew_mode")
    d?.set(0, forKey: "ew_ofs")
    WidgetCenter.shared.reloadAllTimelines()
    return .result()
  }
}

@available(iOS 17.0, *)
struct SpeakWordIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "Pronounce"
  func perform() async throws -> some IntentResult {
    await WordSpeaker.speakCurrent()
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
    guard let w = WordGroup.word(at: Date()).0, !w.w.isEmpty else { return }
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
    let rate = Float(WordGroup.defaults?.string(forKey: "ew_rate") ?? "") ?? 0.4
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
