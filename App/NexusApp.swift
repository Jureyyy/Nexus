import SwiftUI

@main
struct NexusApp: App {
    var body: some Scene {
        WindowGroup { NexusRoot() }
    }
}

enum Mode: String { case search, review, record, recycle }
enum Popup { case mode, model }

private struct ModelAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

struct NexusRoot: View {
    @State private var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .search
    @State private var profile = false
    @State private var showTip = !UserDefaults.standard.bool(forKey: "modeTipShown")
        && UserDefaults.standard.object(forKey: "mode") == nil
        && !FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.appending(path: "SearchHistory").path)
    @State private var popup: Popup?
    @StateObject private var history = SearchHistory()
    @StateObject private var audio = AudioStore()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    private var searching: Bool { mode == .search }
    @State private var cloudConsent = false
    private var cloudName: String { Gemini.configured ? "Gemini Helium" : "Nexus mini" }
    private var modelName: String { history.local ? LocalAI.label : cloudName }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {

                VStack(spacing: 17) {
                    if popup == .mode {
                        Color.clear.frame(height: 48).accessibilityHidden(true)
                    } else {
                        header.transition(.identity).zIndex(2)
                    }
                    if searching {
                        ChatView(history: history, bottomInset: proxy.safeAreaInsets.bottom > 50 ? 10 : 20)
                            .id(history.activeSession)
                    } else {
                        ReviewView(mode: $mode, audio: audio, history: history)
                    }
                }
                if showTip && searching && popup == nil && !profile {
                    SwitchTip { showTip = false }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 61)
                        .transition(.scale(scale: 0.92, anchor: .topLeading).combined(with: .opacity))
                        .onAppear { UserDefaults.standard.set(true, forKey: "modeTipShown") }
                }
                if let popup {
                    Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { self.popup = nil }
                    if popup == .mode {
                        picker.frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.scale(scale: 0.6, anchor: .topLeading).combined(with: .opacity))
                    }
                }
            }
            .overlayPreferenceValue(ModelAnchor.self) { anchor in
                if popup == .model, let anchor {
                    GeometryReader { bounds in
                        let label = bounds[anchor]
                        let x = min(max(0, label.midX - 99.5), max(0, bounds.size.width - 199))
                        models.transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
                            .offset(x: x, y: label.maxY + 2)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, max(8, 69 - proxy.safeAreaInsets.top))
            .padding(.bottom, searching && proxy.safeAreaInsets.bottom > 50 ? 0 : -proxy.safeAreaInsets.bottom)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showTip)
            .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: popup)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: mode)
        }
        .background { backdrop.ignoresSafeArea() }
        .fontDesign(.rounded)
        .onAppear {
            if audio.active && searching { mode = .record }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            switch ProcessInfo.processInfo.environment["NEXUS_POPUP"] {
            case "model": popup = .model
            case "mode": popup = .mode
            default: break
            }
        }
        #endif
        .sheet(isPresented: $profile) { ProfileView() }
        .buttonStyle(.plain)
        .onChange(of: history.openChat) { _, open in
            if open { mode = .search; history.openChat = false }
        }
        .alert("切换到 Gemini？", isPresented: $cloudConsent) {
            Button("允许并切换") { history.chooseLocal(false) }
            Button("取消", role: .cancel) {}
        } message: { Text("发送或重试时，当前问题、所选照片和本对话的相关历史文字（含本机模型回复）会提交给 Google。") }
        .onChange(of: popup) { _, _ in showTip = false }
        .onChange(of: profile) { _, _ in showTip = false }
        .onChange(of: history.pending) { _, _ in showTip = false }
        .onChange(of: history.chat.first?.id) { _, _ in showTip = false }
        .onChange(of: phase) { _, next in
            if next == .background { showTip = false; history.checkpoint(); audio.suspend() }
        }
        .onChange(of: mode) { _, next in
            UserDefaults.standard.set(next.rawValue, forKey: "mode")
            if next == .search { audio.suspend() }
            else if next != .record { audio.stopPlayback() }
        }
        .alert("记录", isPresented: Binding(get: { audio.notice != nil }, set: { if !$0 { audio.notice = nil } })) {
            Button("好") { audio.notice = nil }
        } message: { Text(audio.notice ?? "") }
        .alert("回顾", isPresented: Binding(get: { history.error != nil }, set: { if !$0 { history.error = nil } })) {
            Button("好") { history.error = nil }
        } message: { Text(history.error ?? "") }
    }

    @ViewBuilder private var backdrop: some View {
        if !searching {
            RadialGradient(colors: [scheme == .dark ? Color.cyan.opacity(0.15) : Color(red: 0.87, green: 1, blue: 1),
                                    Color(uiColor: .systemBackground)], center: UnitPoint(x: 0.65,y: 0.2), startRadius: 0, endRadius: 600)
                .background(Color(uiColor: .systemBackground))
        } else {
            (scheme == .dark ? Color(white: 0.07) : Color(white: 245/255))
        }
    }

    private var header: some View {
        HStack {
            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                popup = .mode
            } label: {
                Image(searching ? "StarWhite" : "StarBlack").frame(width: 48,height: 48)
                    .background(searching ? Palette.pink : Palette.blue, in: Circle())
                    .circleGlass()
            }.accessibilityLabel("切换模式")
            if searching {
                Button { popup = .model } label: {
                    HStack(spacing: 6) {
                        Text(modelName).lineLimit(1).minimumScaleFactor(0.72)
                        Glyph("Chevron").rotationEffect(.degrees(popup == .model ? 0 : 180))
                    }.frame(minHeight: 44)
                }
                .anchorPreference(key: ModelAnchor.self, value: .bounds) { $0 }
                .padding(.leading, 16).accessibilityLabel("模型 " + modelName).accessibilityIdentifier("modelButton")
            } else { Spacer(); Text(mode == .review ? "回顾" : mode == .record ? "记录" : "回收") }
            Spacer()
            if searching {
                Button { history.startConversation() } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: 21))
                        .offset(y: -1.5)
                        .frame(width: 48,height: 48).panel(24)
                }
                .disabled(history.pending != nil)
                .accessibilityLabel("新建对话").accessibilityIdentifier("newChat")
            }
            Button { profile = true } label: {
                Glyph("Account").frame(width: 48,height: 48).panel(24).contentShape(.interaction, Rectangle())
            }.accessibilityLabel("个人").accessibilityIdentifier("profile")
        }.font(.system(size: 20, design: .rounded))
    }

    private var picker: some View {
        HStack(spacing: 11) {
            ForEach([Mode.search, .review], id: \.self) { option in
                let target = (option == .search) == searching
                Button {
                    mode = option
                    popup = nil
                } label: {
                    VStack(spacing: 16) {
                        Text(option == .search ? "Nexus\nSearch" : "Nexus AI")
                            .multilineTextAlignment(.center).font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(target && searching ? Color.white : Color.black)
                            .frame(maxWidth: .infinity).frame(height: 110)
                            .background {
                                if target { (searching ? Palette.pink : Palette.blue) }
                                else { Color(white: 0.88) }
                            }.clipShape(.rect(cornerRadius: 15))
                        if target {
                            Image(searching ? "PinkCircle" : "BlueCircle").overlay { Image(searching ? "WhiteCheck" : "BlackCheck") }
                        } else { Image("Ring") }
                    }
                }
                .accessibilityIdentifier(option == .search ? "showSearch" : "showAI")
            }
        }.padding(11).padding(.bottom,5).frame(maxWidth: 321).panel(25)
    }

    private var models: some View {
        ModelMenu(names: history.recording ? [LocalAI.label] : [cloudName, LocalAI.label], selected: modelName) { name in
            popup = nil
            if name == LocalAI.label {
                if let reason = LocalAI.reason { history.error = reason }
                else { history.chooseLocal(true) }
            } else if history.local && Gemini.configured { cloudConsent = true }
        }.disabled(history.pending != nil)
    }
}

private struct ModelMenu: View {
    let names: [String]
    let selected: String
    let select: (String) -> Void
    private let rowHeight: CGFloat = 34

    var body: some View {
        VStack(spacing: 0) {
            ForEach(names, id: \.self) { name in
                Button { select(name) } label: {
                    HStack(spacing: 12) {
                        Glyph("Check").frame(width: 13).opacity(selected == name ? 1 : 0)
                        Text(name).lineLimit(1).minimumScaleFactor(0.78)
                        Spacer(minLength: 0)
                    }.frame(height: rowHeight).contentShape(Rectangle())
                }.accessibilityIdentifier("select-" + name)
            }
            Button {} label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus").frame(width: 13)
                    Text("加入其他模型")
                    Spacer(minLength: 0)
                }.font(.system(size: 14)).frame(height: rowHeight)
            }.disabled(true).foregroundStyle(.secondary).accessibilityIdentifier("addModel")
        }
        .font(.system(size: 16,design: .rounded))
        .padding(.horizontal,24).padding(.vertical,10).frame(width: 199).panel(25)
    }
}

private struct ProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var usage = ModelUsage.shared
    private var models: [String] { Set(usage.models.keys).union([Gemini.model]).sorted() }
    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
    private let fill = Color(uiColor: .secondarySystemBackground)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if editing {
                    Button { editing = false } label: { DetailIcon(symbol: "chevron.left") }
                        .accessibilityLabel("返回")
                }
                Spacer()
                Button { dismiss() } label: { DetailIcon(symbol: "xmark") }
                    .accessibilityLabel("关闭").accessibilityIdentifier("closeProfile")
            }
            .overlay { Text(editing ? "Nexus Account" : "个人").allowsHitTesting(false) }
            .buttonStyle(.plain).padding(.horizontal, 20).padding(.top, 24).zIndex(1)
            ScrollView {
                Group {
                    if editing {
                        ProfileEditor { editing = false }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else { profileContent }
                }.padding(.top, 56)
            }
            .id(editing)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, 40, for: .scrollContent)
            .fadingTop()
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .font(.system(size: 20, design: .rounded))
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: editing)
        .presentationCornerRadius(48).presentationDragIndicator(.visible)
    }

    private var profileContent: some View {
        VStack(spacing: 0) {
                heading("Nexus Account")
                ProfileRow { editing = true }
                heading("API").padding(.top, 36)
                VStack(spacing: 8) {
                    ForEach(models, id: \.self) { model in
                        UsageCard(name: model == Gemini.model ? "Gemini Helium" : model,
                                  totals: usage.models[model] ?? .init())
                            .background(fill, in: shape)
                    }
                    Button {} label: {
                        Label("加入其他模型", systemImage: "plus").font(.system(size: 17))
                            .frame(maxWidth: .infinity).frame(height: 83).background(fill, in: shape)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(true)
                }.padding(.horizontal, 13)
                heading("关于").padding(.top, 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nexus Test").font(.system(size: 23, design: .rounded))
                    Text("更新日期:2027/1/1").font(.system(size: 16))
                }.foregroundStyle(.white).padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: 97, alignment: .leading)
                    .background(Palette.pink, in: shape).padding(.horizontal, 24)
                heading("制作").padding(.top, 36)
                Text("本应用由OpenAI Codex辅助开发\nFigma制作原创设计")
                    .font(.system(size: 16)).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 76).background(fill, in: shape)
                    .padding(.horizontal, 24)
                Text("FOR COMET ONLY USE").font(.system(size: 16, weight: .light, design: .serif))
                    .padding(.top, 18).padding(.bottom, 20)
        }
    }

    private func heading(_ name: String) -> some View {
        Text(name).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28).padding(.bottom, 16)
    }
}

private struct UsageCard: View {
    let name: String
    let totals: ModelUsage.Totals
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.system(size: 24, weight: .bold, design: .rounded)).padding(.bottom, 9)
            row("输入Tokens", totals.input)
            row("输出Tokens", totals.output)
            row("总请求", totals.requests)
            if totals.reported < totals.requests {
                Text("部分请求尚未返回完整用量，仅累计已收到的 Tokens。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.leading, 28).padding(.trailing, 22).padding(.top, 22).padding(.bottom, 16)
    }

    private func row(_ label: String, _ value: Int) -> some View {
        HStack {
            Text(label).font(.system(size: 16))
            Spacer()
            Text(String(value)).font(.system(size: 18, design: .rounded))
                .monospacedDigit().contentTransition(.numericText())
        }.frame(minHeight: 39)
    }
}
