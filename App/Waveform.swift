import Foundation
import AVFoundation
import Accelerate

/// One peak per 20 ms, shared by the microphone and the final AAC decoder.
struct PeakSampler {
    private let strideFrames: Int
    private var remaining: Int
    private var peak: Float = 0
    init(rate: Double) {
        let size = max(1, Int((rate / 50).rounded()))
        strideFrames = size
        remaining = size
    }

    static func level(_ amplitude: Float) -> UInt8 {
        guard amplitude.isFinite, amplitude > 0 else { return 0 }
        // Floor at -60 dBFS. Silence is drawn as a two-point baseline.
        return UInt8(clamping: Int((1 + log10f(min(1, amplitude)) / 3) * 255))
    }

    mutating func consume(_ buffer: AVAudioPCMBuffer, into output: inout [UInt8]) {
        guard let samples = buffer.floatChannelData else { return }
        var offset = 0
        while offset < Int(buffer.frameLength) {
            let n = min(remaining, Int(buffer.frameLength) - offset)
            for channel in 0..<Int(buffer.format.channelCount) {
                var maximum: Float = 0
                vDSP_maxmgv(samples[channel].advanced(by: offset), 1, &maximum, vDSP_Length(n))
                peak = max(peak, maximum)
            }
            offset += n
            remaining -= n
            if remaining == 0 {
                output.append(Self.level(peak))
                peak = 0
                remaining = strideFrames
            }
        }
    }

    func finish(into output: inout [UInt8]) {
        if remaining != strideFrames { output.append(Self.level(peak)) }
    }
}

/// Short live history, independent of the length of the take. Never retain PCM buffers.
final class LiveLevels: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt8] = []
    private var lastUpdate: TimeInterval = 0

    func append(_ batch: [UInt8]) {
        guard !batch.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        values.append(contentsOf: batch)
        if values.count > 256 { values.removeFirst(values.count - 256) }
        lastUpdate = ProcessInfo.processInfo.systemUptime
    }

    func snapshot() -> ([UInt8], Double) {
        lock.lock()
        defer { lock.unlock() }
        return (values, max(0, ProcessInfo.processInfo.systemUptime - lastUpdate))
    }
}

/// Serialize finalization with the audio tap so the segment is closed before validation.
private final class TakeWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var sampler: PeakSampler
    private var frames: Int64 = 0
    private let rate: Double
    private let levels: LiveLevels
    private let failed: @Sendable () -> Void

    init(url: URL, format: AVAudioFormat, levels: LiveLevels, failed: @escaping @Sendable () -> Void) throws {
        rate = format.sampleRate
        sampler = PeakSampler(rate: format.sampleRate)
        self.levels = levels
        self.failed = failed
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount), AVEncoderBitRateKey: 96000
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let destination = file else { return }
        do {
            try destination.write(from: buffer)
            frames += Int64(buffer.frameLength)
            var batch = [UInt8]()
            sampler.consume(buffer, into: &batch)
            levels.append(batch)
        } catch {
            file = nil
            failed()
        }
    }

    var elapsed: Double {
        lock.lock()
        defer { lock.unlock() }
        return Double(frames) / rate
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        file = nil
    }
}

final class MicrophoneTake {
    let url: URL
    private let writer: TakeWriter
    private let engine = AVAudioEngine()
    var running: Bool { engine.isRunning }
    var currentTime: Double { writer.elapsed }

    init(url: URL, levels: LiveLevels, failed: @escaping @Sendable () -> Void) throws {
        self.url = url
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, (1...2).contains(format.channelCount),
              !format.isInterleaved, format.commonFormat == .pcmFormatFloat32 else {
            throw CocoaError(.featureUnsupported)
        }
        let sink = try TakeWriter(url: url, format: format, levels: levels, failed: failed)
        writer = sink
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            sink.write(buffer)
        }
        do { try engine.start() }
        catch { stop(); throw error }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        writer.close()
    }
}

struct Waveform: Sendable {
    let levels: [UInt8]
    let duration: Double

    // Eight-way max pooling bounds redraw cost even when hours fit on screen.
    let scales: [[UInt8]]
    init(levels: [UInt8], duration: Double) {
        self.levels = levels
        self.duration = duration
        var pyramid = [levels]
        var row = levels
        while row.count > 800 {
            let source = row
            row = stride(from: 0, to: source.count, by: 8).map { i in
                source[i..<min(i+8, source.count)].max() ?? 0
            }
            pyramid.append(row)
        }
        scales = pyramid
    }
}

/// Actor serializes background precomputation and opening a recording immediately after saving.
actor WaveformCache {
    static let shared = WaveformCache()
    static func sidecar(_ file: URL) -> URL { file.deletingPathExtension().appendingPathExtension("peaks1") }

    func read(_ file: URL) throws -> Waveform {
        let audio = try AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = audio.processingFormat.sampleRate
        let duration = Double(audio.length) / rate
        guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let cache = Self.sidecar(file)
        if let bytes = try? Data(contentsOf: cache, options: .mappedIfSafe),
           !bytes.isEmpty, abs(Double(bytes.count) - duration * 50) <= 3 {
            return Waveform(levels: Array(bytes), duration: duration)
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 16384) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var sampler = PeakSampler(rate: rate)
        var peaks = [UInt8]()
        while audio.framePosition < audio.length {
            try Task.checkCancellation()
            try audio.read(into: buffer, frameCount: buffer.frameCapacity)
            if buffer.frameLength == 0 { break }
            sampler.consume(buffer, into: &peaks)
        }
        sampler.finish(into: &peaks)
        guard !peaks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if FileManager.default.fileExists(atPath: file.path) {
            try? Data(peaks).write(to: cache, options: [.atomic, .completeFileProtection])
            if !FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: cache) }
        }
        return Waveform(levels: peaks, duration: duration)
    }
}
