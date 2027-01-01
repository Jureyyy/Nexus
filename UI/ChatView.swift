import SwiftUI
import PhotosUI

struct ChatView: View {
    @ObservedObject var history: SearchHistory
    @AppStorage("draft") private var draft = ""
    @FocusState private var editing: Bool
    @State private var copied = false
    @State private var selected: PhotosPickerItem?
    @State private var loading = false
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var latest: SearchEntry? {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["NEXUS_POPUP"] == "answer" {
            return SearchEntry(id: UUID(),date: .now,question: "什么是Nexus AI？",hasPhoto: false)
        }
        #endif
        return history.entries.first
    }

    var bottomInset: CGFloat
    @State private var detail: SearchEntry?
    @State private var composerHeight: CGFloat = 63

    private var composer: some View {
        VStack(spacing: 10) {
            if loading { ProgressView("正在读取照片") }
            if let data = history.attachment, let image = UIImage(data: data) {
                HStack {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 74,height: 74).clipShape(.rect(cornerRadius: 16))
                    Text(Gemini.configured ? "发送时交给 Gemini 处理" : "仅保存在本机").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { history.attachment = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 44,height: 44)
                    }.accessibilityLabel("移除照片")
                }.padding(.horizontal,10)
            }
            if Gemini.configured && history.attachment == nil && latest == nil {
                Text("发送后由 Google Gemini 处理本次问题").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                TextField("Ask Nexus for help.", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($editing).padding(.leading,18)
                    .accessibilityIdentifier("draft")
                PhotosPicker(selection: $selected, matching: .images) {
                    Glyph("Add").frame(width: 42,height: 42).background(.primary.opacity(0.11),in: Circle())
                }.accessibilityLabel("选择照片").accessibilityIdentifier("addPhoto").disabled(loading)
                if history.pending != nil {
                    Button { history.cancel() } label: {
                        Image(systemName: "stop.fill").frame(width: 42,height: 42).background(.primary.opacity(0.11),in: Circle())
                    }.accessibilityLabel("停止")
                } else if !trimmed.isEmpty || history.attachment != nil {
                    Button {
                        guard history.submit(trimmed) != nil else { return }
                        copied = false
                        draft = ""
                        editing = false
                    } label: {
                        Image("Send").rotationEffect(.degrees(180)).frame(width: 42,height: 42).background(Palette.pink,in: Circle())
                    }.accessibilityLabel("发送").disabled(loading || history.pending != nil)
                }
            }.padding(10).frame(minHeight: 63).panel(32)
        }
    }

    private func reply(_ item: SearchEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image("Answer").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                if history.pending == item.id {
                    StreamingAnswer(text: history.partial)
                } else {
                    MarkdownAnswer(item.response)
                }
                if history.pending == nil, let failure = item.failure, item.answer != nil {
                    Text(failure).font(.caption).foregroundStyle(.secondary)
                }
                if history.pending == nil && (item.example || item.answer != nil) {
                    HStack(spacing: 0) {
                        Button { draft = item.question; editing = true } label: { Glyph("Retry").frame(width: 34,height: 38) }.accessibilityLabel("重新编辑")
                        Button {
                            UIPasteboard.general.string = item.response
                            copied = true
                        } label: { Glyph("Copy").frame(width: 34,height: 38) }.accessibilityLabel("复制")
                        ShareLink(item: item.response) { Glyph("Share").frame(width: 34,height: 38) }.accessibilityLabel("分享")
                        Spacer(minLength: 0)
                        Text(copied ? "已复制" : item.example ? "本地示例" : "Gemini").font(.caption)
                    }.padding(.leading,-8).opacity(0.43)
                }
                if item.provider != nil && (item.failure != nil || item.answer == nil) && history.pending == nil && Gemini.configured {
                    Button("重试") { history.ask(item) }.buttonStyle(.bordered)
                }
            }
        }
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 38).id("start")
                    if let item = latest {
                        VStack(alignment: .leading, spacing: 16) {
                            if item.hasPhoto {
                                Button { detail = item } label: {
                                    LocalPhoto(url: history.photo(item)).scaledToFill()
                                        .frame(width: 105.5, height: 140.67)
                                        .clipShape(.rect(cornerRadius: 15))
                                }.accessibilityLabel("查看图文详情")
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
                }
                .padding(.bottom, composerHeight + bottomInset + 18)
            }.scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
                .fadingTop()
                .onChange(of: history.entries.first?.id) { _, _ in reader.scrollTo("start", anchor: .top) }
                .contentShape(Rectangle()).onTapGesture { editing = false }
                .overlay(alignment: .bottom) {
                    composer
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                        .padding(.bottom, bottomInset)
                }
        }
        .font(.system(size: 16,design: .rounded))
        .sheet(item: $detail) { SearchDetails(history: history, item: $0) }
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
            if ProcessInfo.processInfo.environment["NEXUS_POPUP"] == "typing" { editing = true }
        }
        #endif
    }
}

struct StreamingAnswer: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if text.isEmpty {
            TimelineView(.animation(minimumInterval: 0.12, paused: reduceMotion)) { clock in
                let step = reduceMotion ? 0 : Int(clock.date.timeIntervalSinceReferenceDate * 4) % 3
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().frame(width: 6, height: 6)
                            .scaleEffect(step == i ? 1 : 0.65)
                            .opacity(step == i ? 1 : 0.32)
                    }
                }.frame(height: 24)
            }.accessibilityElement(children: .ignore).accessibilityLabel("正在回答")
        } else {
            MarkdownAnswer(text)
        }
    }
}
