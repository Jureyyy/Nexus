import Foundation

@main
struct ConversationChecks {
    static func main() throws {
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
        // Recycle must hide all three memory paths without changing the original or session.
        for n in [2, 19, 149] { try store.setRemoved(turns[n].id, at: Date()) }
        let afterRestart = try ConversationStore(url: url, reading: true)
        let hidden = try afterRestart.context(for: query)
        precondition(!hidden.contains("靛蓝色") && !hidden.contains("WAVE-987") && !hidden.contains("第149项"))
        let trash = try afterRestart.recycled()
        precondition(trash.count == 3 && trash.allSatisfy { $0.removedAt != nil && $0.session == session })
        let visible = try afterRestart.page(count: 500)
        precondition(visible.count == 148 && !visible.contains { $0.id == turns[19].id })
        do {
            try store.delete(query.id)
            preconditionFailure("Cannot purge an active turn")
        } catch ConversationStore.StoreError.missingTurn {}
        for n in [2, 19, 149] { try store.setRemoved(turns[n].id, at: nil) }
        let recovered = try afterRestart.page(count: 500)
        let restoredContext = try afterRestart.context(for: query)
        precondition(recovered.map(\.id) == all.map(\.id) && restoredContext == context)
        try store.setRemoved(turns[19].id, at: Date())
        try store.delete(turns[19].id)
        let purged = try afterRestart.recycled()
        precondition(purged.isEmpty)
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
        let previous = """
        {"id":"\(UUID().uuidString)","date":123,"question":"旧问题","hasPhoto":false,
         "provider":"legacy","webMode":"active","grounded":true}
        """
        let temporary = try JSONDecoder().decode(SearchEntry.self, from: Data(previous.utf8))
        try store.save(temporary)
        let saved = try reopened.page(count: 1).first!
        precondition(saved.question == "旧问题" && !saved.canRetry && saved.answer == nil)
        precondition(saved.response.contains("未保存"))
        let ordinary = SearchEntry(id: UUID(), date: Date(), question: "新问题", hasPhoto: false, provider: "gemini-helium")
        precondition(ordinary.canRetry)
        try store.newSession()
        let fresh = try ConversationStore(url: url, reading: true)
        precondition(fresh.sessionID == store.sessionID && fresh.sessionID != session)
        try store.save(ordinary)
        let isolated = try fresh.context(for: ordinary)
        precondition(isolated.isEmpty)
        let review = try fresh.page(count: 2)
        precondition(review.first?.session == fresh.sessionID && review.last?.session == session)
        let retry = try fresh.context(for: query)
        precondition(retry.contains("靛蓝色"))
        try store.activate(session)
        let resumed = try ConversationStore(url: url, reading: true)
        precondition(resumed.sessionID == session)
        let continued = SearchEntry(id: UUID(), date: .now, question: "继续原对话", hasPhoto: false)
        try store.save(continued)
        let tail = try resumed.recent(session, limit: 3)
        precondition(tail.first?.id == continued.id && !tail.contains { $0.id == ordinary.id })
        var synced = Set<String>()
        try store.syncArchive(write: { id, _, _ in synced.insert(id) }, commit: {})
        precondition(synced.contains(continued.id.uuidString))
        try store.syncArchive(write: { _, _, _ in preconditionFailure("Duplicate sync") }, commit: {})
        print("Conversation checks passed: session, paging, retrieval, deletion, summary, isolation, large messages")
    }
}
