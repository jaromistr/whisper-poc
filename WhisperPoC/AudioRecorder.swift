import AVFoundation
import Combine
import Foundation

final class AudioRecorder: ObservableObject, @unchecked Sendable {
    static let maxRecordingSeconds: Double = 60

    private var audioEngine: AVAudioEngine?
    private var rawSamples: [Float] = []
    private let samplesLock = NSLock()
    private var nativeSampleRate: Double = 44100
    private let audioQueue = DispatchQueue(label: "com.blabot.whisperpoc.audio", qos: .userInitiated)
    private var recordingStartTime: Date?

    // MARK: - Public API

    func startRecording() async throws {
        // 1. Ensure microphone permission is granted BEFORE touching AVAudioEngine.
        try await requestPermission()

        // 2. Set up and start the engine on a background queue.
        //    AVAudioEngine can deadlock if set up/started on the main thread.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            audioQueue.async { [self] in
                self.rawSamples = []

                let engine = AVAudioEngine()
                let inputNode = engine.inputNode
                let format = inputNode.outputFormat(forBus: 0)

                guard format.sampleRate > 0 && format.channelCount > 0 else {
                    continuation.resume(throwing: AudioError.invalidFormat)
                    return
                }

                self.nativeSampleRate = format.sampleRate
                self.recordingStartTime = Date()

                inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                    guard let self, let channelData = buffer.floatChannelData?[0] else { return }

                    // Cap at 60 seconds
                    if let start = self.recordingStartTime,
                       Date().timeIntervalSince(start) > AudioRecorder.maxRecordingSeconds {
                        return
                    }

                    let count = Int(buffer.frameLength)
                    let samples = Array(UnsafeBufferPointer(start: channelData, count: count))
                    self.samplesLock.lock()
                    self.rawSamples.append(contentsOf: samples)
                    self.samplesLock.unlock()
                }

                do {
                    try engine.start()
                    self.audioEngine = engine
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stopRecording() -> Data {
        guard let engine = audioEngine else { return Data() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        audioEngine = nil

        samplesLock.lock()
        let samples = rawSamples
        rawSamples = []
        samplesLock.unlock()

        let resampled = resample(samples, from: nativeSampleRate, to: 16000)
        return buildWAV(from: resampled, sampleRate: 16000)
    }

    // MARK: - Permission

    private func requestPermission() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else { throw AudioError.permissionDenied }
        default:
            throw AudioError.permissionDenied
        }
    }

    // MARK: - Resampling (linear interpolation)

    func resample(_ input: [Float], from srcRate: Double, to dstRate: Double) -> [Float] {
        guard srcRate != dstRate, !input.isEmpty else { return input }
        let ratio = srcRate / dstRate
        let outputCount = Int(Double(input.count) / ratio)
        var output = [Float](repeating: 0, count: outputCount)
        for i in 0..<outputCount {
            let src = Double(i) * ratio
            let lo = Int(src)
            let hi = min(lo + 1, input.count - 1)
            let frac = Float(src - Double(lo))
            output[i] = input[lo] * (1 - frac) + input[hi] * frac
        }
        return output
    }

    // MARK: - WAV builder

    func buildWAV(from floatSamples: [Float], sampleRate: Int) -> Data {
        let int16 = floatSamples.map { Int16(max(-1.0, min(1.0, $0)) * Float(Int16.max)) }
        let pcm = int16.withUnsafeBufferPointer { Data(buffer: $0) }
        var wav = Data()
        wav.append(wavHeader(dataSize: pcm.count, sampleRate: sampleRate))
        wav.append(pcm)
        return wav
    }

    func wavHeader(dataSize: Int, sampleRate: Int) -> Data {
        var h = Data()
        let ch = 1, bps = 16
        h += "RIFF".d; h += UInt32(dataSize + 36).le
        h += "WAVE".d
        h += "fmt ".d; h += UInt32(16).le
        h += UInt16(1).le;  h += UInt16(ch).le
        h += UInt32(sampleRate).le; h += UInt32(sampleRate * ch * bps / 8).le
        h += UInt16(ch * bps / 8).le; h += UInt16(bps).le
        h += "data".d; h += UInt32(dataSize).le
        return h
    }
}

enum AudioError: LocalizedError {
    case permissionDenied, invalidFormat
    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "Přístup k mikrofonu byl zamítnut. Povol ho v Nastavení → Soukromí → Mikrofon."
        case .invalidFormat:    return "Nepodařilo se získat audio formát. Zkontroluj připojení mikrofonu."
        }
    }
}

private extension String { var d: Data { Data(utf8) } }
private extension FixedWidthInteger {
    var le: Data { withUnsafeBytes(of: littleEndian) { Data($0) } }
}
