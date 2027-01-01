import Foundation

@main
struct ConversationChecks {
    static func main() throws {
        // Synthetic protocol inputs, never sent or presented as live search results.
        var stream = GroundingStream()
        let sample = "中文🌏"
        stream.consume(["candidates": [["content": ["parts": [["text": sample]]]]]])
        precondition(!stream.evidence && stream.text == sample)
        let first: [String: Any] = ["groundingChunks": [["web": ["uri":"javascript:alert(0)"]]]]
        stream.consume(["candidates": [["groundingMetadata": first]]])
        precondition(!stream.evidence)
        let metadata: [String: Any] = [
            "webSearchQueries": ["test"],
            "groundingChunks": [["web": ["uri":"https://example.invalid/source", "title":"Fixture"]]],
            "groundingSupports": [["segment":["endIndex":sample.utf8.count, "text":sample], "groundingChunkIndices":[0,1,500]]],
            "searchEntryPoint": ["renderedContent":"<div>fixture</div>"]
        ]
        stream.consume(["candidates": [["groundingMetadata":metadata, "finishReason":"STOP"]]])
        let info = stream.presentation()
        precondition(stream.evidence && stream.finish == "STOP" && info.sources.count == 1)
        precondition(info.citations.first?.sources == [2] && info.citations.first?.end == sample.utf8.count)
        precondition(info.suggestions.count == 1 && info.sources[0].title == "Fixture")
        let payload = try WebRequest.payload(question:"test", context:"prior", jpeg:nil, mode:.automatic)
        let body = try JSONSerialization.jsonObject(with: payload) as? [String:Any]
        let tools = body?["tools"] as? [[String:Any]]
        precondition(tools?.first?["googleSearch"] != nil)
        precondition(WebRequest.errorMessage(status:429, detail:"perDay").contains("额度"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("conversation.sqlite")
        let legacy = root.appendingPathComponent("index.json")
        try Data("legacy-private".utf8).write(to: legacy)
        let store = try ConversationStore(url: url)
        let session = store.sessionID
        var turns = [SearchEntry]()
        for n in 0..<150 {
            var turn = SearchEntry(id: UUID(), date: Date(), question: "第\(n)项常规讨论", hasPhoto: false)
            if n == 2 { turn = SearchEntry(id: UUID(), date: Date(), question: "请记住，我的偏好是靛蓝色", hasPhoto: false) }
            if n == 19 { turn = SearchEntry(id: UUID(), date: Date(), question: "蓝鲸仓库的提货编号", hasPhoto: true) }
            turn.answer = n == 19 ? "原始值 WAVE-987" : "答复\(n)" + String(repeating: " 内容", count: 40)
            try store.save(turn)
            turns.append(turn)
        }
        let query = SearchEntry(id: UUID(), date: Date(), question: "蓝鲸仓库的提货编号是什么？", hasPhoto: false)
        try store.save(query)
        let reopened = try ConversationStore(url: url, reading: true)
        precondition(reopened.sessionID == session)
        let context = try reopened.context(for: query)
        precondition(context.contains("靛蓝色") && context.contains("相关原文摘录") && context.contains("WAVE-987"))
        precondition(context.contains(turns[149].answer!) && !context.contains("第77项常规讨论"))
        precondition(!context.contains("legacy-private") && !context.contains(query.question))
        precondition(context.utf8.count <= 24576)
        let old = try reopened.context(for: turns[10])
        precondition(!old.contains("蓝鲸仓库"))
        let page = try reopened.page(count: 30)
        let older = try reopened.page(before: page.last!.id, count: 30)
        precondition(page.first?.id == query.id && older.first?.id == turns[120].id)
        let all = try reopened.page(count: 500)
        precondition(all.count == 151 && all.last?.answer == turns.first?.answer)
        try store.delete(turns[19].id)
        let deleted = try reopened.context(for: query)
        precondition(!deleted.contains("WAVE-987"))
        var long = SearchEntry(id: UUID(), date: Date(), question: "长消息", hasPhoto: false)
        long.answer = String(repeating: "中😀文", count: 12000)
        try store.save(long)
        let followUp = SearchEntry(id: UUID(), date: Date(), question: "再说说", hasPhoto: false)
        try store.save(followUp)
        let limited = try reopened.context(for: followUp)
        let restored = try reopened.page(count: 2)
        precondition(limited.utf8.count <= 24576 && restored.last?.answer == long.answer)
        precondition(reopened.sessionID == session)
        var web = SearchEntry(id: UUID(), date: Date(), question: "测试联网", hasPhoto: false)
        web.answer = "GROUNDING_FIXTURE_PRIVATE"
        web.webMode = .active
        web.grounded = true
        try store.save(web)
        let savedWeb = try reopened.page(count: 1)
        precondition(savedWeb.first?.expiredWebResult == true)
        let later = SearchEntry(id: UUID(), date: Date(), question: "GROUNDING_FIXTURE_PRIVATE", hasPhoto: false)
        try store.save(later)
        let history = try reopened.context(for: later)
        precondition(!history.contains("GROUNDING_FIXTURE_PRIVATE"))
        print("Grounding checks passed: tool, metadata, offsets, suggestions, quota, storage")
        print("Conversation checks passed: session, paging, retrieval, deletion, summary, isolation, large messages")
    }
}
