import SwiftUI
import UniformTypeIdentifiers

/// The system requests the audio only when the user starts a transfer.
private struct SharedRecording: Transferable {
    let file: URL
    let title: String

    var filename: String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let clean = title.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var base = clean.lowercased().hasSuffix(".m4a") ? String(clean.dropLast(4)) : clean
        while base.utf8.count > 180 { base.removeLast() }
        return (base.isEmpty ? "录音" : base) + ".m4a"
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Audio) { (recording: SharedRecording) in
            SentTransferredFile(recording.file, allowAccessingOriginalFile: false)
        }
        .suggestedFileName { $0.filename }
    }
}

private struct RecordingShare: View {
    let audio: AudioStore
    let clip: Clip

    var body: some View {
        ShareLink(item: SharedRecording(file: audio.recordingFile(clip), title: clip.title),
                  preview: SharePreview(clip.title, image: Image(systemName: "waveform"))) {
            Label("分享录音", systemImage: "square.and.arrow.up")
        }
        .accessibilityLabel("分享录音")
        .accessibilityIdentifier("shareRecording")
    }
}

private struct ReviewShare: View {
    let entry: SearchEntry

    var body: some View {
        let question = entry.question.isEmpty ? "[图片提问]" : entry.question
        let answer = entry.answer ?? (entry.example ? entry.response : "")
        ShareLink(item: "问：\(question)\n\n答：\(answer)") {
            Label("分享问答", systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("shareReview")
    }
}

private struct MenuBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

private struct CardTapStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct ReviewView: View {
    @State private var menuID: UUID?
    @Binding var mode: Mode
    @ObservedObject var audio: AudioStore
    @ObservedObject var history: SearchHistory
    @State private var selected: Clip?
    @State private var renaming: Clip?
    @State private var deleting: Clip?
    @State private var removing: SearchEntry?
    @State private var entry: SearchEntry?
    @GestureState private var dragging: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    private var recording: Bool { mode == .record }
    private var highlighted: Mode {
        guard let dragging else { return mode }
        return dragging.x >= 37.5 ? .record : .review
    }

    var body: some View {
        VStack(spacing: 0) {
            if audio.active { captureStatus.padding(.bottom, 14).zIndex(1) }
            ScrollView {
                Group {
                    if recording { recordings } else { questions }
                }.padding(.top, 38)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.bottom, 104, for: .scrollContent)
            .fadingTop()
        }
        .frame(maxWidth: .infinity,maxHeight: .infinity)
        .overlay(alignment: .bottom) { bar.padding(.bottom, 20) }
        .overlayPreferenceValue(MenuBounds.self) { anchor in
            if let anchor, let id = menuID {
                GeometryReader { proxy in
                    let rect = proxy[anchor]
                    let x = min(max(rect.midX, 101), proxy.size.width - 101)
                    let y = rect.maxY + 160 < proxy.size.height ? rect.maxY + 8 : max(0, rect.minY - 152)
                    Color.clear.contentShape(Rectangle()).onTapGesture { menuID = nil }
                    menuActions(id)
                        .offset(x: x - 101, y: y)
                        .transition(.opacity)
                }
            }
        }
        .onChange(of: mode) { _, _ in menuID = nil }
        .sheet(item: $selected, onDismiss: { audio.stopPlayback() }) { clip in
            RecordingDetails(audio: audio, id: clip.id)
        }
        .sheet(item: $entry) { item in
            SearchDetails(history: history, item: item)
        }
        .sheet(item: $renaming) { clip in RenameClip(audio: audio, clip: clip) }
        .confirmationDialog("删除录音？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { clip in
            Button("删除录音及转录", role: .destructive) { audio.delete(clip) }
            Button("取消", role: .cancel) {}
        } message: { clip in
            Text("将永久删除「\(clip.title)」、转录文字和摘要。")
        }
        .confirmationDialog("删除这条回顾？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { item in
            Button("删除此条回顾", role: .destructive) { history.remove(item) }
            Button("取消", role: .cancel) {}
        } message: { item in
            let title = item.question.isEmpty ? "图片提问" : String(item.question.prefix(48))
            Text(history.chat.contains(where: { $0.id == item.id })
                 ? "「\(title)」对应的聊天消息、记忆和本机附件也会删除。"
                 : "将删除「\(title)」和本机附件。")
        }
    }

    private var captureStatus: some View {
        HStack(spacing: 9) {
            Circle().fill(audio.paused ? Color.orange : .red).frame(width: 9)
            Text(audio.paused ? "已暂停" : "正在录音").lineLimit(1).minimumScaleFactor(0.75)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(audio.elapsed).monospacedDigit().accessibilityIdentifier("elapsed")
            }
            Spacer(minLength: 0)
            Button { audio.toggle() } label: {
                Image(systemName: audio.paused ? "play.fill" : "pause.fill")
                    .frame(width: 44,height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(audio.paused ? "继续录音" : "暂停录音")
            .accessibilityIdentifier("sessionToggle")
            Button(audio.saving ? "保存中" : "保存") { audio.stop() }.fontWeight(.semibold)
                .frame(minWidth: 44,minHeight: 44).accessibilityIdentifier("saveRecording")
        }.padding(.horizontal,14).panel(22).disabled(audio.saving)
    }

    private var bar: some View {
        ZStack(alignment: .trailing) {
            ZStack(alignment: .leading) {
                Color.clear.frame(width: 160,height: 63)
                    .navigationGlass()
                    .allowsHitTesting(false)
                GlassSelection(dragging: dragging != nil, reduceMotion: reduceMotion)
                    .offset(x: 5 + (dragging?.x ?? (recording ? 75 : 0)), y: dragging?.y ?? 0)
                    .animation(reduceMotion || dragging != nil ? nil : .spring(duration: 0.32, bounce: 0.2),value: dragging)
                HStack(spacing: 0) {
                    tab(.review, "回顾", "ReviewBlack")
                    tab(.record, "记录", "FeatherBlack")
                }.padding(.horizontal, 5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($dragging) { value, offset, _ in
                    let x = value.location.x - 42.5
                    let edge = min(75, max(0, x))
                    let extra = x - edge
                    let dy = value.translation.height
                    // The shell stays fixed. Resistance only starts past the tab centers.
                    offset = CGPoint(x: edge + extra * 25 / (25 + abs(extra)),
                                     y: reduceMotion ? 0 : dy * 14 / (22 + abs(dy)))
                }.onEnded { value in
                    guard abs(value.translation.height) < 44 || abs(value.translation.width) > abs(value.translation.height) else { return }
                    mode = value.location.x >= 80 ? .record : .review
                })
            .frame(maxWidth: .infinity)
            if recording {
                Button { audio.toggle() } label: {
                    Group {
                        if audio.active {
                            Image(systemName: audio.paused ? "play.fill" : "pause.fill").foregroundStyle(.primary)
                        } else if audio.busy { ProgressView() }
                        else { Glyph("Record") }
                    }.frame(width: 63,height: 63).contentShape(Circle()).panel(32)
                }.disabled(audio.busy || audio.saving)
                    .accessibilityLabel(audio.active ? (audio.paused ? "继续录音" : "暂停录音") : "开始录音")
                    .accessibilityIdentifier("recordToggle")
            }
        }
    }

    private func tab(_ page: Mode,_ label: String,_ icon: String) -> some View {
        VStack(spacing: 2) {
            Image(icon).renderingMode(.template).frame(height: 29)
            Text(label).font(.system(size: 10,weight: page == highlighted ? .semibold : .regular))
        }.frame(width: 75,height: 53)
            .foregroundStyle(.primary)
            .opacity(page == highlighted ? 1 : 0.63)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(page == mode ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { mode = page }
            .accessibilityIdentifier("tab-" + page.rawValue)
    }

    private func menuActions(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let clip = audio.items.first(where: { $0.id == id }) {
                Button("重命名", systemImage: "pencil") { menuID = nil; renaming = clip }
                Divider()
                RecordingShare(audio: audio, clip: clip)
                Divider()
                Button("删除", systemImage: "trash", role: .destructive) { menuID = nil; deleting = clip }
                    .foregroundStyle(.red).disabled(audio.processingID == id)
            } else if let item = history.entries.first(where: { $0.id == id }) {
                if history.pending != id && (item.answer != nil || item.example) {
                    ReviewShare(entry: item)
                    Divider()
                }
                Button("删除", systemImage: "trash", role: .destructive) { menuID = nil; removing = item }
                    .foregroundStyle(.red)
            }
        }
        .buttonStyle(ActionRowStyle())
        .padding(.horizontal, 16).padding(.vertical, 5)
        .frame(width: 202).panel(22)
        .accessibilityAction(.escape) { menuID = nil }
    }

    private struct ActionRowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.55 : 1)
        }
    }

    private func showMenu(_ id: UUID) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { menuID = id }
    }

    private var questions: some View {
        VStack(spacing: 14) {
            cards(history.chat)
            if history.hasOlder {
                Button("加载更早的问答") { history.loadOlder() }
                    .font(.footnote).foregroundStyle(.secondary).frame(height: 44)
            }
            if !history.legacy.isEmpty { cards(history.legacy) }
        }
    }

    private func cards(_ entries: [SearchEntry]) -> some View {
        WaterfallLayout {
            ForEach(entries) { item in
                Button { if menuID == nil { entry = item } } label: {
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
                .buttonStyle(CardTapStyle())
                .scaleEffect(menuID == item.id && !reduceMotion ? 1.025 : 1)
                .anchorPreference(key: MenuBounds.self, value: .bounds) { menuID == item.id ? $0 : nil }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in showMenu(item.id) })
                .accessibilityAction(named: "更多操作") { showMenu(item.id) }
            }
        }
    }

    private var recordings: some View {
        VStack(alignment: .leading,spacing: 16) {
            WaterfallLayout {
                if audio.items.isEmpty {
                    card("留下想法","为那些一闪而过的瞬间留下痕迹。你可以通过底部录音按钮记录会议、课堂和秘密事情。Nexus AI会为你生成总结，且不会将任何信息传至云端处理，意味着你可以离线使用。",.now)
                }
                ForEach(audio.items) { item in
                    ZStack(alignment: .bottomTrailing) {
                        Button { if menuID == nil { selected = item } } label: {
                            card(item.title, preview(item), item.date, saved: true)
                        }.accessibilityIdentifier("recordingCard")
                        .buttonStyle(CardTapStyle())
                        Button { if menuID == nil { audio.play(item) } } label: {
                            Image(systemName: audio.playing == item.id ? "stop.circle" : "play.circle")
                                .font(.system(size: 29,weight: .regular))
                                .frame(width: 44,height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(audio.playing == item.id ? "停止播放" : "播放录音")
                        .accessibilityIdentifier("cardPlayback")
                        .disabled(audio.active && !audio.paused)
                        .padding(.trailing,9).padding(.bottom,5)
                    }
                    .scaleEffect(menuID == item.id && !reduceMotion ? 1.025 : 1)
                    .anchorPreference(key: MenuBounds.self, value: .bounds) { menuID == item.id ? $0 : nil }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in showMenu(item.id) })
                    .accessibilityAction(named: "更多操作") { showMenu(item.id) }
                }
            }
        }.padding(.vertical,1)
    }

    private func preview(_ item: Clip) -> String {
        if !item.transcript.isEmpty { return String(item.transcript.prefix(320)) }
        if audio.processingID == item.id { return "正在本机转录…" }
        return "暂无转录文字，轻点查看详情。"
    }

    private func card(_ title: String,_ preview: String,_ date: Date, saved: Bool = false) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 24,weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            Text(preview).font(.system(size: 15)).minimumScaleFactor(saved ? 1 : 0.88)
                .lineLimit(saved ? 7 : nil).truncationMode(.tail).foregroundStyle(.secondary).padding(.top,15)
                .frame(maxWidth: .infinity, maxHeight: saved ? nil : .infinity,alignment: .topLeading)
            Text(date,style: .time).font(.system(size: 14,weight: .medium)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75).padding(.trailing,saved ? 36 : 0)
                .frame(maxWidth: .infinity,alignment: saved ? .leading : .center)
                .padding(.vertical,saved ? 6 : 0).padding(.top,8)
        }.padding(.horizontal,17).padding(.top,18).padding(.bottom,12)
            .frame(maxWidth: .infinity).frame(minHeight: saved ? 146 : 254, maxHeight: 254)
            .background {
                RoundedRectangle(cornerRadius: 30,style: .continuous)
                    .fill(Color.white.opacity(scheme == .light ? 0.58 : 0.085))
                    .overlay {
                        RoundedRectangle(cornerRadius: 30,style: .continuous)
                            .strokeBorder(Color.white.opacity(scheme == .light ? 0.94 : 0.14),lineWidth: 1)
                    }
            }
            .contentShape(.rect(cornerRadius: 30))
    }
}

private struct RecordingDetails: View {
    @ObservedObject var audio: AudioStore
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var renaming = false

    var body: some View {
        NavigationStack {
            if let item = audio.items.first(where: { $0.id == id }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Text(item.title).font(.title2.bold())
                            Spacer()
                            Button { renaming = true } label: {
                                Image(systemName: "pencil").frame(width: 44,height: 44)
                            }.accessibilityLabel("重命名").accessibilityIdentifier("renameClip")
                        }
                        Text(item.date.formatted()).foregroundStyle(.secondary)
                        if let length = item.duration {
                            Text(String(format: "%02d:%02d",Int(length) / 60,Int(length) % 60))
                                .monospacedDigit().accessibilityIdentifier("savedDuration")
                        }
                        Button { audio.play(item) } label: {
                            Label(audio.playing == id ? "停止播放" : "播放录音", systemImage: audio.playing == id ? "stop.circle" : "play.circle")
                        }.buttonStyle(.bordered).disabled(audio.active && !audio.paused)
                        if !item.summary.isEmpty { Text("摘要").font(.headline); Text(item.summary) }
                        Text("转录文字").font(.headline)
                        if audio.processingID == id { ProgressView("正在本机处理") }
                        if !item.transcript.isEmpty { Text(item.transcript).textSelection(.enabled) }
                        if audio.processingID != id { Text(item.status).foregroundStyle(.secondary) }
                        HStack {
                            Button("重新处理") { audio.process(item) }.disabled(audio.busy || audio.active)
                            Spacer()
                            Button("删除", role: .destructive) { confirm = true }.disabled(audio.processingID == id)
                        }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity,alignment: .leading).padding()
                }.navigationTitle("录音详情").navigationBarTitleDisplayMode(.inline)
                    .sheet(isPresented: $renaming) { RenameClip(audio: audio,clip: item) }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { RecordingShare(audio: audio, clip: item) }
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                    }
                    .confirmationDialog("删除本机录音及转录？",isPresented: $confirm) {
                        Button("删除录音及转录",role: .destructive) { if audio.delete(item) { dismiss() } }
                    }
            }
        }
    }
}

private struct RenameClip: View {
    @ObservedObject var audio: AudioStore
    let clip: Clip
    @State private var name = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("录音名称", text: $name)
                    .focused($editing).accessibilityIdentifier("clipName")
                    .submitLabel(.done).onSubmit(save)
                if failed { Text("无法保存新名称，请检查可用空间。").foregroundStyle(.red) }
            }.navigationTitle("重命名录音").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存", action: save).disabled(clean.isEmpty).accessibilityIdentifier("saveName")
                    }
                }
        }
        .presentationDetents([.medium])
        .onAppear { name = clip.title; editing = true }
    }

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func save() {
        guard !clean.isEmpty else { return }
        do { try audio.rename(clip.id,to: clean); dismiss() }
        catch { failed = true }
    }
}

struct SearchDetails: View {
    @ObservedObject var history: SearchHistory
    let item: SearchEntry
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss
    private var current: SearchEntry { history.entries.first { $0.id == item.id } ?? item }

    private var timestamp: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy.MM.dd H:mm"
        return format.string(from: item.date)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if item.hasPhoto {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .fixedSize(horizontal: false, vertical: true)
                        .overlay {
                            LocalPhoto(url: history.photo(item), limit: 2048).scaledToFill()
                        }
                        .clipped()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("回顾封面")
                        .accessibilityIdentifier("reviewCover")
                }
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        if !item.question.isEmpty {
                            Text(item.question).font(.system(size: 28, weight: .medium)).textSelection(.enabled)
                        }
                        Text(timestamp).font(.system(size: 20)).foregroundStyle(.tertiary)
                    }
                    if (history.pending == item.id ? history.pendingMode != .off : current.usedWebTool) {
                        WebAnswer(history: history, item: current, size: 18)
                    } else if history.pending == item.id {
                        StreamingAnswer(text: history.partial, size: 18)
                    } else {
                        MarkdownAnswer(current.response, size: 18)
                        if let failure = current.failure, current.answer != nil {
                            Text(failure).font(.caption).foregroundStyle(.secondary)
                        }
                        if current.provider != nil && (current.answer == nil || current.failure != nil) && Gemini.configured {
                            Button("重试") { history.ask(current) }.disabled(history.pending != nil)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { actions }
                        VStack(alignment: .leading, spacing: 12) { actions }
                    }.buttonStyle(.bordered)
                }
                .font(.system(size: 18))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, item.hasPhoto ? 16 : 64).padding(.bottom, 40)
            }
            // Cancel only top overscroll, keeping the cover and text together at their original size.
            .visualEffect { [hasPhoto = item.hasPhoto] content, geometry in
                content.offset(y: hasPhoto ? -max(0, geometry.frame(in: .scrollView).minY) : 0)
            }
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .accessibilityIdentifier("reviewBody")
        .overlay(alignment: .top) {
            if item.provider != nil || item.example {
                Text(item.example ? "本地示例" : "Gemini")
                    .font(.system(size: 16)).padding(.horizontal, 9).frame(height: 26)
                    .panel(13).padding(.top, 24).allowsHitTesting(false)
            }
        }
        .presentationCornerRadius(48)
        .presentationDragIndicator(.visible)
        .accessibilityAction(.escape) { dismiss() }
        .confirmationDialog("删除这条回顾和本机附件？",isPresented: $confirm) {
            Button("删除",role: .destructive) { history.remove(item); dismiss() }
        }
    }

    @ViewBuilder private var actions: some View {
        if history.pending != item.id && (current.answer != nil || current.example) {
            ReviewShare(entry: current)
        }
        Button("删除此条回顾", role: .destructive) { confirm = true }
    }
}
