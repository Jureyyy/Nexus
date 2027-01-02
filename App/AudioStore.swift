import AVFoundation
import FoundationModels
import Speech
import SwiftUI

struct Clip: Codable, Identifiable {
    let id: UUID
    let date: Date
    var generatedTitle: String?
    var moments: [SpeechMoment]?
    var noteMode: NoteMode?
    var name: String?
    var removedAt: Date?
    var duration: TimeInterval?
    var title: String { name ?? generatedTitle ?? date.formatted(.dateTime.month().day()) + "录音" }
    var transcript = ""
    var summary = ""
    var status = "已保存在本机"
}

/// Each recording owns one folder. Every resume writes a new file, never an
/// earlier take. Only a validated final file in the parent folder commits it.
private struct RecordingDraft {
    let id: UUID
    let folder: URL
    let started: Date
    var parts: [URL] = []
    var duration: TimeInterval = 0

    static func length(_ file: URL) throws -> TimeInterval {
        let length = try AVAudioPlayer(contentsOf: file).duration
        guard length.isFinite, length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return length
    }

    static func recover(_ folder: URL, id: UUID) throws -> RecordingDraft {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let date = try folder.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .now
        var draft = RecordingDraft(id: id, folder: folder, started: date)
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where file.lastPathComponent.hasPrefix("take-") && file.pathExtension == "m4a" {
            guard let length = try? length(file) else { continue }
            draft.parts.append(file)
            draft.duration += length
        }
        return draft
    }

    func render() async throws -> URL {
        let temp = folder.appending(path: "export-\(UUID().uuidString).m4a")
        guard let first = parts.first else { throw CocoaError(.fileReadUnknown) }
        if parts.count == 1 {
            try FileManager.default.copyItem(at: first, to: temp)
        } else {
            let composition = AVMutableComposition()
            guard let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw CocoaError(.fileWriteUnknown) }
            var cursor = CMTime.zero
            for file in parts {
                let asset = AVURLAsset(url: file)
                guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let range = try await source.load(.timeRange)
                try target.insertTimeRange(range, of: source, at: cursor)
                cursor = CMTimeAdd(cursor,range.duration)
            }
            guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A)
            else { throw CocoaError(.fileWriteUnknown) }
            if #available(iOS 18, *) {
                try await exporter.export(to: temp, as: .m4a)
            } else {
                exporter.outputURL = temp
                exporter.outputFileType = .m4a
                await exporter.export()
                guard exporter.status == .completed else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        let outputLength = try Self.length(temp)
        guard abs(outputLength - duration) < max(0.15, Double(parts.count) * 0.06) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return temp
    }
}

@MainActor
final class AudioStore: NSObject, ObservableObject, AVAudioPlayerDelegate, AVAudioRecorderDelegate {
    @Published private(set) var recycled: [Clip] = []
    @Published private(set) var items: [Clip] = []
    @Published private(set) var active = false
    @Published private(set) var paused = false
    @Published private(set) var processingID: UUID?
    @Published private(set) var busy = false
    @Published private(set) var playing: UUID?
    @Published var notice: String?
    private var recorder: AVAudioRecorder?
    private var engineTake: MicrophoneTake?
    private var fallbackMeter: Task<Void, Never>?
    private(set) var liveLevels = LiveLevels()
    @Published private(set) var pausedPlayback: UUID?
    private var capturing: Bool { engineTake != nil || recorder != nil }
    private var draft: RecordingDraft?
    @Published private(set) var saving = false
    private var player: AVAudioPlayer?
    private var permissionTask: Task<Void,Never>?
    private var recognition: SFSpeechRecognitionTask?
    private let directory = URL.applicationSupportDirectory.appending(path: "LocalRecordings",directoryHint: .isDirectory)
    private let session = AVAudioSession.sharedInstance()

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
            name: AVAudioSession.interruptionNotification, object: session)
        NotificationCenter.default.addObserver(self, selector: #selector(engineChanged(_:)),
            name: .AVAudioEngineConfigurationChange, object: nil)
        do {
            var folder = directory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
            for file in files where file.pathExtension == "m4a" {
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
                let saved = try? JSONDecoder().decode(Clip.self, from: Data(contentsOf: url(id,"json")))
                let date = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
                if let saved, saved.removedAt != nil { recycled.append(saved) }
                else { items.append(saved ?? Clip(id: id, date: date ?? .now)) }
            }
            items.sort { $0.date > $1.date }
            for folder in files where folder.pathExtension == "draft" {
                guard let id = UUID(uuidString: folder.deletingPathExtension().lastPathComponent),
                      !FileManager.default.fileExists(atPath: url(id).path) else { continue }
                let restored = try RecordingDraft.recover(folder,id: id)
                guard !restored.parts.isEmpty else { continue }
                draft = restored
                if let data = try? Data(contentsOf: folder.appending(path: "tail.peaks")) {
                    liveLevels.append(Array(data.suffix(256)))
                }
                active = true
                paused = true
                break
            }
            ready = true
        } catch { notice = "无法初始化本地录音目录，已停用录音。" }
    }
    private var ready = false
    private func url(_ id: UUID,_ ext: String = "m4a") -> URL {
        directory.appending(path: id.uuidString + "." + ext)
    }

    func recordingFile(_ clip: Clip) -> URL { url(clip.id) }

    @objc private nonisolated func interrupted(_ note: Notification) {
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              type == AVAudioSession.InterruptionType.began.rawValue else { return }
        Task { @MainActor in self.suspend() }
    }

    @objc private nonisolated func engineChanged(_ note: Notification) {
        Task { @MainActor in
            if let take = self.engineTake, !take.running { self.pauseCapture() }
        }
    }

    private func startCapture(_ file: URL) throws {
        do {
            engineTake = try MicrophoneTake(url: file, levels: liveLevels) { [weak self] in
                Task { @MainActor in
                    guard let self, self.engineTake?.url == file else { return }
                    self.pauseCapture()
                    self.notice = "写入中断，已暂停录音。请检查本机存储。"
                }
            }
        } catch {
            // Keep the existing AAC recorder for unsupported input routes.
            let capture = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000
            ])
            capture.delegate = self
            capture.isMeteringEnabled = true
            guard capture.record() else { throw CocoaError(.fileWriteUnknown) }
            recorder = capture
            fallbackMeter = Task { [weak self] in
                while !Task.isCancelled, self?.recorder === capture {
                    capture.updateMeters()
                    let peak = powf(10, capture.peakPower(forChannel: 0) / 20)
                    self?.liveLevels.append([PeakSampler.level(peak)])
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        }
    }

    func toggle() {
        guard ready, !busy, !saving, permissionTask == nil else { return }
        if capturing { pauseCapture(); return }
        stopPlayback()
        permissionTask = Task {
            defer { permissionTask = nil }
            let granted = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard granted else { notice = "请在系统设置中允许 Nexus 使用麦克风。"; return }
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                try session.setActive(true)
                if draft == nil {
                    liveLevels = LiveLevels()
                    let id = UUID()
                    let folder = url(id,"draft")
                    try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: false)
                    draft = RecordingDraft(id: id,folder: folder,started: .now)
                }
                guard let draft else { throw CocoaError(.fileWriteUnknown) }
                let number = String(format: "%09d",draft.parts.count)
                let file = draft.folder.appending(path: "take-\(number)-\(UUID().uuidString).m4a")
                try startCapture(file)
                paused = false
                active = true
            } catch {
                notice = "无法开始录音：" + error.localizedDescription
                releaseSession()
            }
        }
    }

    @discardableResult
    private func pauseCapture() -> Bool {
        let file: URL
        if let take = engineTake {
            file = take.url
            engineTake = nil
            take.stop()
        } else if let capture = recorder {
            file = capture.url
            fallbackMeter?.cancel()
            fallbackMeter = nil
            recorder = nil
            capture.delegate = nil
            capture.stop()
        } else { return paused }
        releaseSession()
        guard let length = try? RecordingDraft.length(file) else {
            active = draft?.parts.isEmpty == false
            paused = active
            notice = "本段录音未能写入。之前暂停保存的片段仍保留在本机。"
            return false
        }
        draft?.parts.append(file)
        draft?.duration += length
        if let folder = draft?.folder {
            try? Data(liveLevels.snapshot().0).write(to: folder.appending(path: "tail.peaks"),
                                                    options: [.atomic, .completeFileProtection])
        }
        paused = true
        return true
    }

    func suspend() {
        permissionTask?.cancel()
        stopPlayback()
        pauseCapture()
    }

    var elapsed: String {
        let seconds = Int((draft?.duration ?? 0) + (engineTake?.currentTime ?? recorder?.currentTime ?? 0))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func releaseSession() {
        try? session.setActive(false,options: .notifyOthersOnDeactivation)
    }

    func stop() {
        guard !saving, permissionTask == nil else { return }
        stopPlayback()
        guard pauseCapture(), let draft, !draft.parts.isEmpty else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let output = try await draft.render()
                var clip = Clip(id: draft.id,date: draft.started)
                clip.duration = try RecordingDraft.length(output)
                try JSONEncoder().encode(clip).write(to: url(clip.id,"json"),options: [.atomic,.completeFileProtection])
                try FileManager.default.moveItem(at: output,to: url(clip.id))
                self.draft = nil
                active = false
                paused = false
                items.insert(clip,at: 0)
                try? FileManager.default.removeItem(at: draft.folder)
                let file = url(clip.id)
                Task.detached(priority: .utility) { _ = try? await WaveformCache.shared.read(file) }
                process(clip)
            } catch {
                notice = "保存失败，录音草稿已保留，请重试。\n" + error.localizedDescription
            }
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let file = recorder.url
        Task { @MainActor in
            if self.recorder?.url == file {
                self.pauseCapture()
                if !flag { self.notice = "录音意外中断，请检查本机文件。" }
            }
        }
    }

    @Published private(set) var progress = ""
    private var processing: Task<Void,Never>?

    func cancelProcessing() {
        processing?.cancel()
        recognition?.cancel()
    }

    private func commit(_ clip: Clip) throws {
        guard let index = items.firstIndex(where: { $0.id == clip.id }) else { throw CocoaError(.fileNoSuchFile) }
        var value = clip
        value.name = items[index].name
        try JSONEncoder().encode(value).write(to: url(clip.id,"json"),options: [.atomic,.completeFileProtection])
        items[index] = value
    }

    func editSummary(_ clip: Clip, text: String) throws {
        guard processingID != clip.id, var latest = items.first(where: { $0.id == clip.id }) else { throw CocoaError(.fileWriteUnknown) }
        latest.summary = text
        try commit(latest)
    }

    func process(_ clip: Clip, mode: NoteMode? = nil, completion: ((String) -> Void)? = nil) {
        guard !busy, !active else { return }
        busy = true
        processingID = clip.id
        progress = "准备本机处理"
        processing = Task {
            defer { busy = false; processingID = nil; processing = nil; progress = "" }
            var updated = clip
            let style = mode ?? clip.noteMode ?? .general
            do {
                if mode == nil || updated.transcript.isEmpty {
                    let result = try await recognize(url(clip.id))
                    try Task.checkCancellation()
                    updated.transcript = result.0
                    updated.moments = result.1
                    updated.status = "已在本机转录"
                    try commit(updated)
                }
                guard #available(iOS 26, *), LocalAI.reason == nil else {
                    completion?(LocalAI.reason ?? "设备暂不支持总结")
                    return
                }
                let result = try await LocalAI.summarize(updated.transcript, mode: style) { self.progress = $0 }
                try Task.checkCancellation()
                updated.generatedTitle = result.0
                updated.noteMode = style
                updated.summary = result.1
                updated.status = "已在本机处理"
                try commit(updated)
                completion?("已在本机处理")
            } catch {
                updated.status = Task.isCancelled ? "已取消，原有内容已保留。" :
                    (updated.transcript.isEmpty ? "本机转录未完成，请检查语音识别权限及普通话离线资源。" : "处理未完成，已有摘要已保留。") + error.localizedDescription
                do { try commit(updated) } catch { notice = "无法保存，请检查可用空间。" }
                completion?(updated.status)
            }
        }
    }

    func rename(_ id: UUID, to proposed: String) throws {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var updated = items[index]
        updated.name = name
        try JSONEncoder().encode(updated).write(to: url(id,"json"), options: [.atomic,.completeFileProtection])
        items[index] = updated
    }

    private func recognize(_ file: URL) async throws -> (String,[SpeechMoment]) {
        let input = try AVAudioFile(forReading: file)
        let rate = input.processingFormat.sampleRate
        let batch = AVAudioFramePosition(rate * 48)
        var text = [String]()
        var timeline = [SpeechMoment]()
        guard batch > 0 else { throw CocoaError(.fileReadCorruptFile) }
        while input.framePosition < input.length {
            try Task.checkCancellation()
            let start = input.framePosition
            progress = "离线转录 \(start / batch + 1)/\((input.length + batch - 1) / batch)"
            let segment = directory.appending(path: "speech-\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: segment) }
            let count = AVAudioFrameCount(min(batch, input.length - start))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: count) else {
                throw CocoaError(.fileReadUnknown)
            }
            try input.read(into: buffer, frameCount: count)
            guard buffer.frameLength > 0 else { throw CocoaError(.fileReadUnknown) }
            do {
                let output = try AVAudioFile(forWriting: segment, settings: input.processingFormat.settings)
                try output.write(from: buffer)
            }
            let result = try await transcribe(segment)
            text.append(result.0)
            timeline.append(SpeechMoment(seconds: Int(Double(start) / rate + result.1), text: String(result.0.prefix(40))))
        }
        guard !text.isEmpty else { throw CocoaError(.fileReadUnknown) }
        return (text.joined(separator: "\n"),timeline)
    }

    private func transcribe(_ file: URL) async throws -> (String,Double) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition else { throw CocoaError(.featureUnsupported) }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard permission == .authorized else { throw CocoaError(.fileReadNoPermission) }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        defer { recognition?.cancel(); recognition = nil }
        let stream = AsyncThrowingStream<(String,Double),Error> { continuation in
            recognition = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    continuation.yield((result.bestTranscription.formattedString, result.bestTranscription.segments.first?.timestamp ?? 0))
                    continuation.finish()
                } else if let error { continuation.finish(throwing: error) }
            }
        }
        for try await text in stream where !text.0.isEmpty { return text }
        throw CocoaError(.fileReadUnknown)
    }

    func stopPlayback() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        playing = nil
        pausedPlayback = nil
        if !capturing { releaseSession() }
    }

    func playbackTime(_ id: UUID) -> Double? {
        guard playing == id || pausedPlayback == id else { return nil }
        return player?.currentTime
    }

    func seek(_ id: UUID, to time: Double) {
        guard playbackTime(id) != nil, let player else { return }
        player.currentTime = max(0, min(player.duration, time))
    }

    func togglePlayback(_ clip: Clip, from time: Double) {
        if playing == clip.id {
            player?.pause()
            pausedPlayback = clip.id
            playing = nil
        } else if pausedPlayback == clip.id, let player {
            if player.currentTime >= player.duration - 0.01 { player.currentTime = 0 }
            if player.play() { pausedPlayback = nil; playing = clip.id }
            else { stopPlayback(); notice = "无法继续播放。" }
        } else {
            play(clip, from: time)
        }
    }

    func play(_ clip: Clip, from time: Double = 0) {
        guard !active || paused else { return }
        let same = playing == clip.id
        stopPlayback()
        if same { return }
        do {
            try session.setCategory(.playback)
            try session.setActive(true)
            let playback = try AVAudioPlayer(contentsOf: url(clip.id))
            playback.delegate = self
            if time > 0 && time < playback.duration - 0.01 { playback.currentTime = time }
            guard playback.play() else { throw CocoaError(.fileReadUnknown) }
            player = playback
            playing = clip.id
        } catch {
            releaseSession()
            notice = "无法播放此录音。"
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            if let current = self.player, ObjectIdentifier(current) == finished { self.stopPlayback() }
        }
    }

    @discardableResult
    func moveToRecycle(_ clip: Clip) -> Bool {
        guard processingID != clip.id, var saved = items.first(where: { $0.id == clip.id }) else { return false }
        saved.removedAt = .now
        do {
            try JSONEncoder().encode(saved).write(to: url(saved.id,"json"), options: [.atomic,.completeFileProtection])
            if playbackTime(saved.id) != nil { stopPlayback() }
            items.removeAll { $0.id == saved.id }
            recycled.insert(saved, at: 0)
            return true
        } catch { notice = "未能移入回收，原录音已保留。"; return false }
    }

    func restore(_ clip: Clip) {
        guard var saved = recycled.first(where: { $0.id == clip.id }) else { return }
        saved.removedAt = nil
        do {
            try JSONEncoder().encode(saved).write(to: url(saved.id,"json"), options: [.atomic,.completeFileProtection])
            recycled.removeAll { $0.id == saved.id }
            items.append(saved)
            items.sort { $0.date > $1.date }
        } catch { notice = "无法复原录音，请检查本机存储。" }
    }

    @discardableResult
    func purge(_ clip: Clip) -> Bool {
        guard processingID != clip.id, recycled.contains(where: { $0.id == clip.id }) else { return false }
        if playbackTime(clip.id) != nil { stopPlayback() }
        do {
            // A failed draft cleanup after saving must not resurrect a deleted recording.
            let draftFolder = url(clip.id,"draft")
            if FileManager.default.fileExists(atPath: draftFolder.path) {
                try FileManager.default.removeItem(at: draftFolder)
            }
            try FileManager.default.removeItem(at: url(clip.id))
            recycled.removeAll { $0.id == clip.id }
            try? FileManager.default.removeItem(at: WaveformCache.sidecar(url(clip.id)))
            let metadata = url(clip.id,"json")
            if FileManager.default.fileExists(atPath: metadata.path) { try FileManager.default.removeItem(at: metadata) }
            return true
        } catch {
            let removed = !recycled.contains(where: { $0.id == clip.id })
            notice = (removed ? "录音已删除，但未能清理转录文件：" : "删除失败：") + error.localizedDescription
            return removed
        }
    }
}
