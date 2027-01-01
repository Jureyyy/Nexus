import SwiftUI
import SafariServices
import WebKit

struct WebModeMenu: View {
    @ObservedObject var history: SearchHistory

    var body: some View {
        Menu {
            ForEach(WebMode.allCases, id: \.rawValue) { mode in
                Button { history.webMode = mode } label: {
                    if history.webMode == mode { Label(mode.label, systemImage: "checkmark") }
                    else { Text(mode.label) }
                }.accessibilityLabel(mode.label)
            }
        } label: {
            Image(systemName: "globe")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(history.webMode == .off ? Color.primary : Color.accentColor)
                .frame(width: 42, height: 42)
                .background(.primary.opacity(history.webMode == .off ? 0 : 0.09), in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    if history.webMode != .off {
                        Image(systemName: history.webMode == .active ? "magnifyingglass.circle.fill" : "a.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                            .font(.system(size: 15)).padding(1)
                    }
                }
        }
        .accessibilityLabel("联网搜索，" + history.webMode.label)
        .accessibilityIdentifier("webMode")
        .disabled(history.pending != nil)
    }
}

struct WebAnswer: View {
    @ObservedObject var history: SearchHistory
    let item: SearchEntry
    var size: CGFloat = 16
    @State private var destination: Page?
    private struct Page: Identifiable {
        let url: URL
        var id: URL { url }
    }
    private var pending: Bool { history.pending == item.id }
    private var info: SearchPresentation { history.webResults[item.id] ?? SearchPresentation() }

    private func open(_ url: URL) {
        guard GroundingStream.webURL(url.absoluteString) != nil else { return }
        destination = Page(url: url)
    }

    private var status: String {
        if info.confirmed { return "已收到 Google 搜索依据" }
        if !history.partial.isEmpty { return "正在接收回答，等待来源信息" }
        return history.pendingMode == .active ? "主动搜索 · 等待 Gemini 响应" : "自动搜索 · 等待 Gemini 响应"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if pending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !pending && item.answer != nil && !info.confirmed {
                Text("未收到 Google 搜索依据").font(.caption).foregroundStyle(.secondary)
            }
            if !pending || info.confirmed || history.pendingMode == .automatic {
                let value = pending ? history.partial : item.response
                if !value.isEmpty {
                    CitedText(text: value, size: size, info: info, open: open)
                }
            }
            ForEach(info.suggestions.indices, id: \.self) { index in
                SuggestionPanel(html: info.suggestions[index], open: open)
            }
            if !info.sources.isEmpty {
                Text("引用来源").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(info.sources) { source in
                    Button { open(source.url) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("[\(source.id)]").monospacedDigit()
                            Text(verbatim: source.title).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                        }.font(.subheadline).foregroundStyle(Color.accentColor)
                            .padding(.vertical, 5).contentShape(Rectangle())
                    }
                }
            } else if info.confirmed && !pending {
                Text("Google 未返回可打开的网页来源。").font(.caption).foregroundStyle(.secondary)
            }
            if !pending && item.answer != nil, let failure = item.failure {
                Text(failure).font(.caption).foregroundStyle(.secondary)
            }
            if !pending && (item.failure != nil || item.answer == nil) {
                Button("重新搜索") { history.ask(item) }
                    .disabled(history.pending != nil).buttonStyle(.bordered)
                Button("切回普通对话并重试") { history.ordinaryRetry(item) }
                    .disabled(history.pending != nil).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ordinaryRetry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fullScreenCover(item: $destination) { page in
            Browser(url: page.url).ignoresSafeArea()
        }
    }
}

private struct Browser: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        var done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { done() }
    }
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct CitedText: UIViewRepresentable {
    let text: String
    let size: CGFloat
    let info: SearchPresentation
    let open: (URL) -> Void

    final class Coordinator: NSObject, UITextViewDelegate {
        let open: (URL) -> Void
        init(_ open: @escaping (URL) -> Void) { self.open = open }
        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                      interaction: UITextItemInteraction) -> Bool {
            if interaction == .invokeDefaultAction { open(URL) }
            return false
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(open) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let output = NSMutableAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.label, .paragraphStyle: paragraph
        ])
        let bytes = Array(text.utf8)
        for ref in info.citations.reversed() where ref.end <= bytes.count {
            guard let before = String(bytes: bytes.prefix(ref.end), encoding: .utf8) else { continue }
            for id in ref.sources.reversed() {
                guard let source = info.sources.first(where: { $0.id == id }) else { continue }
                output.insert(NSAttributedString(string: " [\(id)]", attributes: [
                    .link: source.url, .font: UIFont.systemFont(ofSize: size * 0.8), .baselineOffset: 2
                ]), at: before.utf16.count)
            }
        }
        if !view.attributedText.isEqual(to: output) { view.attributedText = output }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

private struct SuggestionPanel: View {
    let html: String
    let open: (URL) -> Void
    @State private var height: CGFloat = 88
    var body: some View {
        SuggestionHTML(html: html, height: $height, open: open)
            .frame(maxWidth: .infinity).frame(height: height)
    }
}

/// Preserve Google's HTML and CSS. No scripts, persistent WebKit data or click tracking.
private struct SuggestionHTML: UIViewRepresentable {
    let html: String
    @Binding var height: CGFloat
    let open: (URL) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate {
        var source = ""
        let open: (URL) -> Void
        var observation: NSKeyValueObservation?
        init(_ open: @escaping (URL) -> Void) { self.open = open }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                decisionHandler(.cancel)
                open(url)
            } else {
                decisionHandler(action.request.url?.scheme == "about" ? .allow : .cancel)
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(open) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.alwaysBounceVertical = false
        context.coordinator.observation = web.scrollView.observe(\.contentSize, options: [.new]) { _, change in
            guard let next = change.newValue?.height, next > 0 else { return }
            DispatchQueue.main.async { if next > height { height = ceil(next) } }
        }
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {
        guard context.coordinator.source != html else { return }
        context.coordinator.source = html
        web.loadHTMLString("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" + html, baseURL: nil)
    }
}
