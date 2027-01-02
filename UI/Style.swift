import SwiftUI

struct GlassSelection: View {
    let dragging: Bool
    let reduceMotion: Bool
    @ViewBuilder private var lens: some View {
        if #available(iOS 26, *), dragging {
            Color.clear.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            Capsule().fill(.primary.opacity(0.09))
        }
    }

    var body: some View {
        lens
            .frame(width: dragging && !reduceMotion ? 78 : 64,
                   height: dragging && !reduceMotion ? 58 : 44)
            .frame(width: 64, height: 44)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: dragging)
            .accessibilityHidden(true)
    }
}

/// Cards keep their actual heights. The next item always starts at the shorter column.
struct WaterfallLayout: Layout {
    var spacing: CGFloat = 16

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let column = max(0, (width - spacing) / 2)
        var heights: [CGFloat] = [0, 0]
        return subviews.map { view in
            let side = heights[0] <= heights[1] ? 0 : 1
            let size = view.sizeThatFits(ProposedViewSize(width: column, height: nil))
            let frame = CGRect(x: CGFloat(side) * (column + spacing),
                               y: heights[side], width: column, height: size.height)
            heights[side] = frame.maxY + spacing
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 362
        let rects = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: rects.map { $0.maxY }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rects = frames(width: bounds.width, subviews: subviews)
        for (view, rect) in zip(subviews, rects) {
            view.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(rect.size))
        }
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

    @ViewBuilder func actionGlass() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder func circleGlass() -> some View {
        if #available(iOS 26, *) {
            contentShape(Circle()).glassEffect(.regular.interactive(), in: Circle())
        } else {
            self
        }
    }

    @ViewBuilder func panel(_ radius: CGFloat, interactive: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.45), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.09), radius: 16, y: 3)
        }
    }
}

extension View {
    func fadingTop() -> some View {
        self
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black.opacity(0.14), .black.opacity(0.55),
                                            .black.opacity(0.9), .black],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 38)
                    Color.black
                }
            }
            .padding(.top, -38)
    }
}
