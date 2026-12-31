"""Attach offline audition ranges. Never splice an unsynchronised take."""
from drama import *
def catalog(plan):
    assets={v['id']:v['path'] for v in plan['inventory']}
    for sc in plan['scenes']:
        for t in sc['turns']:
            pf=t.get('performance',{})
            options=[]
            for i,_,_,a,b in (pf.get('visualRank') or {}).get('rows',[]):
                row=next((c for c in pf.get('candidates',[]) if c['asset']==i),{})
                if i not in assets or a<0 or b-a<.5 or not row:continue
                if any(q['path']==assets[i] for q in options):continue
                options.append(dict(path=assets[i],start=a,end=b,score=float(row.get('performanceScore',0)),lip=float(row.get('score',0)),risk=bool(row.get('possibleReader'))))
            if len(options)<2:continue
            for s in plan['shots']:
                if s['role'].startswith(sc['id']+' · '+t['speaker']) and s['description'].startswith(t['text']):
                    s['takes319']=options
    return plan

def local(root):
    from performance import lip_metrics,tracks
    from review317 import motion,lips25,words
    s=read(root/'input.json');n=round(s['duration']*25)
    audio=s.get('audioPath')
    if not audio or n<12:raise ValueError('需要有同期录音的对白片段')
    t=s.get('sourceStart',0)+(s.get('audioOffsetFrames') or 0)/25+(s.get('audioRemainder16k') or 0)/16000
    if audio.lower().endswith(('.mp4','.mov','.m4v')):anchors=words(audio,t,n,s['description'])
    else:anchors=[]
    rows=[]
    for j,o in enumerate(s.get('editSources',[])):
        if not o.get('video'):continue
        path=o['path'];f=o['frame']
        if path!=audio:
            link=match(samples(audio),samples(path))
            if not link or abs(f-(t+link['offset'])*25)>2:continue
        elif abs(f-t*25)>2:continue
        m=lip_metrics(tracks(path),f/25,(f+n)/25,samples(path))
        d=motion(lips25(path,f,n),anchors)
        score=.4*m['score']+.25*d['coverage']+.2*d['motion']+.15*min(1,d['size']/.32)
        rows.append(dict(index=j,score=round(score,3),coverage=d['coverage']))
    save(root/'scores.json',rows)
