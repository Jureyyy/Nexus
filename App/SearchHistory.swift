import SwiftUI
import ImageIO

@MainActor
final class SearchHistory: ObservableObject {
    @Published private(set) var chat: [SearchEntry] = [] // newest first, presented in reverse
    @Published private(set) var hasOlder = false
    @Published private var legacyIndex: [SearchEntry] = []
    @Published private var recycledTurns: [SearchEntry] = []
    var legacy: [SearchEntry] { legacyIndex.filter { $0.removedAt == nil } }
    var recycled: [SearchEntry] { recycledTurns + legacyIndex.filter { $0.removedAt != nil } }
    var entries: [SearchEntry] { chat + legacy }
    @Published private(set) var activeSession = ""
    @Published private(set) var currentMessages = [SearchEntry]()
    @Published private(set) var hasCurrentOlder = false
    @Published private(set) var local = false
    @Published var openChat = false
    private var archive: MessageArchive?
    private var window = 30
    var recording: Bool { activeSession.hasPrefix("audio-") }
    private func localKey(_ owner: String) -> String { "deviceOnly." + owner }
    func chooseLocal(_ value: Bool) {
        guard pending == nil else { return }
        local = recording || value
        UserDefaults.standard.set(local, forKey: localKey(activeSession))
    }

    func resume(_ owner: String) {
        guard let store, pending == nil else { return }
        do {
            try store.activate(owner)
            if owner != activeSession {
                let defaults = UserDefaults.standard
                defaults.set(defaults.string(forKey: "draft"), forKey: "draft." + activeSession)
                defaults.set(defaults.string(forKey: "draft." + owner) ?? "", forKey: "draft")
                attachment = nil
            }
            activeSession = owner
            window = pageSize
            local = recording || UserDefaults.standard.bool(forKey: localKey(owner))
            refresh()
            openChat = true
        } catch { self.error = "无法打开原对话。" }
    }

    func moreMessages() { window += pageSize; refresh() }

    private func refresh() {
        guard let store else { return }
        do {
            var rows: [SearchEntry]
            do {
                guard let archive else { throw ConversationStore.StoreError.database }
                try store.syncArchive(write: { id, item, seq in
                    if let item { try archive.save(item, sequence: seq) }
                    else { try archive.remove(id) }
                }, commit: archive.commit)
                rows = try archive.messages(activeSession, limit: window + 1)
            } catch {
                rows = try store.recent(activeSession, limit: window + 1)
                self.error = "SwiftData 暂不可用，已保留本机记录，下次启动会重试同步。"
            }
            if let old = legacy.first(where: { "legacy-" + $0.id.uuidString == activeSession }),
               !rows.contains(where: { $0.id == old.id }) { rows.append(old) }
            hasCurrentOlder = rows.count > window
            currentMessages = Array(rows.prefix(window))
        } catch { self.error = "无法加载本机对话。" }
    }

    private func source(_ owner: String, question: String) throws -> String {
        if owner.hasPrefix("audio-") {
            guard let id = UUID(uuidString: String(owner.dropFirst(6))) else { throw CocoaError(.fileReadUnknown) }
            let file = URL.applicationSupportDirectory.appending(path: "LocalRecordings/" + id.uuidString + ".json")
            let clip = try JSONDecoder().decode(Clip.self, from: Data(contentsOf: file))
            guard clip.removedAt == nil else { throw CocoaError(.fileReadUnknown) }
            let keys = ConversationMemory.terms(question)
            let best = LocalAI.chunks(clip.transcript, budget: 550).map { ($0, ConversationMemory.terms($0).intersection(keys).count) }
                .max { $0.1 < $1.1 }?.0 ?? ""
            return ConversationMemory.edges(clip.summary, limit: 600) + "\n" + best
        }
        if let old = legacy.first(where: { "legacy-" + $0.id.uuidString == owner }) {
            return ConversationMemory.edges(ConversationMemory.exchange(old), limit: 900)
        }
        return ""
    }

    func startConversation() {
        guard let store, pending == nil else { return }
        do {
            let keepLocal = local
            try store.newSession()
            resume(store.sessionID)
            if keepLocal { chooseLocal(true) }
        } catch { self.error = "新建对话失败，当前对话已保留。" }
    }

    private var store: ConversationStore?
    private let pageSize = 30
    private var lastCheckpoint = ContinuousClock.now
    @Published var error: String?
    @Published var attachment: Data?
    @Published private(set) var pending: UUID?
    @Published private(set) var partial = ""
    private var request: Task<Void,Never>?
    private let folder: URL = {
        var name = "SearchHistory"
        #if DEBUG && targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if env["NEXUS_PHOTO_FIXTURE"] == "1" { name = "PhotoTest" }
        if env["NEXUS_CHAT_FIXTURE"] == "1" { name = "ConversationTest" }
        #endif
        return URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
    }()
    private var index: URL { folder.appending(path: "index.json") }

    init() {
        do {
            var directory = folder
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            let url = folder.appending(path: "conversation.sqlite")
            let database = try ConversationStore(url: url)
            let page = try database.page(count: pageSize + 1)
            chat = Array(page.prefix(pageSize))
            hasOlder = page.count > pageSize
            store = database
            activeSession = database.sessionID
            recycledTurns = try database.recycled()
        } catch { self.error = "无法打开当前会话。请检查本机存储后重新打开应用。" }
        if FileManager.default.fileExists(atPath: index.path) {
            do { legacyIndex = try JSONDecoder().decode([SearchEntry].self, from: Data(contentsOf: index)) }
            catch { self.error = "旧版回顾无法读取，原文件已保留。" }
        }
        do {
            let mirror = try MessageArchive(folder: folder)
            archive = mirror
            for old in legacyIndex { try mirror.save(old, sequence: 0) }
            try mirror.commit()
        } catch { self.error = "本机档案初始化失败。" }
        local = recording || UserDefaults.standard.bool(forKey: localKey(activeSession))
        refresh()
    }

    func loadOlder() {
        guard hasOlder, let store, let oldest = chat.last else { return }
        do {
            let page = try store.page(before: oldest.id, count: pageSize + 1)
            hasOlder = page.count > pageSize
            chat.append(contentsOf: page.prefix(pageSize))
        } catch { self.error = "暂时无法加载更早的消息。" }
    }

    func photo(_ entry: SearchEntry) -> URL {
        folder.appending(path: entry.id.uuidString + ".jpg")
    }

    func submit(_ question: String) -> SearchEntry? {
        guard let store else { error = "无法打开本地回顾。"; return nil }
        guard pending == nil else { return nil }
        if local, let reason = LocalAI.reason { error = reason; return nil }
        if local && attachment != nil { error = "本机模型仅支持文字。"; return nil }
        var item = SearchEntry(id: UUID(), date: .now, question: Gemini.redactCredential(question), hasPhoto: attachment != nil)
        item.session = activeSession
        if local { item.provider = LocalAI.id }
        else if Gemini.configured { item.provider = Gemini.model }
        do {
            try attachment?.write(to: photo(item), options: [.atomic, .completeFileProtection])
            try store.save(item)
            chat.insert(item, at: 0)
            refresh()
            attachment = nil
            if item.provider != nil { ask(item) }
            return item
        } catch {
            if item.hasPhoto { try? FileManager.default.removeItem(at: photo(item)) }
            self.error = "保存失败，草稿已保留。请检查可用空间。"
            return nil
        }
    }

    func cancel() { request?.cancel() }

    func ask(_ item: SearchEntry) {
        guard pending == nil, item.canRetry else { return }
        let owner = item.session ?? "legacy-" + item.id.uuidString
        let device = owner.hasPrefix("audio-") || UserDefaults.standard.bool(forKey: localKey(owner))
        guard device || Gemini.configured else { return }
        if device && item.hasPhoto { error = "本机模型仅支持文字。"; return }
        let isChat = item.session != nil
        pending = item.id
        lastCheckpoint = .now
        let attachmentURL = photo(item)
        request = Task {
            defer { pending = nil; request = nil; partial = "" }
            var updated = item
            updated.provider = device ? LocalAI.id : Gemini.model
            do {
                let jpeg = item.hasPhoto ? try Data(contentsOf: attachmentURL) : nil
                var context = ""
                if isChat, let url = store?.url {
                    context = try await Task.detached(priority: .userInitiated) {
                        try ConversationStore(url: url, reading: true).context(for: item)
                    }.value
                }
                try Task.checkCancellation()
                let extra = isChat ? try source(owner, question: item.question) : ""
                let text: String
                if device {
                    guard #available(iOS 26, *), LocalAI.reason == nil else { throw CocoaError(.featureUnsupported) }
                    let recent = isChat ? try store?.recent(owner, before: item.id, limit: 8) ?? [] : []
                    text = try await LocalAI.reply(question: item.question, history: recent, context: context, source: extra)
                } else {
                    text = try await Gemini.ask(item.question, jpeg: jpeg, context: extra + context) { piece in
                    guard !Task.isCancelled else { return }
                    let first = self.partial.isEmpty
                    self.partial = Gemini.redactCredential(piece)
                    if first || self.lastCheckpoint.duration(to: .now) >= .seconds(1) {
                        self.checkpoint()
                    }
                }
                try Task.checkCancellation()
                }
                try Task.checkCancellation()
                updated.answer = Gemini.redactCredential(text)
                updated.failure = nil
            } catch {
                if !partial.isEmpty { updated.answer = partial }
                if Task.isCancelled { updated.failure = "已停止生成。" }
                else if device { updated.failure = LocalAI.reason ?? "本机处理未完成，请检查录音是否已移入回收，或缩短问题后重试。" }
                else if let failure = error as? Gemini.Failure { updated.failure = failure.message }
                else if let network = error as? URLError, network.code == .timedOut { updated.failure = "请求超时，请重试。" }
                else { updated.failure = "请求失败，请检查网络或所选照片后重试。" }
            }
            do {
                updated.updatedAt = .now
                if isChat {
                    guard !Task.isCancelled || currentMessages.contains(where: { $0.id == item.id }) else { return }
                    try store?.save(updated)
                    if let i = chat.firstIndex(where: { $0.id == item.id }) { chat[i] = updated }
                    refresh()
                } else if let i = legacyIndex.firstIndex(where: { $0.id == item.id && $0.removedAt == nil }) {
                    var result = legacyIndex
                    result[i] = updated
                    try persistLegacy(result)
                }
            } catch { self.error = "回复未能完整保存到本机，请检查可用空间。" }
        }
    }

    func checkpoint() {
        guard let pending, !partial.isEmpty, var item = chat.first(where: { $0.id == pending }) else { return }
        lastCheckpoint = .now
        item.answer = partial
        item.failure = "上次生成中断，可重试。"
        do { try store?.save(item, checkpoint: true) }
        catch { self.error = "无法保存生成中的回复，请检查本机存储。" }
    }

    private func persistLegacy(_ updated: [SearchEntry]) throws {
        try JSONEncoder().encode(updated).write(to: index, options: [.atomic,.completeFileProtection])
        let previous = legacyIndex
        legacyIndex = updated
        for old in previous where !updated.contains(where: { $0.id == old.id }) { try archive?.remove(old.id.uuidString) }
        for old in updated { try archive?.save(old, sequence: 0) }
        try archive?.commit()
        refresh()
    }

    @discardableResult
    func remove(_ entry: SearchEntry) -> Bool {
        let date = Date()
        do {
            if let i = chat.firstIndex(where: { $0.id == entry.id }), let store {
                var saved = chat[i]
                if pending == entry.id {
                    if !partial.isEmpty { saved.answer = partial }
                    saved.failure = "已停止生成。"
                    try store.save(saved)
                    cancel()
                }
                try store.setRemoved(entry.id, at: date)
                saved.removedAt = date
                saved.answer = nil
                saved.failure = nil
                recycledTurns.insert(saved, at: 0)
                chat.remove(at: i)
                refresh()
                if hasOlder && chat.count < pageSize { loadOlder() }
            } else if let i = legacyIndex.firstIndex(where: { $0.id == entry.id && $0.removedAt == nil }) {
                var result = legacyIndex
                result[i].removedAt = date
                try persistLegacy(result)
                if pending == entry.id { cancel() }
            } else { return false }
            return true
        } catch { self.error = "无法移入回收，请检查本机存储。"; return false }
    }

    func restore(_ entry: SearchEntry) {
        guard pending != entry.id else { return }
        do {
            if let i = legacyIndex.firstIndex(where: { $0.id == entry.id && $0.removedAt != nil }) {
                var result = legacyIndex
                result[i].removedAt = nil
                try persistLegacy(result)
            } else if let store, recycledTurns.contains(where: { $0.id == entry.id }) {
                try store.setRemoved(entry.id, at: nil)
                recycledTurns.removeAll { $0.id == entry.id }
                let count = max(pageSize, chat.count + 1)
                let page = try store.page(count: count + 1)
                chat = Array(page.prefix(count))
                hasOlder = page.count > count
                refresh()
            }
        } catch { self.error = "无法刷新回顾，请检查本机存储并重新打开应用。" }
    }

    func purge(_ entry: SearchEntry) {
        guard recycled.contains(where: { $0.id == entry.id }) else { return }
        do {
            if legacyIndex.contains(where: { $0.id == entry.id }) {
                try persistLegacy(legacyIndex.filter { $0.id != entry.id })
            } else {
                guard let store else { throw ConversationStore.StoreError.database }
                try store.delete(entry.id)
                refresh()
                recycledTurns.removeAll { $0.id == entry.id }
            }
            let url = photo(entry)
            if entry.hasPhoto && FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        } catch { self.error = "未能完整删除，请检查本机存储。" }
    }

    nonisolated static func resized(_ data: Data, limit: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.88)
    }
}

struct LocalPhoto: View {
    let url: URL
    var limit = 640
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable() }
            else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .task(id: url) {
            let path = url
            let size = limit
            let result = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: path) else { return Data?.none }
                return SearchHistory.resized(data,limit: size)
            }.value
            if !Task.isCancelled, let result { image = UIImage(data: result) }
        }
    }
}
