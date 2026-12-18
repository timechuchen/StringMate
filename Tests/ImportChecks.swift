import CryptoKit
import Foundation

// Synthetic boundary fixtures live only in this executable. Pass real score
// files as arguments to check all eight extensions and the persisted model.
@main struct ImportChecks {
    static func checkNumberedPitch() {
        let config = Data([0, 0, 0, 1, 0, 0, 0, 0, 2, 2, 8])
        precondition(ImportGP.numberedParts(config) == [false, true])
        precondition(ImportGP.numberedParts(config.dropLast()).isEmpty)
        let tab = Bar(number: 1, ticks: 3840, bpm: 80, meter: "4/4", tab: [], mel: [], key: "C#")
        var part = tab
        part.key = "C"
        part.mel = [(57, 69), (60, 72), (45, 57), (81, 81)].enumerated().map { i, pitches in
            Degree(t: i * ppq, d: ppq, p: "0", oct: 0, midi: pitches.0, writtenMidi: pitches.1)
        }
        ScoreImporter.setDegrees(&part, key: "C#")
        let score = Score(
            id: "gp", title: "", artist: "", key: "C#", shapeKey: "C", bpm: 80,
            tracks: [
                Track(name: "Steel Guitar", bars: [tab], capo: 1, gpNumbered: false),
                Track(name: "Steel Guitar", bars: [part], gpNumbered: true)
            ], order: [0], practice: [], sections: [], shortSections: [])
        let route = Timeline(score: score)
        precondition(route.track == 0 && route.melody == 1 && route.bars[0].key == "C")
        let notes = route.bars[0].mel
        precondition(notes.map(\.p) == ["6", "1", "6", "6"] && notes.map(\.oct) == [0, 1, -1, 1])
        precondition(notes.compactMap(\.midi) == [57, 60, 45, 81])
        precondition(Timeline(score: score, melody: 0).bars[0].key == "C#")
    }

    private static func rejects(_ data: Data, _ filename: String) {
        do {
            _ = try ScoreImporter.parse(data, filename: filename)
            preconditionFailure("Invalid input accepted: \(filename)")
        } catch {}
    }
    static func main() throws {
        checkNumberedPitch()
        let malformed = [
            "<doc/>", "<score-partwise/>", "<score-timewise/>", "<score-partwise><part-list>",
            "<!DOCTYPE x [<!ENTITY x 'data'>]><score-partwise>&x;</score-partwise>",
        ]
        for text in malformed { rejects(Data(text.utf8), "invalid.xml") }
        for ext in ScoreImporter.extensions + ["pdf", "gp6", "html", "txt", "mid", "stringmate", ""] {
            rejects(Data(repeating: 0xff, count: 768), "invalid." + ext)
        }
        let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <score-partwise version="4.0">
              <work><work-title>Import boundary tests</work-title></work>
              <part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>
              <part id="P1">
                <measure number="1">
                  <attributes>
                    <divisions>12</divisions><time><beats>4</beats><beat-type>4</beat-type></time>
                    <staff-details><staff-lines>6</staff-lines>
                      <staff-tuning line="1"><tuning-step>D</tuning-step><tuning-octave>2</tuning-octave></staff-tuning>
                      <staff-tuning line="2"><tuning-step>A</tuning-step><tuning-octave>2</tuning-octave></staff-tuning>
                      <staff-tuning line="3"><tuning-step>D</tuning-step><tuning-octave>3</tuning-octave></staff-tuning>
                      <staff-tuning line="4"><tuning-step>G</tuning-step><tuning-octave>3</tuning-octave></staff-tuning>
                      <staff-tuning line="5"><tuning-step>B</tuning-step><tuning-octave>3</tuning-octave></staff-tuning>
                      <staff-tuning line="6"><tuning-step>E</tuning-step><tuning-octave>4</tuning-octave></staff-tuning>
                      <capo>2</capo>
                    </staff-details>
                  </attributes>
                  <barline location="left"><repeat direction="forward"/></barline>
                  <direction><direction-type><rehearsal>A</rehearsal></direction-type><sound tempo="90"/></direction>
                  <harmony><root><root-step>C</root-step></root><kind>major</kind></harmony>
                  <harmony><root><root-step>G</root-step></root><kind>major</kind><offset>24</offset></harmony>
                  <note><pitch><step>E</step><octave>2</octave></pitch><duration>48</duration>
                    <tie type="start"/><notations><technical><string>6</string><fret>0</fret></technical></notations>
                    <lyric number="1"><text>甲</text></lyric><lyric number="2"><text>乙</text></lyric>
                  </note>
                </measure>
                <measure number="2">
                  <note><pitch><step>E</step><octave>2</octave></pitch><duration>24</duration>
                    <tie type="stop"/><notations><technical><string>6</string><fret>0</fret></technical></notations>
                  </note>
                  <direction><direction-type><words>rit.</words></direction-type><sound tempo="75"/></direction>
                  <note><pitch><step>G</step><octave>4</octave></pitch><duration>24</duration>
                    <notations><technical><string>1</string><fret>1</fret><fingering>1</fingering></technical></notations>
                  </note>
                  <barline location="right"><repeat direction="backward"/></barline>
                </measure>
              </part>
            </score-partwise>
            """
        let bytes = Data(xml.utf8)
        let parsed = try ScoreImporter.parse(bytes, filename: "TEST.MuSiCxMl")
        precondition(parsed.tracks.first?.tuning == [64, 59, 55, 50, 45, 38])
        precondition(parsed.tracks.first?.capo == 2 && parsed.tracks.first?.source == "原谱指法")
        precondition(parsed.order == [0, 1, 0, 1] && parsed.practice == [0, 1])
        precondition(parsed.sections.map(\.tick) == [0, 7680] && parsed.shortSections.map(\.name) == ["A"])
        let full = Timeline(score: parsed)
        precondition(full.bars[0].tab[0].notes[0].f == 0)
        precondition(full.bars[0].tab[1].c == "G" && full.bars[0].tab[1].t == 1920)
        precondition(full.bars[0].tab[1].special == "chord")
        precondition(full.bars[0].mel.first?.w == "甲" && full.bars[2].mel.first?.w == "乙")
        var split = parsed
        split.tracks.append(parsed.tracks[0])
        split.tracks[1].muted = true
        split.tracks[0].bars[0].mel[0].w = ""
        split.tracks[0].bars[0].mel[0].verses = [" ", ""]
        let vocal = Timeline(score: split)
        precondition(vocal.track == 0 && vocal.melody == 1 && vocal.firstLyricBar == 1)
        precondition(vocal.bars[2].mel[0].w == "乙" && vocal.lyrics(at: 0).first?.word == "甲")
        precondition(Timeline(score: split, melody: 0).melody == 0)
        split.tracks[0].bars[1].ending = "2"
        split.tracks[1].bars[1].mel[0].verses = ["", "丙"]
        split.tracks[1].bars[1].mel[1].verses = ["丁", ""]
        // An alternate ending occurs once. Do not fill an intentional
        // gap on the chosen line with a syllable from a different verse.
        precondition(Timeline(score: split).bars[1].mel.map(\.w) == ["丙", ""])
        split.tracks[1].bars[1].mel[0].verses = ["", ""]
        precondition(Timeline(score: split).bars[1].mel.map(\.w) == ["", "丁"])
        split.tracks[1].bars[0].ending = "1,3"
        split.tracks[0].bars[0].ending = "1,3"
        split.tracks[1].bars[0].mel[0].verses = ["", "", "戊"]
        precondition(Timeline(score: split).bars[2].mel[0].w == "戊")
        split.tracks.append(split.tracks[1])
        precondition(split.defaultMelody(for: 0) == 0 && split.defaultMelody(for: 2) == 2)
        precondition(full.originalBPM(5759) == 90 && full.originalBPM(5760) == 75)
        precondition(full.originalBPM(7680) == 90)
        let timewise = """
            <score-timewise version="3.1"><part-list><score-part id="1"><part-name>吉他</part-name></score-part></part-list>
            <measure number="1"><part id="1"><attributes><divisions>12</divisions></attributes>
              <note><pitch><step>C</step><octave>4</octave></pitch><duration>4</duration>
                <time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification>
              </note>
              <note><chord/><pitch><step>E</step><octave>4</octave></pitch><duration>4</duration></note>
              <note><pitch><step>D</step><octave>1</octave></pitch><duration>4</duration></note>
            </part></measure></score-timewise>
            """
        let derived = try ScoreImporter.parse(Data(timewise.utf8), filename: "guitar.XML")
        let group = derived.tracks[0].bars[0].tab
        precondition(group.first?.d == 320 && group.first?.tri == true)
        precondition(group[0].notes.allSatisfy(\.inferred) && Set(group[0].notes.map(\.s)).count == 2)
        precondition(group[1].notes[0].f == -1 && group[1].notes[0].s == 0 && group[1].notes[0].midi == 26)
        precondition(derived.warnings.contains { $0.contains("未确认") })
        rejects(bytes, "bad.gp")
        rejects(bytes, "bad.mxl")
        rejects(bytes, "bad.gp5")
        rejects(bytes, "bad.html")

        var formats = Set<String>()
        for path in CommandLine.arguments.dropFirst() {
            let url = URL(fileURLWithPath: path)
            let original = try Data(contentsOf: url)
            let s = try ScoreImporter.parse(original, filename: url.lastPathComponent)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let raw = try encoder.encode(s)
            let restored = try JSONDecoder().decode(Score.self, from: raw)
            let again = try encoder.encode(restored)
            precondition(raw == again && restored.id.count == 64 && !s.order.isEmpty)
            precondition(s.tracks.contains { $0.bars.contains { $0.tab.contains { !$0.notes.isEmpty } } })
            for i in restored.tracks.indices {
                let t = Timeline(score: restored, track: i)
                for bpm: Double in [20, 73, 135, 300] {
                    let at = t.total / 3
                    precondition(t.tick(t.seconds(at, bpm: bpm, fixed: false), bpm: bpm, fixed: false) == at)
                }
            }
            let unchanged = try Data(contentsOf: url)
            precondition(original == unchanged)
            let ext = url.pathExtension.lowercased()
            formats.insert(ext)
            rejects(original, "wrong." + (ext == "gp3" ? "gp5" : "gp3"))
            rejects(original.prefix(original.count / 3), url.lastPathComponent)
            if url.lastPathComponent == "真的爱你 - Beyond.gp" {
                precondition(s.order.count == 86 && s.tracks.count == 2 && s.practice.count == 55)
                let repeated = Timeline(score: s, melody: 1)
                for i in [18, 41] {
                    let a = repeated.bars[i].tab
                    precondition(a.last?.t == 1920 && a.last?.notes.first?.from == true)
                    precondition(a.dropLast().last?.t == 1680 && a.dropLast().last?.notes.first?.to == true)
                }
            }
            print(ext, s.title, s.tracks.count, s.order.count, s.practice.count, s.warnings.count)
        }
        if !formats.isEmpty { precondition(formats == Set(ScoreImporter.extensions)) }
        print("Import checks passed. Real formats:", formats.count)
    }
}
