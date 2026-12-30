import SwiftUI

struct ReviewView: View {
    @Binding var mode: Mode
    @ObservedObject var audio: AudioStore
    private var recording: Bool { mode == .record }

    var body: some View {
        ScrollView {
            if recording { recordings } else { samples }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, 80, for: .scrollContent)
        .overlay(alignment: .bottom) {
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    tab(.review, "回顾", "ReviewPink", "ReviewBlack")
                    tab(.record, "记录", "FeatherBlue", "FeatherBlack")
                }.padding(5).frame(width: 160,height: 63).panel(32).frame(maxWidth: .infinity)
                if recording {
                    Button { audio.toggle() } label: {
                        Group {
                            if audio.active { Image(systemName: "stop.fill").foregroundStyle(.red) }
                            else if audio.busy { ProgressView() }
                            else { Glyph("Record") }
                        }.frame(width: 63,height: 63).panel(32)
                    }.disabled(audio.busy).accessibilityLabel(audio.active ? "停止录音" : "开始录音")
                        .accessibilityIdentifier("recordToggle")
                } else {
                    Glyph("NewNote").frame(width: 63,height: 63).panel(32).accessibilityLabel("新建，暂未开放")
                }
            }
        }
    }

    private func tab(_ page: Mode,_ label: String,_ selected: String,_ other: String) -> some View {
        Button { mode = page } label: {
            VStack(spacing: 2) {
                if page == mode { Image(selected).frame(height: 29) }
                else { Glyph(other).frame(height: 29) }
                Text(label).font(.system(size: 10)).foregroundStyle(page == mode ? (recording ? Color.cyan : .pink) : Color.primary)
            }.frame(maxWidth: .infinity,maxHeight: .infinity)
                .background(.primary.opacity(page == mode ? 0.065 : 0), in: Capsule()).contentShape(Rectangle())
        }.accessibilityAddTraits(page == mode ? .isSelected : [])
            .accessibilityIdentifier("tab-" + page.rawValue)
    }

    private var samples: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) {
                    photo("Bridge",194).overlay(alignment: .bottom) {
                        VStack(alignment: .leading,spacing: 1) {
                            Text("TODAY").font(.system(size: 14,weight: .medium))
                            HStack { Text("金门大桥"); Image("ExpandWhite") }
                        }.foregroundStyle(.white).padding(.bottom,16)
                    }
                    card("剧集数量对比","结论：Netflix 的韩剧多得多，基本不是一个量级；苹果自家订阅 Apple TV（原 Apple TV+）的韩剧只有很少几部“招牌”。Netflix长期重仓韩国内容：早年...","10.01",229)
                }.frame(maxWidth: .infinity)
                VStack(spacing: 16) {
                    card("存款利息","主要看你怎么存，差别很大。利息计算公式是：利息=本金×年利率÷12（存一个月按1/12算）以目前（2026年）内地大型银行的挂牌利率估算，一万元存一个月大约是...","YESTERDAY",254)
                    card("发布会","你在10.25有一个Nexus的发布会需要准备。将为你提供一些有用的建议...","09.23",169)
                }.frame(maxWidth: .infinity)
            }
            photo("Plane",169).overlay {
                VStack {
                    HStack { Text("空客A321-251NX"); Spacer(); Image("ExpandBlack") }.padding(24)
                    Spacer()
                    Text("09.21").font(.system(size: 14)).padding(.bottom,12)
                }.foregroundStyle(.black)
            }
            HStack(spacing: 16) {
                photo("Cinema",194)
                Color.clear.frame(height: 194)
            }
        }.font(.system(size: 24,weight: .medium,design: .rounded)).minimumScaleFactor(0.7)
    }

    private func photo(_ name: String,_ height: CGFloat) -> some View {
        Color.clear.frame(height: height)
            .overlay { Image(name).resizable().scaledToFill() }
            .clipShape(.rect(cornerRadius: 30))
    }

    private func card(_ title: String,_ body: String,_ date: String,_ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 24,weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
            Text(body).font(.system(size: 15)).foregroundStyle(.secondary).padding(.top,15)
                .frame(maxWidth: .infinity, maxHeight: .infinity,alignment: .topLeading)
            Text(date).font(.system(size: 14,weight: .medium)).foregroundStyle(.secondary).padding(.top,8)
        }.padding(.horizontal,17).padding(.top,18).padding(.bottom,12)
            .frame(maxWidth: .infinity).frame(height: height)
            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(recording ? 0.24 : 1),in: .rect(cornerRadius: 30))
    }

    private var recordings: some View {
        VStack(alignment: .leading,spacing: 16) {
            if audio.active {
                HStack { Circle().fill(.red).frame(width: 10); Text("正在录音"); Text(audio.started, style: .timer) }
            }
            if audio.busy { HStack { ProgressView(); Text("正在本机处理") } }
            if audio.items.isEmpty {
                HStack(spacing: 16) {
                    card("留下想法","为那些一闪而过的瞬间留下痕迹。你可以通过底部录音按钮记录会议、课堂和秘密事情。Nexus AI会为你生成总结，且不会将任何信息传至云端处理，意味着你可以离线使用。",Date.now.formatted(date: .omitted,time: .shortened),254).panel(30)
                    Color.clear.frame(height: 254)
                }
            }
            ForEach(audio.items) { item in
                VStack(alignment: .leading,spacing: 12) {
                    HStack {
                        Text(item.date,style: .date)
                        Text(item.date,style: .time)
                        Spacer()
                        Button { audio.play(item) } label: {
                            Image(systemName: audio.playing == item.id ? "stop.circle" : "play.circle").font(.title)
                        }.accessibilityLabel("播放或停止")
                    }
                    if !item.summary.isEmpty { Text(item.summary).font(.headline) }
                    if !item.transcript.isEmpty { Text(item.transcript).textSelection(.enabled) }
                    if !item.status.isEmpty { Text(item.status).font(.caption).foregroundStyle(.secondary) }
                    HStack {
                        Button("重新处理") { audio.process(item) }.disabled(audio.busy || audio.active)
                        Spacer()
                        Button("删除",role: .destructive) { pending = item }.disabled(audio.busy)
                    }.font(.subheadline).foregroundStyle(.secondary)
                }.padding(20).panel(24)
            }
        }.padding(.vertical,1).confirmationDialog("删除本机录音及转录？",isPresented: Binding(get: { pending != nil }, set: { if !$0 {pending = nil} }),presenting: pending) { item in
            Button("删除录音及转录",role: .destructive) { audio.delete(item) }
        }
    }
    @State private var pending: Clip?
}
