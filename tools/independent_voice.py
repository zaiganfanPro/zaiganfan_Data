"""Derive temporary voice evidence from this import only."""
from scene_voice import *
from performance import tracks,lip_metrics
from episode import sounds
from difflib import SequenceMatcher
import dialogue

def bounds(path,start,end):
    a=max(0,round(start*25));b=min(inspect(path)[0],len(samples(path))//640,round(end*25))
    if b-a>=65:return a,b

def discover(plan):
    bank=dict(refs=[],provisional={},evidence=[])
    byid={v['id']:v for v in plan['inventory']}
    for sc in plan['scenes']:
        pair=[t for t in sc['turns'] if t.get('status')=='连续原声待核']
        if len(pair)!=2:continue
        first,last=pair
        if first.get('asset')!=last.get('asset') or first.get('asset') not in byid:continue
        candidates=first.get('performance',{}).get('candidates',[])
        reject={q['asset'] for q in candidates if q.get('possibleReader')}
        def add(t,v,a,b,origin,kind=None):
            path=v['path'];span=bounds(path,a,b)
            if not span:return
            a,b=span
            if kind:
                bank['provisional'].setdefault(t['speaker'],[]).append(dict(path=path,token=key(path),start=a/25,end=b/25,group=kind,take=v['id']))
            if kind!='reader':
                lip=lip_metrics(tracks(path),a/25,b/25,samples(path))
                bank['refs'].append(dict(scene=sc['id'],speaker=t['speaker'],path=path,token=key(path),start=a,end=b,line=t['text'],lip=lip,origin=origin))
        # A cue in an uninterrupted recording is a fallback, never an enrollment.
        shared=byid[first['asset']]
        stops=[x['start'] for x in usable(transcribe(shared['path'])) if first['start']+4<x['start']<last['end'] and x['text']==last.get('fragment')]
        if stops:
            split=min(stops)-min(3,len(sounds(last["text"]))*0.21)
            start=max([first['start']]+[s['sourceStart'] for s in plan['shots'] if ' / ' in s['role'] and s['assetPath']==shared['path'] and s['description'].startswith(first['text']) and s['sourceStart']<split-5][:1])
            add(first,shared,start,split,'cue')
            add(last,shared,split,last['end'],'cue')
        for i in reject:
            v=byid[i];rows=v['secondPass']
            opts=[(SequenceMatcher(None,sounds(first['text']),sounds(''.join(z['text'] for z in rows[j:j+n]))).ratio(),x['start'],rows[j+n-1]['end']) for j,x in enumerate(rows) for n in (1,2,3) if j+n<=len(rows)]
            if opts:
                score,a,b=max(opts)
                if score>.42:add(first,v,a,b,'rejected','reader')
        # Alternate take with an on-camera reply and matching speaker.
        leads=[]
        for q in last.get('search',[]):
            v=byid[q['asset']]
            if sc['id'] not in v['scenes'] or v['id'] in reject or not v['audible']:continue
            rows=v['secondPass']
            if v['visualRole']==last['speaker'] and q['score']>=.30:
                line=next((x for x in rows if abs(x['start']-q['start'])<.12 and x['end']-x['start']>=3),None)
                if line:
                    a=line['start']-.65;b=line['end']+.42
                    lip=lip_metrics(tracks(v['path']),a,b,samples(v['path']))
                    if lip['score']>.45 and lip.get('width',0)>.15:add(last,v,a,b,'reply')
            if q.get('pass') or q['score']<.36:continue
            # Recurring onset across separately slated takes, before the matched reply.
            for x in rows:
                if not 0<q['start']-x['end']<3.2 or x['end']-x['start']<4 or dialogue.cue.search(x['text']):continue
                if len(sounds(x['text']))<2:continue
                for sim,k in v['linkedViews']:
                    w=byid[k]
                    if sim<.93 or k in reject or match(samples(v['path']),samples(w['path'])):continue
                    for y in w['secondPass']:
                        if x['text']!=y['text'] or y['end']-y['start']<1.5:continue
                        if not all(any(dialogue.cue.search(z['text']) and z['end']<=u['start'] for z in h['secondPass']) for h,u in ((v,x),(w,y))):continue
                        leads.extend([(v,x['start']-.42,q['start']-.15),(w,y['start']-.45,min(len(samples(w['path']))/16000-.5,y['start']+q['start']-x['start']-.2,next((z['start']-.25 for z in w['secondPass'] if z['start']>y['end']+2),1e6)))])
        seen=set()
        for v,a,b in leads:
            if v['id'] in seen:continue
            seen.add(v['id'])
            lip=lip_metrics(tracks(v['path']),a,b,samples(v['path']))
            if lip['score']>.54 and lip['coverage']>.5:add(first,v,a,b,'adjacent','speech')
    return bank

def guided(x,refs):
    """Apply a soft mask to mixture phase. Reject a shifted, collapsed or ineffective target estimate."""
    import target_voice as tv
    y=filter_wind(x)
    info={'used':False,'references':len(refs)}
    if len(refs)>=2:
        try:
            result=tv.extract(y,[filter_wind(z) for z in refs])
        except (RuntimeError,ImportError,ValueError,OSError) as e:
            info['error']=str(e)[:120];result=None
        if result is not None:
            z,lag,c=result;keep=tv.retention(y,z)
            info.update(lag=lag,corr=c,retention=keep)
            if lag==0 and .45<c<.998 and keep>.95:
                y=.65*y+.35*z*y.std()/z.std()
                info['used']=True
    # GTCRN estimates speech bins. Do not splice its variable length output into the timeline.
    z=np.asarray(dialogue.engine()[0].run(y,16000).samples,dtype='f')
    if len(z)>len(y)-1024 and np.isfinite(z).all() and z.std()>.05*y.std():
        z=np.pad(z[:len(y)],(0,max(0,len(y)-len(z))))
        if abs(signal.correlate(z,y,method='fft').argmax()+1-len(y))<=2:
            spec=lambda a:signal.stft(a,16000,nperseg=640,noverlap=480)[2]
            mix=spec(y)
            mask=nd.gaussian_filter(np.clip(abs(spec(z))/(abs(mix)+1e-8),0,1),(1.5,3))
            out=signal.istft(mix*(.22+.78*mask),16000,nperseg=640,noverlap=480)[1][:len(y)]
            if out.std()>.16*y.std():
                y=out*min(2.,y.std()/out.std())
                info['gtcrn']=True
    return y,info
