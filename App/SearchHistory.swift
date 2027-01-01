import SwiftUI
import ImageIO

struct SearchEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let question: String
    let hasPhoto: Bool
    var provider: String?
    var answer: String?
    var failure: String?

    var example: Bool {
        provider == nil && !hasPhoto && ["什么是Nexus AI？","什么是Nexus AI?","什么是Nexus AI"].contains(question)
    }

    var response: String {
        if let answer { return answer }
        if let failure { return failure }
        if provider != nil { return "上次请求未完成，请重试。" }
        return example ? "Nexus AI是由岛屿工作室所设计的为Nexus UI打造的智能体。你可以使用此AI进行问答、图片编辑、识图以及转录等智能体验。" : "这条记录仅保存在本机。"
    }
}

@MainActor
final class SearchHistory: ObservableObject {
    @Published private(set) var entries: [SearchEntry] = []
    @Published var error: String?
    @Published var attachment: Data?
    @Published private(set) var pending: UUID?
    @Published private(set) var partial = ""
    private var request: Task<Void,Never>?
    private let folder = URL.applicationSupportDirectory.appending(path: "SearchHistory", directoryHint: .isDirectory)
    private var index: URL { folder.appending(path: "index.json") }
    private var ready = false

    init() {
        do {
            var directory = folder
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            if FileManager.default.fileExists(atPath: index.path) {
                entries = try JSONDecoder().decode([SearchEntry].self, from: Data(contentsOf: index))
            }
            ready = true
        } catch { self.error = "无法读取本机回顾，暂时停止写入。" }
    }

    func photo(_ entry: SearchEntry) -> URL {
        folder.appending(path: entry.id.uuidString + ".jpg")
    }

    func submit(_ question: String) -> SearchEntry? {
        guard ready else { error = "无法打开本地回顾。"; return nil }
        guard pending == nil else { return nil }
        var item = SearchEntry(id: UUID(), date: .now, question: question, hasPhoto: attachment != nil)
        if Gemini.configured { item.provider = Gemini.model }
        do {
            try attachment?.write(to: photo(item), options: [.atomic, .completeFileProtection])
            try persist([item] + entries)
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
        guard pending == nil, item.provider != nil, Gemini.configured else { return }
        pending = item.id
        let attachmentURL = photo(item)
        request = Task {
            defer { pending = nil; request = nil; partial = "" }
            var updated = item
            do {
                let jpeg = item.hasPhoto ? try Data(contentsOf: attachmentURL) : nil
                let text = try await Gemini.ask(item.question, jpeg: jpeg) { self.partial = $0 }
                try Task.checkCancellation()
                updated.answer = text
                updated.failure = nil
            } catch {
                updated.answer = partial.isEmpty ? nil : partial
                if Task.isCancelled { updated.failure = "已停止生成。" }
                else if let failure = error as? Gemini.Failure { updated.failure = failure.message }
                else if let network = error as? URLError, network.code == .timedOut { updated.failure = "请求超时，请重试。" }
                else { updated.failure = "请求失败，请检查网络或所选照片后重试。" }
            }
            guard let i = entries.firstIndex(where: { $0.id == item.id }) else { return }
            var result = entries
            result[i] = updated
            do { try persist(result) }
            catch { entries = result; self.error = "回复未能保存到本机。" }
        }
    }

    private func persist(_ updated: [SearchEntry]) throws {
        try JSONEncoder().encode(updated).write(to: index, options: [.atomic,.completeFileProtection])
        entries = updated
    }

    func remove(_ entry: SearchEntry) {
        if pending == entry.id { cancel() }
        do {
            try persist(entries.filter { $0.id != entry.id })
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
