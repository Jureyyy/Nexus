import SwiftUI

@main
struct NexusApp: App {
    var body: some Scene {
        WindowGroup { NexusRoot() }
    }
}

enum Mode: String { case search, review, record }
enum Popup { case mode, model }

struct NexusRoot: View {
    @State private var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .search
    @AppStorage("model") var model = "Nexus mini"
    @State private var popup: Popup?
    @StateObject private var history = SearchHistory()
    @StateObject private var audio = AudioStore()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    private var searching: Bool { mode == .search }
    private var modelName: String { Gemini.configured ? "Gemini Helium" : model }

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
                        ChatView(history: history)
                    } else {
                        ReviewView(mode: $mode, audio: audio, history: history)
                    }
                }
                if let popup {
                    Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { self.popup = nil }
                    if popup == .mode {
                        picker.frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.scale(scale: 0.6, anchor: .topLeading).combined(with: .opacity))
                    } else {
                        models.padding(.top, 48).transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, max(8, 69 - proxy.safeAreaInsets.top))
            .padding(.bottom, searching ? (proxy.safeAreaInsets.bottom > 50 ? 10 : 20 - proxy.safeAreaInsets.bottom) : -proxy.safeAreaInsets.bottom)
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
        .buttonStyle(.plain)
        .onChange(of: phase) { _, next in
            if next == .background { audio.suspend() }
        }
        .onChange(of: mode) { _, next in
            UserDefaults.standard.set(next.rawValue, forKey: "mode")
            if next == .search { audio.suspend() }
            else if next == .review { audio.stopPlayback() }
        }
        .alert("记录", isPresented: Binding(get: { audio.notice != nil }, set: { if !$0 { audio.notice = nil } })) {
            Button("好") { audio.notice = nil }
        } message: { Text(audio.notice ?? "") }
        .alert("回顾", isPresented: Binding(get: { history.error != nil }, set: { if !$0 { history.error = nil } })) {
            Button("好") { history.error = nil }
        } message: { Text(history.error ?? "") }
    }

    @ViewBuilder private var backdrop: some View {
        if mode == .record {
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
                    .shadow(color: .black.opacity(0.1), radius: 16, y: 3)
            }.accessibilityLabel("切换模式")
            Spacer()
            if searching {
                Button { popup = .model } label: {
                    HStack(spacing: 6) {
                        Text(modelName).lineLimit(1).minimumScaleFactor(0.72)
                        Glyph("Chevron").rotationEffect(.degrees(popup == .model ? 0 : 180))
                    }.frame(minHeight: 44)
                }.accessibilityLabel("模型 " + modelName).accessibilityIdentifier("modelButton")
            } else { Text(mode == .review ? "Review" : "记录") }
            Spacer()
            Glyph("Account").frame(width: 48,height: 48).panel(24).accessibilityLabel("账户，暂未开放")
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
        VStack(spacing: 0) {
            ForEach(Gemini.configured ? ["Gemini Helium"] : ["Nexus mini", "Nexus", "Nexus Pro", "Experimental"], id: \.self) { name in
                Button {
                    if !Gemini.configured { model = name }
                    popup = nil
                } label: {
                    HStack(spacing: 4) {
                        if modelName == name { Glyph("Check").padding(.trailing, 8) }
                        if name == "Nexus Pro" { Text("Nexus") }
                        Text(name == "Nexus Pro" ? "Pro" : name)
                            .foregroundStyle(name == "Experimental" || name == "Nexus Pro" ? AnyShapeStyle(Palette.pink) : AnyShapeStyle(.primary))
                        Spacer(minLength: 0)
                        if name == "Nexus Pro" || name == "Experimental" {
                            Text("Pro").font(.system(size: 14,weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 38,height: 20).background(Palette.pink, in: Capsule())
                        }
                    }.frame(height: 34).contentShape(Rectangle()).lineLimit(1).minimumScaleFactor(0.78)
                }
                .accessibilityIdentifier("select-" + name)
            }
        }.font(.system(size: 16,design: .rounded)).padding(.horizontal,24).padding(.vertical,9).frame(width: 199).panel(25)
    }
}
