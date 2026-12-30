import SwiftUI

struct GlassSelection: View {
    let dragging: Bool
    let reduceMotion: Bool
    let isRecord: Bool
    private var tint: Color { isRecord ? .cyan : .pink }

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                Color.clear.frame(width: 75,height: 53)
                    .glassEffect(.regular.tint(tint.opacity(dragging ? 0.16 : 0.065)).interactive(), in: Capsule())
            } else {
                Capsule().fill(.regularMaterial).frame(width: 75,height: 53)
                    .overlay { Capsule().fill(tint.opacity(dragging ? 0.16 : 0.08)) }
            }
        }
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(dragging ? 0.9 : 0.45), .clear, .white.opacity(0.28)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }
        .scaleEffect(x: dragging && !reduceMotion ? 1.13 : 1,
                     y: dragging && !reduceMotion ? 1.08 : 1)
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.22), value: dragging)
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
