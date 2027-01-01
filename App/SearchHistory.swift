import SwiftUI
import ImageIO

@MainActor
final class SearchHistory: ObservableObject {
    @Published private(set) var chat: [SearchEntry] = [] // newest first, presented in reverse
    @Published private(set) var hasOlder = false
    @Published private(set) var legacy: [SearchEntry] = []
    var entries: [SearchEntry] { chat + legacy }
    private var store: ConversationStore?
    private let pageSize = 30
    private var lastCheckpoint = ContinuousClock.now
    @Published var error: String?
    @Published var attachment: Data?
    @Published private(set) var pending: UUID?
    @Published private(set) var partial = ""
    @Published var webMode: WebMode = WebMode(rawValue: UserDefaults.standard.string(forKey: "webMode") ?? "") ?? .off {
        didSet { UserDefaults.standard.set(webMode.rawValue, forKey: "webMode") }
    }
    @Published private(set) var webResults: [UUID: SearchPresentation] = [:]
    @Published private(set) var pendingMode: WebMode = .off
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
        } catch { self.error = "无法打开当前会话。请检查本机存储后重新打开应用。" }
        if FileManager.default.fileExists(atPath: index.path) {
            do { legacy = try JSONDecoder().decode([SearchEntry].self, from: Data(contentsOf: index)) }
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
        if webMode != .off && !Gemini.configured {
            error = "此安装包未配置联网服务，请关闭搜索。"
            return nil
        }
        if Gemini.configured {
            item.provider = webMode == .off ? Gemini.model : WebRequest.model
            item.webMode = webMode
        }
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

    func ordinaryRetry(_ item: SearchEntry) {
        guard pending == nil else { return }
        webMode = .off
        var retry = item
        retry.provider = Gemini.model
        retry.webMode = .off
        retry.grounded = nil
        retry.answer = nil
        retry.failure = nil
        ask(retry)
    }

    private func previousSearchText(before id: UUID) -> String {
        guard let index = chat.firstIndex(where: { $0.id == id }) else { return "" }
        var result = ""
        for turn in chat.dropFirst(index + 1).prefix(6) where turn.grounded == true {
            guard let answer = turn.answer, turn.failure == nil else { continue }
            let value = "\n上一轮联网问答，仅用于继续核实和完善：\n" + turn.question + "\n" + answer
            if result.isEmpty { result = ConversationMemory.edges(value, limit: 6000) }
            else if result.utf8.count + value.utf8.count <= 6000 { result = value + result }
        }
        return result
    }

    func ask(_ item: SearchEntry) {
        guard pending == nil, item.provider != nil, Gemini.configured else { return }
        let isChat = chat.contains { $0.id == item.id }
        guard isChat || legacy.contains(where: { $0.id == item.id }) else { return }
        pending = item.id
        pendingMode = item.webMode ?? .off
        webResults[item.id] = nil
        lastCheckpoint = .now
        let attachmentURL = photo(item)
        request = Task {
            defer { pending = nil; pendingMode = .off; request = nil; partial = "" }
            var updated = item
            do {
                let jpeg = item.hasPhoto ? try Data(contentsOf: attachmentURL) : nil
                var context = ""
                if isChat, let url = store?.url {
                    context = try await Task.detached(priority: .userInitiated) {
                        try ConversationStore(url: url, reading: true).context(for: item)
                    }.value
                }
                try Task.checkCancellation()
                if item.usedWebTool {
                    let temporary = previousSearchText(before: item.id)
                    let available = 24576 - temporary.utf8.count
                    let background = ConversationMemory.edges(context, limit: available) + temporary
                    let stream = try await Gemini.search(item.question, jpeg: jpeg, context: background,
                                                         mode: pendingMode) { text, info in
                        guard !Task.isCancelled, self.pending == item.id else { return }
                        self.webResults[item.id] = info
                        self.partial = text
                    }
                    try Task.checkCancellation()
                    webResults[item.id] = stream.presentation()
                    updated.grounded = stream.evidence
                    if item.webMode == .active && !stream.evidence {
                        updated.failure = "模型未返回 Google 搜索凭据，无法确认已联网。"
                        updated.answer = nil
                    } else {
                        updated.answer = stream.text
                        updated.failure = stream.finish == "MAX_TOKENS" ? "已达到本次回答长度上限。" : nil
                    }
                } else {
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
                }
            } catch {
                if item.usedWebTool {
                    webResults[item.id] = nil
                    updated.answer = nil
                    updated.grounded = nil
                } else if !partial.isEmpty { updated.answer = partial }
                if Task.isCancelled { updated.failure = "已停止生成。" }
                else if let failure = error as? Gemini.Failure { updated.failure = failure.message }
                else if let network = error as? URLError, network.code == .timedOut { updated.failure = "请求超时，请重试。" }
                else { updated.failure = "请求失败，请检查网络或所选照片后重试。" }
            }
            do {
                if let i = chat.firstIndex(where: { $0.id == item.id }) {
                    chat[i] = updated
                    try store?.save(updated)
                } else if let i = legacy.firstIndex(where: { $0.id == item.id }) {
                    var result = legacy
                    result[i] = updated
                    try persistLegacy(result)
                }
            } catch { self.error = "回复未能完整保存到本机，请检查可用空间。" }
        }
    }

    func checkpoint() {
        guard pendingMode == .off, let pending, !partial.isEmpty, var item = chat.first(where: { $0.id == pending }) else { return }
        lastCheckpoint = .now
        item.answer = partial
        item.failure = "上次生成中断，可重试。"
        do { try store?.save(item, checkpoint: true) }
        catch { self.error = "无法保存生成中的回复，请检查本机存储。" }
    }

    private func persistLegacy(_ updated: [SearchEntry]) throws {
        try JSONEncoder().encode(updated).write(to: index, options: [.atomic,.completeFileProtection])
        legacy = updated
    }

    func remove(_ entry: SearchEntry) {
        if pending == entry.id { cancel() }
        webResults[entry.id] = nil
        do {
            if let i = chat.firstIndex(where: { $0.id == entry.id }) {
                try store?.delete(entry.id)
                chat.remove(at: i)
                if hasOlder && chat.count < pageSize { loadOlder() }
            } else {
                try persistLegacy(legacy.filter { $0.id != entry.id })
            }
            if entry.hasPhoto { try FileManager.default.removeItem(at: photo(entry)) }
        } catch { self.error = "未能完整删除，请检查本地存储。" }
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
