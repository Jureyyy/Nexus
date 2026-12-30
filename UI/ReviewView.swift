import SwiftUI

struct ReviewView: View {
    @Binding var mode: Mode
    @ObservedObject var audio: AudioStore
    @ObservedObject var history: SearchHistory
    @State private var selected: Clip?
    @State private var entry: SearchEntry?
    @GestureState private var dragging: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var recording: Bool { mode == .record }
    private let columns = [GridItem(.flexible(),spacing: 16), GridItem(.flexible())]

    var body: some View {
        ScrollView {
            if recording { recordings } else { questions }
        }
        .frame(maxWidth: .infinity,maxHeight: .infinity)
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, 90, for: .scrollContent)
        .overlay(alignment: .bottom) { bar }
        .sheet(item: $selected, onDismiss: { audio.stopPlayback() }) { clip in
            RecordingDetails(audio: audio, id: clip.id)
        }
        .sheet(item: $entry) { item in
            SearchDetails(history: history, item: item)
        }
    }

    private var bar: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                tab(.review, "回顾", "ReviewPink", "ReviewBlack")
                tab(.record, "记录", "FeatherBlue", "FeatherBlack")
            }
            .frame(width: 150,height: 53)
            .background(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.085)).frame(width: 75,height: 53)
                    .offset(x: dragging ?? (recording ? 75 : 0))
                    .animation(reduceMotion || dragging != nil ? nil : .snappy(duration: 0.22),value: dragging)
            }
            .contentShape(Capsule())
            .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .local)
                .updating($dragging) { value, offset, _ in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    offset = min(75,max(0,value.location.x - 37.5))
                }.onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    mode = value.location.x >= 75 ? .record : .review
                })
            .padding(5).panel(32).frame(maxWidth: .infinity)
            if recording {
                Button { audio.toggle() } label: {
                    Group {
                        if audio.active {
                            Image(systemName: audio.paused ? "play.fill" : "pause.fill").foregroundStyle(.red)
                        } else if audio.busy { ProgressView() }
                        else { Glyph("Record") }
                    }.frame(width: 63,height: 63).contentShape(Circle()).panel(32)
                }.disabled(audio.busy)
                    .accessibilityLabel(audio.active ? (audio.paused ? "继续录音" : "暂停录音") : "开始录音")
                    .accessibilityIdentifier("recordToggle")
            }
        }
    }

    private func tab(_ page: Mode,_ label: String,_ selected: String,_ other: String) -> some View {
        Button { mode = page } label: {
            VStack(spacing: 2) {
                if page == mode { Image(selected).frame(height: 29) }
                else { Glyph(other).frame(height: 29) }
                Text(label).font(.system(size: 10)).foregroundStyle(page == mode ? (recording ? Color.cyan : .pink) : Color.primary)
            }.frame(width: 75,height: 53).contentShape(Rectangle())
        }.accessibilityAddTraits(page == mode ? .isSelected : [])
            .accessibilityIdentifier("tab-" + page.rawValue)
    }

    private var questions: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(history.entries) { item in
                Button { entry = item } label: {
                    VStack(alignment: .leading,spacing: 10) {
                        if item.hasPhoto {
                            Color.clear.frame(height: 120).overlay {
                                LocalPhoto(url: history.photo(item)).scaledToFill()
                            }.clipped()
                        }
                        if !item.question.isEmpty {
                            Text(item.question).font(.headline).lineLimit(5)
                                .padding(.horizontal,16).padding(.top,item.hasPhoto ? 0 : 18)
                        }
                        Text(item.date,format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary).padding(.horizontal,16).padding(.bottom,16)
                    }.frame(maxWidth: .infinity,alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(.rect(cornerRadius: 30)).contentShape(Rectangle())
                }.accessibilityIdentifier("questionCard")
            }
        }
    }

    private var recordings: some View {
        VStack(alignment: .leading,spacing: 16) {
            if audio.active {
                HStack {
                    Circle().fill(audio.paused ? Color.orange : .red).frame(width: 10)
                    Text(audio.paused ? "已暂停" : "正在录音")
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Text(audio.elapsed).monospacedDigit()
                    }
                    Spacer()
                    Button("保存") { audio.stop() }.fontWeight(.semibold)
                        .frame(minWidth: 48,minHeight: 44).accessibilityIdentifier("saveRecording")
                }.padding(.horizontal,16).panel(22)
            }
            LazyVGrid(columns: columns,spacing: 16) {
                if audio.items.isEmpty {
                    card("留下想法","为那些一闪而过的瞬间留下痕迹。你可以通过底部录音按钮记录会议、课堂和秘密事情。Nexus AI会为你生成总结，且不会将任何信息传至云端处理，意味着你可以离线使用。",.now)
                }
                ForEach(audio.items) { item in
                    Button { selected = item } label: {
                        card(item.date.formatted(.dateTime.month().day()) + "录音",
                             audio.processingID == item.id ? "正在本机处理…" : item.summary.isEmpty ? "轻点查看录音与转录" : item.summary,
                             item.date)
                    }.accessibilityIdentifier("recordingCard")
                }
            }
        }.padding(.vertical,1)
    }

    private func card(_ title: String,_ preview: String,_ date: Date) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 24,weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            Text(preview).font(.system(size: 15)).foregroundStyle(.secondary).padding(.top,15)
                .frame(maxWidth: .infinity, maxHeight: .infinity,alignment: .topLeading)
            Text(date,style: .time).font(.system(size: 14,weight: .medium)).foregroundStyle(.secondary).padding(.top,8)
        }.padding(.horizontal,17).padding(.top,18).padding(.bottom,12)
            .frame(maxWidth: .infinity).frame(height: 254)
            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.24),in: .rect(cornerRadius: 30))
            .panel(30).contentShape(Rectangle())
    }
}

private struct RecordingDetails: View {
    @ObservedObject var audio: AudioStore
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            if let item = audio.items.first(where: { $0.id == id }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(item.date.formatted()).foregroundStyle(.secondary)
                        Button { audio.play(item) } label: {
                            Label(audio.playing == id ? "停止播放" : "播放录音", systemImage: audio.playing == id ? "stop.circle" : "play.circle")
                        }.buttonStyle(.bordered).disabled(audio.active)
                        if !item.summary.isEmpty { Text("摘要").font(.headline); Text(item.summary) }
                        Text("转录文字").font(.headline)
                        if audio.processingID == id { ProgressView("正在本机处理") }
                        if !item.transcript.isEmpty { Text(item.transcript).textSelection(.enabled) }
                        if audio.processingID != id { Text(item.status).foregroundStyle(.secondary) }
                        HStack {
                            Button("重新处理") { audio.process(item) }.disabled(audio.busy || audio.active)
                            Spacer()
                            Button("删除", role: .destructive) { confirm = true }.disabled(audio.busy)
                        }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity,alignment: .leading).padding()
                }.navigationTitle("录音详情").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { dismiss() } }
                    .confirmationDialog("删除本机录音及转录？",isPresented: $confirm) {
                        Button("删除录音及转录",role: .destructive) { audio.delete(item); dismiss() }
                    }
            }
        }
    }
}

private struct SearchDetails: View {
    @ObservedObject var history: SearchHistory
    let item: SearchEntry
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading,spacing: 18) {
                    Text(item.date.formatted()).foregroundStyle(.secondary)
                    if item.hasPhoto { LocalPhoto(url: history.photo(item), limit: 2048).scaledToFit().clipShape(.rect(cornerRadius: 20)) }
                    if !item.question.isEmpty { Text(item.question).font(.title3).textSelection(.enabled) }
                    if item.example { Text("本地示例").font(.caption) }
                    Text(item.response).foregroundStyle(.secondary)
                    Button("删除此条回顾", role: .destructive) { confirm = true }.buttonStyle(.bordered)
                }.frame(maxWidth: .infinity,alignment: .leading).padding()
            }.navigationTitle("Nexus Search").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
                .confirmationDialog("删除这条回顾和本机附件？",isPresented: $confirm) {
                    Button("删除",role: .destructive) { history.remove(item); dismiss() }
                }
        }
    }
}
