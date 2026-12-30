import SwiftUI
import ImageIO

struct SearchEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let question: String
    let hasPhoto: Bool

    var example: Bool {
        !hasPhoto && ["什么是Nexus AI？","什么是Nexus AI?","什么是Nexus AI"].contains(question)
    }

    var response: String {
        example ? "Nexus AI是由岛屿工作室所设计的为Nexus UI打造的智能体。你可以使用此AI进行问答、图片编辑、识图以及转录等智能体验。" : "已保存到回顾。在线服务尚未配置，内容未上传。"
    }
}

@MainActor
final class SearchHistory: ObservableObject {
    @Published private(set) var entries: [SearchEntry] = []
    @Published var error: String?
    @Published var attachment: Data?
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
        let item = SearchEntry(id: UUID(), date: .now, question: question, hasPhoto: attachment != nil)
        do {
            try attachment?.write(to: photo(item), options: [.atomic, .completeFileProtection])
            try persist([item] + entries)
            attachment = nil
            return item
        } catch {
            if item.hasPhoto { try? FileManager.default.removeItem(at: photo(item)) }
            self.error = "保存失败，草稿已保留。请检查可用空间。"
            return nil
        }
    }

    private func persist(_ updated: [SearchEntry]) throws {
        try JSONEncoder().encode(updated).write(to: index, options: [.atomic,.completeFileProtection])
        entries = updated
    }

    func remove(_ entry: SearchEntry) {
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
