import Foundation
import AVFoundation

@main
struct WaveformChecks {
    // A known PCM input tests the real decoder, including quiet windows and channel peaks.
    static func fixture(_ url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        pcm.frameLength = 48000
        for i in 0..<48000 {
            pcm.floatChannelData![0][i] = 0
            pcm.floatChannelData![1][i] = i < 9600 ? 0 : (i < 19200 ? 0.02 : -0.8)
        }
        try file.write(from: pcm)
    }

    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.caf")
        try fixture(url)
        let wave = try await WaveformCache.shared.read(url)
        precondition(wave.levels.count == 50 && wave.duration == 1)
        precondition(wave.levels[0] == 0 && wave.levels[9] == 0)
        precondition(wave.levels[10] > 0 && wave.levels[19] < wave.levels[20])
        let saved = try Data(contentsOf: WaveformCache.sidecar(url))
        precondition(saved == Data(wave.levels))
        let cached = try await WaveformCache.shared.read(url)
        precondition(cached.levels == wave.levels)
        let live = LiveLevels()
        for _ in 0..<1000 { live.append(wave.levels) }
        precondition(live.snapshot().0.count == 256)
        let hour = Waveform(levels: Array(repeating: wave.levels, count: 3600).flatMap { $0 }, duration: 3600)
        precondition(hour.scales.last!.count <= 800 && hour.scales.last!.max() == wave.levels.max())
        print("Waveform checks passed: silence, stereo peaks, cache, bounded live buffer, one-hour pooling")
    }
}
