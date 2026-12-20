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

    /// 一帧 20ms（16kHz / 16bit / 单声道）
    private static let frameBytes = bytesPerSecond / 50
    /// 在理想切点之前回溯搜索停顿的范围
    private static let quietSearchBytes = 10 * bytesPerSecond

    /// 超长 WAV 自动分段上传（DeepSeek ASR 单段上限 120 秒）。切点不取固定的 110 秒，
    /// 而是在其前 10 秒范围内找最安静的一帧（词句间的停顿），避免把一个字切进两段录音。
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
            let remaining = raw.count - offset
            let len = remaining <= maxPcmBytes
                ? remaining
                : findQuietCutOffset(raw, chunkStart: offset, idealEnd: offset + maxPcmBytes) - offset
            let aligned = len - (len % 2)
            if aligned <= 0 { break }
            let url = tempDir.appendingPathComponent("chunk_\(Int(Date().timeIntervalSince1970))_\(idx).wav")
            var out = buildHeader(pcmDataSize: aligned)
            out.append(raw.subdata(in: offset..<(offset + aligned)))
            try? out.write(to: url)
            chunks.append(url)
            offset += aligned
            idx += 1
        }
        return chunks.isEmpty ? [sourceURL] : chunks
    }

    /// 在 [idealEnd - quietSearchBytes, idealEnd) 内返回能量最低的 20ms 帧的起始偏移（偶数对齐）。
    /// 该帧将作为下一段录音的开头，当前段在它之前结束。
    static func findQuietCutOffset(_ raw: Data, chunkStart: Int, idealEnd: Int) -> Int {
        let hardEnd = min(idealEnd, raw.count)
        let searchStart = max(chunkStart, hardEnd - quietSearchBytes)
        if hardEnd - searchStart < frameBytes {
            return hardEnd - (hardEnd % 2)
        }
        var minEnergy = Double.greatestFiniteMagnitude
        var minOffset = -1
        var offset = searchStart - (searchStart % 2)
        while offset + frameBytes <= hardEnd {
            let energy = frameEnergy(raw, offset: offset)
            if energy < minEnergy {
                minEnergy = energy
                minOffset = offset
            }
            offset += frameBytes
        }
        return minOffset >= 0 ? minOffset : hardEnd - (hardEnd % 2)
    }

    private static func frameEnergy(_ raw: Data, offset: Int) -> Double {
        var sum: Int64 = 0
        var i = offset
        let end = offset + frameBytes
        while i < end {
            let sample = Int16(bitPattern: UInt16(raw[i]) | (UInt16(raw[i + 1]) << 8))
            sum += Int64(sample) * Int64(sample)
            i += 2
        }
        return Double(sum)
    }
}

/// 把用户选择的音频文件（m4a / mp3 / wav / aac / caf / aiff 等）解码为
/// DeepSeek ASR 需要的 16kHz / 16bit / 单声道 WAV。解码较耗时，应在后台线程调用。
enum AudioFileDecoder {
    /// 单个文件最长转写时长，避免超长文件占用过多时间与空间
    static let maxSeconds = 30 * 60

    enum DecodeError: LocalizedError {
        case cannotRead(String)
        case cannotConvert(String)
        case noData

        var errorDescription: String? {
            switch self {
            case .cannotRead(let m): return "无法读取音频文件：\(m)"
            case .cannotConvert(let m): return m
            case .noData: return "没有解码出音频数据，请换一个文件"
            }
        }
    }

    static func decodeToWav(sourceURL: URL, outputURL: URL, maxSeconds: Int = AudioFileDecoder.maxSeconds) throws -> (durationMs: Int, truncated: Bool) {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw DecodeError.cannotRead(error.localizedDescription)
        }
        let srcFormat = file.processingFormat
        // 先用 AVAudioConverter 转成 16kHz 单声道浮点（这一步一定支持），再自己量化成 16 位整数
        guard let dstFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(WavChunker.sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: srcFormat, to: dstFormat) else {
            throw DecodeError.cannotConvert("设备不支持该音频格式")
        }
        let inCapacity: AVAudioFrameCount = 16384
        let outCapacity = AVAudioFrameCount((Double(inCapacity) * dstFormat.sampleRate / srcFormat.sampleRate).rounded(.up)) + 1024
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: inCapacity),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: outCapacity),
              outBuffer.format == dstFormat, outBuffer.floatChannelData != nil else {
            throw DecodeError.cannotConvert("无法分配音频缓冲区")
        }

        guard FileManager.default.createFile(atPath: outputURL.path, contents: WavChunker.buildHeader(pcmDataSize: 0)) else {
            throw DecodeError.cannotConvert("无法写入临时音频文件")
        }
        let handle = try FileHandle(forWritingTo: outputURL)
        defer { try? handle.close() }

        var totalBytes = 0
        let maxBytes = maxSeconds * WavChunker.bytesPerSecond
        var truncated = false
        var inputEnded = false
        var readFailure: Error? = nil
        var convertError: NSError? = nil
        try handle.seek(toOffset: 44)

        while totalBytes < maxBytes {
            let status = converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
                if inputEnded {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try file.read(into: inBuffer, frameCount: inCapacity)
                } catch {
                    readFailure = error
                    inputEnded = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if inBuffer.frameLength == 0 {
                    inputEnded = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return inBuffer
            }
            if status == .error {
                throw DecodeError.cannotRead(convertError?.localizedDescription ?? readFailure?.localizedDescription ?? "解码失败")
            }
            if outBuffer.frameLength > 0, let channel = outBuffer.floatChannelData?[0] {
                let n = Int(outBuffer.frameLength)
                var bytes = [UInt8]()
                bytes.reserveCapacity(n * 2)
                for i in 0..<n {
                    let v = max(-1, min(1, channel[i]))
                    let sample = UInt16(bitPattern: Int16((v * 32767).rounded()))
                    bytes.append(UInt8(sample & 0xFF))
                    bytes.append(UInt8(sample >> 8))
                }
                try handle.write(contents: Data(bytes))
                totalBytes += bytes.count
            }
            if status == .endOfStream || (inputEnded && status == .inputRanDry && outBuffer.frameLength == 0) { break }
        }
        guard totalBytes > 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            if let e = readFailure { throw DecodeError.cannotRead(e.localizedDescription) }
            throw DecodeError.noData
        }
        truncated = totalBytes >= maxBytes
        try handle.seek(toOffset: 0)
        try handle.write(contents: WavChunker.buildHeader(pcmDataSize: totalBytes))
        return (durationMs: totalBytes / (WavChunker.bytesPerSecond / 1000), truncated: truncated)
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

enum ChinesePolyphoneNormalizer {
    private static let replacements: [(String, String)] = [
        ("何时眼前突兀见此屋", "何时眼前突兀现此屋"),
        ("风吹草低见牛羊", "风吹草低现牛羊"),
        ("驾一叶之扁舟", "驾一叶之篇舟"),
        ("夫战，勇气也", "扶战，勇气也"),
        ("数风流人物", "属风流人物"),
        ("才美不外见", "才美不外现"),
        ("浩浩汤汤", "浩浩商商"),
        ("汤汤洪水", "商商洪水"),
        ("属予作文", "嘱于作文"),
        ("朝晖夕阴", "招晖夕阴"),
        ("薄暮冥冥", "博暮冥冥"),
        ("一叶扁舟", "一叶篇舟"),
        ("不亦说乎", "不亦悦乎"),
        ("重岩叠嶂", "崇岩叠嶂"),
        ("重峦叠嶂", "崇峦叠嶂"),
        ("重湖叠巘", "崇湖叠巘"),
        ("仁者乐山", "仁者要山"),
        ("智者乐水", "智者要水"),
        ("少长咸集", "邵掌咸集"),
        ("图穷匕见", "图穷匕现"),
        ("一暴十寒", "一瀑十寒"),
        ("悄怆幽邃", "巧怆幽邃"),
        ("予观夫", "于观扶"),
        ("朝晖", "招晖"),
        ("若夫", "若扶"),
        ("嗟夫", "嗟扶"),
        ("扁舟", "篇舟"),
        ("龟裂", "军裂")
    ]

    static func normalizeForTts(_ text: String) -> String {
        var result = text
        for (origin, phonetic) in replacements {
            if result.contains(origin) {
                result = result.replacingOccurrences(of: origin, with: phonetic)
            }
        }
        return result
    }
}

final class TtsPronunciationPlayer: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var fetchTask: Task<Void, Never>?
    private var requestSeq: Int = 0

    private var activeKey: String = ""
    private var activeSpokenText: String = ""
    private var activeLang: String = "ZH"
    private var activeSlow: Bool = false
    private var activeLoop: Bool = false
    private var activeAudioURL: URL? = nil
    private var onStateChanged: ((String, Bool) -> Void)?
    private var replayWorkItem: DispatchWorkItem?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(
        key: String,
        text: String,
        lang: String,
        aiClient: AiClient? = nil,
        settings: AppSettings = AppSettings(),
        slow: Bool = false,
        loop: Bool = false,
        onState: @escaping (_ activeKey: String, _ isLoading: Bool) -> Void,
        onNotice: ((String) -> Void)? = nil
    ) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        stopInternal(notifyState: false)
        requestSeq += 1
        let seq = requestSeq
        let spoken = ChinesePolyphoneNormalizer.normalizeForTts(clean)

        activeKey = key
        activeSpokenText = spoken
        activeLang = lang
        activeSlow = slow
        activeLoop = loop
        onStateChanged = onState

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}

        let hasKey = !settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let client = aiClient, settings.ttsMode != "system", hasKey {
            DispatchQueue.main.async { onState(key, true) }
            fetchTask = Task { [weak self] in
                do {
                    let wavURL = try await client.synthesizeSpeech(
                        profile: settings.deepseek,
                        text: spoken,
                        voiceId: settings.ttsVoice
                    )
                    await MainActor.run {
                        guard let self = self, self.requestSeq == seq, self.activeKey == key else { return }
                        self.activeAudioURL = wavURL
                        self.playNeuralWav(seq: seq, key: key, wavURL: wavURL, onNotice: onNotice)
                    }
                } catch {
                    await MainActor.run {
                        guard let self = self, self.requestSeq == seq, self.activeKey == key else { return }
                        onNotice?("AI 真人语音暂不可用，已自动切换系统朗读")
                        self.speakWithSystem(key: key, spokenText: spoken, lang: lang, slow: slow)
                    }
                }
            }
        } else {
            speakWithSystem(key: key, spokenText: spoken, lang: lang, slow: slow)
        }
    }

    private func playNeuralWav(seq: Int, key: String, wavURL: URL, onNotice: ((String) -> Void)?) {
        releaseAudioPlayer()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: wavURL)
            p.delegate = self
            p.enableRate = true
            p.rate = activeSlow ? 0.78 : 1.0
            p.prepareToPlay()
            p.play()
            audioPlayer = p
            onStateChanged?(key, false)
        } catch {
            releaseAudioPlayer()
            onNotice?("音频播放异常，已切换系统朗读")
            speakWithSystem(key: key, spokenText: activeSpokenText, lang: activeLang, slow: activeSlow)
        }
    }

    private func speakWithSystem(key: String, spokenText: String, lang: String, slow: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChanged?(key, false)
        }
        enqueueUtterance(text: spokenText, lang: lang, slow: slow)
    }

    func updateSpeed(_ slow: Bool) {
        activeSlow = slow
        if let p = audioPlayer, p.isPlaying {
            p.rate = slow ? 0.78 : 1.0
        }
    }

    func updateLoop(_ loop: Bool) {
        activeLoop = loop
        if !loop { cancelReplay() }
    }

    func stop() {
        stopInternal(notifyState: true)
    }

    private func stopInternal(notifyState: Bool) {
        requestSeq += 1
        fetchTask?.cancel()
        fetchTask = nil
        cancelReplay()
        activeKey = ""
        activeAudioURL = nil
        releaseAudioPlayer()
        synthesizer.stopSpeaking(at: .immediate)
        if notifyState {
            let cb = onStateChanged
            DispatchQueue.main.async { cb?("", false) }
        }
    }

    private func releaseAudioPlayer() {
        audioPlayer?.stop()
        audioPlayer = nil
    }

    private func bestSystemVoice(for lang: String) -> AVSpeechSynthesisVoice? {
        let targetPrefix = lang.uppercased() == "EN" ? "en-US" : "zh-CN"
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(targetPrefix.lowercased())
        }
        if let best = voices.max(by: { $0.quality.rawValue < $1.quality.rawValue }) {
            return best
        }
        return AVSpeechSynthesisVoice(language: targetPrefix)
    }

    private func enqueueUtterance(text: String, lang: String, slow: Bool) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = bestSystemVoice(for: lang)
        utterance.rate = slow ? 0.38 : AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.0
        synthesizer.speak(utterance)
    }

    private func cancelReplay() {
        replayWorkItem?.cancel()
        replayWorkItem = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let seq = requestSeq
        let key = activeKey
        let url = activeAudioURL
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.requestSeq == seq, !self.activeKey.isEmpty, self.activeKey == key else { return }
            if self.activeLoop, let u = url {
                self.cancelReplay()
                let item = DispatchWorkItem { [weak self] in
                    guard let self = self, self.requestSeq == seq, self.activeKey == key, self.activeLoop else { return }
                    self.playNeuralWav(seq: seq, key: key, wavURL: u, onNotice: nil)
                }
                self.replayWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
            } else {
                self.releaseAudioPlayer()
                self.activeKey = ""
                self.onStateChanged?("", false)
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.activeKey.isEmpty else { return }
            if self.activeLoop {
                self.cancelReplay()
                let item = DispatchWorkItem { [weak self] in
                    guard let self = self, !self.activeKey.isEmpty, self.activeLoop else { return }
                    self.enqueueUtterance(text: self.activeSpokenText, lang: self.activeLang, slow: self.activeSlow)
                }
                self.replayWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
            } else {
                self.activeKey = ""
                self.onStateChanged?("", false)
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        // Handled explicitly by stop() / next speak()
    }
}
