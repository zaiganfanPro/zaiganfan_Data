"""Independent, reversible picture and voice review."""
from drama import *
from performance import tracks,lip_metrics
import dialogue
from scipy import signal,ndimage

def target_mask(y,positive,negative):
    import voice_mask,target_voice
    from scene_voice import filter_wind
    info=dict(applied=False)
    if len(positive)<2 or not negative:return y,info
    def clean(x):
        a=filter_wind(x)
        b=np.asarray(dialogue.engine()[0].run(a,16000).samples,dtype='f')
        return b if len(b)>20000 and b.std()>.0002 else a
    fit=voice_mask.train([clean(a) for a in positive],[clean(a) for a in negative])
    if not fit:return y,info
    w,db=fit;info['validationDB']=db
    if db<=0:return y,info
    z=voice_mask.stft(y)
    scores=voice_mask.forward(voice_mask.features(voice_mask.bands(z)),w)[2]
    gain=ndimage.gaussian_filter(np.pad(scores.repeat(4,axis=1),((0,0),(0,1)),mode='edge'),(2,2))
    candidate=signal.istft((z*(.38+.62*gain)).T,16000,nperseg=512,noverlap=352)[1][:len(y)]
    keep=target_voice.retention(y,candidate)
    lag=int(signal.correlate(candidate,y).argmax()+1-len(y))
    info.update(keep=keep,lag=lag)
    if keep<.97 or lag or not np.isfinite(candidate).all():return y,info
    info['applied']=True
    return candidate*min(1.55,y.std()/max(candidate.std(),1e-7)),info

def profile(plan):
    groups={}
    lib=plan.get('voiceLibrary') or {}
    # Bind references to actual scripted turns. Folder scene tags may include multiple scenes.
    refs=lib.get('roles',{})
    for sc in plan['scenes']:
        for t in sc['turns']:
            if 'asset' not in t or 'start' not in t or '待' in t['status']:continue
            name=t.get('speaker')
            v=next((v for v in plan['inventory'] if v['id']==t['asset']),None)
            if not v or v.get('visualRole')!=name:continue
            a,b=t['start'],t['end'];path=v['path']
            if b-a<1.5 or lip_metrics(tracks(path),a,b)['score']<.54:continue
            x=dialogue.vector(path,key(path),a,b)
            if x is None:continue
            def score(pool):
                return max([float(x@np.asarray(h['embedding'])) for h in pool if key(path) not in h['keys']]+[0.])
            own=score(refs.get(name,[]));other=score([h for n,rows in refs.items() if n!=name for h in rows])
            if own>.42 and own>other+.045:
                groups.setdefault(name,[]).append((sc['id'],path,x))
    return groups

def lips25(path,frame,count):
    binary=Path(os.getenv('RENAMEPRO_FACE_TOOL',Path(__file__).with_name('FaceTrack')))
    f=cache/(key(path)+f'-mouth317-{frame}-{count}.json')
    if f.exists():return read(f)
    with tempfile.TemporaryDirectory() as tmp:
        with av.open(path) as src:
            v=src.streams.video[0]
            turn='transpose=clock,' if '竖屏' in Path(path).name and v.width>v.height and not getattr(next(src.decode(v)),'rotation',0) else ''
        subprocess.run([ff,'-nostdin','-v','error','-ss',str(frame/25),'-i',path,'-an','-vf',turn+'fps=25,scale=432:768:force_original_aspect_ratio=decrease','-frames:v',str(count),'-q:v','3',tmp+'/%06d.jpg'],check=True)
        files=sorted(Path(tmp).glob('*.jpg'))
        if not files:return []
        rows=json.loads(subprocess.check_output([str(binary),*map(str,files)]))
        out=[face[0][:8] if face and face[0][2]>.075 and abs(face[0][7])<1.15 else None for face in rows]
        save(f,out)
        return out

def words(path,start,n,text):
    from episode import sounds
    from difflib import SequenceMatcher
    items=[]
    for seg in transcribe(path):
        for w in seg.get('words',[]):
            a=round((w['start']-start)*25);b=round((w['end']-start)*25)
            if w.get('probability',0)<.35 or b<=a or a<0 or b>n:continue
            if len(sounds(w['word']))==1:items.append((sounds(w['word'])[0],a,b,w['word']))
    out=[]
    for block in SequenceMatcher(None,[w[0] for w in items],sounds(text),autojunk=False).get_matching_blocks():
        if block.size<2:continue
        for _,a,b,word in items[block.a:block.a+block.size]:out.append((a,b,word))
    return out

def motion(rows,anchors):
    ok=[r for r in rows if r]
    size=float(np.median([r[2] for r in ok])) if ok else 0.
    coverage=len(ok)/max(len(rows),1)
    hits=[]
    for a,b,ch in anchors:
        seg=rows[max(0,a-1):b+1]
        visible=[x for x in seg if x]
        if len(visible)<max(3,len(seg)*.7) or np.ptp([x[0]+x[2]/2 for x in visible])>.1:continue
        diff=float(np.ptp([x[4] for x in visible]))
        hits.append(dict(word=ch,start=a,end=b,travel=round(diff,4),active=diff>.031))
    active=sum(int(x['active']) for x in hits)
    return dict(coverage=round(coverage,3),size=round(size,3),motion=(active+1)/(len(hits)+2),words=hits)

def review(plan,shots):
    from functools import lru_cache
    index={v['path']:v for v in plan['inventory']}
    original={w['path']:w['source'] for w in plan.get('sceneVoice',{}).get('wind',[])}
    from identity322 import bank,evidence as continuity,series_prior
    from neural325 import inherited
    history=inherited(plan)
    prior=series_prior(plan)
    identities=bank(plan) if (plan.get("voiceLibrary") or {}).get("independent") else {}
    groups=profile(plan)
    @lru_cache(None)
    def sync(a,b):return match(samples(a),samples(b)) if a!=b else dict(offset=0,blocks=99)
    report=dict(profiles={name:[h[0] for h in group] for name,group in groups.items()},checks=[],repairs=[])
    for i,s in enumerate(shots):
        parts=s['role'].split(' · ')
        if len(parts)<2 or parts[-1] in ('反应','动作') or any(s.get(k) for k in ('locked','soundIn','soundOut')):continue
        if any(l.get('lane')!=2 or l.get('pinned') or l.get('connectionID') or l.get('points') for l in s.get('layers') or []):continue
        sid,name=parts[:2];n=round(s['duration']*25)
        p=original.get(s.get('audioPath'),s.get('audioPath'))
        if p not in index or n<24:continue
        pos=s['sourceStart']+s.get('audioOffsetFrames',0)/25+s.get('audioRemainder16k',0)/16000
        anchors=words(p,pos,n,s['description'])
        vec=dialogue.vector(p,key(p),pos,pos+n/25)
        evidence={}
        from neural325 import consensus,syllables
        for role,entries in groups.items():
            eligible=[]
            for scene,ref,emb in entries:
                if scene==sid or vec is None or p==ref or sync(p,ref):continue
                eligible.append((scene,ref,emb))
            if eligible:evidence[role]=consensus(eligible,vec)
        if history and vec is not None and len(vec)==192:
            for role,center in history.items():
                match_score=float(center@vec)/(np.linalg.norm(center)+1e-8)
                if role in evidence and abs(evidence[role]-match_score)<.20:
                    evidence[role]=round(float(.75*evidence[role]+.25*match_score),3)
        layer=(s.get('layers') or [{}])[0];current=layer.get('path',s['assetPath'])
        options=[]
        for o in s.get('editSources',[]):
            path=o['path']
            if not o.get('video') or path not in index or not index[path]['audible']:continue
            link=sync(p,path)
            if not link or abs((pos+link['offset'])*25-o['frame'])>2:continue
            from fusion323 import binding,fuse
            rows=lips25(path,o['frame'],n)
            stats=motion(rows,anchors)
            sound=samples(p)[round(pos*16000):round(pos*16000)+n*640]
            alignment=binding(rows,sound)
            lip=lip_metrics(tracks(path),o['frame']/25,(o['frame']+n)/25,samples(path))
            agree=index[path]['visualRole']==name
            score=.33*lip['score']+.18*stats['coverage']+.17*min(1,stats['size']/.32)+.18*stats['motion']+.1*agree+.04*min(1,link['blocks']/5)
            identity=continuity(path,o['frame'],n,name,identities,prior) if identities else dict(state='unknown')
            score+=dict(supported=.09,conflict=-.18).get(identity['state'],0.)
            fusion=fuse(identity['state'],lip,stats,alignment,name,evidence)
            timing=syllables(rows,sound,anchors)
            fusion['timing325']=timing
            from joint326 import phones
            cues=phones(rows,anchors)
            fusion['phones326']=cues
            if agree and len(cues)>=2 and fusion['state']!='conflict':
                score+=.06*(sum(x['supported'] for x in cues)/len(cues)-.5)
            if len(timing['checked'])>=3 and fusion['state']!='conflict' and agree:
                score+=.08*(timing['support']/len(timing['checked'])-.5)
            score+=fusion['adjustment']
            if fusion['state']=='conflict':agree=False
            options.append(dict(fusion=fusion,identity=identity,asset=index[path]['id'],frame=o['frame'],score=round(score,4),matchingRole=agree,lip=lip,**stats))
        if not options:continue
        now=next((x for x in options if index[current]['id']==x['asset']),None) if current in index else None
        best=max(options,key=lambda x:x['score'])
        report['checks'].append(dict(shot=i+1,role=s['role'],otherSceneSimilarity=evidence,options=options))
        if not now or best['score']<now['score']+.14 or best['coverage']<.6 or not best['matchingRole'] or '待' in s['role']:continue
        if evidence and evidence.get(name,0)<max(evidence.values())-.1:continue
        path=next(p for p,v in index.items() if v['id']==best['asset'])
        if any((shots[j].get('layers') or [{}])[0].get('path',shots[j]['assetPath'])==path for j in (i-1,i+1) if 0<=j<len(shots)):continue
        s['layers']=[dict(path=path,frame=best['frame'],lane=2,gain=1)]
        s['reviewNote']='二审换机 · 提高说话人可见度，保留同期声'
        report['repairs'].append(dict(shot=i+1,before=now['score'],after=best['score'],asset=best['asset']))
    return report
