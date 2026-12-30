import SwiftUI

struct ChatView: View {
    @AppStorage("draft") private var draft = ""
    @AppStorage("lastQuestion") private var question = ""
    @FocusState private var editing: Bool
    @State private var unavailable = false
    @State private var copied = false
    private let answer = "Nexus AI是由岛屿工作室所设计的为Nexus UI打造的智能体。你可以使用此AI进行问答、图片编辑、识图以及转录等智能体验。"
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 10) {
            ScrollView {
                if !question.isEmpty {
                    VStack(alignment: .leading, spacing: 22) {
                        Text(question).frame(maxWidth: .infinity, alignment: .trailing)
                        HStack(alignment: .top, spacing: 8) {
                            Image("Answer").accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(answer).textSelection(.enabled)
                                HStack(spacing: 0) {
                                    Button { draft = question; editing = true } label: { Glyph("Retry").frame(width: 34,height: 38) }.accessibilityLabel("重新编辑")
                                    Button {
                                        UIPasteboard.general.string = answer
                                        copied = true
                                    } label: { Glyph("Copy").frame(width: 34,height: 38) }.accessibilityLabel("复制")
                                    ShareLink(item: answer) { Glyph("Share").frame(width: 34,height: 38) }.accessibilityLabel("分享")
                                }.padding(.leading,-8).opacity(0.55)
                                Text(copied ? "已复制" : "本地示例 · 在线服务尚未配置").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(.leading,12).padding(.trailing,22).padding(.top,10)
                }
            }.scrollDismissesKeyboard(.interactively)
                .contentShape(Rectangle()).onTapGesture { editing = false }
            HStack(spacing: 5) {
                TextField("Ask Nexus for help.", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($editing).padding(.leading,18)
                    .accessibilityIdentifier("draft")
                Glyph("Add").frame(width: 42,height: 42).background(.primary.opacity(0.11),in: Circle())
                    .accessibilityLabel("附件，暂未开放")
                if !trimmed.isEmpty {
                    Button {
                        guard ["什么是Nexus AI？","什么是Nexus AI?","什么是Nexus AI"].contains(trimmed) else {
                            unavailable = true
                            return
                        }
                        question = trimmed
                        copied = false
                        draft = ""
                        editing = false
                    } label: {
                        Image("Send").rotationEffect(.degrees(180)).frame(width: 42,height: 42).background(Palette.pink,in: Circle())
                    }.accessibilityLabel("发送")
                }
            }.padding(10).panel(32)
        }
        .font(.system(size: 16,design: .rounded))
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if ProcessInfo.processInfo.environment["NEXUS_POPUP"] == "typing" { editing = true }
        }
        #endif
        .alert("在线服务尚未配置", isPresented: $unavailable) {
            Button("好") {}
        } message: { Text("内容已留在本机。可输入“什么是Nexus AI？”查看本地示例。") }
    }
}
