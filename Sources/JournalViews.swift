import Charts
import SwiftUI
import UserNotifications

struct PracticeLog: View {
    @EnvironmentObject var studio: Studio
    @Local var plan = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("练习").font(.largeTitle.bold())
                    Spacer()
                    Button("练琴日历") { studio.sheet = .history }.buttonStyle(.bordered)
                }
                WeekGraph().frame(height: 222).pane()
                HStack {
                    Button {
                        studio.sheet = .metronome
                    } label: {
                        Label("节拍器", systemImage: "metronome").frame(maxWidth: .infinity, minHeight: 34)
                    }
                    Button {
                        studio.sheet = .tuner
                    } label: {
                        Label("调音器", systemImage: "tuningfork").frame(maxWidth: .infinity, minHeight: 34)
                    }
                }.buttonStyle(.bordered)
                let goal = Double(studio.journal.dailyGoal * 60)
                HStack {
                    Text("今日计划").font(.title2.bold())
                    Spacer()
                    Text("\(studio.journal.dailyGoal) 分钟").foregroundStyle(.secondary)
                    Button("选曲") { plan = true }
                }
                ProgressView(value: min(1, studio.journal.seconds(Date()) / goal))
                if studio.journal.plan.isEmpty { Text("从曲谱库选一首，加入练习计划。").foregroundStyle(.secondary) }
                ForEach(studio.songs.filter { studio.journal.plan.contains($0.id) }) { song in
                    SongRow(song: song, queue: studio.songs, compact: true)
                }
                Text("常练区间与困难手型").font(.title2.bold())
                if !studio.songs.contains(where: { !studio.value($0).marks.isEmpty }) {
                    Text("在循环面板保存区间，或点和弦图收藏困难手型。").foregroundStyle(.secondary)
                }
                ForEach(studio.songs) { song in
                    ForEach(studio.value(song).marks) { mark in
                        HStack {
                            Button {
                                studio.open(song, mark: mark)
                            } label: {
                                Label(
                                    studio.title(song) + " · " + mark.label,
                                    systemImage: mark.hand ? "hand.raised" : "repeat"
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                            Button("移除") { studio.edit(song) { $0.marks.removeAll { $0.id == mark.id } } }
                        }.padding().pane(14)
                    }
                }
                if !studio.recent.isEmpty { Text("最近练习").font(.title2.bold()) }
                ForEach(studio.recent) { song in
                    let state = studio.value(song)
                    Button {
                        studio.open(song)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(studio.title(song)).font(.headline)
                                Spacer()
                                Text("\(state.plays) 次 · \(decimal(state.audio.bpm)) BPM")
                            }
                            if !state.mastered.isEmpty {
                                Text("已掌握 · " + state.mastered.sorted().joined(separator: "、"))
                            }
                            if let best = (studio.journal.feedback ?? []).filter({ $0.song == song.id }).compactMap(
                                \.stableBPM
                            ).max() {
                                Text("单音最高稳定速度 \(decimal(best)) BPM").font(.subheadline)
                            }
                            Text("上次位置 \(Int(state.progress*100))%").font(.caption).foregroundStyle(.secondary)
                            ProgressView(value: min(1, state.progress))
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(22).frame(maxWidth: 780).frame(maxWidth: .infinity)
        }.sheet(isPresented: $plan) {
            VStack {
                SheetTitle("选择练习曲目")
                List(studio.songs) { song in
                    Toggle(
                        studio.title(song),
                        isOn: Binding(
                            get: { studio.journal.plan.contains(song.id) },
                            set: { yes in
                                if yes {
                                    studio.journal.plan.insert(song.id)
                                } else {
                                    studio.journal.plan.remove(song.id)
                                }
                            }))
                }
            }.modal()
        }
    }
}
struct HistoryPanel: View {
    @EnvironmentObject var studio: Studio
    @Local var day = Date()
    @Local var selectedSong = ""
    var body: some View {
        let journal = studio.journal
        let calendar = Calendar.current
        let month = journal.records.filter { calendar.isDate($0.day, equalTo: day, toGranularity: .month) }.reduce(0) {
            $0 + $1.seconds
        }
        let week = journal.records.filter { calendar.isDate($0.day, equalTo: day, toGranularity: .weekOfYear) }.reduce(
            0
        ) { $0 + $1.seconds }
        VStack {
            SheetTitle("练琴日历")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DatePicker("日期", selection: $day, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().frame(maxWidth: .infinity)
                    Group {
                        LabeledContent("当天练习", value: elapsedText(journal.seconds(day)))
                        LabeledContent("当周练习", value: elapsedText(week))
                        LabeledContent("当月练习", value: elapsedText(month))
                        LabeledContent("累计练习", value: elapsedText(journal.records.reduce(0) { $0 + $1.seconds }))
                    }.monospacedDigit()
                    Divider()
                    SpeedTrend(end: day, selected: $selectedSong)
                    Text("所选周 · 速度记录").font(.headline)
                    if week == 0 { Text("当周暂无记录").foregroundStyle(.secondary) }
                    ForEach(
                        journal.records.filter { calendar.isDate($0.day, equalTo: day, toGranularity: .weekOfYear) }
                            .sorted { $0.day > $1.day }
                    ) { rec in
                        if let song = studio.songs.first(where: { $0.id == rec.song }) {
                            HStack {
                                Text(rec.day.formatted(.dateTime.month().day()))
                                Text(studio.title(song))
                                Spacer()
                                Text(
                                    (rec.bpm == 0 ? "自由看谱" : "\(decimal(rec.bpm)) BPM") + " · "
                                        + elapsedText(rec.seconds))
                            }.font(.subheadline)
                        }
                    }
                    ForEach((journal.feedback ?? []).filter { calendar.isDate($0.date, inSameDayAs: day) }) { result in
                        if let song = studio.songs.first(where: { $0.id == result.song }) {
                            Text("\(studio.title(song)) · \(decimal(result.bpm)) BPM · 单音命中 \(result.correct) 次").font(
                                .headline)
                            if let ratio = result.completion { Text("区间单音完成度 \(Int(ratio*100))%") }
                            if let bpm = result.stableBPM { Text("单音稳定速度 \(decimal(bpm)) BPM") }
                            if !result.errors.isEmpty {
                                Text(
                                    "常错小节 "
                                        + result.errors.sorted { $0.value > $1.value }.prefix(5).map {
                                            "第 \($0.key) 小节（\($0.value) 次）"
                                        }.joined(separator: "、"))
                            }
                        }
                    }
                }.padding(.horizontal, 26).padding(.bottom, 20)
            }
        }.modal(510, 640)
    }
}

struct SpeedTrend: View {
    @EnvironmentObject var studio: Studio
    let end: Date
    @Binding var selected: String
    struct Point: Identifiable {
        let id: Date
        let bpm: Double
    }
    private var days: [Point] {
        let calendar = Calendar.current
        let first = calendar.date(byAdding: .day, value: -27, to: calendar.startOfDay(for: end)) ?? end
        let last = calendar.startOfDay(for: end)
        let id = selected.isEmpty ? studio.recent.first?.id : selected
        let records = studio.journal.records.filter { $0.song == id && $0.day >= first && $0.day <= last && $0.bpm > 0 }
        return Dictionary(grouping: records, by: \.day).compactMap { day, rows in
            let total = rows.reduce(0) { $0 + $1.seconds }
            guard total > 0 else { return nil }
            return Point(id: day, bpm: rows.reduce(0) { $0 + $1.seconds * $1.bpm } / total)
        }.sorted { $0.id < $1.id }
    }
    var body: some View {
        if let song = studio.recent.first {
            let data = days
            Picker(
                "近 28 天 · 练习速度",
                selection: Binding(get: { selected.isEmpty ? song.id : selected }, set: { selected = $0 })
            ) {
                ForEach(studio.recent) { item in Text(studio.title(item)).tag(item.id) }
            }
            if data.isEmpty {
                Text("这段时间还没有速度记录").foregroundStyle(.secondary)
            } else {
                Chart(data) { p in
                    LineMark(x: .value("日期", p.id, unit: .day), y: .value("BPM", p.bpm))
                    PointMark(x: .value("日期", p.id, unit: .day), y: .value("BPM", p.bpm))
                }.foregroundStyle(Color.sky).frame(height: 128)
                Text("按每日跟练时长加权计算平均 BPM，自由看谱不计入速度。").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
        }
    }
}

struct Profile: View {
    @EnvironmentObject var studio: Studio
    @Local var reminder = Date()
    @Local var note = ""
    @Local var reminderOn = false
    @Local var sync = false
    @Local var cacheStatus = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("我的").font(.largeTitle.bold()).padding(.leading, 20).padding(.top, 18)
            Form {
                Section("外观与阅读") {
                    Picker("主题", selection: $studio.journal.theme) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }
                    LabeledContent("导航透明度") { Slider(value: $studio.journal.glass, in: 0...1) }
                    LabeledContent("默认字号 \(Int(studio.journal.scale*100))%") {
                        Slider(value: $studio.journal.scale, in: 0.75...1.6, step: 0.05)
                    }
                    Toggle("左手模式", isOn: $studio.journal.mirror)
                    Toggle("玫瑰木指板", isOn: $studio.journal.wood)
                    Toggle("自动滚谱", isOn: $studio.journal.follow)
                    Toggle("练习时保持屏幕常亮", isOn: $studio.journal.keepAwake)
                }
                Section("首次打开曲目时的默认设置") {
                    LabeledContent("播放速度 \(decimal(studio.journal.speed))×") {
                        Slider(value: $studio.journal.speed, in: 0.25...2, step: 0.05)
                    }
                    Picker("准备拍", selection: $studio.journal.countIn) {
                        Text("关闭").tag(0)
                        ForEach([1, 2, 4], id: \.self) { Text("\($0) 小节").tag($0) }
                    }
                    Picker("音色", selection: $studio.journal.sound) {
                        Text("钢弦木吉他").tag(0)
                        Text("尼龙弦吉他").tag(1)
                        Text("电吉他").tag(2)
                    }
                }
                Section("练习目标与提醒") {
                    Stepper("每日 \(studio.journal.dailyGoal) 分钟", value: $studio.journal.dailyGoal, in: 1...360)
                    DatePicker("每日提醒", selection: $reminder, displayedComponents: .hourAndMinute)
                    Button(reminderOn ? "更新提醒" : "开启提醒") { schedule() }
                    if reminderOn {
                        Button("取消提醒") {
                            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
                                "daily"
                            ])
                            reminderOn = false
                            note = "已取消"
                        }
                    }
                    if !note.isEmpty { Text(note) }
                }
                Section("本地数据") {
                    Button("备份、恢复与原格式导出") { studio.sheet = .backup }
                    Button("通过共享文件夹同步…") { sync = true }
                    Button("清理谱面与手型缓存") {
                        ScorePaper.clearCaches()
                        cacheStatus = "已清理内存缓存，曲谱和练习记录都已保留。"
                    }
                    if !cacheStatus.isEmpty { Text(cacheStatus).font(.caption) }
                    Text("已收录 \(studio.songs.count) 首 · 个人导入 \(studio.imported.count) 首").foregroundStyle(.secondary)
                }
                Section("StringMate 弦伴 · 开发版") {
                    Text("让每一次拨弦，都有陪伴")
                    Text("单音识别和稳定速度仅供参考。多音同拨只检查最高音，无法区分同音异弦。三维手型为实验性关节示意。")
                    Text("Guitar Pro 解析使用 alphaTab（MPL 2.0），吉他采样使用 Sonivox。许可随应用资源提供。").font(.caption)
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }.frame(maxWidth: 800)
            .sheet(isPresented: $sync) { SyncPanel().environmentObject(studio) }
            .task {
                guard Bundle.main.bundleIdentifier != nil else { return }
                if let request = await UNUserNotificationCenter.current().pendingNotificationRequests().first(where: {
                    $0.identifier == "daily"
                }),
                    let trigger = request.trigger as? UNCalendarNotificationTrigger,
                    let when = trigger.nextTriggerDate()
                {
                    reminder = when
                    reminderOn = true
                }
            }
    }
    func schedule() {
        Task {
            let center = UNUserNotificationCenter.current()
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    note = "请在系统设置中允许弦伴发送通知"
                    return
                }
                let message = UNMutableNotificationContent()
                message.title = "到练琴时间了"
                message.body = "今天的目标是练习 \(studio.journal.dailyGoal) 分钟。"
                message.sound = .default
                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: Calendar.current.dateComponents([.hour, .minute], from: reminder), repeats: true)
                try await center.add(UNNotificationRequest(identifier: "daily", content: message, trigger: trigger))
                note = "提醒已开启"
                reminderOn = true
            } catch { note = error.localizedDescription }
        }
    }
}
