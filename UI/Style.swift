import SwiftUI

struct GlassSelection: View {
    let dragging: Bool
    let reduceMotion: Bool
    var body: some View {
        Group {
            if #available(iOS 26, *) {
                Capsule().fill(.primary.opacity(dragging ? 0.035 : 0.075))
                    .glassEffect(.regular.interactive(), in: Capsule())
            } else {
                Capsule().fill(.primary.opacity(0.08))
            }
        }
        .frame(width: 75,height: 53)
        .scaleEffect(dragging && !reduceMotion ? 1.055 : 1)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: dragging)
        .allowsHitTesting(false)
    }
}

enum Palette {
    static let pink = LinearGradient(colors: [Color(red: 1, green: 0.56, blue: 0.96), Color(red: 1, green: 0.69, blue: 0.69)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let blue = LinearGradient(colors: [Color(red: 0.67, green: 0.93, blue: 1), Color(red: 0.82, green: 1, blue: 1)], startPoint: .top, endPoint: .bottom)
}

struct Glyph: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(name).renderingMode(.template).foregroundStyle(.primary.opacity(0.82))
    }
}

extension View {
    @ViewBuilder func navigationGlass() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.ultraThinMaterial, in: Capsule())
        }
    }

    @ViewBuilder func panel(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.45), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.09), radius: 16, y: 3)
        }
    }
}
