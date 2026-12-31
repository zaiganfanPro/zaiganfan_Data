"""Search independently of the scene tags. The script never primes ASR."""
from drama import *
from episode import sounds
import dialogue
from difflib import SequenceMatcher
def scan(plan):
    missing=[u for sc in plan['scenes'] for u in sc['turns'] if u.get('status') in ('未匹配','口型补选待听')]
    if not missing:return []
    groups=[[] for u in missing]
    for v in plan['inventory']:
        if not v['audible']:continue
        p=v['path'];token=key(p);f=cache/(token+'-rescueM3.json')
        if f.exists():rows=read(f)
        else:
            x=samples(p);y=dialogue.clean(p,token);rows=[]
            for a in range(0,len(x),64000):
                z=x[a:a+96000];d=y[a:a+96000]
                if len(z)<6400 or np.std(z)<.0001:continue
                # Suppress steady rumble without removing off-axis speech.
                from scipy.signal import butter,sosfilt
                band=sosfilt(butter(3,[170,5300],fs=16000,btype='bandpass',output='sos'),z)
                z=band/(band.std()+1e-7)+d/(d.std()+1e-7)
                rows.append([a/16000,dialogue.decode(z)])
            save(f,rows)
        for (u,results) in zip(missing,groups):
            target=sounds(u['text'])
            if not target:continue
            for i,(a,_) in enumerate(rows):
                text=''.join(t for _,t in rows[i:i+3]);words=sounds(text)
                m=SequenceMatcher(None,target,words,autojunk=False)
                span=m.find_longest_match().size
                hit=sum(z.size for z in m.get_matching_blocks())
                if span>=min(2,len(target)):
                    results.append(dict(asset=Path(p).name,start=a,span=span,match=hit,text=text))
    return [dict(line=u['text'],speaker=u['speaker'],best=sorted(g,key=lambda z:(z['span'],z['match']),reverse=True)[:6]) for u,g in zip(missing,groups)]
if __name__=='__main__':
    r=Path(sys.argv[1]);save(r/'全库对白复查.json',scan(read(r/'剧情与机位.json')))
