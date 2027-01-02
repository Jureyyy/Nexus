import SwiftUI

private enum RemovedItem: Identifiable {
    case review(SearchEntry)
    case recording(Clip)

    var id: UUID {
        switch self {
        case .review(let item): item.id
        case .recording(let clip): clip.id
        }
    }

    var removed: Date {
        switch self {
        case .review(let item): item.removedAt ?? item.date
        case .recording(let clip): clip.removedAt ?? clip.date
        }
    }

    var title: String {
        switch self {
        case .review(let item): item.question.isEmpty ? "图片提问" : item.question
        case .recording(let clip): clip.title
        }
    }

    var subtitle: String {
        switch self {
        case .review(let item): return "回顾 · " + item.date.formatted(date: .abbreviated, time: .shortened)
        case .recording(let clip):
            if let duration = clip.duration {
                let seconds = Int(duration)
                return String(format: "%02d:%02d", seconds / 60, seconds % 60)
            }
            return "录音"
        }
    }
}

struct RecycleView: View {
    @ObservedObject var history: SearchHistory
    @ObservedObject var audio: AudioStore
    @State private var deleting: RemovedItem?
    @Environment(\.colorScheme) private var scheme

    private var items: [RemovedItem] {
        let questions = history.recycled.map(RemovedItem.review)
        let recordings = audio.recycled.map(RemovedItem.recording)
        return (questions + recordings).sorted { $0.removed > $1.removed }
    }

    var body: some View {
        LazyVStack(spacing: 12) {
            let removed = items
            if removed.isEmpty {
                Text("暂无回收内容").foregroundStyle(.secondary).padding(.top, 80)
            }
            ForEach(removed) { item in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.title).font(.system(size: 24, weight: .medium))
                            .lineLimit(2).truncationMode(.tail)
                        Text(item.subtitle).font(.system(size: 14, design: .rounded))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Button { deleting = item } label: { DetailIcon(symbol: "trash", destructive: true) }
                        .accessibilityLabel("永久删除").accessibilityIdentifier("purgeItem")
                    Button {
                        switch item {
                        case .review(let entry): history.restore(entry)
                        case .recording(let clip): audio.restore(clip)
                        }
                    } label: { DetailIcon(symbol: "arrow.counterclockwise") }
                    .disabled(history.pending == item.id)
                    .accessibilityLabel("复原").accessibilityIdentifier("restoreItem")
                }
                .padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 92)
                .background(.white.opacity(scheme == .light ? 0.52 : 0.09), in: .rect(cornerRadius: 30))
            }
        }
        .confirmationDialog("永久删除？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { item in
            Button("永久删除", role: .destructive) {
                switch item {
                case .review(let entry): history.purge(entry)
                case .recording(let clip): audio.purge(clip)
                }
            }.accessibilityIdentifier("confirmPurge")
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("「\(String(item.title.prefix(48)))」及其关联文件将被永久删除，无法复原。")
        }
    }
}
