import SwiftUI

#if os(iOS)
    import UIKit
#endif

struct MetroPanel: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var sound = AudioPlayer()
    @Local private var configuration = AudioConfig(bpm: 90)
    @Local private var beats = 4
    @Local private var unit = 4
    @Local private var error = ""
    #if os(iOS)
        @Local private var haptic = false
    #endif
    var body: some View {
        VStack {
            SheetTitle("节拍器")
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        ForEach(1...beats, id: \.self) { b in
                            Circle().fill(
                                sound.beat == b ? (b == 1 ? Color.orange : Color.sky) : Color.secondary.opacity(0.15)
                            )
                            .frame(maxWidth: 28, maxHeight: 28).aspectRatio(1, contentMode: .fit)
                        }
                    }.frame(height: 32)
                    BPMField(value: $configuration.bpm)
                    Picker(
                        "拍号",
                        selection: Binding(
                            get: { "\(beats)/\(unit)" },
                            set: { s in
                                let parts = s.split(separator: "/").compactMap { Int($0) }
                                if parts.count == 2 {
                                    beats = parts[0]
                                    unit = parts[1]
                                }
                            })
                    ) {
                        ForEach(["2/4", "3/4", "4/4", "6/8"], id: \.self) { Text($0).tag($0) }
                        if !["2/4", "3/4", "4/4", "6/8"].contains("\(beats)/\(unit)") {
                            Text("自定义").tag("\(beats)/\(unit)")
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    HStack {
                        Stepper("\(beats) 拍", value: $beats, in: 1...24)
                        Picker("拍单位", selection: $unit) {
                            ForEach([1, 2, 4, 8, 16], id: \.self) { Text("1/\($0)").tag($0) }
                        }
                    }
                    ClickSettings(config: $configuration)
                    #if os(iOS)
                        Toggle("节拍振动", isOn: $haptic)
                    #endif
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }.padding(.horizontal, 26)
            }
            RoundButton(icon: sound.playing ? "pause.fill" : "play.fill", label: "播放或暂停", bright: true, size: 54) {
                if sound.playing { sound.pause() } else { run() }
            }.padding(.bottom)
        }.modal(450, 615)
            .onAppear {
                studio.player.pause()
                sound.onError = { error = $0 }
                configuration = studio.journal.metro
                beats = studio.journal.beats
                unit = studio.journal.unit
            }.onDisappear {
                sound.pause()
                studio.journal.metro = configuration
                studio.journal.beats = beats
                studio.journal.unit = unit
            }.onChange(of: configuration) { _, _ in if sound.playing { run() } }
            .onChange(of: beats) { _, _ in if sound.playing { run() } }
            .onChange(of: unit) { _, _ in if sound.playing { run() } }
            #if os(iOS)
                .onChange(of: sound.beat) { _, b in
                    if b > 0 && haptic { UIImpactFeedbackGenerator(style: b == 1 ? .heavy : .light).impactOccurred() }
                }
            #endif
    }
    func run() {
        sound.metronome(
            bpm: configuration.bpm, beats: beats, unit: unit, subdivision: configuration.subdivision,
            tone: configuration.clickTone, volume: configuration.clickVolume)
    }
}
