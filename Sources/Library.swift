import SwiftUI

struct SongRow: View {
    @EnvironmentObject var studio: Studio
    let song: Score
    var queue: [Score]
    var compact = false
    @Local private var edit = false
    @Local private var removing = false
    var body: some View {
        let state = studio.value(song)
        let meta = studio.info[song.id]
        let track = song.tracks[state.track]
        HStack(spacing: 10) {
            Button {
                studio.open(song)
            } label: {
                HStack(spacing: 13) {
                    Artwork(song: song).frame(width: compact ? 48 : 58, height: compact ? 48 : 58).clipShape(
                        .rect(cornerRadius: 11)
                    )
                    .overlay(alignment: .bottom) {
                        if state.progress > 0 { ProgressView(value: state.progress).tint(.azure).frame(height: 3) }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        SongHeader(song: song)
                        if !compact {
                            let capo = track.capo == 0 ? "不夹" : "夹 \(track.capo) 品"
                            Text(
                                "\(song.key) 调 · \(song.shapeKey) 指法 · \(capo) · \(track.bars[0].meter) · \(decimal(song.bpm)) BPM"
                            )
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Text(
                                "\(meta?.difficulty ?? "—")（估算） · \(clockText(meta?.duration ?? 0)) · 进度 \(Int(state.progress*100))%"
                            )
                            .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("动态跟练")
            ViewThatFits {
                HStack(spacing: 10) {
                    if compact {
                        Text("\(decimal(song.bpm)) BPM").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        studio.favorite(song)
                    } label: {
                        Image(systemName: state.favorite ? "heart.fill" : "heart").foregroundStyle(
                            state.favorite ? Color.red : .secondary
                        ).frame(width: 27, height: 38)
                    }
                    .buttonStyle(.plain).help("收藏")
                }
                EmptyView()
            }
            Button {
                studio.queue = queue
                studio.open(song, preview: true)
            } label: {
                Image(
                    systemName: studio.timeline?.score.id == song.id && studio.listening
                        ? "waveform.circle.fill" : "play.circle.fill"
                )
                .font(.system(size: 29)).foregroundStyle(Color.sky).frame(width: 36, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("试听或暂停").help("试听或暂停")
            Menu {
                Button("动态跟练") { studio.open(song) }
                Button("查看曲谱") { studio.open(song, read: true) }
                Button(state.favorite ? "取消收藏" : "收藏") { studio.favorite(song) }
                Button("显示信息与歌单") { edit = true }
                if studio.imported[song.id] != nil {
                    Button("移除本机导入副本…", role: .destructive) { removing = true }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 40)
            }
            .iconMenu().frame(width: 26)
        }.padding(.vertical, 10).overlay(alignment: .bottom) {
            Rectangle().fill(.secondary.opacity(0.14)).frame(height: 0.65)
        }
        .sheet(isPresented: $edit) { SongEditor(song: song) }
        .alert("移除《\(studio.title(song))》？", isPresented: $removing) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                do { try studio.removeImported(song) } catch { studio.issue = error.localizedDescription }
            }
        } message: {
            Text("将移除本机曲谱副本及其练习记录、收藏和设置。原文件不受影响。同步文件夹中的副本会在下次合并时重新加入。")
        }
    }
}
struct SongEditor: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    var song: Score
    @Local var title = ""
    @Local var artist = ""
    @Local var name = ""
    var body: some View {
        VStack {
            SheetTitle("曲目信息")
            Form {
                Section("只读原谱") {
                    Text(song.title + " · " + song.artist)
                    if !song.authors.isEmpty { Text(song.authors).foregroundStyle(.secondary) }
                    if !song.note.isEmpty { Text(song.note) }
                }
                Section("显示信息 · 留空恢复原值") {
                    TextField("曲名", text: $title)
                    TextField("歌手", text: $artist)
                    Button("保存显示信息") {
                        studio.edit(song) {
                            $0.title = title
                            $0.artist = artist
                        }
                        dismiss()
                    }
                }
                Section("歌单") {
                    ForEach(studio.journal.playlists.keys.sorted(), id: \.self) { key in
                        Toggle(
                            key,
                            isOn: Binding(
                                get: { studio.journal.playlists[key]?.contains(song.id) == true },
                                set: { mode in
                                    if mode {
                                        studio.journal.playlists[key]?.insert(song.id)
                                    } else {
                                        studio.journal.playlists[key]?.remove(song.id)
                                    }
                                }))
                    }
                    HStack {
                        TextField("新歌单名称", text: $name)
                        Button("创建并加入") {
                            studio.journal.playlists[name] = [song.id]
                            name = ""
                        }
                        .disabled(
                            name == "♥" || name.trimmingCharacters(in: .whitespaces).isEmpty
                                || studio.journal.playlists[name] != nil)
                    }
                }
                Toggle(
                    "加入练习计划",
                    isOn: Binding(
                        get: { studio.journal.plan.contains(song.id) },
                        set: { flag in
                            if flag { studio.journal.plan.insert(song.id) } else { studio.journal.plan.remove(song.id) }
                        }))
            }.formStyle(.grouped)
        }.onAppear {
            let s = studio.value(song)
            title = s.title
            artist = s.artist
        }.modal()
    }
}

struct Library: View {
    @EnvironmentObject var studio: Studio
    @Local private var query = ""
    @Local private var collection = ""
    @Local private var key = ""
    @Local private var shapeKey = ""
    @Local private var editingList = ""
    @Local private var listName = ""
    @Local private var level = ""
    @Local private var style = ""
    @Local private var playlist = ""
    @Local private var minBPM = 0
    @Local private var maxBPM = 0
    @Local private var capo = -1
    @Local private var sort = 0
    @Local private var filters = false
    @Local private var select = false
    @Local private var selected = Set<String>()
    var results: [Score] {
        let q = query.lowercased().replacingOccurrences(of: " ", with: "")
        var list = studio.songs.filter { s in
            let state = studio.value(s)
            let info = studio.info[s.id]
            if !q.isEmpty && info?.search.contains(q) != true
                && !matchTokens(state.title + " " + state.artist).contains(q)
            {
                return false
            }
            if collection == "♥" && !state.favorite { return false }
            if collection != "" && collection != "♥" && studio.journal.playlists[collection]?.contains(s.id) != true {
                return false
            }
            if key != "" && s.key != key { return false }
            if shapeKey != "" && s.shapeKey != shapeKey { return false }
            if level != "" && info?.difficulty != level { return false }
            if style != "" && info?.style != style { return false }
            if capo >= 0 && s.tracks[state.track].capo != capo { return false }
            return s.bpm >= Double(minBPM) && (maxBPM == 0 || s.bpm <= Double(maxBPM))
        }
        switch sort {
        case 1:
            list.sort { (studio.value($0).practiced ?? .distantPast) > (studio.value($1).practiced ?? .distantPast) }
        case 2: list.sort { (studio.imported[$0.id] ?? .distantPast) > (studio.imported[$1.id] ?? .distantPast) }
        default: list.sort { studio.title($0).localizedStandardCompare(studio.title($1)) == .orderedAscending }
        }
        return list
    }
    var body: some View {
        let list = results
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("曲谱库").font(.largeTitle.bold())
                    Text("\(list.count) 首").foregroundStyle(.secondary)
                    Spacer()
                    Button(select ? "完成" : "选择") {
                        select.toggle()
                        selected = []
                    }.buttonStyle(.plain).foregroundStyle(Color.sky)
                    Menu {
                        Picker("排序", selection: $sort) {
                            Text("按曲名").tag(0)
                            Text("最近练习").tag(1)
                            Text("添加时间").tag(2)
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down").frame(width: 26)
                    }.iconMenu().frame(width: 32)
                }
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("曲名、歌手、词曲作者或拼音", text: $query).textFieldStyle(.plain).font(.body)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain)
                    }
                    Divider().frame(height: 20)
                    Button {
                        filters = true
                    } label: {
                        Label("筛选", systemImage: "slider.horizontal.3")
                    }.buttonStyle(.plain).foregroundStyle(Color.sky)
                }.padding(.horizontal, 15).frame(height: 45).pane(14)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        chip("", "全部")
                        chip("♥", "我的收藏")
                        ForEach(studio.journal.playlists.keys.sorted(), id: \.self) { label in
                            chip(label, label).contextMenu {
                                Button("管理歌单…") {
                                    listName = label
                                    editingList = label
                                }
                            }
                        }
                    }
                }
                if select {
                    HStack {
                        Button("全选") { selected = Set(list.map(\.id)) }
                        Button("收藏 \(selected.count) 首") {
                            for s in list where selected.contains(s.id) { studio.edit(s) { $0.favorite = true } }
                        }
                        Menu("加入歌单") {
                            ForEach(studio.journal.playlists.keys.sorted(), id: \.self) { name in
                                Button(name) { studio.journal.playlists[name]?.formUnion(selected) }
                            }
                            Button("加入练习计划") { studio.journal.plan.formUnion(selected) }
                        }.fixedSize()
                        if studio.journal.playlists[collection] != nil {
                            Button("移出") {
                                studio.journal.playlists[collection]?.subtract(selected)
                                selected = []
                            }
                        }
                    }.buttonStyle(.bordered).controlSize(.small)
                }
                if list.isEmpty {
                    Spacer()
                    ContentUnavailableView {
                        Label("没有匹配的曲谱", systemImage: "music.note.list")
                    } actions: {
                        Button("清除筛选") { reset() }
                    }
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [
                                GridItem(.adaptive(minimum: min(425, max(200, geo.size.width - 40))), spacing: 32)
                            ], spacing: 0
                        ) {
                            ForEach(list) { s in
                                HStack {
                                    if select {
                                        Button {
                                            if !selected.insert(s.id).inserted { selected.remove(s.id) }
                                        } label: {
                                            Image(
                                                systemName: selected.contains(s.id) ? "checkmark.circle.fill" : "circle"
                                            ).font(.title3)
                                        }.buttonStyle(.plain).foregroundStyle(Color.sky)
                                    }
                                    SongRow(song: s, queue: list)
                                }
                            }
                        }
                    }
                }
            }.frame(maxWidth: 1000).padding(.horizontal, 20).padding(.top, 18).frame(maxWidth: .infinity)
        }
        .alert(
            "管理歌单", isPresented: Binding(get: { !editingList.isEmpty }, set: { if !$0 { editingList = "" } }),
            presenting: editingList
        ) { original in
            TextField("名称", text: $listName)
            Button("保存名称") {
                let songs = studio.journal.playlists.removeValue(forKey: original)
                studio.journal.playlists[listName] = songs
                if collection == original { collection = listName }
            }.disabled(
                listName.trimmingCharacters(in: .whitespaces).isEmpty || studio.journal.playlists[listName] != nil
                    || listName == "♥")
            Button("删除歌单", role: .destructive) {
                studio.journal.playlists[original] = nil
                if collection == original { collection = "" }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("删除歌单会保留所有曲谱和练习记录。")
        }
        .sheet(isPresented: $filters) {
            VStack {
                SheetTitle("筛选与歌单")
                Form {
                    Picker("原调", selection: $key) {
                        Text("不限").tag("")
                        ForEach(Set(studio.songs.map(\.key)).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Picker("指法调", selection: $shapeKey) {
                        Text("不限").tag("")
                        ForEach(Set(studio.songs.map(\.shapeKey)).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Picker("变调夹", selection: $capo) {
                        Text("不限").tag(-1)
                        ForEach(0...24, id: \.self) { Text($0 == 0 ? "不夹" : "\($0) 品").tag($0) }
                    }
                    Picker("难度估算", selection: $level) {
                        Text("不限").tag("")
                        ForEach(["入门", "进阶", "挑战"], id: \.self) { Text($0).tag($0) }
                    }
                    Picker("演奏类型", selection: $style) {
                        Text("不限").tag("")
                        ForEach(["含扫弦", "含琶音", "分解 / 单音"], id: \.self) { Text($0).tag($0) }
                    }
                    TextField("最低 BPM", value: $minBPM, format: .number)
                    TextField("最高 BPM（0 不限）", value: $maxBPM, format: .number)
                    HStack {
                        TextField("创建歌单", text: $playlist)
                        Button("新建") {
                            studio.journal.playlists[playlist] = []
                            playlist = ""
                        }.disabled(
                            playlist.trimmingCharacters(in: .whitespaces).isEmpty || playlist == "♥"
                                || studio.journal.playlists[playlist] != nil)
                    }
                    HStack {
                        Button("重置") { reset() }
                        Spacer()
                        Button("查看 \(results.count) 首") { filters = false }.buttonStyle(.borderedProminent)
                    }
                }.formStyle(.grouped)
            }.modal()
        }
    }
    func chip(_ value: String, _ name: String) -> some View {
        Button {
            collection = value
            selected = []
        } label: {
            Text(name).font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(height: 34)
                .foregroundStyle(collection == value ? Color.white : .primary)
                .background(collection == value ? Color.sky : .secondary.opacity(0.1), in: Capsule())
        }.buttonStyle(.plain)
    }
    func reset() {
        query = ""
        level = ""
        key = ""
        style = ""
        shapeKey = ""
        minBPM = 0
        maxBPM = 0
        capo = -1
        collection = ""
    }
}
