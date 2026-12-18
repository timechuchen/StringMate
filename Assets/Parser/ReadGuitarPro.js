// Only the data readers of the locally bundled alphaTab are called. The input
// is either a string of GPIF data or a Uint8Array, never JavaScript source.
function readGuitarPro(format, input, numberedParts) {
    const settings = new alphaTab.Settings();
    settings.importer.maxDecodingBufferSize = 32 * 1024 * 1024;
    settings.importer.gp3To5encoding = 'gb18030';
    let score;
    if (format === 'gp') {
        const reader = new alphaTab.stringMate.GpifParser();
        reader.parseXml(input, settings);
        score = reader.score;
    } else {
        const name = format === 'gpx' ? 'Guitar Pro 6' : 'Guitar Pro 3-5';
        const reader = alphaTab.Environment.buildImporters().find(x => x.name === name);
        reader.init(alphaTab.io.ByteBuffer.fromBuffer(input), settings);
        score = reader.readScore();
    }
    const bars = score.masterBars;
    if (!bars.length || !score.tracks.length || bars.length > 8192 ||
        score.tracks.length > 128 || bars.length * score.tracks.length > 65536)
        throw new Error('曲谱缺少音乐结构或篇幅超出限制');
    const playback = new alphaTab.stringMate.MidiPlaybackController(score);
    const order = [];
    for (let n = 0; !playback.finished; n++) {
        if (n >= 32768) throw new Error('反复次数过多或乐谱存在循环跳转');
        playback.processCurrent();
        if (playback.shouldPlay) order.push(playback.index);
        playback.moveNext();
    }

    const marks = [], warnings = [], tracks = [], chords = Object.create(null);
    const timing = [];
    let tempo = score.tempo || 100, count = 0;
    for (const master of bars) {
        const ticks = Math.round(master.calculateDuration());
        if (!Number.isSafeInteger(ticks) || ticks <= 0) throw new Error('无法读取小节时值');
        const tempos = [];
        for (const automation of master.tempoAutomations || []) {
            if (!(automation.value > 0)) continue;
            const t = Math.round(automation.ratioPosition * ticks);
            if (t <= 0) tempo = automation.value;
            else if (t < ticks) tempos.push({t, bpm: automation.value});
        }
        let ending = [];
        for (let i=0; i<8; i++) if (master.alternateEndings & (1<<i)) ending.push(i+1);
        timing.push({
            number: master.customBarNumber ?? master.index + 1, ticks, bpm: tempo,
            meter: master.timeSignatureNumerator + '/' + master.timeSignatureDenominator,
            pass: 1, ending: ending.join(','), repeatStart: master.isRepeatStart,
            repeatEnd: master.repeatCount > 1, tempos
        });
        if (tempos.length) tempo = tempos[tempos.length-1].bpm;
    }
    const letter = ['C','C#','D','D#','E','F','F#','G','G#','A','A#','B'];
    function keyAt(b, transpose) {
        const minor = b.keySignatureType === 1;
        const n = ((b.keySignature * 7 + transpose + (minor ? 9 : 0)) % 12 + 12) % 12;
        return letter[n] + (minor ? 'm' : '');
    }
    const lead = score.tracks.find(t => t.staves.some(s => !s.isPercussion && s.tuning.length === 6)) || score.tracks[0];
    const staff = lead.staves[0];
    function translateNote(note, beat, strings) {
        const link = n => {
            if (!n) return '';
            if (n.slideOutType) return 'S';
            if (n.isHammerPullOrigin && n.hammerPullDestination)
                return n.fret > n.hammerPullDestination.fret ? 'P' : 'H';
            return '';
        };
        const effects = [];
        if (note.isPalmMute || beat.isPalmMute) effects.push('palm');
        if (note.isStaccato) effects.push('staccato');
        if (note.vibrato || beat.vibrato) effects.push('vibrato');
        if (note.hasBend) {
            effects.push('bend');
            if (note.bendPoints) effects.push('curve:' + note.bendPoints.map(p=>p.offset+'/'+p.value).join(','));
        }
        if (note.isLeftHandTapped || beat.tap) effects.push('tap');
        if (beat.slap || beat.deadSlapped) effects.push('slap');
        if (beat.tremoloPicking) effects.push('tremolo');
        if (note.harmonicType > 1) effects.push('artificial');
        if (beat.graceType) effects.push('grace');
        if (beat.brushDuration) effects.push('spread:'+beat.brushDuration);
        const left = note.leftHandFinger;
        const positioned = strings > 0 && note.string > 0 && note.fret >= 0;
        return {
            s: positioned ? strings - note.string + 1 : 0,
            f: positioned ? note.fret : -1, midi: Math.round(note.realValue),
            from: !!note.isTieDestination, to: !!note.isTieOrigin,
            tech: link(note), dest: link(note.hammerPullOrigin || note.slideOrigin),
            harmonic: !!note.harmonicType, dead: !!(note.isDead || beat.deadSlapped),
            ring: !!(note.isLetRing || beat.isLetRing),
            finger: left < 0 ? 0 : left === 0 ? 5 : left,
            right: ['P','i','m','a','c'][note.rightHandFinger] || '',
            velocity: [24,37,50,64,79,94,109,124,18,12,6,127,127,127][note.dynamics] || 94,
            inferred: false, effects
        };
    }
    for (const track of score.tracks) for (const st of track.staves) {
        const info = track.playbackInfo;
        const tuning = st.tuning || [];
        const guitar = !st.isPercussion && tuning.length === 6;
        const title = track.name || '音轨 '+(track.index+1);
        const name = track.staves.length === 1 ? title : title + ' · ' + (st.index+1);
        const gpNumbered = numberedParts?.length === score.tracks.length
            ? !!numberedParts[track.index] : !!st.showNumbered;
        const result = {name, capo:st.capo, tuning, muted:!!info.isMute,
            guitar, gpNumbered, source:'', program:info.program, bars:[]};
        for (let index=0;index<bars.length;index++) {
            const b = st.bars[index], tab = [], mel = [];
            if (!b) throw new Error('音轨缺少小节');
            // This staff's written key, independent of a capo on the TAB staff.
            const key = keyAt(b, 0);
            for (const v of b.voices) for (const beat of v.beats) {
                if (beat.isEmpty && !beat.chord) continue;
                if (++count > 240000) throw new Error('音符数量超出限制');
                const t = Math.max(0, Math.round(beat.playbackStart));
                const d = Math.max(1, Math.round(beat.playbackStart + beat.playbackDuration) - t);
                const tri = beat.tupletNumerator === 3;
                const notes = beat.notes.map(n => translateNote(n, beat, tuning.length));
                const c = beat.chord?.name || '';
                if (c && !chords[c] && beat.chord.strings?.length === 6)
                    chords[c] = beat.chord.strings.slice().reverse();
                const brush = beat.brushType;
                tab.push({t, d, notes, c, arp:brush >= 3,
                    brush: brush===1 ? 'up' : brush===2 ? 'down' : '',
                    hopo:notes.find(n=>n.tech)?.tech || '', tri,
                    special:beat.slap || beat.deadSlapped ? 'slap' : beat.tap || beat.golpe ? 'tap' :
                        beat.isEmpty && c ? 'chord' : '', voice:v.index});
                if (v.index === 0 || beat.lyrics?.some(Boolean)) {
                    const hi = notes.reduce((best,n,i)=>n.midi > notes[best].midi ? i : best, 0);
                    const high = notes[hi];
                    const verses = beat.lyrics?.map(w=>w || '');
                    mel.push({t,d,p:'0',oct:0,w:verses?.[0]||'',from:!!high?.from,to:!!high?.to,
                        slurFrom:!!beat.notes.some(n=>n.isSlurDestination),
                        slurTo:!!beat.notes.some(n=>n.isSlurOrigin),tri,midi:high?.midi,
                        writtenMidi:high ? Math.round(beat.notes[hi].displayValue) : undefined,verses});
                }
            }
            for (const a of tab) {
                if (a.t + a.d > timing[index].ticks + 1) {
                    if (warnings.length < 8 && !timing[index].extended)
                        warnings.push('第 '+timing[index].number+' 小节超过标称拍号，按实际长度播放');
                    timing[index].extended = true;
                    timing[index].ticks = a.t + a.d;
                }
            }
            result.bars.push({...timing[index], key, tab, mel});
        }
        tracks.push(result);
    }
    for (const track of tracks) for (let i=0;i<timing.length;i++) track.bars[i].ticks = timing[i].ticks;
    let start = 0;
    for (const index of order) {
        const section = bars[index].section;
        if (section && (section.text || section.marker)) marks.push({name: section.text || section.marker, tick:start});
        start += timing[index].ticks;
    }
    return JSON.stringify({id:'',title:score.title || '',artist:score.artist || '',
        authors:[...new Set([score.words,score.music,score.wordsAndMusic].filter(Boolean))].join(' · '),
        key:keyAt(staff.bars[0],staff.capo), shapeKey:keyAt(staff.bars[0],0), bpm:timing[0].bpm,
        tracks,order,practice:order,sections:marks,shortSections:marks,offset:0,tail:0,
        note:'',chords,fingers:{},warnings,schema:1});
}
