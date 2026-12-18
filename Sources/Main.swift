import SwiftUI
import UniformTypeIdentifiers

#if !SNAPSHOT
    @main struct StringMateApp: App {
        @StateObject private var studio = Studio()
        #if os(macOS)
            @NSApplicationDelegateAdaptor(MateDelegate.self) var delegate
        #endif
        var body: some Scene {
            #if os(macOS)
                Window("弦伴", id: "studio") {
                    AppRoot().environmentObject(studio).frame(minWidth: 720, minHeight: 590)
                }.windowStyle(.hiddenTitleBar).defaultSize(width: 1140, height: 830)
                    .commands {
                        CommandGroup(replacing: .newItem) {
                            Button("导入曲谱…") { studio.sheet = .files }.keyboardShortcut("o")
                        }
                        CommandMenu("跟练") {
                            Button("节拍器") { studio.sheet = .metronome }.keyboardShortcut(
                                "m", modifiers: [.command, .shift])
                            Button("调音器") { studio.sheet = .tuner }
                        }
                    }
            #else
                WindowGroup { AppRoot().environmentObject(studio) }
            #endif
        }
    }
    #if os(macOS)
        final class MateDelegate: NSObject, NSApplicationDelegate {
            func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
            func applicationDidFinishLaunching(_ notification: Notification) {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    #endif

#endif
struct AppRoot: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.scenePhase) var phase
    @Local private var drag = false
    var body: some View {
        ZStack {
            Backdrop()
            if studio.expanded, let line = studio.timeline {
                PracticeScreen(line: line, player: studio.player)
            } else {
                Group {
                    switch studio.tab {
                    case 1: Library()
                    case 3: PracticeLog()
                    case 4: Profile()
                    default: Home()
                    }
                }.safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 6) {
                        if let timeline = studio.timeline {
                            MiniPlayer(player: studio.player, song: timeline.score)
                        }
                        Dock()
                    }.padding(.bottom, 10).padding(.horizontal, 14)
                }
            }
            if drag {
                RoundedRectangle(cornerRadius: 22).stroke(Color.sky, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22)).padding()
                    .overlay(Label("松开以预览曲谱", systemImage: "square.and.arrow.down").font(.title2))
                    .allowsHitTesting(false)
            }
        }
        .tint(.sky)
        .preferredColorScheme(studio.journal.theme == 0 ? nil : studio.journal.theme == 1 ? .light : .dark)
        .sheet(item: $studio.sheet) { item in
            Group {
                switch item {
                case .files: ImportPanel()
                case .metronome: MetroPanel()
                case .tuner: TunerPanel()
                case .history: HistoryPanel()
                case .backup: BackupPanel()
                }
            }.environmentObject(studio).tint(.sky)
        }
        .alert("弦伴", isPresented: Binding(get: { studio.issue != nil }, set: { if !$0 { studio.issue = nil } })) {
            Button("知道了") { studio.issue = nil }
        } message: {
            Text(studio.issue ?? "")
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            studio.incoming += urls
            studio.sheet = .files
            return true
        } isTargeted: {
            drag = $0
        }
        .onOpenURL { url in
            if url.isFileURL {
                studio.incoming.append(url)
                studio.sheet = .files
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in studio.pulse() }
        .onChange(of: phase) { _, value in studio.lifecycle(value == .active) }
        .onChange(of: studio.expanded && studio.journal.keepAwake && phase == .active, initial: true) { _, value in
            studio.keepDisplay(value)
        }
        #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                studio.lifecycle(false)
            }
        #endif
    }
}
struct Dock: View {
    @EnvironmentObject var studio: Studio
    let names = ["首页", "曲谱库", "导入", "练习", "我的"]
    let icons = ["house", "music.note.list", "plus", "chart.bar", "person.crop.circle"]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { i in
                Button {
                    if i == 2 { studio.sheet = .files } else { studio.tab = i }
                } label: {
                    if i == 2 {
                        Image(systemName: "plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 48, height: 48).background(Color.azure.gradient, in: Circle())
                            .shadow(color: .sky.opacity(0.25), radius: 7, y: 4).frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 3) {
                            Image(systemName: icons[i]).font(.system(size: 19, weight: .medium))
                                .symbolVariant(studio.tab == i ? .fill : .none)
                            Text(names[i]).font(.system(size: 11, weight: .medium))
                        }.foregroundStyle(studio.tab == i ? Color.sky : Color.secondary)
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(studio.tab == i ? Color.sky.opacity(0.1) : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                }.buttonStyle(.plain).accessibilityLabel(names[i]).help(names[i])
            }
        }.padding(6).frame(maxWidth: 540)
            .background(.ultraThinMaterial, in: Capsule())
            .background(.background.opacity(1 - studio.journal.glass), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.54)))
            .shadow(color: Color.black.opacity(0.12), radius: 18, y: 7)
    }
}
struct MiniPlayer: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var player: AudioPlayer
    let song: Score
    var body: some View {
        HStack(spacing: 4) {
            Button {
                if studio.listening { studio.open(song) } else { studio.expanded = true }
            } label: {
                HStack {
                    Artwork(song: song).frame(width: 38, height: 38).clipShape(.rect(cornerRadius: 9))
                    SongHeader(song: song)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if studio.listening {
                RoundButton(icon: "backward.fill", label: "上一首", size: 30) { move(-1) }
            }
            RoundButton(
                icon: player.playing ? "pause.fill" : "play.fill", label: player.playing ? "暂停" : "播放", bright: true,
                size: 34
            ) { studio.toggle() }
            if studio.listening {
                RoundButton(icon: "forward.fill", label: "下一首", size: 30) { move(1) }
            }
            RoundButton(icon: "xmark", label: "关闭", size: 30) { studio.close() }
        }.padding(.horizontal, 10).padding(.vertical, 5).frame(maxWidth: 510).pane()
    }
    func move(_ step: Int) {
        let list = studio.queue.isEmpty ? studio.songs : studio.queue
        if let i = list.firstIndex(where: { $0.id == song.id }) {
            studio.open(list[(i + step + list.count) % list.count], preview: true)
        }
    }
}
