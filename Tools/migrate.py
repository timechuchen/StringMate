"""Read only the original catalogue, JSON literals and embedded resources. No JS runtime."""
import base64, hashlib, html, json, os, re, shutil, sqlite3, tempfile, zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT.parent.parent / "AI"
DEST = ROOT / "Assets"
TUNING = [64,59,55,50,45,40]
# Verified route-specific metadata missing from the older structured record.
HERO = [["引子",0],["前奏",4],["主歌一",7.75],["副歌一",24.75],["过门",41],["主歌二",44.75],
        ["副歌二",61.75],["间奏",78],["副歌再现",89.75],["尾奏",106]]
SHORT = [["前奏",0],["主歌",3.75],["副歌",20.75]]
ROUTES = [(64,24),(100,64),(44,24),(77,32),(16,8),(16,8),(59,32),(32,18),(25,9),
          (69,33),(17,9),(73,33),(34,17),(86,38),(40,20),(86,28),(110,37),(21,13),(42,12)]
def sha(data): return hashlib.sha256(data).hexdigest()
def tick(value):
    n = round(value*240)
    assert abs(value*240-n)<0.001
    return n

def make_bar(src, meter, bpm, capo, repeats, key):
    tab, mel = [], []
    for e in src['tab']:
        notes = []
        for n in e['notes']:
            midi = TUNING[n['s']-1]+capo+n['f']
            notes.append(dict(s=n['s'], f=n['f'], midi=midi, tech=n.get('tech',''), dest=n.get('dest',''),
                harmonic=n.get('harmonic',False), dead=False, ring=True, finger=0, right='', velocity=90,
                inferred=False, effects=[], **{'from':n.get('from',False),'to':n.get('to',False)}))
        tab.append(dict(t=tick(e['t']),d=tick(e['d']),c=e.get('c',''),notes=notes,
            arp=e.get('arp',False), brush=e.get('brush',''), hopo=e.get('hopo',''), tri=e.get('tri',False),
            special='',voice=0))
    for a,b in zip(tab,tab[1:]):
        if a['hopo']:
            for n in a['notes']:
                for m in b['notes']:
                    if n['s']==m['s'] and n['f']!=m['f']:
                        n['tech']=m['dest']=a['hopo']
    for e in src['mel']:
        item = dict(t=tick(e['t']),d=tick(e['d']),p=str(e['p']),oct=e['oct'],w=e.get('w',''))
        item.update({k:e.get(k,False) for k in ['from','to','slurFrom','slurTo','tri']})
        if item['p']!='0':
            pitch = [0,2,4,5,7,9,11][int(item['p'][-1])-1] + ('♯' in item['p'])
            item['midi'] = {'C':60,'C♯':61,'G':55,'D':62,'E':64,'A':57}[key]+pitch+12*item['oct']
        mel.append(item)
    length = tick(src.get('ticks',16))
    assert sum(x['d'] for x in tab)==sum(x['d'] for x in mel)==length
    return dict(number=src['n'],ticks=length,bpm=src.get('bpm',bpm),meter=meter,tab=tab,mel=mel,
        ending=src.get('ending',''),tempos=[],repeatStart=any(r[0]==src['n'] for r in repeats),
        repeatEnd=any(r[1]==src['n'] for r in repeats), **{'pass':src.get('pass',1)})

def sections(values, route, bars):
    marks=[]
    for name,idx in values:
        pos=sum(bars[i]['ticks'] for i in route[:int(idx)])
        pos+=round((idx-int(idx))*bars[route[int(idx)]]['ticks'])
        marks.append(dict(name=name,tick=pos))
    return marks

def build(folder):
    db=sqlite3.connect(folder/'catalog.sqlite')
    db.execute('CREATE TABLE scores (id TEXT PRIMARY KEY, score BLOB NOT NULL, source BLOB NOT NULL, sourceSHA TEXT, audioSHA TEXT)')
    listing=(SOURCE/'吉他指弹曲目.html').read_text()
    rows=re.findall(r'data-search="([^"]+)"',listing)
    assert len(rows)==19
    (folder/'Audio').mkdir()
    counts=[0]*6
    for j,row in enumerate(rows):
        title,artist,bpm,shape,key,capo,meter=re.fullmatch(r'(\S+) (.+?) (\d+) (\S+)调 \S+调 1=(\S+) (不夹|夹 \d+ 品) (\d+/\d+)',html.unescape(row)).groups()
        bpm=int(bpm)
        capo=0 if capo=='不夹' else int(capo.split()[1])
        path=SOURCE/title/(title+' - 动态跟练.html')
        assert path.resolve().is_relative_to(SOURCE.resolve())
        text=path.read_text()
        literal=re.search(r'^const DATA=(\{.+\});\s*$',text,re.M)[1]
        raw=json.loads(literal)
        assert raw['bpm']==bpm and raw.get('capo',0)==capo
        audio=base64.b64decode(re.search(r'<script type="application/octet-stream" id="audio-data">([^<]+)</script>',text)[1].strip(),validate=True)
        assert audio[4:12]==b'ftypM4A '
        sid='sm-'+sha(title.encode())[:16]
        filename=sid+'.m4a'
        (folder/'Audio'/filename).write_bytes(audio)
        routes=[[n-1 for n in raw[r]] for r in ('order','practice')]
        order,practice=routes
        assert (len(order),len(practice))==ROUTES[j]
        hero=title=='真英雄'
        assert practice==order[4:41] if hero else practice==order[:len(practice)]
        repeats=raw.get('repeats',{'真英雄':[[5,41]],'星月神话':[[14,41]],'真的爱你':[[6,28],[41,48]]}.get(title,[]))
        bars=[make_bar(b,meter,bpm,capo,repeats,key) for b in raw['bars']]
        with zipfile.ZipFile(sorted(path.parent.glob('*.gp'))[0]) as z:
            info=ET.fromstring(z.read('Content/score.gpif')).find('Score')
            authors=' '.join(filter(None,(info.findtext(k) for k in ('Artist','Words','Music','WordsAndMusic','Tabber'))))
        score=dict(schema=1,id=sid,title=title,artist=artist,key=key,shapeKey=shape,bpm=bpm,authors=authors,
            tracks=[dict(name='指弹吉他',bars=bars,capo=capo,tuning=TUNING,muted=False,guitar=True,source='原谱弦品 · 参考指法',program=25)],
            order=order,practice=practice,sections=sections(HERO if hero else raw['chapters'],order,bars),
            shortSections=sections(SHORT if hero else raw['practiceChapters'],practice,bars),audio=filename,
            offset=9.6 if hero else 0,tail=1.5,note=raw.get('note',''),chords=raw['chords'],fingers=raw.get('fingers',{}),warnings=[])
        db.execute('INSERT INTO scores VALUES(?,?,?,?,?)',(sid,json.dumps(score,ensure_ascii=False,separators=(',',':')).encode(),literal.encode(),sha(text.encode()),sha(audio)))
        vals=[len(bars),len(order),len(practice),sum(len(b['tab']) for b in bars),sum(len(x['notes']) for b in bars for x in b['tab']),sum(len(b['mel']) for b in bars)]
        counts=[a+b for a,b in zip(counts,vals)]
        print(title,vals,sha(audio)[:12])
    assert counts==[955,1011,459,7824,9908,5065],counts
    db.commit()
    assert db.execute('PRAGMA integrity_check').fetchone()==('ok',)
    db.close()
    shutil.copyfile(SOURCE/'弦伴-Logo/弦伴-天空蓝六弦.png',folder/'Logo.png')
    print('Verified totals:',counts)

if __name__=='__main__':
    DEST.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
        folder=Path(tmp)
        build(folder)
        (DEST/'Audio').mkdir(exist_ok=True)
        for f in (folder/'Audio').iterdir(): os.replace(f,DEST/'Audio'/f.name)
        for name in ('Logo.png','catalog.sqlite'): os.replace(folder/name,DEST/name)
