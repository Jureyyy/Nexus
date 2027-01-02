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
    var compact = false

    var body: some View {
        ShareLink(item: SharedRecording(file: audio.recordingFile(clip), title: clip.title),
                  preview: SharePreview(clip.title, image: Image(systemName: "waveform"))) {
            if compact { DetailIcon(symbol: "arrow.up.right.square") }
            else { Label("分享录音", systemImage: "square.and.arrow.up") }
        }
        .accessibilityLabel("分享录音")
        .accessibilityIdentifier("shareRecording")
    }
}

struct ReviewView: View {
    @Binding var mode: Mode
    @ObservedObject var audio: AudioStore
    @ObservedObject var history: SearchHistory
    @State private var barWidth: CGFloat = 362
    @State private var sharing: SearchEntry?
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
        return page(at: dragging.x + 38)
    }

    private func page(at x: CGFloat) -> Mode {
        x < 64 ? .review : x < 116 ? .record : .recycle
    }

    private var selectionOffset: CGFloat {
        mode == .review ? 0 : mode == .record ? 52 : 104
    }

    var body: some View {
        VStack(spacing: 0) {
            if audio.active {
                VStack(spacing: 0) {
                    captureStatus
                    LiveWaveform(levels: audio.liveLevels, paused: audio.paused)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }.panel(22).padding(.bottom, 14).zIndex(1)
            }
            ScrollView {
                Group {
                    if mode == .recycle { RecycleView(history: history, audio: audio) }
                    else if recording { recordings }
                    else { questions }
                }.padding(.top, 38)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.bottom, 104, for: .scrollContent)
            .fadingTop()
        }
        .frame(maxWidth: .infinity,maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .overlay(alignment: .bottom) { bar.padding(.bottom, mode == .review ? 22 : 17) }
        .conversationShare($sharing)
        .sheet(item: $selected, onDismiss: { audio.stopPlayback() }) { clip in
            RecordingDetails(audio: audio, id: clip.id)
        }
        .sheet(item: $entry) { item in
            SearchDetails(history: history, item: item)
        }
        .sheet(item: $renaming) { clip in RenameClip(audio: audio, clip: clip) }
        .confirmationDialog("将录音移入回收？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { clip in
            Button("移入回收", role: .destructive) { audio.moveToRecycle(clip) }
            Button("取消", role: .cancel) {}
        } message: { clip in
            Text("可在回收中复原「\(clip.title)」、转录文字和摘要。")
        }
        .confirmationDialog("将这条回顾移入回收？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { item in
            Button("移入回收", role: .destructive) { history.remove(item) }
            Button("取消", role: .cancel) {}
        } message: { item in
            let title = item.question.isEmpty ? "图片提问" : String(item.question.prefix(48))
            Text("「\(title)」及其附件将移入回收，复原前不会用于聊天上下文。")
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
        }.padding(.horizontal,14).disabled(audio.saving)
    }

    private var bar: some View {
        ZStack(alignment: .trailing) {
            ZStack(alignment: .leading) {
                GlassSelection(dragging: dragging != nil, reduceMotion: reduceMotion)
                    .offset(x: 6 + (dragging?.x ?? selectionOffset), y: dragging?.y ?? 0)
                    .animation(reduceMotion || dragging != nil ? nil : .spring(duration: 0.32, bounce: 0.2),value: dragging)
                HStack(spacing: 0) {
                    tab(.review, "回顾", "ReviewBlack")
                    tab(.record, "记录", "FeatherBlack")
                    tab(.recycle, "回收", "")
                }.padding(.horizontal, 12).padding(.vertical, 4)
            }
            .contentShape(Capsule())
            .navigationGlass()
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($dragging) { value, offset, _ in
                    let x = value.location.x - 38
                    let edge = min(104, max(0, x))
                    let extra = x - edge
                    let dy = value.translation.height
                    // The shell stays fixed. Resistance only starts past the tab centers.
                    offset = CGPoint(x: edge + extra * 25 / (25 + abs(extra)),
                                     y: reduceMotion ? 0 : dy * 14 / (22 + abs(dy)))
                }.onEnded { value in
                    guard abs(value.translation.height) < 44 || abs(value.translation.width) > abs(value.translation.height) else { return }
                    mode = page(at: value.location.x)
                })
            .padding(.trailing, mode == .review ? 0 : max(0, 318 - barWidth))
            .frame(maxWidth: .infinity)
            if mode != .review {
                Button {
                    if mode == .recycle { mode = .record }
                    audio.toggle()
                } label: {
                    Group {
                        if audio.active {
                            Image(systemName: audio.paused ? "play.fill" : "pause.fill").foregroundStyle(.primary)
                        } else if audio.busy { ProgressView() }
                        else { Glyph("Record") }
                    }.frame(width: 63,height: 63).panel(32).contentShape(Circle())
                }.disabled(audio.busy || audio.saving)
                    .accessibilityLabel(audio.active ? (audio.paused ? "继续录音" : "暂停录音") : "开始录音")
                    .accessibilityIdentifier("recordToggle")
            }
        }
    }

    private func tab(_ page: Mode,_ label: String,_ icon: String) -> some View {
        Group {
            if page == .recycle {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 21, weight: .medium))
                    .foregroundStyle(highlighted == page ? Color(red: 0.27,green: 0.82,blue: 0.94) : .primary)
            } else if highlighted == .review && page == .review {
                Image("ReviewPink").resizable().scaledToFit().frame(width: 25, height: 22)
            } else {
                Image(icon).renderingMode(.template).resizable().scaledToFit().frame(width: 23,height: 21)
                    .foregroundStyle(highlighted == page ? Color(red: 0.27,green: 0.82,blue: 0.94) : .primary)
            }
        }.frame(width: 52,height: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(page == mode ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { mode = page }
            .accessibilityIdentifier("tab-" + page.rawValue)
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
                }.accessibilityIdentifier("questionCard").shareOrigin(item.id)
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 30, style: .continuous))
                .contextMenu {
                    if history.pending != item.id && (item.answer != nil || item.example) {
                        Button("分享问答", systemImage: "square.and.arrow.up") { sharing = item }
                    }
                    Button("删除", systemImage: "trash", role: .destructive) { removing = item }
                }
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
                        Button { selected = item } label: {
                            card(item.title, preview(item), item.date, saved: true)
                        }.accessibilityIdentifier("recordingCard")
                        .buttonStyle(.plain)
                        Button { audio.togglePlayback(item, from: 0) } label: {
                            Image(systemName: audio.playing == item.id ? "pause.fill" : "play.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                                .frame(width: 30, height: 30)
                                .background(scheme == .dark ? Color.white : Color.black, in: Circle())
                                .frame(width: 44,height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(audio.playing == item.id ? "暂停播放" : "播放录音")
                        .accessibilityIdentifier("cardPlayback")
                        .disabled(audio.active && !audio.paused)
                        .padding(.trailing,9).padding(.bottom,5)
                    }
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .contextMenu {
                        Button("重命名", systemImage: "pencil") { renaming = item }
                        RecordingShare(audio: audio, clip: item)
                        Button("删除", systemImage: "trash", role: .destructive) { deleting = item }
                            .disabled(audio.processingID == item.id)
                    }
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

struct DetailIcon: View {
    let symbol: String
    var destructive = false
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 21, weight: .regular))
            .foregroundStyle(destructive ? Color(red: 1, green: 0.37, blue: 0.37) : Color.primary)
            .frame(width: 48, height: 48)
            .background(Color.red.opacity(destructive ? 0.08 : 0), in: Circle())
            .panel(24)
            // Plain buttons and ShareLink must also accept touches in the clear
            // parts of the glass, including the holes inside the symbol.
            .contentShape(.interaction, Rectangle())
    }
}

private struct DetailBar<Leading: View, Share: View>: View {
    @Environment(\.dismiss) private var dismiss
    var canDelete = true
    let delete: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let share: () -> Share
    var recording = false

    var body: some View {
        HStack(spacing: 8) {
            leading()
            if !recording { Spacer(minLength: 0) }
            Button(action: delete) { DetailIcon(symbol: "trash", destructive: true) }
                .disabled(!canDelete)
                .opacity(canDelete ? 1 : 0.4)
                .accessibilityLabel(recording ? "删除录音" : "删除此条回顾")
                .accessibilityIdentifier("deleteDetail")
            if recording { Spacer(minLength: 0) }
            share()
            Button { dismiss() } label: { DetailIcon(symbol: "xmark") }
                .accessibilityLabel("关闭").accessibilityIdentifier("closeDetail")
        }
        .buttonStyle(.plain).padding(.horizontal, 19).padding(.top, 24)
    }
}

private struct DetailDate: View {
    let date: Date
    private static let formatter: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy.MM.dd H:mm"
        return format
    }()
    var body: some View {
        Text(Self.formatter.string(from: date)).font(.system(size: 16, design: .rounded))
            .foregroundStyle(.secondary)
    }
}

private struct RecordingDetails: View {
    @ObservedObject var audio: AudioStore
    let id: UUID
    @Environment(\.scenePhase) private var scenePhase
    @State private var modelReason = LocalAI.reason
    @State private var editor = false
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var renaming = false
    @State private var start = 0.0
    @State private var reprocessResult: String?

    var body: some View {
        if let item = audio.items.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                DetailBar(canDelete: audio.processingID != id, delete: { confirm = true },
                          leading: { EmptyView() },
                          share: { RecordingShare(audio: audio, clip: item, compact: true) },
                          recording: true).zIndex(1)
                ScrollView {
                    VStack(spacing: 0) {
                        Text(item.title).font(.system(size: 28, weight: .medium, design: .rounded))
                            .multilineTextAlignment(.center)
                            .overlay {
                                Button { renaming = true } label: {
                                    Color.clear.frame(minHeight: 44).contentShape(Rectangle())
                                }.accessibilityLabel("重命名").accessibilityIdentifier("renameClip")
                            }
                            .padding(.horizontal, 24)
                        DetailDate(date: item.date).padding(.top, 3)
                        AudioTimeline(audio: audio, clip: item, start: $start)
                            .padding(.horizontal, 13).padding(.top, 32)
                        transcript(item).padding(.horizontal, 24).padding(.top, 30)
                    }.padding(.top, 71)
                }
                .contentMargins(.bottom, 124, for: .scrollContent)
                .accessibilityIdentifier("recordingBody")
                .fadingTop()
                // Extend the masked viewport under the home indicator, keeping the controls inset.
                .ignoresSafeArea(.container, edges: .bottom)
            }
            .overlay(alignment: .bottom) { controls(item).padding(.bottom, 12) }
            .presentationCornerRadius(48)
            .presentationDragIndicator(.visible)
            .sheet(isPresented: $editor) {
                NavigationStack {
                    TextEditor(text: $draft).padding().navigationTitle("编辑摘要")
                        .toolbar {
                            Button("保存") {
                                do { try audio.editSummary(item, text: draft); editor = false }
                                catch { reprocessResult = "无法保存摘要" }
                            }
                        }
                }
            }
            .sheet(isPresented: $renaming) { RenameClip(audio: audio,clip: item) }
            .confirmationDialog("将录音、转录和摘要移入回收？",isPresented: $confirm) {
                Button("移入回收",role: .destructive) { if audio.moveToRecycle(item) { dismiss() } }
            }
        }
    }

    private func transcript(_ item: Clip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("转录文字").fontWeight(.medium)
            if audio.processingID == id {
                HStack {
                    ProgressView(audio.progress)
                    Spacer()
                    Button("取消") { audio.cancelProcessing() }.actionGlass()
                }
            }
            if !item.transcript.isEmpty {
                Text(item.transcript).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !item.summary.isEmpty {
                HStack {
                    Text((item.noteMode?.rawValue ?? "") + "摘要").fontWeight(.medium)
                    Spacer()
                    Button("编辑") { draft = item.summary; editor = true }.actionGlass().disabled(audio.busy)
                }.padding(.top, 10)
                MarkdownAnswer(item.summary, size: 17)
            }
            if let moments = item.moments, !moments.isEmpty {
                DisclosureGroup("时间轴") {
                    ForEach(moments.indices, id: \.self) { i in
                        Button {
                            start = Double(moments[i].seconds)
                            audio.seek(id, to: start)
                        } label: {
                            HStack {
                                Text(moments[i].time).monospacedDigit()
                                Text(moments[i].text).lineLimit(2)
                                Spacer()
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }
            if let reason = modelReason {
                VStack(alignment: .leading, spacing: 8) {
                    Text(reason)
                    DisclosureGroup("中国大陆使用条件") {
                        Text(LocalAI.mainlandHelp).padding(.top, 4)
                    }
                    Button("重新检测") { modelReason = LocalAI.reason }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { modelReason = LocalAI.reason }
                }
            }
            if audio.processingID != id && item.status != "已在本机处理" {
                Text(item.status).foregroundStyle(.secondary)
            }
        }.font(.system(size: 18)).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func controls(_ item: Clip) -> some View {
        ZStack {
            Button { audio.togglePlayback(item, from: start) } label: {
                Image(systemName: audio.playing == id ? "pause.fill" : "play.fill")
                    .font(.system(size: 24)).foregroundStyle(.white)
                    .frame(width: 57, height: 57).background(Palette.pink, in: Circle()).circleGlass()
            }
            .disabled(audio.active && !audio.paused)
            .accessibilityLabel(audio.playing == id ? "暂停播放" : "播放录音")
            .accessibilityIdentifier("detailPlayback")
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            Button {
                reprocessResult = nil
                audio.process(item) { message in reprocessResult = message }
            } label: {
                DetailIcon(symbol: "arrow.counterclockwise")
            }
                .disabled(audio.busy || audio.active)
                .opacity(audio.busy || audio.active ? 0.4 : 1)
                .accessibilityLabel("重新处理").accessibilityIdentifier("reprocess")
                .padding(.leading, 48)
        }
        .overlay(alignment: .trailing) {
            Menu {
                if let reason = modelReason { Text(reason) }
                ForEach(NoteMode.allCases, id: \.self) { mode in
                    Button(mode.rawValue) { audio.process(item, mode: mode) { reprocessResult = $0 } }
                        .disabled(modelReason != nil || audio.busy || audio.active)
                }
            } label: {
                Image(systemName: "list.bullet").font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Palette.pink).frame(width: 48,height: 48)
                    .panel(24).contentShape(Rectangle())
            }.accessibilityLabel("端侧总结").accessibilityIdentifier("summaryMenu")
                .padding(.trailing, 48)
        }
        .overlay(alignment: .top) {
            if let message = processingMessage {
                Text(message).font(.footnote).multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .panel(16, interactive: false).allowsHitTesting(false)
                    .accessibilityIdentifier("processingFeedback")
                    .offset(y: -42)
                    .task(id: message) {
                        guard reprocessResult == message else { return }
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { reprocessResult = nil }
                    }
            }
        }.buttonStyle(.plain)
    }

    private var processingMessage: String? {
        if audio.active { return "保存当前录音后可重新处理" }
        if audio.busy { return audio.processingID == id ? "正在本机处理…" : "正在处理其他录音" }
        return reprocessResult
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
    @State private var sharing: SearchEntry?
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss
    private var current: SearchEntry { history.entries.first { $0.id == item.id } ?? item }

    private var modelBadge: some View {
        Text(item.example ? "本地示例" : item.provider == LocalAI.id ? LocalAI.label : "Gemini")
            .font(.system(size: 16)).padding(.horizontal, 9).frame(height: 26)
            .panel(13, interactive: false).allowsHitTesting(false)
    }

    private var toolbar: some View {
        DetailBar(delete: { confirm = true }, leading: {
            if item.provider != nil || item.example { modelBadge }
        }, share: {
            if history.pending != item.id && (current.answer != nil || current.example) {
                Button { sharing = current } label: { DetailIcon(symbol: "arrow.up.right.square") }
                    .accessibilityLabel("分享问答").accessibilityIdentifier("shareReview").shareOrigin(item.id)
            }
        })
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
                        DetailDate(date: item.date)
                    }
                    if history.pending == item.id {
                        StreamingAnswer(text: history.partial, size: 18)
                    } else {
                        MarkdownAnswer(current.response, size: 18)
                        if let failure = current.failure, current.answer != nil {
                            Text(failure).font(.caption).foregroundStyle(.secondary)
                        }
                        if current.session?.hasPrefix("audio-") != true && current.canRetry && (current.provider == LocalAI.id || Gemini.configured) {
                            Button("重试") { history.ask(current) }.disabled(history.pending != nil)
                        }
                    }
                    if item.session?.hasPrefix("audio-") != true {
                        ContinueButton(title: "继续对话") {
                            history.resume(item.session ?? "legacy-" + item.id.uuidString)
                        }.disabled(history.pending != nil)
                    }
                }
                .font(.system(size: 18))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 25).padding(.top, item.hasPhoto ? 16 : 84)
            }
            // Cancel only top overscroll, keeping the cover and text together at their original size.
            .visualEffect { [hasPhoto = item.hasPhoto] content, geometry in
                content.offset(y: hasPhoto ? -max(0, geometry.frame(in: .scrollView).minY) : 0)
            }
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .contentMargins(.bottom, 40, for: .scrollContent)
        .accessibilityIdentifier("reviewBody")
        .mask {
            if item.hasPhoto { Color.black }
            else {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 48)
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 36)
                    Color.black
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .overlay(alignment: .top) { toolbar }
        .presentationCornerRadius(48)
        .presentationDragIndicator(.visible)
        .accessibilityAction(.escape) { dismiss() }
        .conversationShare($sharing)
        .confirmationDialog("将这条回顾和附件移入回收？",isPresented: $confirm) {
            Button("移入回收",role: .destructive) { if history.remove(item) { dismiss() } }
        }
    }

}

private struct ContinueButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 18)).frame(width: 122,height: 48)
                .panel(24).contentShape(Rectangle())
        }.buttonStyle(.plain).frame(maxWidth: .infinity).padding(.top, 12)
            .accessibilityIdentifier("continueChat")
    }
}
