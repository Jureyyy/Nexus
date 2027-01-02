import SwiftUI
import PhotosUI

private extension View {
    @ViewBuilder func conversationAnchor(following: Bool) -> some View {
        if #available(iOS 18, *) {
            self.defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(following ? .bottom : nil, for: .sizeChanges)
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            self
        }
    }
}

struct ChatView: View {
    @ObservedObject var history: SearchHistory
    @AppStorage("draft") private var draft = ""
    @FocusState private var editing: Bool
    @State private var sharing: SearchEntry?
    @State private var copied: UUID?
    @State private var following = true
    @State private var atEnd = true
    @State private var selected: PhotosPickerItem?
    @State private var loading = false
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var messages: [SearchEntry] {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["NEXUS_POPUP"] == "answer" {
            return [SearchEntry(id: UUID(),date: .now,question: "什么是Nexus AI？",hasPhoto: false)]
        }
        #endif
        return history.currentMessages
    }

    var bottomInset: CGFloat
    @State private var preview: PhotoSource?
    @State private var composerHeight: CGFloat = 63

    private var composer: some View {
        VStack(spacing: 10) {
            if loading { ProgressView("正在读取照片") }
            if let data = history.attachment, let image = UIImage(data: data) {
                HStack {
                    Button { editing = false; preview = .draft(data) } label: {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 74,height: 74).clipShape(.rect(cornerRadius: 16))
                    }.accessibilityLabel("预览待发送照片")
                    Text(!history.local && Gemini.configured ? "发送时交给 Gemini 处理" : "仅保存在本机").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { history.attachment = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 44,height: 44)
                    }.accessibilityLabel("移除照片")
                }.padding(.horizontal,10)
            }
            if history.local {
                Text(LocalAI.reason ?? "仅在本机处理")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if Gemini.configured && history.attachment == nil && history.currentMessages.isEmpty {
                Text("Gemini 将处理本次消息及相关会话文字").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                TextField("Ask Nexus for help.", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($editing).padding(.leading,18)
                    .accessibilityIdentifier("draft")
                PhotosPicker(selection: $selected, matching: .images) {
                    Glyph("Add").frame(width: 42,height: 42).circleGlass()
                }.accessibilityLabel("选择照片").accessibilityIdentifier("addPhoto").disabled(loading || history.local)
                if history.pending != nil {
                    Button { history.cancel() } label: {
                        Image(systemName: "stop.fill").frame(width: 42,height: 42).circleGlass()
                    }.accessibilityLabel("停止")
                } else if !trimmed.isEmpty || history.attachment != nil {
                    Button {
                        guard history.submit(trimmed) != nil else { return }
                        copied = nil
                        following = true
                        draft = ""
                        editing = false
                    } label: {
                        Image("Send").rotationEffect(.degrees(180)).frame(width: 42,height: 42).background(Palette.pink,in: Circle()).circleGlass()
                    }.accessibilityLabel("发送").disabled(loading || history.pending != nil)
                }
            }.padding(10).frame(minHeight: 63).panel(32)
        }
    }

    private func reply(_ item: SearchEntry) -> some View {
        HStack(alignment: .answerLine, spacing: 8) {
            Image("Answer")
                .alignmentGuide(.answerLine) { $0[VerticalAlignment.center] }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                StreamingAnswer(text: history.pending == item.id ? history.partial : item.response)
                    .id(item.id)
                if history.pending != item.id, let failure = item.failure, item.answer != nil {
                    Text(failure).font(.caption).foregroundStyle(.secondary)
                }
                if history.pending != item.id && (item.example || item.answer != nil) {
                    HStack(spacing: 0) {
                        if !history.recording {
                            Button { draft = item.question; editing = true } label: { Glyph("Retry").frame(width: 34,height: 38) }.accessibilityLabel("重新编辑")
                        }
                        Button {
                            UIPasteboard.general.string = item.response
                            copied = item.id
                        } label: { Glyph("Copy").frame(width: 34,height: 38) }.accessibilityLabel("复制")
                        Button { editing = false; sharing = item } label: {
                            Glyph("Share").frame(width: 34,height: 38).contentShape(Rectangle())
                        }.accessibilityLabel("分享").accessibilityIdentifier("shareAnswer").shareOrigin(item.id)
                        Spacer(minLength: 0)
                        Text(copied == item.id ? "已复制" : item.example ? "本地示例" : item.provider == LocalAI.id ? LocalAI.label : "Gemini").font(.caption)
                    }.padding(.leading,-8).opacity(0.43)
                }
                if !history.recording && item.canRetry && history.pending == nil && (history.local || Gemini.configured) {
                    Button("重试") { history.ask(item) }.actionGlass()
                }
            }
        }
    }

    private func turn(_ item: SearchEntry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if item.hasPhoto {
                Button { editing = false; preview = .saved(history.photo(item)) } label: {
                    LocalPhoto(url: history.photo(item)).scaledToFill()
                        .frame(width: 105.5, height: 140.67)
                        .clipShape(.rect(cornerRadius: 15))
                }.accessibilityLabel("放大查看照片")
                    .frame(maxWidth: .infinity,alignment: .trailing)
            }
            if !item.question.isEmpty {
                Text(item.question)
                    .foregroundStyle(Palette.pink)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            reply(item)
        }.padding(.leading,12).padding(.trailing,12).padding(.top,14)
    }

    private func scrollToEnd(_ reader: ScrollViewProxy) {
        DispatchQueue.main.async {
            if following { reader.scrollTo("chatEnd", anchor: .bottom) }
        }
    }

    private func timeline(_ reader: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                Color.clear.frame(height: 38)
                if history.hasCurrentOlder {
                    Button("加载更早的消息") {
                        following = false
                        let anchor = history.currentMessages.last?.id
                        history.moreMessages()
                        if let anchor {
                            DispatchQueue.main.async { reader.scrollTo(anchor, anchor: .top) }
                        }
                    }.font(.footnote).foregroundStyle(.secondary).frame(height: 44)
                }
                LazyVStack(spacing: 0) {
                    ForEach(messages.reversed()) { item in
                        turn(item).padding(.bottom, 10).id(item.id)
                    }
                }
                // Keep the target mounted even if the final lazy row is far off screen.
                Color.clear.frame(height: composerHeight + bottomInset + 8)
                    .onGeometryChange(for: Bool.self) { proxy in
                        let height = proxy.bounds(of: .scrollView)?.height ?? 0
                        return proxy.frame(in: .scrollView).maxY <= height + 32
                    } action: { near in
                        atEnd = near
                        if near { following = true }
                    }
                    .id("chatEnd")
            }
        }
        .conversationAnchor(following: following)
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .fadingTop()
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
            if drag.translation.height > 10 { following = false }
            if drag.translation.height < -10 && atEnd { following = true }
        })
        .onAppear { if messages.count > 1 { scrollToEnd(reader) } }
        .onChange(of: history.currentMessages.first?.id) { _, _ in scrollToEnd(reader) }
        .onChange(of: history.partial) { _, _ in
            if following && (history.pending == nil || history.pending == history.currentMessages.first?.id) {
                scrollToEnd(reader)
            }
        }
        .onChange(of: composerHeight) { _, _ in if following { scrollToEnd(reader) } }
        .onChange(of: editing) { _, focused in if focused && following { scrollToEnd(reader) } }
    }

    var body: some View {
        ScrollViewReader { reader in
            timeline(reader)
                .contentShape(Rectangle()).onTapGesture { editing = false }
                .overlay {
                    if messages.isEmpty && trimmed.isEmpty && history.attachment == nil && !loading {
                        WelcomePrompt().padding(.bottom, composerHeight + bottomInset + 72)
                    }
                }
                .overlay(alignment: .bottom) {
                    Group {
                        if history.recording {
                            Text("历史录音对话仅供查看，请新建对话。").font(.footnote).padding()
                        } else {
                            composer
                        }
                    }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                        .padding(.bottom, bottomInset)
                }
        }
        .conversationShare($sharing, answerOnly: true)
        .font(.system(size: 16,design: .rounded))
        .fullScreenCover(item: $preview) { PhotoViewer(source: $0) }
        .task(id: selected) {
            guard let selected else { return }
            loading = true
            defer { loading = false; self.selected = nil }
            do {
                guard let data = try await selected.loadTransferable(type: Data.self),
                      let image = await Task.detached(operation: { SearchHistory.resized(data,limit: 2048) }).value
                else { throw CocoaError(.fileReadCorruptFile) }
                if !Task.isCancelled { history.attachment = image }
            } catch {
                if !Task.isCancelled { history.error = "照片读取失败，请重新选择。" }
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if ProcessInfo.processInfo.environment["NEXUS_PHOTO_FIXTURE"] == "1" {
                history.attachment = UIImage(named: "Cinema")?.jpegData(compressionQuality: 0.9)
            }
            if ProcessInfo.processInfo.environment["NEXUS_POPUP"] == "typing" { editing = true }
        }
        #endif
    }
}

struct StreamingAnswer: View {
    let text: String
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                AnswerDots(reduceMotion: reduceMotion)
                    .transition(.opacity)
            } else {
                MarkdownAnswer(text, size: size)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: text.isEmpty)
    }
}

private struct AnswerDots: View {
    let reduceMotion: Bool
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { clock in
            let elapsed = clock.date.timeIntervalSince(start)
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (elapsed - Double(index) * 0.22) * 2 * Double.pi / 1.65
                    let intensity = reduceMotion ? 0.65 : (1 + cos(phase)) / 2
                    Circle()
                        .frame(width: 6, height: 6)
                        .scaleEffect(CGFloat(0.72 + 0.28 * intensity))
                        .opacity(0.34 + 0.60 * intensity)
                }
            }
        }
        .frame(width: 24, height: 24)
        .alignmentGuide(.answerLine) { $0[VerticalAlignment.center] }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在回答")
        .accessibilityIdentifier("answerDots")
    }
}

private enum PhotoSource: Identifiable, Sendable {
    case draft(Data)
    case saved(URL)

    var id: String {
        switch self {
        case .draft: return "draft"
        case .saved(let url): return url.lastPathComponent
        }
    }

    func load() throws -> Data {
        switch self {
        case .draft(let data): return data
        case .saved(let url): return try Data(contentsOf: url)
        }
    }
}

private struct PhotoViewer: View {
    let source: PhotoSource
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image {
                ZoomPhoto(image: image).ignoresSafeArea()
            } else {
                Group {
                    if failed { Text("无法读取照片").foregroundStyle(.white) }
                    else { ProgressView().tint(.white) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.black.opacity(0.5), in: Circle())
            }.padding(16).accessibilityLabel("关闭预览")
        }
        .accessibilityAction(.escape) { dismiss() }
        .task {
            let input = source
            let data = await Task.detached(priority: .userInitiated) { try? input.load() }.value
            guard !Task.isCancelled else { return }
            if let data, let photo = UIImage(data: data) { image = photo }
            else { failed = true }
        }
    }
}

private struct ZoomPhoto: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> PhotoScrollView { PhotoScrollView(image: image) }
    func updateUIView(_ view: PhotoScrollView, context: Context) {}
}

private final class PhotoScrollView: UIScrollView, UIScrollViewDelegate {
    private let photo: UIImageView
    private var viewport = CGSize.zero

    init(image: UIImage) {
        photo = UIImageView(image: image)
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        maximumZoomScale = 6
        delegate = self
        addSubview(photo)
        photo.isAccessibilityElement = true
        photo.accessibilityLabel = "照片预览"
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != viewport, bounds.width > 0, bounds.height > 0,
              let size = photo.image?.size else { return }
        viewport = bounds.size
        zoomScale = 1
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        photo.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
        contentSize = photo.frame.size
        centerPhoto()
    }

    private func centerPhoto() {
        photo.accessibilityValue = "\(Int((zoomScale * 100).rounded()))%"
        let x = max(0, (bounds.width - photo.frame.width) / 2)
        let y = max(0, (bounds.height - photo.frame.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPhoto() }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1 {
            setZoomScale(1, animated: true)
        } else {
            let point = tap.location(in: photo)
            let size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                            width: size.width, height: size.height), animated: true)
        }
    }
}
