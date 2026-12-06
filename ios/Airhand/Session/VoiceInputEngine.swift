import AVFoundation
import Observation
import Speech
import UIKit

/// 全局纯语音输入识别引擎：
/// - 直接复用 App 唯一音频引擎 `AudioIO.shared.setMic`，零 AVAudioSession 冲突；
/// - 自动通过 `AVAudioConverter` 将硬件/回声消除 PCM 转为 `SFSpeechAudioBufferRecognitionRequest.nativeAudioFormat`（16kHz 单声道标准 PCM），彻底修复 VoiceProcessing 多声道/变采样率下识别器静默丢帧问题；
/// - 支持松手尾音收口（`finishForSend` 与 `finishToDraft`），绝不吞掉最后几个字。
@Observable
final class VoiceInputEngine {
    private(set) var isRecording = false
    /// 停麦后等待识别器吐出最后尾音（最多 0.4~1.2s）
    private(set) var isFinalizing = false
    var transcript = ""
    private(set) var errorMessage: String?
    private(set) var permissionDenied = false
    private(set) var audioLevel: CGFloat = 0
    /// 7 柱实时动态声波能量（0...1）
    private(set) var waveLevels: [CGFloat] = Array(repeating: 0.14, count: 7)

    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var converter: AVAudioConverter?
    @ObservationIgnored private var micClaimed = false
    @ObservationIgnored private var startToken = UUID()
    @ObservationIgnored private var pendingCompletion: ((String) -> Void)?
    @ObservationIgnored private var pendingClearOnFinish = false
    @ObservationIgnored private var pendingTimer: DispatchWorkItem?

    deinit {
        stop(clearText: false)
    }

    func start() {
        stop(clearText: true)
        errorMessage = nil
        permissionDenied = false
        let token = UUID()
        startToken = token

        Task { @MainActor in
            let granted = await requestPermissions()
            guard self.startToken == token else { return }
            guard granted else {
                self.permissionDenied = true
                self.errorMessage = L.t("voice_permission_needed")
                return
            }
            self.beginRecognition()
        }
    }

    func stop(clearText: Bool = false) {
        startToken = UUID()
        pendingTimer?.cancel()
        pendingTimer = nil
        pendingCompletion = nil
        pendingClearOnFinish = false
        isFinalizing = false

        if micClaimed {
            micClaimed = false
            try? AudioIO.shared.setMic(nil)
        }
        converter = nil

        request?.endAudio()
        request = nil

        task?.cancel()
        task = nil

        isRecording = false
        audioLevel = 0
        waveLevels = Array(repeating: 0.14, count: 7)
        if clearText {
            transcript = ""
            errorMessage = nil
            permissionDenied = false
        }
    }

    /// 路线 A 原地松手直发：立刻停麦，给识别器最多 600ms 吐出最后尾音后回调发送
    func finishForSend(timeoutMs: Int = 600, completion: @escaping (String) -> Void) {
        finishGracefully(timeoutMs: timeoutMs, clearAfter: true, completion: completion)
    }

    /// 路线 A 滑向改字松手：立刻停麦不收环境杂音，同时保留识别任务最多 1200ms 让最后一个字完整落入草稿框
    func finishToDraft(timeoutMs: Int = 1200) {
        finishGracefully(timeoutMs: timeoutMs, clearAfter: false, completion: nil)
    }

    private func finishGracefully(timeoutMs: Int, clearAfter: Bool, completion: ((String) -> Void)?) {
        startToken = UUID()
        pendingTimer?.cancel()
        pendingTimer = nil

        if micClaimed {
            micClaimed = false
            try? AudioIO.shared.setMic(nil)
        }
        converter = nil
        isRecording = false
        audioLevel = 0
        waveLevels = Array(repeating: 0.14, count: 7)

        guard let req = request, task != nil else {
            let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if clearAfter { stop(clearText: true) }
            completion?(text)
            return
        }

        isFinalizing = true
        pendingClearOnFinish = clearAfter
        pendingCompletion = completion
        req.endAudio()

        let timer = DispatchWorkItem { [weak self] in
            self?.flushPendingFinish()
        }
        pendingTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs), execute: timer)
    }

    private func flushPendingFinish() {
        pendingTimer?.cancel()
        pendingTimer = nil
        let done = pendingCompletion
        let clearAfter = pendingClearOnFinish
        pendingCompletion = nil
        pendingClearOnFinish = false
        isFinalizing = false
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        request = nil
        task?.cancel()
        task = nil
        if clearAfter {
            transcript = ""
            errorMessage = nil
        }
        done?(text)
    }

    private func requestPermissions() async -> Bool {
        let speechOK: Bool = await withCheckedContinuation { cont in
            let status = SFSpeechRecognizer.authorizationStatus()
            switch status {
            case .authorized:
                cont.resume(returning: true)
            case .notDetermined:
                SFSpeechRecognizer.requestAuthorization { newStatus in
                    cont.resume(returning: newStatus == .authorized)
                }
            default:
                cont.resume(returning: false)
            }
        }
        guard speechOK else { return false }

        let micOK: Bool = await withCheckedContinuation { cont in
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                cont.resume(returning: true)
            case .undetermined:
                AVAudioApplication.requestRecordPermission { ok in
                    cont.resume(returning: ok)
                }
            default:
                cont.resume(returning: false)
            }
        }
        return micOK
    }

    private func resolveRecognizer() -> SFSpeechRecognizer? {
        if let r = SFSpeechRecognizer(locale: Locale.current), r.isAvailable { return r }
        if let r = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), r.isAvailable { return r }
        if let r = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), r.isAvailable { return r }
        return SFSpeechRecognizer()
    }

    private func beginRecognition() {
        guard let rec = resolveRecognizer(), rec.isAvailable else {
            errorMessage = L.t("voice_unavailable")
            return
        }
        recognizer = rec

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        request = req

        // 使用苹果语音识别器原生要求的标准单声道 PCM 格式，彻底消除 VoiceProcessing 多声道格式不兼容
        let targetFormat = req.nativeAudioFormat
        let weights: [CGFloat] = [0.46, 0.72, 0.92, 1.0, 0.92, 0.72, 0.46]

        // 先启动识别任务再接通麦克风，避免首批语音缓冲被丢弃
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if !text.isEmpty {
                        self.transcript = text
                    }
                    if result.isFinal {
                        if self.isFinalizing {
                            self.flushPendingFinish()
                        } else {
                            self.stop(clearText: false)
                        }
                    }
                }
                if let error {
                    if self.isFinalizing {
                        self.flushPendingFinish()
                        return
                    }
                    if self.isRecording {
                        let ns = error as NSError
                        if ns.code != 216 && ns.code != 1110 {
                            self.errorMessage = error.localizedDescription
                        }
                        self.stop(clearText: false)
                    }
                }
            }
        }

        do {
            try AudioIO.shared.setMic { [weak self, weak req] buffer in
                guard let self, let req, buffer.frameLength > 0 else { return }

                // 转换为识别器原生单声道 PCM 格式再喂入 SFSpeechAudioBufferRecognitionRequest
                let feedBuffer: AVAudioPCMBuffer
                if buffer.format == targetFormat {
                    feedBuffer = buffer
                } else {
                    if self.converter == nil || self.converter?.inputFormat != buffer.format {
                        self.converter = AVAudioConverter(from: buffer.format, to: targetFormat)
                    }
                    if let conv = self.converter {
                        let ratio = targetFormat.sampleRate / max(buffer.format.sampleRate, 1)
                        let cap = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 64
                        if let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: cap) {
                            var given = false
                            var err: NSError?
                            conv.convert(to: out, error: &err) { _, status in
                                if given {
                                    status.pointee = .noDataNow
                                    return nil
                                }
                                given = true
                                status.pointee = .haveData
                                return buffer
                            }
                            feedBuffer = (err == nil && out.frameLength > 0) ? out : buffer
                        } else {
                            feedBuffer = buffer
                        }
                    } else {
                        feedBuffer = buffer
                    }
                }
                req.append(feedBuffer)

                // 从转换后的单声道 PCM 计算 7 柱实时声波能量
                let count = Int(feedBuffer.frameLength)
                guard count >= 7 else { return }
                let stride = count / 7
                var bars = [CGFloat](repeating: 0.16, count: 7)
                var peak: CGFloat = 0

                if let ch = feedBuffer.floatChannelData?[0] {
                    for b in 0..<7 {
                        let start = b * stride
                        let end = (b == 6) ? count : (start + stride)
                        var sum: Float = 0
                        for i in start..<end {
                            let s = ch[i]
                            sum += s * s
                        }
                        let rms = sqrt(sum / Float(max(end - start, 1)))
                        let norm = CGFloat(min(max(rms * 24, 0), 1))
                        bars[b] = max(0.18, min(1.0, norm * weights[b] + 0.16 * weights[b]))
                        if norm > peak { peak = norm }
                    }
                } else if let ch16 = feedBuffer.int16ChannelData?[0] {
                    for b in 0..<7 {
                        let start = b * stride
                        let end = (b == 6) ? count : (start + stride)
                        var sum: Float = 0
                        for i in start..<end {
                            let s = Float(ch16[i]) / 32768.0
                            sum += s * s
                        }
                        let rms = sqrt(sum / Float(max(end - start, 1)))
                        let norm = CGFloat(min(max(rms * 24, 0), 1))
                        bars[b] = max(0.18, min(1.0, norm * weights[b] + 0.16 * weights[b]))
                        if norm > peak { peak = norm }
                    }
                } else {
                    return
                }

                DispatchQueue.main.async {
                    guard self.isRecording else { return }
                    self.audioLevel = self.audioLevel * 0.45 + peak * 0.55
                    for i in 0..<7 {
                        self.waveLevels[i] = self.waveLevels[i] * 0.38 + bars[i] * 0.62
                    }
                }
            }
            micClaimed = true
            isRecording = true
        } catch {
            stop(clearText: false)
            errorMessage = error.localizedDescription
        }
    }
}
