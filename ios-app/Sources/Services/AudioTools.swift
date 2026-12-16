import Foundation
import AVFoundation

enum WavChunker {
    static let sampleRate = 16000
    static let bytesPerSecond = 32000

    static func buildHeader(pcmDataSize: Int) -> Data {
        var data = Data(count: 44)
        let totalLen = UInt32(pcmDataSize + 36)
        let byteRate = UInt32(bytesPerSecond)
        let pcmSize = UInt32(pcmDataSize)

        data.replaceSubrange(0..<4, with: "RIFF".data(using: .ascii)!)
        withUnsafeBytes(of: totalLen.littleEndian) { data.replaceSubrange(4..<8, with: $0) }
        data.replaceSubrange(8..<12, with: "WAVE".data(using: .ascii)!)
        data.replaceSubrange(12..<16, with: "fmt ".data(using: .ascii)!)
        withUnsafeBytes(of: UInt32(16).littleEndian) { data.replaceSubrange(16..<20, with: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.replaceSubrange(20..<22, with: $0) }
        withUnsafeBytes(of: UInt16(1).littleEndian) { data.replaceSubrange(22..<24, with: $0) }
        withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { data.replaceSubrange(24..<28, with: $0) }
        withUnsafeBytes(of: byteRate.littleEndian) { data.replaceSubrange(28..<32, with: $0) }
        withUnsafeBytes(of: UInt16(2).littleEndian) { data.replaceSubrange(32..<34, with: $0) }
        withUnsafeBytes(of: UInt16(16).littleEndian) { data.replaceSubrange(34..<36, with: $0) }
        data.replaceSubrange(36..<40, with: "data".data(using: .ascii)!)
        withUnsafeBytes(of: pcmSize.littleEndian) { data.replaceSubrange(40..<44, with: $0) }
        return data
    }

    static func splitIfNeeded(sourceURL: URL, maxSeconds: Int = 110) -> [URL] {
        guard let raw = try? Data(contentsOf: sourceURL), raw.count > 44 else {
            return [sourceURL]
        }
        let maxPcmBytes = maxSeconds * bytesPerSecond
        if raw.count - 44 <= maxPcmBytes && raw.count <= 7_500_000 {
            return [sourceURL]
        }
        let tempDir = FileManager.default.temporaryDirectory
        var chunks: [URL] = []
        var offset = 44
        var idx = 0
        while offset < raw.count {
            var len = min(maxPcmBytes, raw.count - offset)
            len -= len % 2
            if len <= 0 { break }
            let url = tempDir.appendingPathComponent("chunk_\(Int(Date().timeIntervalSince1970))_\(idx).wav")
            var out = buildHeader(pcmDataSize: len)
            out.append(raw.subdata(in: offset..<(offset + len)))
            try? out.write(to: url)
            chunks.append(url)
            offset += len
            idx += 1
        }
        return chunks.isEmpty ? [sourceURL] : chunks
    }
}

final class WavAudioRecorder: NSObject {
    private var recorder: AVAudioRecorder?
    private var startDate: Date?
    private var currentURL: URL?

    func start(outputURL: URL, completion: @escaping (Bool, String?) -> Void) {
        let session = AVAudioSession.sharedInstance()
        session.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !granted {
                    completion(false, "请在系统设置中开启麦克风权限")
                    return
                }
                do {
                    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                    try session.setActive(true)
                    let settings: [String: Any] = [
                        AVFormatIDKey: Int(kAudioFormatLinearPCM),
                        AVSampleRateKey: 16000.0,
                        AVNumberOfChannelsKey: 1,
                        AVLinearPCMBitDepthKey: 16,
                        AVLinearPCMIsFloatKey: false,
                        AVLinearPCMIsBigEndianKey: false
                    ]
                    let rec = try AVAudioRecorder(url: outputURL, settings: settings)
                    rec.prepareToRecord()
                    rec.record()
                    self.recorder = rec
                    self.currentURL = outputURL
                    self.startDate = Date()
                    completion(true, nil)
                } catch {
                    completion(false, "启动录音失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func stop() -> (URL?, Int) {
        guard let rec = recorder else { return (nil, 0) }
        rec.stop()
        let dur = max(1, Int(Date().timeIntervalSince(startDate ?? Date())))
        let url = currentURL
        recorder = nil
        currentURL = nil
        startDate = nil
        return (url, dur)
    }
}

final class WavAudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var onComplete: (() -> Void)?

    func play(path: String, onCompleted: @escaping () -> Void) {
        stop()
        let url = URL(fileURLWithPath: path)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            self.player = p
            self.onComplete = onCompleted
        } catch {
            onCompleted()
        }
    }

    func stop() {
        player?.stop()
        player = nil
        onComplete = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let cb = onComplete
        stop()
        DispatchQueue.main.async { cb?() }
    }
}

final class TtsPronunciationPlayer: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var activeKey: String = ""
    private var activeText: String = ""
    private var activeLang: String = "ZH"
    private var activeSlow: Bool = false
    private var activeLoop: Bool = false
    private var onStateChanged: ((String) -> Void)?
    private var replayWorkItem: DispatchWorkItem?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(
        key: String,
        text: String,
        lang: String,
        slow: Bool = false,
        loop: Bool = false,
        onState: @escaping (String) -> Void
    ) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        cancelReplay()
        synthesizer.stopSpeaking(at: .immediate)

        activeKey = key
        activeText = clean
        activeLang = lang
        activeSlow = slow
        activeLoop = loop
        onStateChanged = onState

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}

        DispatchQueue.main.async {
            onState(key)
        }
        enqueueUtterance(text: clean, lang: lang, slow: slow)
    }

    func updateLoop(_ loop: Bool) {
        activeLoop = loop
        if !loop { cancelReplay() }
    }

    func stop() {
        cancelReplay()
        activeKey = ""
        activeLoop = false
        synthesizer.stopSpeaking(at: .immediate)
        let cb = onStateChanged
        DispatchQueue.main.async { cb?("") }
    }

    private func enqueueUtterance(text: String, lang: String, slow: Bool) {
        let utterance = AVSpeechUtterance(string: text)
        let voiceLang = lang.uppercased() == "EN" ? "en-US" : "zh-CN"
        utterance.voice = AVSpeechSynthesisVoice(language: voiceLang)
        utterance.rate = slow ? 0.38 : AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.0
        synthesizer.speak(utterance)
    }

    private func cancelReplay() {
        replayWorkItem?.cancel()
        replayWorkItem = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.activeKey.isEmpty else { return }
            if self.activeLoop {
                self.cancelReplay()
                let item = DispatchWorkItem { [weak self] in
                    guard let self = self, !self.activeKey.isEmpty, self.activeLoop else { return }
                    self.enqueueUtterance(text: self.activeText, lang: self.activeLang, slow: self.activeSlow)
                }
                self.replayWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
            } else {
                self.activeKey = ""
                self.onStateChanged?("")
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        // Handled explicitly by stop() / next speak()
    }
}
