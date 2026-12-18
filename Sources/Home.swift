import SwiftUI

struct Home: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 9) {
                        Logo().frame(width: wide ? 65 : 52, height: wide ? 65 : 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("StringMate").font(.system(size: wide ? 29 : 23, weight: .bold, design: .rounded))
                            Text("让每一次拨弦，都有陪伴").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            tool("metronome", "节拍器", .metronome, wide)
                            tool("tuningfork", "调音器", .tuner, wide)
                        }.padding(4).pane(27)
                    }
                    if let song = studio.recent.first ?? studio.songs.first(where: { $0.title == "真的爱你" }) {
                        let stack = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 16))
                        stack {
                            feature(song).frame(height: wide ? 233 : 205)
                            WeekGraph(compact: !wide).frame(width: wide ? 294 : nil, height: wide ? 233 : 128).pane(24)
                        }
                    }
                    let favorites = studio.songs.filter { studio.value($0).favorite }
                    let added = studio.songs.filter { studio.imported[$0.id] != nil }.reversed()
                    if !studio.recent.isEmpty { strip("最近练习", studio.recent, wide) }
                    if !favorites.isEmpty { strip("我的收藏", favorites, wide) }
                    if !added.isEmpty { strip("最近导入", Array(added), wide) }
                    let popular = studio.recent.sorted { studio.value($0).plays > studio.value($1).plays }
                    let titles = ["星月神话", "卡农", "远方", "安和桥", "真英雄", "美丽的神话", "铁血丹心", "两只老虎"]
                    let picks = titles.compactMap { title in studio.songs.first { $0.title == title } }
                    let list = popular.count >= 4 ? popular : picks
                    VStack(spacing: 12) {
                        HStack {
                            Text(popular.count >= 4 ? "常练曲谱" : "内置推荐").font(.title2.bold())
                            Spacer()
                            Button {
                                studio.tab = 1
                            } label: {
                                Label("全部曲谱", systemImage: "chevron.right").labelStyle(.titleAndIcon)
                            }
                            .buttonStyle(.plain).foregroundStyle(Color.sky)
                        }
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 32), count: wide ? 2 : 1),
                            spacing: 0
                        ) {
                            ForEach(list.prefix(8)) { song in
                                SongRow(song: song, queue: list, compact: true)
                            }
                        }
                    }
                }.frame(maxWidth: 1110).padding(.horizontal, wide ? 42 : 18).padding(.top, wide ? 16 : 10)
                    .padding(.bottom, 20).frame(maxWidth: .infinity)
            }
        }
    }
    func feature(_ song: Score) -> some View {
        let resume = studio.value(song).practiced != nil
        return ZStack(alignment: .leading) {
            Artwork(song: song, wide: true)
            VStack(alignment: .leading, spacing: 9) {
                Label(resume ? "继续上次练习" : "今日选曲", systemImage: resume ? "clock.arrow.circlepath" : "music.note")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.9))
                Text(studio.title(song)).font(.system(size: 37, weight: .bold)).lineLimit(1).minimumScaleFactor(0.56)
                Text("\(studio.artist(song))   ·   \(song.shapeKey) 指法    \(decimal(studio.value(song).audio.bpm)) BPM")
                    .font(.subheadline).lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 12) {
                    Button {
                        studio.open(song)
                    } label: {
                        Label(resume ? "继续练习" : "开始跟练", systemImage: "play.fill")
                            .font(.headline).padding(.horizontal, 20).frame(height: 43)
                            .background(.white, in: Capsule()).foregroundStyle(
                                Color(red: 0.06, green: 0.23, blue: 0.33))
                    }.buttonStyle(.plain)
                    Button {
                        studio.open(song, read: true)
                    } label: {
                        Label("看谱", systemImage: "book").font(.headline).padding(.horizontal, 15).frame(height: 43)
                            .background(.black.opacity(0.23), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.foregroundStyle(.white).padding(24)
        }.clipShape(.rect(cornerRadius: 24)).shadow(color: .black.opacity(0.08), radius: 12, y: 5)
    }
    func tool(_ icon: String, _ label: String, _ target: ToolSheet, _ wide: Bool) -> some View {
        Button {
            studio.sheet = target
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19))
                if wide { Text(label).font(.headline) }
            }.padding(.horizontal, wide ? 15 : 0).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.sky).accessibilityLabel(label).help(label)
    }
    func strip(_ title: String, _ items: [Score], _ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(items) { item in
                        Button {
                            studio.open(item)
                        } label: {
                            VStack(alignment: .leading) {
                                Artwork(song: item).frame(height: 92).clipShape(.rect(cornerRadius: 14))
                                SongHeader(song: item)
                            }.frame(width: wide ? 156 : 127)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct WeekGraph: View {
    @EnvironmentObject var studio: Studio
    var compact = false
    var body: some View {
        let log = studio.journal
        let seconds = log.lastWeek.map { log.seconds($0) }
        let peak = max(seconds.max() ?? 0, Double(log.dailyGoal * 60), 1)
        let stack =
            compact ? AnyLayout(HStackLayout(spacing: 15)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        Button {
            studio.sheet = .history
        } label: {
            stack {
                VStack(alignment: .leading, spacing: 7) {
                    Label("今日练习", systemImage: "waveform").font(.headline).foregroundStyle(Color.sky)
                    Text(elapsedText(log.seconds(Date()))).font(
                        .system(size: compact ? 21 : 26, weight: .semibold, design: .rounded)
                    ).lineLimit(1).minimumScaleFactor(0.65)
                    Text("连续 \(log.streak) 天 · 近 7 天").font(.caption).foregroundStyle(.secondary)
                }.frame(minWidth: compact ? 98 : 0, alignment: .leading)
                GeometryReader { geo in
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { i in
                            VStack(spacing: 5) {
                                ZStack(alignment: .bottom) {
                                    Capsule().fill(.secondary.opacity(0.09))
                                    if seconds[i] > 0 {
                                        Capsule().fill(Color.azure.gradient)
                                            .frame(height: max(4, (geo.size.height - 22) * seconds[i] / peak))
                                    }
                                }.frame(maxWidth: 14)
                                Text(
                                    i == 6
                                        ? "今"
                                        : ["日", "一", "二", "三", "四", "五", "六"][
                                            Calendar.current.component(.weekday, from: log.lastWeek[i]) - 1]
                                )
                                .font(.caption).foregroundStyle(i == 6 ? Color.sky : .secondary)
                            }.frame(maxWidth: .infinity).help(elapsedText(seconds[i]))
                        }
                    }
                }
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(
                Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("查看练习记录")
    }
}
