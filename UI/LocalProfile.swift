import SwiftUI
import PhotosUI

struct ProfileData: Codable {
    var name = ""
    var photo: Data?
    var configured: Bool { !name.isEmpty || photo != nil }
    var avatar: UIImage? { photo.flatMap { UIImage(data: $0) } }
}

@MainActor
final class LocalProfile: ObservableObject {
    static let shared = LocalProfile()
    @Published private(set) var data: ProfileData
    private let folder = URL.applicationSupportDirectory.appending(path: "LocalProfile", directoryHint: .isDirectory)

    private init() {
        let file = folder.appending(path: "profile.json")
        data = (try? JSONDecoder().decode(ProfileData.self, from: Data(contentsOf: file))) ?? ProfileData()
    }

    func save(_ value: ProfileData) throws {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        var updated = value
        updated.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "@")))
        try JSONEncoder().encode(updated).write(to: directory.appending(path: "profile.json"),
                                               options: [.atomic, .completeFileProtection])
        data = updated
    }
}

struct ProfileAvatar: View {
    let data: ProfileData
    let size: CGFloat
    var body: some View {
        Group {
            if let photo = data.avatar {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle").resizable().scaledToFit()
                    .foregroundStyle(.secondary).padding(size * 0.22)
                    .background(Color(uiColor: .secondarySystemBackground))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: min(21, size * 0.29)))
        .contentShape(Rectangle())
    }
}

struct ProfileRow: View {
    @ObservedObject private var profile = LocalProfile.shared
    let edit: () -> Void
    var body: some View {
        Button(action: edit) {
            if profile.data.configured {
                HStack(spacing: 20) {
                    ProfileAvatar(data: profile.data, size: 66)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(verbatim: profile.data.name.isEmpty ? "设置用户名" : "@" + profile.data.name)
                                .font(.system(size: 22, weight: .medium, design: .rounded)).lineLimit(1)
                            Image(systemName: "pencil").font(.system(size: 16)).foregroundStyle(.secondary)
                        }
                        Text("账号信息只在本地储存，可能会丢失。").font(.system(size: 14)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            } else {
                Text("设置").font(.system(size: 15)).frame(maxWidth: .infinity, minHeight: 55)
                    .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 24))
                    .contentShape(Rectangle())
            }
        }.buttonStyle(.plain).padding(.horizontal, 24).accessibilityIdentifier("editProfile")
    }
}

struct ProfileEditor: View {
    let back: () -> Void
    @State private var draft = LocalProfile.shared.data
    @State private var selection: PhotosPickerItem?
    @State private var loading = false
    @FocusState private var editing: Bool
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 34) {
                Text("头像").foregroundStyle(.tertiary)
                PhotosPicker(selection: $selection, matching: .images) {
                    ProfileAvatar(data: draft, size: 178)
                        .overlay { if loading { ProgressView() } }
                }.buttonStyle(.plain).accessibilityLabel("选择头像")
                    .contextMenu {
                        if draft.photo != nil {
                            Button("移除头像", role: .destructive) { draft.photo = nil; selection = nil }
                        }
                    }
            }.padding(.top, 64)
            HStack(alignment: .bottom, spacing: 16) {
                TextField("", text: $draft.name)
                    .accessibilityLabel("用户名").accessibilityIdentifier("profileName")
                    .focused($editing).onSubmit { editing = false }
                    .multilineTextAlignment(.center).autocorrectionDisabled()
                    .textInputAutocapitalization(.never).submitLabel(.done)
                    .padding(.bottom, 6).overlay(alignment: .bottom) { Rectangle().fill(.secondary).frame(height: 1) }
                Text("用户名").foregroundStyle(.tertiary).fixedSize()
            }.frame(maxWidth: 324).padding(.horizontal, 24).padding(.top, 52)
            Button {
                do { try LocalProfile.shared.save(draft); back() }
                catch { message = "保存失败，请检查本机可用空间。" }
            } label: {
                Image(systemName: "checkmark").font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white).frame(width: 77, height: 77)
                    .background(Palette.pink, in: Circle()).circleGlass().contentShape(Circle())
            }.buttonStyle(.plain).disabled(loading).padding(.top, 90)
                .accessibilityLabel("保存档案").accessibilityIdentifier("saveProfile")
        }
        .font(.system(size: 39, design: .rounded))
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .task(id: selection) {
            guard let selection else { loading = false; return }
            loading = true
            defer { if !Task.isCancelled { loading = false } }
            do {
                guard let raw = try await selection.loadTransferable(type: Data.self),
                      let jpeg = await Task.detached(priority: .userInitiated, operation: {
                          SearchHistory.resized(raw, limit: 640)
                      }).value else { throw CocoaError(.fileReadCorruptFile) }
                if !Task.isCancelled { draft.photo = jpeg }
            } catch {
                if !Task.isCancelled { message = "无法读取头像，请重新选择。"; self.selection = nil }
            }
        }
        .alert("个人", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }
}

struct NexusSpark: View {
    var body: some View {
        Canvas { context, size in
            let r = size.width / 2
            var path = Path()
            for i in 0..<8 {
                let angle = Double(i) * .pi / 4
                let length = i.isMultiple(of: 2) ? r : r * 0.36
                let point = CGPoint(x: r + length * cos(angle), y: r + length * sin(angle))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            context.fill(path, with: .style(Palette.pink))
            context.draw(Image(systemName: "sparkle").renderingMode(.template),
                         in: CGRect(x: r * 0.77, y: r * 0.7, width: r * 0.52, height: r * 0.52))
        }.foregroundStyle(.white).accessibilityHidden(true)
    }
}

struct WelcomePrompt: View {
    @ObservedObject private var profile = LocalProfile.shared
    var body: some View {
        VStack(spacing: 22) {
            NexusSpark().frame(width: 45, height: 45)
            VStack(spacing: 0) {
                if !profile.data.name.isEmpty { Text(verbatim: profile.data.name).lineLimit(1) }
                Text("想了解些什么？").accessibilityIdentifier("welcomePrompt")
            }.font(.system(size: 18, design: .rounded))
        }.padding(.horizontal, 24).allowsHitTesting(false)
    }
}

struct SwitchTip: View {
    let close: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text("渐变小球可快速切换Nexus Search与Nexus AI。问答与回顾互不打扰。")
                .font(.system(size: 16, design: .rounded)).multilineTextAlignment(.center)
                .padding(.horizontal, 16).fixedSize(horizontal: false, vertical: true)
            Button(action: close) {
                Text("OK").font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 36)
                    .background(Palette.pink, in: Capsule()).contentShape(Rectangle())
            }.accessibilityIdentifier("dismissModeTip")
        }.padding(10).padding(.top, 9).frame(width: 258).panel(25, interactive: false)
    }
}
