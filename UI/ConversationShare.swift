import SwiftUI
import Photos
import PDFKit

// Only visible text, the timestamp, and the chosen profile enter the export.
// Never serialize a SearchEntry, a conversation ID, or a request into the file.
struct ShareContent: Identifiable {
    let id = UUID()
    let title: String
    let answer: String
    let date: Date
    let profile: ProfileData

    init(_ item: SearchEntry, profile: ProfileData) {
        title = Self.clean(item.question.isEmpty ? "[图片提问]" : item.question)
        answer = Self.clean(item.answer ?? (item.example ? item.response : ""))
        date = item.date
        self.profile = ProfileData(name: Self.clean(profile.name), photo: profile.photo)
    }

    static func clean(_ source: String) -> String {
        let patterns = [
            #"(?is)-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----.*?(?:-----END (?:[A-Z0-9 ]+ )?PRIVATE KEY-----|\z)"#,
            #"(?i)(?:AIza|AQ\.|sk-|gh[pousr]_|github_pat_|ya29\.|bearer\s+)[a-z0-9._+/=-]{8,}"#,
            #"(?i)(?:x-goog-api-key|api[ _-]?key|api[ _-]?secret|api[ _-]?token|auth[ _-]?token|access[ _-]?token|refresh[ _-]?token|client[ _-]?secret|(?:internal[ _-]?)?(?:account|session|user|conversation|model|request)[ _-]?id|uid|密钥|(?:内部)?(?:账户|账号|用户)\s*(?:ID|编号))["'*\s]*(?:[:=：]|是|为|\s)["'*\s]*[^\s"'。，,;；&]+"#,
            #"(?i)[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}"#
        ]
        return patterns.reduce(Gemini.redactCredential(source)) {
            $0.replacingOccurrences(of: $1, with: "[已隐藏]", options: .regularExpression)
        }
    }
}

private struct ShareOrigins: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

extension View {
    func shareOrigin(_ id: UUID) -> some View {
        anchorPreference(key: ShareOrigins.self, value: .bounds) { [id: $0] }
    }

    func conversationShare(_ entry: Binding<SearchEntry?>, answerOnly: Bool = false) -> some View {
        modifier(ShareChoice(entry: entry, answerOnly: answerOnly))
    }
}

private struct ShareChoice: ViewModifier {
    @Binding var entry: SearchEntry?
    let answerOnly: Bool
    @State private var promptHeight: CGFloat = 108
    @State private var preview: ShareContent?
    @State private var plain: ShareContent?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(entry != nil)
            .overlayPreferenceValue(ShareOrigins.self) { origins in
                if let entry, let origin = origins[entry.id] {
                    GeometryReader { proxy in
                        let rect = proxy[origin]
                        let width = min(290, max(0, proxy.size.width - 16))
                        let x = min(max(8, rect.midX - width / 2), max(8, proxy.size.width - width - 8))
                        let below = rect.maxY + 8
                        let fits = below + promptHeight <= proxy.size.height - (answerOnly ? 100 : 16)
                        let y = fits ? below : max(8, rect.minY - promptHeight - 8)
                        ZStack(alignment: .topLeading) {
                            Color.clear.contentShape(Rectangle()).onTapGesture { self.entry = nil }
                            VStack(spacing: 14) {
                                Text("要创建Nexus分享卡片吗？").font(.system(size: 17, weight: .medium))
                                HStack(spacing: 10) {
                                    Button {
                                        plain = ShareContent(entry, profile: ProfileData())
                                        self.entry = nil
                                    } label: {
                                        Text("取消").frame(maxWidth: .infinity, minHeight: 40)
                                            .background(.background, in: Capsule()).contentShape(Rectangle())
                                    }.accessibilityIdentifier("plainShare")
                                    Button {
                                        preview = ShareContent(entry, profile: LocalProfile.shared.data)
                                        self.entry = nil
                                    } label: {
                                        Text("好").foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 40)
                                            .background(Palette.pink, in: Capsule()).contentShape(Rectangle())
                                    }.accessibilityIdentifier("makeCard")
                                }.font(.system(size: 15, weight: .medium)).buttonStyle(.plain)
                            }
                            .padding(12).padding(.top, 8).frame(maxWidth: 290)
                            .panel(26, interactive: false)
                            .accessibilityAction(.escape) { self.entry = nil }
                            .frame(width: width).fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { promptHeight = $0 }
                            .offset(x: x, y: y)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: entry?.id)
            .sheet(item: $plain) { item in
                NativeActivity(item: answerOnly ? item.answer : "问：\(item.title)\n\n答：\(item.answer)")
            }
            .sheet(item: $preview) { item in SharePreviewScreen(content: item) }
    }
}

private struct NativeActivity: UIViewControllerRepresentable {
    let item: Any
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [item], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct SaveFilePicker: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

private struct ConversationCard: View {
    let content: ShareContent
    private static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy.MM.dd H:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .trailing, spacing: 6) {
                ProfileAvatar(data: content.profile, size: 55)
                if !content.profile.name.isEmpty {
                    Text(verbatim: "分享来自@" + content.profile.name)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .trailing)
            .padding(.trailing, 28).padding(.top, 25).padding(.bottom, 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: content.title).font(.system(size: 28, weight: .medium))
                Text(Self.date.string(from: content.date))
                    .foregroundStyle(.secondary).padding(.top, 3)
                MarkdownAnswer(content.answer, size: 18, exporting: true)
                    .font(.system(size: 18, design: .rounded)).padding(.top, 16)
            }
            .padding(.horizontal, 29).padding(.vertical, 42)
            .frame(maxWidth: .infinity, minHeight: 826, alignment: .leading)
            .background(.black.opacity(0.03), in: .rect(cornerRadius: 30))
            .padding(.horizontal, 20)
            HStack(spacing: 9) {
                NexusSpark().frame(width: 28, height: 28)
                Text("Creating in the Nexus App")
                Spacer()
            }.padding(.leading, 36).frame(height: 65)
        }
        .font(.system(size: 20, design: .rounded))
        .foregroundStyle(.black)
        .frame(width: 768)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            RadialGradient(colors: [Color(red: 0.88, green: 1, blue: 1), .white],
                           center: UnitPoint(x: 0.24, y: 0.32), startRadius: 0, endRadius: 650)
        }
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
        .environment(\.layoutDirection, .leftToRight)
    }
}

private enum ExportFormat: String, CaseIterable { case image = "长图", pdf = "PDF" }

private struct CardFile {
    let url: URL
    let image: UIImage?
    let document: PDFDocument?

    @MainActor
    static func render(_ content: ShareContent, as format: ExportFormat, directory: URL) throws -> CardFile {
        let renderer = ImageRenderer(content: ConversationCard(content: content))
        renderer.proposedSize = ProposedViewSize(width: 768, height: nil)
        var dimensions = CGSize.zero
        renderer.render { size, _ in dimensions = size }
        guard dimensions.height > 0, dimensions.height.isFinite else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if format == .image {
            // Cap the bitmap allocation for exceptionally long replies. Never truncate the text.
            let scale = min(2, sqrt(12_000_000 / (768 * dimensions.height)), 16000 / dimensions.height)
            guard scale >= 1 else { throw CardError.tooLong }
            renderer.scale = scale
            renderer.isOpaque = true
            guard let image = renderer.uiImage, let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
            let url = directory.appending(path: "Nexus.png")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return CardFile(url: url, image: image, document: nil)
        }

        // Keep the card continuous. Scale only the page's coordinate system for very tall PDFs.
        let url = directory.appending(path: "Nexus.pdf")
        let ratio = min(1, 14000 / dimensions.height)
        var box = CGRect(x: 0, y: 0, width: dimensions.width * ratio, height: dimensions.height * ratio)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        pdf.beginPDFPage(nil)
        pdf.scaleBy(x: ratio, y: ratio)
        renderer.render(rasterizationScale: 2) { _, draw in draw(pdf) }
        pdf.endPDFPage()
        pdf.closePDF()
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        guard let document = PDFDocument(url: url), document.pageCount == 1 else { throw CocoaError(.fileWriteUnknown) }
        return CardFile(url: url, image: nil, document: document)
    }

    enum CardError: Error { case tooLong }
}

// Start long pages at reading width, with pinch zoom left to PDFKit.
private final class CardPDFView: PDFView {
    private var measuredWidth: CGFloat = 0
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, measuredWidth != bounds.width,
              let page = document?.page(at: 0) else { return }
        measuredWidth = bounds.width
        let pageWidth = page.bounds(for: .mediaBox).width
        guard pageWidth > 0 else { return }
        let fit = bounds.width / pageWidth
        minScaleFactor = fit * 0.5
        maxScaleFactor = fit * 6
        scaleFactor = fit
        goToFirstPage(nil)
    }
}

private struct PDFPreview: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = CardPDFView(frame: .zero)
        view.document = document
        view.displayMode = .singlePageContinuous
        view.autoScales = false
        view.displayDirection = .vertical
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct SharePreviewScreen: View {
    let content: ShareContent
    @Environment(\.dismiss) private var dismiss
    @State private var format: ExportFormat = .image
    @State private var file: CardFile?
    @State private var status: String?
    @State private var saving = false
    @State private var sharing = false
    @State private var filing = false
    @State private var directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("导出格式", selection: $format) {
                    ForEach(ExportFormat.allCases, id: \.self) { type in Text(type.rawValue).tag(type) }
                }.pickerStyle(.segmented).disabled(saving)
                if let file {
                    if let image = file.image {
                        ScrollView {
                            Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("长图预览")
                        }
                    } else if let document = file.document {
                        PDFPreview(document: document)
                    }
                    HStack {
                        if file.image != nil {
                            Button("存到相册") { savePhoto(file.url) }.actionGlass()
                        }
                        Button("存到文件") { filing = true }.actionGlass()
                        Button("分享") { sharing = true }.actionGlass()
                    }.disabled(saving)
                } else if status == nil {
                    Spacer()
                    ProgressView("正在生成卡片")
                    Spacer()
                }
                if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
            .navigationTitle("分享预览").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(saving).accessibilityIdentifier("closePreview")
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .sheet(isPresented: $sharing) { if let file { NativeActivity(item: file.url) } }
        .sheet(isPresented: $filing) { if let file { SaveFilePicker(file: file.url) } }
        .task(id: format) {
            file = nil
            status = nil
            await Task.yield()
            guard !Task.isCancelled else { return }
            do { file = try CardFile.render(content, as: format, directory: directory) }
            catch CardFile.CardError.tooLong { status = "内容过长，请切换至 PDF 保存完整回答。" }
            catch { status = "生成失败，请检查设备可用空间。" }
        }
        .onDisappear { if !sharing && !filing { try? FileManager.default.removeItem(at: directory) } }
    }

    private func savePhoto(_ url: URL) {
        saving = true
        Task {
            defer { saving = false }
            let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard permission == .authorized || permission == .limited else {
                status = "无法写入相册。可在设置中允许添加照片，或选择存到文件。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
                }
                status = "已存到相册"
            } catch { status = "保存失败，请检查相册权限和可用空间。" }
        }
    }
}
