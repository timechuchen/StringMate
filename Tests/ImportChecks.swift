import CryptoKit
import Foundation

// Synthetic boundary fixtures live only in this executable. Pass real score
// files as arguments to check all eight extensions and the persisted model.
@main struct ImportChecks {
    private static func rejects(_ data: Data, _ filename: String) {
        do {
            _ = try ScoreImporter.parse(data, filename: filename)
            preconditionFailure("Invalid input accepted: \(filename)")
        } catch {}
    }
    static func main() throws {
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
