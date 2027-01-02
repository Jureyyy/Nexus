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
    var currentMessages: [SearchEntry] { Array(chat.prefix { $0.session == activeSession }) }
    var hasCurrentOlder: Bool { hasOlder && chat.last?.session == activeSession }

    func startConversation() {
        guard let store, pending == nil else { return }
        do {
            try store.newSession()
            attachment = nil
            UserDefaults.standard.removeObject(forKey: "draft")
            activeSession = store.sessionID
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
        var item = SearchEntry(id: UUID(), date: .now, question: question, hasPhoto: attachment != nil)
        item.session = activeSession
        if Gemini.configured { item.provider = Gemini.model }
        do {
            try attachment?.write(to: photo(item), options: [.atomic, .completeFileProtection])
            try store.save(item)
            chat.insert(item, at: 0)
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
        guard pending == nil, item.canRetry, Gemini.configured else { return }
        let isChat = chat.contains { $0.id == item.id }
        guard isChat || legacy.contains(where: { $0.id == item.id }) else { return }
        pending = item.id
        lastCheckpoint = .now
        let attachmentURL = photo(item)
        request = Task {
            defer { pending = nil; request = nil; partial = "" }
            var updated = item
            updated.provider = Gemini.model
            do {
                let jpeg = item.hasPhoto ? try Data(contentsOf: attachmentURL) : nil
                var context = ""
                if isChat, let url = store?.url {
                    context = try await Task.detached(priority: .userInitiated) {
                        try ConversationStore(url: url, reading: true).context(for: item)
                    }.value
                }
                try Task.checkCancellation()
                let text = try await Gemini.ask(item.question, jpeg: jpeg, context: context) { piece in
                    guard !Task.isCancelled else { return }
                    let first = self.partial.isEmpty
                    self.partial = piece
                    if first || self.lastCheckpoint.duration(to: .now) >= .seconds(1) {
                        self.checkpoint()
                    }
                }
                try Task.checkCancellation()
                updated.answer = text
                updated.failure = nil
            } catch {
                if !partial.isEmpty { updated.answer = partial }
                if Task.isCancelled { updated.failure = "已停止生成。" }
                else if let failure = error as? Gemini.Failure { updated.failure = failure.message }
                else if let network = error as? URLError, network.code == .timedOut { updated.failure = "请求超时，请重试。" }
                else { updated.failure = "请求失败，请检查网络或所选照片后重试。" }
            }
            do {
                if let i = chat.firstIndex(where: { $0.id == item.id }) {
                    chat[i] = updated
                    try store?.save(updated)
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
        legacyIndex = updated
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
