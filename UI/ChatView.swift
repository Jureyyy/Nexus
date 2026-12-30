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

    var body: some View {
        VStack(spacing: 10) {
            ScrollView {
                if let item = latest {
                    VStack(alignment: .leading, spacing: 22) {
                        if item.hasPhoto {
                            LocalPhoto(url: history.photo(item)).scaledToFit().frame(maxHeight: 210)
                                .clipShape(.rect(cornerRadius: 20)).frame(maxWidth: .infinity,alignment: .trailing)
                        }
                        if !item.question.isEmpty {
                            Text(item.question).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        HStack(alignment: .top, spacing: 8) {
                            Image("Answer").accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 8) {
                                if history.pending == item.id {
                                    HStack {
                                        ProgressView("Gemini 正在回答")
                                        Button("停止") { history.cancel() }
                                    }
                                } else {
                                    Text(item.response).textSelection(.enabled)
                                }
                                if item.example || item.answer != nil {
                                    HStack(spacing: 0) {
                                        Button { draft = item.question; editing = true } label: { Glyph("Retry").frame(width: 34,height: 38) }.accessibilityLabel("重新编辑")
                                        Button {
                                            UIPasteboard.general.string = item.response
                                            copied = true
                                        } label: { Glyph("Copy").frame(width: 34,height: 38) }.accessibilityLabel("复制")
                                        ShareLink(item: item.response) { Glyph("Share").frame(width: 34,height: 38) }.accessibilityLabel("分享")
                                    }.padding(.leading,-8).opacity(0.55)
                                    Text(copied ? "已复制" : item.example ? "本地示例" : "Gemini").font(.caption).foregroundStyle(.secondary)
                                } else if item.provider != nil && history.pending == nil && Gemini.configured {
                                    Button("重试") { history.ask(item) }.buttonStyle(.bordered)
                                }
                            }
                        }
                    }.padding(.leading,12).padding(.trailing,22).padding(.top,10)
                }
            }.scrollDismissesKeyboard(.interactively)
                .contentShape(Rectangle()).onTapGesture { editing = false }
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
            if Gemini.configured && history.attachment == nil {
                Text("发送后由 Google Gemini 处理本次问题").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                TextField("Ask Nexus for help.", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($editing).padding(.leading,18)
                    .accessibilityIdentifier("draft")
                PhotosPicker(selection: $selected, matching: .images) {
                    Glyph("Add").frame(width: 42,height: 42).background(.primary.opacity(0.11),in: Circle())
                }.accessibilityLabel("选择照片").accessibilityIdentifier("addPhoto").disabled(loading)
                if !trimmed.isEmpty || history.attachment != nil {
                    Button {
                        guard history.submit(trimmed) != nil else { return }
                        copied = false
                        draft = ""
                        editing = false
                    } label: {
                        Image("Send").rotationEffect(.degrees(180)).frame(width: 42,height: 42).background(Palette.pink,in: Circle())
                    }.accessibilityLabel("发送").disabled(loading || history.pending != nil)
                }
            }.padding(10).panel(32)
        }
        .font(.system(size: 16,design: .rounded))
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
