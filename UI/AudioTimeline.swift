import SwiftUI

struct LiveWaveform: View {
    let levels: LiveLevels
    let paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { _ in
            let (samples, age) = levels.snapshot()
            Canvas { ctx, size in
                let shift = paused || reduceMotion ? 0 : min(5, age * 50)
                var path = Path()
                for (i, peak) in samples.reversed().enumerated() {
                    let x = size.width - 2 - CGFloat(Double(i) + shift) * 3
                    if x < 0 { break }
                    let h = CGFloat(peak) / 255 * (size.height / 2 - 2) + 0.5
                    path.move(to: CGPoint(x: x, y: size.height / 2 - h))
                    path.addLine(to: CGPoint(x: x, y: size.height / 2 + h))
                }
                ctx.stroke(path, with: .color(paused ? .secondary : .red),
                           style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
        }
        .frame(height: 45).clipped().accessibilityHidden(true)
    }
}

struct AudioTimeline: View {
    @ObservedObject var audio: AudioStore
    let clip: Clip
    @Binding var start: Double
    @Environment(\.colorScheme) private var scheme
    @State private var wave: Waveform?
    @State private var failed = false
    @State private var zoom = 1.0
    @State private var origin = 0.0
    @GestureState private var magnification = 1.0
    @GestureState private var previewTime: Double?
    private var playing: Bool { audio.playing == clip.id }
    private var duration: Double { max(0.001, clip.duration ?? wave?.duration ?? 0) }
    private var position: Double { audio.playbackTime(clip.id) ?? start }
    private var maxZoom: Double { max(1, duration / 2) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { _ in
            let now = position
            ZStack {
                if let wave {
                    plot(wave, at: now)
                        .padding(.horizontal, 14).padding(.vertical, 46)
                } else if failed {
                    Text("无法读取波形").foregroundStyle(.secondary)
                } else { ProgressView() }
                HStack {
                    if now > 0 || playing || previewTime != nil {
                        Text(clock(previewTime ?? now)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(clock(duration)).foregroundStyle(.secondary)
                        .accessibilityIdentifier("savedDuration")
                }
                .font(.system(size: 20, design: .rounded)).monospacedDigit()
                .padding(.horizontal, 24).padding(.bottom, 18)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
            }
        }
        .frame(height: 262)
        .background(scheme == .dark ? Color(uiColor: .secondarySystemBackground) : Color(white: 245/255),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task(id: clip.id) {
            do { wave = try await WaveformCache.shared.read(audio.recordingFile(clip)) }
            catch { if !Task.isCancelled { failed = true } }
        }
        .onChange(of: playing) { _, isPlaying in
            if !isPlaying {
                start = audio.playbackTime(clip.id) ?? 0
                origin = window(start - duration / zoom / 2, span: duration / zoom)
            }
        }
    }

    private func clock(_ t: Double) -> String {
        String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60)
    }

    private func seek(_ time: Double) {
        start = min(duration, max(0, time))
        audio.seek(clip.id, to: start)
    }

    private func window(_ t: Double, span: Double) -> Double {
        min(max(0, duration - span), max(0, t))
    }

    private func dragTarget(_ value: DragGesture.Value, width: CGFloat, span: Double, now: Double) -> Double {
        let time = zoom > 1
            ? now - Double(value.translation.width / width) * span
            : Double(value.location.x / width) * duration
        return max(0, min(duration, time))
    }

    private func plot(_ data: Waveform, at now: Double) -> some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let scale = min(maxZoom, max(1, zoom * magnification))
            let span = duration / scale
            let base = window(playing || magnification != 1 ? now - span / 2 : origin, span: span)
            let time = previewTime ?? now
            let left = window(base + (scale > 1 ? time - now : 0), span: span)
            WavePlot(data: data, left: left / duration, fraction: span / duration,
                     progress: min(1, max(0, time / duration)))
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 6)
                    .updating($previewTime) { value, state, _ in
                        guard abs(value.translation.width) > abs(value.translation.height), magnification == 1 else { return }
                        state = dragTarget(value, width: width, span: span, now: now)
                    }
                    .onEnded { value in
                        guard magnification == 1, abs(value.translation.width) > abs(value.translation.height) else { return }
                        let target = dragTarget(value, width: width, span: span, now: now)
                        if zoom > 1 { origin = window(base + target - now, span: span) }
                        seek(target)
                    })
                .simultaneousGesture(MagnifyGesture()
                    .updating($magnification) { value, state, _ in state = Double(value.magnification) }
                    .onEnded { value in
                        zoom = min(maxZoom, max(1, zoom * Double(value.magnification)))
                        origin = window(now - duration / zoom / 2, span: duration / zoom)
                    })
                .onTapGesture { point in seek(base + Double(point.x / width) * span) }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("audioWaveform")
                .accessibilityLabel("录音波形")
                .accessibilityValue(clock(time))
                .accessibilityHint("轻点或拖动定位，双指缩放后左右拖动浏览")
                .accessibilityAdjustableAction { direction in
                    seek(now + (direction == .increment ? 5 : -5))
                    origin = window(position - span / 2, span: span)
                }
        }
    }
}

private struct WavePlot: View {
    let data: Waveform
    let left: Double
    let fraction: Double
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let count = max(1, Int(size.width / 3))
            let xStep = size.width / CGFloat(count)
            let cursor = size.width * CGFloat((progress - left) / fraction)
            var index = 0
            var points = Double(data.levels.count)
            while index + 1 < data.scales.count && points * fraction > Double(count * 8) {
                index += 1
                points /= 8
            }
            let row = data.scales[index]
            let mid = size.height / 2
            var past = Path()
            var future = Path()
            for i in 0..<count {
                let a = (left + fraction * Double(i) / Double(count)) * points
                let lo = min(row.count - 1, Int(a))
                let hi = min(row.count, max(lo + 1, Int(a + fraction * points / Double(count))))
                let amp = CGFloat(row[lo..<hi].max() ?? 0) / 255
                let h = 0.5 + amp * (mid - 5)
                let x = (CGFloat(i) + 0.5) * xStep
                let p = CGPoint(x: x, y: mid - h)
                let q = CGPoint(x: x, y: mid + h)
                if x <= cursor { past.move(to: p); past.addLine(to: q) }
                else { future.move(to: p); future.addLine(to: q) }
            }
            let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round)
            context.stroke(future, with: .color(.primary.opacity(0.47)), style: stroke)
            context.stroke(past, with: .color(.pink), style: stroke)
            let x = min(size.width - 1, max(1, cursor))
            context.fill(Path(CGRect(x: x-1, y: 0, width: 2, height: size.height)), with: .color(.red))
        }
    }
}
