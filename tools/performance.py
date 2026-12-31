"""Local face landmarks, performance evidence and shot continuity."""
import os,subprocess,tempfile
from pathlib import Path
import numpy as np
from drama import cache,key,ff,save,read,samples
import av
from PIL import Image, ImageOps
FPS=5
def tracks(path):
    f=cache/(key(path)+'-landmarks5-eye2.json')
    if f.exists():return read(f)
    binary=Path(os.getenv('RENAMEPRO_FACE_TOOL',Path(__file__).with_name('FaceTrack')))
    if not binary.exists():raise RuntimeError('未安装本机 Vision 口型分析组件')
    with tempfile.TemporaryDirectory() as tmp:
        with av.open(path) as c:
            v=c.streams.video[0]
            turn='transpose=clock,' if '竖屏' in Path(path).name and v.width>v.height and not getattr(next(c.decode(v)),'rotation',0) else ''
        cmd=['-i',path,'-an','-vf',turn+'fps=5,scale=480:854:force_original_aspect_ratio=decrease','-q:v','3',tmp+'/%06d.jpg']
        prefix=[ff,'-v','error','-nostdin','-y']
        if subprocess.run(prefix+['-hwaccel','videotoolbox']+cmd).returncode:subprocess.run(prefix+cmd,check=True)
        files=sorted(Path(tmp).glob('*.jpg'))
        import json
        data=json.loads(subprocess.check_output([str(binary)]+[str(p) for p in files]))
        if not data:raise ValueError('无法解码人物镜头')
        for i,faces in enumerate(data):
            if not faces:continue
            im=Image.open(files[i]).convert('RGB')
            for j,face in enumerate(faces):
                x,y,w,h=face[:4]
                box=tuple(round(k) for k in (x*im.width,y*im.height,(x+w)*im.width,(y+h)*im.height))
                crop=ImageOps.autocontrast(im.crop(box).convert('L').resize((14,16)),cutoff=2)
                faces[j]=[round(t,4) for t in face]+[np.asarray(crop).flatten().tolist()]
        save(f,data)
        return data

weights=Path.home()/'Library/Application Support/RenamePro/DramaModels/DeepFilterNet-mlx/v3'
def isolate(p):
    from scipy.signal import resample_poly
    f=cache/(key(p)+'-df3.npy')
    if f.exists():return np.load(f)
    x=samples(p)
    if not (weights/'model.safetensors').exists() or x.std()<.0001:return x
    if not hasattr(isolate,'model'):
        try:from mlx_audio.sts.models.deepfilternet.model import DeepFilterNetModel
        except ImportError:return x
        isolate.model=DeepFilterNetModel.from_pretrained(str(weights),subfolder=None)
    y=np.zeros_like(x)
    for a in range(0,len(x),192000):
        lo=max(0,a-16000);hi=min(len(x),a+208000)
        clean=resample_poly(isolate.model.enhance_array(resample_poly(x[lo:hi],3,1)),1,3)
        end=min(len(x),a+192000)
        y[a:end]=clean[a-lo:end-lo]
    np.save(f,y)
    return y

def unit(v):
    x=np.asarray(v,dtype=float)
    return x/(np.linalg.norm(x)+1e-7)

def portrait(face):
    crop=np.asarray(face[-1],dtype=float).reshape(16,14)[1:12,1:13]
    return unit(np.r_[unit(crop-crop.mean()).ravel(),.65*unit(np.diff(crop,axis=0)).ravel()])

def signature(data):
    pics=[portrait(f[0]) for f in data[::3] if f and abs(f[0][7])<1.1 and f[0][2]>.105]
    if len(pics)<4:return None
    return unit(np.median(pics,axis=0))

def lip_metrics(data,start,end,voice=None,second=False):
    a,b=max(0,round(start*FPS)),round(end*FPS)
    rows=[]
    for t,frame in enumerate(data[a:b],a):
        if len(frame)<=int(second):continue
        f=frame[int(second)]
        if f[2]<.072 or abs(f[7])>1.25 or f[5]<.15:continue
        rows.append((t,f[4],f[2],f[0]+f[2]/2))
    if len(rows)<3:return dict(state='不可见',score=0.,coverage=0.)
    t,opened,width,pos=np.array(rows).T
    spread=np.percentile(opened,88)-np.percentile(opened,12)
    mask=(np.diff(t)<2)&(np.abs(np.diff(pos))<.11)
    variation=np.abs(np.diff(opened))[mask]
    change=np.mean(np.minimum(variation,.2)) if len(variation) else 0
    coverage=len(rows)/max(1,b-a)
    corr=0.
    if voice is not None and len(rows)>6:
        levels=[np.linalg.norm(voice[int(k)*3200:(int(k)+1)*3200]) for k in t]
        if np.std(levels)>1e-6 and np.std(opened)>1e-5:
            corr=float(np.corrcoef(opened,levels)[0,1])
    score=np.clip(.6*spread/.17+.4*change/.075+.15*corr,0,1)*min(1,coverage*1.6)
    state='不可见' if coverage<.29 else '疑似在说话' if score>.55 else '口型弱' if score<.32 else '不确定'
    return dict(state=state,score=round(float(score),3),coverage=round(coverage,3),envelope=round(corr,3),width=round(float(np.median(width)),3))

def analyse(records):
    """Link repeated views conservatively within the same scene. No names propagate across flashbacks."""
    for i,v in records.items():
        if not v['has'] or v['n']<91 or samples(v['path']).std()<=.0001:continue
        print('本机分析 人物与口型',i+1,'/',len(records),flush=True)
        v['track']=tracks(v['path'])
        v['template']=signature(v['track'])
    for i,v in records.items():
        if v.get('template') is None:continue
        links=[]
        for k,w in records.items():
            if k==i or w.get('template') is None or not set(w['scenes']).intersection(v['scenes']):continue
            similarity=float(v['template']@w['template'])
            if similarity>.915:links.append((round(similarity,3),k))
        v['links']=sorted(links,reverse=True)[:5]
        known=[records[k].get('visualRole') for _,k in links]
        if len(known)>=2 and known[0] and len(set(known))==1 and not v.get('visualRole'):
            v['visualRole']=known[0]
            v['roleSource']='相邻条次外观一致'

def evidence(v,l,r):
    if 'track' not in v:return dict(state='不可见',score=0.,coverage=0.)
    lines=v['lines']
    a,b=lines[l]['start'],lines[r]['end']
    if 'envelope' not in v:v['envelope']=isolate(v['path'])
    return lip_metrics(v['track'],a,b,v['envelope'])

def compare(turns,hits,pool,candidates,bank=None,direction=None):
    import story_director
    direction=direction or {}
    import dialogue
    """Rescore whole performances only. Never borrow speech from an unsynchronised take."""
    audits=[]
    for j,(turn,hit) in enumerate(zip(turns,hits)):
        audit={'candidates':[]}
        audits.append(audit)
        if not hit:continue
        name=turn['speaker']
        chosen=hit;top=-1
        options=candidates(turn['text'],pool)
        from watchback import rank
        try:visual=rank(pool,turn,options,direction)
        except Exception as ex:
            print('视觉择优回退',str(ex)[:100],flush=True);visual={}
        if visual:audit['visualRank']=visual
        for opt in options:
            score,i,l,r,text=opt
            if score<.31 or (score<.5 and hit[0]<.5):continue
            if any(h and h[1]==i and ((k<j and h[3]>=l) or (k>j and h[2]<=r)) for k,h in enumerate(hits) if k!=j):continue
            v=pool[i];m=evidence(v,l,r)
            role=v.get('visualRole')
            visible=m['coverage']>.45
            consistent=role==name
            risk=bool(visible and m['score']<.35 and not consistent)
            voice=dialogue.assess(bank,i,v,v['lines'][l]['start'],v['lines'][r]['end'],name,m)
            risk=risk or voice.get('weight',0)<0
            pivot=j+1==direction.get('pivot')
            express=story_director.performance(v,l,r,m,direction.get('style') if pivot else None)
            audit['candidates'].append(dict(asset=i,performanceScore=express,match=score,visual=role,possibleReader=risk,voice=voice,**m))
            if opt!=hit:
                if not visible or m['score']<.5 or score<hit[0]-.26:continue
                if not consistent and (role or score<.58 or m['score']<.58):continue
                if score<.5 and (m['score']<.8 or m.get('envelope',0)<.25):continue
            if voice.get('weight',0)<0 and opt!=hit:continue
            value=(.34 if pivot else .17)*express+score+voice.get('weight',0)+.32*m['score']+.1*consistent-.22*risk+.11*(opt==hit)
            if role and not consistent:value-=.19
            if visual.get('choice')==i and consistent and not risk and score>=hit[0]-.1:value+=.16
            audit['candidates'][-1]['finalScore']=round(value,4)
            if value>top:top=value;chosen=opt
        audit['originalAsset']=hit[1]
        if chosen!=hit:audit['switch']='优先选用口型更明确的完整表演'
        _,best,left,right,_=chosen
        if pool[best].get('links') and interference(pool[best],left,right)>75:
            for other in candidates(turn['text'],pool):
                quality,k,l,r,_=other
                if k==best or quality<max(.55,chosen[0]-.08):continue
                if any(h and h[1]==k for h in hits):continue
                if not any(u==k and sim>.935 for sim,u in pool[best]['links']):continue
                m=evidence(pool[k],l,r)
                if m['score']<.50 or m['coverage']<.72 or interference(pool[k],l,r)>35:continue
                if dialogue.assess(bank,k,pool[k],pool[k]['lines'][l]['start'],pool[k]['lines'][r]['end'],name,m).get('weight',0)<0:continue
                chosen=other
                audit['switch']='同一造型近似条次中优先选用突发高频干扰较小的原声'
                pool[k].update(visualRole=name,roleSource='相邻条次外观与对白')
                break
        hits[j]=chosen
    return audits

def recover_pair(turns,hits,pool,candidates):
    """Use adjacent line anchors and successive mouth activity in a second take.
    These are review candidates, never claimed as a transcript.
    """
    recovered={}
    for j in range(0,len(turns)-1):
        if hits[j] or hits[j+1] or j in recovered or j<1:continue
        if turns[j]['speaker']==turns[j+1]['speaker']:continue
        adjacent=turns[max(0,j-2):j]
        anchors={}
        for prev in adjacent:
            for score,i,l,r,text in candidates(prev['text'],pool):
                if score>=.54 and 'track' in pool[i]:anchors[i]=pool[i]['lines'][r]['end']
        leads=[];answers=[]
        for i,anchor in anchors.items():
            v=pool[i];data=v['track']
            if v.get('visualRole')!=turns[j+1]['speaker']:continue
            voice=isolate(v['path'])
            for segment in v['lines']:
                if anchor<=segment['start']<=anchor+1.4:anchor=segment['end']
            stop=min([s['start'] for s in v['lines'] if s['start']>anchor+1]+[v['n']/25-.5])
            if stop-anchor<7:continue
            # Scan dialogue-sized windows rather than committing an entire take.
            length=min(13,max(3,len(turns[j+1]['text'])*.35))
            for t in np.arange(anchor+1,stop-length,.4):
                m=lip_metrics(data,t,t+length,voice)
                if m['score']<.65 or m['coverage']<.7:continue
                active=[k for k in np.arange(t,t+length-.8,.6) if lip_metrics(data,k,k+1.2,voice)['score']>.54]
                if len(active)<3 or active[-1]-active[0]<length*.42:continue
                a=max(anchor+.2,active[0]-.7);b=min(stop-.25,active[-1]+3.6)
                energy=float(np.std(voice[round(a*16000):round(b*16000)]))
                if energy<.0006:continue
                rank=m['score']+.8*m.get('width',0)+min(.34,energy*26)+.12*m.get('envelope',0)
                answers.append((rank,i,round(a*25),round(b*25),m))
                lookback=min(14,max(5,len(turns[j]['text'])*.31))
                lo=max(anchor+.4,a-lookback)
                back=lip_metrics(data,lo,a,voice,True)
                if back['coverage']<.2 or back['score']<.23:continue
                frames=[k/FPS for k in range(round(lo*FPS),round(a*FPS)) if len(data[k])>=2]
                if frames[-1]-frames[0]<3:continue
                start=max(lo,frames[0]-.45)
                back['face']=1
                leads.append((back['coverage']+.025*(a-start)+back['score'],i,round(start*25),round(a*25),back))
        if not leads or not answers:continue
        first=max(leads,key=lambda x:x[0]);second=max(answers,key=lambda x:x[0])
        if first[1]!=second[1] and first[1] not in [k for _,k in pool[second[1]].get('links',[])]:continue
        if first[1]==second[1] and abs(first[3]-second[2])>6:continue
        recovered[j]=first[1:];recovered[j+1]=second[1:]
    return recovered

def connect_roles(turns,hits,pool,audits):
    for turn,hit,audit in zip(turns,hits,audits):
        if not hit:continue
        v=pool[hit[1]]
        selected=next((a for a in audit['candidates'] if a['asset']==hit[1]),None)
        if selected is None:continue
        audit['selected']=selected
        if hit[0]<.58 or selected['score']<.60 or selected['coverage']<.75:continue
        name=turn['speaker']
        if v.get('visualRole') not in (None,name):continue
        v['visualRole']=name
        v['roleSource']='台词与口型'
        for similarity,k in v.get('links',[]):
            if k in pool and not pool[k].get('roleSource') and similarity>=.935:
                pool[k].update(visualRole=name,roleSource='同场外观与对白锚点')

def reaction(pool,role,avoid,length):
    """A reaction is non-speaking cutaway coverage; never pretend it is synchronized."""
    choices=[]
    for i,v in pool.items():
        if i in avoid or role!=v.get('visualRole') or not v.get('links') or not v.get('track'):continue
        if v['lines'] or not any(s in v['desc'] for s in ('近景','特写')):continue
        for a in range(int(.28*v['n']),int(.83*v['n'])-length,10):
            m=lip_metrics(v['track'],a/25,(a+length)/25)
            if m['coverage']<.87 or m['score']>.26:continue
            rank=m['width']-.55*m['score']+.1*v['links'][0][0]
            choices.append((rank,i,a))
    if choices:return max(choices)[1:]

def interference(v,l,r):
    """Outlying near-mic high-frequency bursts; only compare matched alternate takes."""
    x=samples(v['path'])[int(v['lines'][l]['start']*16000):int(v['lines'][r]['end']*16000)]
    if len(x)<32000:return 0.
    blocks=np.lib.stride_tricks.sliding_window_view(x,1600)[::800]
    spec=np.fft.rfft(blocks*np.hanning(1600),axis=1)
    power=np.linalg.norm(spec[:,380:750],axis=1)
    return round(float(np.max(power)/(np.median(power)+1e-5)),2)

def handle(pool,hits,j,listener,shots,length):
    # Only use unspoken frames immediately following the listener's own last turn.
    prev=next((h for h in reversed(hits[:j]) if h and pool[h[1]].get('visualRole')==listener),None)
    if not prev:return
    v=pool[prev[1]]
    if not v.get('track'):return
    begin=round((v['lines'][prev[3]]['end']+.6)*25)
    for a in range(begin,min(begin+250,v['n']-length),5):
        if any(l['start']<(a+length)/25+.15 and l['end']>a/25-.1 for l in v['lines']):continue
        if any(s['assetPath']==v['path'] and s['sourceStart']<(a+length)/25 and s['sourceStart']+s['duration']>a/25 for s in shots):continue
        m=lip_metrics(v['track'],a/25,(a+length)/25)
        if m['coverage']>.83 and m['score']<.25:
            def ref(start,end):
                faces=[frame[0] for frame in v['track'][round(start*FPS):round(end*FPS)] if frame]
                return unit(np.median([portrait(f) for f in faces],axis=0)) if len(faces)>2 else None
            original=ref(v['lines'][prev[2]]['start'],v['lines'][prev[3]]['end'])
            candidate=ref(a/25,(a+length)/25)
            if original is not None and candidate is not None and float(original@candidate)>.93:return prev[1],a

def fine_sync(path,a,b,face=0):
    """Frame-rate landmark check. Only compare contiguous samples of one tracked face."""
    first=max(0,round(a*25)); n=round(b*25)-first
    binary=Path(os.getenv('RENAMEPRO_FACE_TOOL',Path(__file__).with_name('FaceTrack')))
    if n<25 or not binary.exists():return {}
    f=cache/(key(path)+f'-sync25-{first}-{n}.json')
    crop=''
    if f.exists():
        current=read(f)
        if np.isfinite(tracked_mouth(current,n,face)).sum()<n*.42:
            observations=[row[face] for row in tracks(path)[first//5:(first+n)//5] if len(row)>face and row[face][2]>.055]
            if len(observations)>=5:
                cx,cy=np.median([(x[0]+x[2]/2,x[1]+x[3]/2) for x in observations],axis=0)
                crop=f'crop=iw*.46:ih*.46:iw*{max(0,min(.54,cx-.23)):.5f}:ih*{max(0,min(.54,cy-.23)):.5f},'
                f=cache/(key(path)+f'-face314-{first}-{n}-{face}.json')
    if f.exists():data=read(f)
    else:
        with tempfile.TemporaryDirectory() as tmp:
            with av.open(path) as c:
                v=c.streams.video[0]
                turn='transpose=clock,' if '竖屏' in Path(path).name and v.width>v.height and not getattr(next(c.decode(v)),'rotation',0) else ''
            args=[ff,'-v','error','-nostdin','-ss',str(first/25),'-i',path,'-an','-vf',turn+crop+'fps=25,scale=432:768:force_original_aspect_ratio=decrease','-frames:v',str(n),tmp+'/%06d.jpg']
            subprocess.run(args,check=True)
            import json
            data=json.loads(subprocess.check_output([str(binary),*map(str,sorted(Path(tmp).glob('*.jpg')))]))
            save(f,data)
            if not crop and np.isfinite(tracked_mouth(data,n,face)).sum()<n*.42:
                return fine_sync(path,a,b,face)
    mouth=tracked_mouth(data,n,face)
    import dialogue
    y=dialogue.clean(path,key(path))[first*640:(first+n)*640]
    count=len(y)//640
    return sync_score(mouth[:count],y[:count*640])

def tracked_mouth(data,n,face=0):
    # Anchor to the same face after blinks and short occlusions. Do not jump
    # to a second speaker simply because the detector changed its ordering.
    mouth=np.full(n,np.nan)
    last=None;gap=0
    for k,faces in enumerate(data[:n]):
        valid=[x for x in faces if x[2]>.065 and abs(x[7])<1.18 and x[5]>.15]
        def distance(x):return abs(x[0]-last[0])+abs(x[1]-last[1])+abs(x[2]-last[2])
        if last is None:
            if len(faces)<=face or faces[face] not in valid:continue
            chosen=faces[face]
        else:
            gap+=1
            if not valid:continue
            chosen=min(valid,key=distance)
            if distance(chosen)>min(.18,.085+.012*gap) or not .60<chosen[2]/last[2]<1.65:continue
            if gap>5 and any(other is not chosen and distance(other)<distance(chosen)+.045 for other in valid):continue
        last=chosen;gap=0;mouth[k]=chosen[4]
    return mouth

def sync_score(mouth,y):
    from scipy.ndimage import uniform_filter1d
    ok=np.isfinite(mouth)
    out=dict(frames=int(ok.sum()),coverage=round(float(ok.mean()),3) if len(ok) else 0,state='遮挡或画外')
    if ok.sum()<22 or ok.mean()<.42:return out
    spread=np.percentile(mouth[ok],90)-np.percentile(mouth[ok],10)
    if spread<.042:return dict(out,state='嘴部运动弱')
    e=np.log1p(y.reshape(-1,640).std(1)*2000)
    if np.std(e)<.12:return dict(out,state='语音不足')
    def detrend(x):
        v=uniform_filter1d(x,3)
        return v-uniform_filter1d(v,19)
    x=detrend(np.interp(np.arange(len(ok)),np.flatnonzero(ok),mouth[ok]))
    z=detrend(e)
    def score(lag):
        idx=np.flatnonzero(ok)
        idx=idx[(idx+lag>=0)&(idx+lag<len(z))]
        if len(idx)<18:return 0.
        u=x[idx];v=z[idx+lag]
        return float(u@v/(np.linalg.norm(u)*np.linalg.norm(v)+1e-9))
    scores={k:score(k) for k in range(-10,11)}
    k=max(scores,key=scores.get);near=max(scores[t] for t in range(-2,4))
    state='同步支持' if near>=.26 and scores[k]-near<.08 else '偏移待核' if abs(k)>=5 and scores[k]>.36 and scores[k]-near>.18 else '相关性不足'
    return dict(out,state=state,near=round(near,3),peakFrames=int(k),peak=round(scores[k],3))
