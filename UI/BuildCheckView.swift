import SwiftUI

/// Only used to verify the SDK, launch path, appearance and local state before feature work.
struct BuildCheckView: View {
    @AppStorage("buildCheck.dark") private var dark = false

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "sparkles")
                .font(.largeTitle)
                .foregroundStyle(.pink)
                .accessibilityHidden(true)
            Text("Nexus").font(.largeTitle.bold())
            Text("基础构建验证").foregroundStyle(.secondary)
            Button {
                dark.toggle()
            } label: {
                Label(dark ? "切换到浅色" : "切换到深色", systemImage: dark ? "sun.max" : "moon")
                    .padding()
                    .verificationGlass()
            }
            .buttonStyle(.plain)
        }
        .padding()
        .preferredColorScheme(dark ? .dark : .light)
    }
}

private extension View {
    @ViewBuilder
    func verificationGlass() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}
