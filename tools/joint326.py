"""Local take alignment, dialogue protection and visible Mandarin articulation."""
import numpy as np
from scipy import signal,ndimage

def band(x):
    return signal.sosfilt(signal.butter(3,[300,3400],fs=16000,btype='bandpass',output='sos'),x).astype('f')

def align(x,b):
    if len(x)<48000 or len(b)<len(x):return
    lo=signal.correlate(b[::2],x[::2],mode='valid',method='fft')
    j=int(np.argmax(abs(lo)))*2
    votes=[]
    for t in range(0,len(x)-15999,16000):
        a=max(0,j+t-96);z=b[a:j+t+16096];q=x[t:t+16000]
        c=signal.correlate(z,q,mode='valid',method='fft')
        k=int(np.argmax(abs(c)))
        v=float(c[k]/(np.linalg.norm(q)*np.linalg.norm(z[k:k+16000])+1e-9))
        if abs(v)>=.14:votes.append((t,a+k-t,v))
    if len(votes)<3 or votes[-1][0]-votes[0][0]<len(x)*.45:return
    lag=int(np.median([v[1] for v in votes]))
    if lag<0 or lag+len(x)>len(b):return
    if max(abs(v[1]-lag) for v in votes)>16:return
    corr=float(np.median([v[2] for v in votes]))
    if any(v[2]*corr<=0 for v in votes):return
    return dict(sample=lag,corr=round(corr,4),votes=len(votes),duplicate=abs(corr)>.985)

def reconstruct(x,y,records,path,line):
    from drama import samples
    from dialogue324 import wordscore
    from target_voice import retention
    from scene_voice import residual_identity,contrast
    audit=dict(scanned=0,links=[],applied=False)
    master=band(x);peers=[]
    for p,v in records.items():
        if not v['audible'] or p==path:continue
        audit['scanned']+=1
        other=samples(p)
        q=align(master,band(other))
        if not q:continue
        audit['links'].append(dict(q,asset=v['id']))
        if q['duplicate']:continue
        a=q['sample'];peers.append(other[a:a+len(x)])
    if not peers:return y,audit
    def spec(z):return signal.stft(z,16000,nperseg=640,noverlap=480)[2]
    def smooth(z):return ndimage.gaussian_filter(z,(1,4))
    z=spec(x);power=smooth(abs(z)**2)
    weights=[]
    for peer in peers:
        w=spec(peer);cross=z*w.conj()
        weights.append(abs(smooth(cross.real)+1j*smooth(cross.imag))/(np.sqrt(power*smooth(abs(w)**2))+1e-9))
    support=np.median(weights,axis=0)
    # Use peer agreement only to shape gain. Never splice a delayed microphone.
    mask=.66+.34*np.clip((support-.12)/.54,0,1)
    v=signal.istft(spec(y)*mask,16000,nperseg=640,noverlap=480)[1][:len(y)].astype('f')
    v*=min(1.35,y.std()/(v.std()+1e-8))
    if not np.isfinite(v).all() or max(abs(v))>.98:return y,audit
    lag=int(np.argmax(signal.correlate(v,y,method='fft'))+1-len(y))
    before,after=wordscore(y,line),wordscore(v,line)
    ref,new=residual_identity(y),residual_identity(v)
    sim=float(ref@new) if ref is not None and new is not None else 0.
    keep=float(retention(y,v));delta=contrast(v)-contrast(y)
    audit.update(lag=lag,before=before,after=after,similarity=sim,keep=keep,contrastGain=delta)
    if lag==0 and keep>=.99 and sim>.9 and delta>0 and after['span']>=before['span'] and after['ratio']>=before['ratio']:
        audit['applied']=True
        return v,audit
    return y,audit

def expand(bank,records):
    # Keep windows grouped by take. Additional windows must never count as new actors or takes.
    from scene_voice import residual_identity
    from drama import samples,match
    from performance import tracks,lip_metrics
    report={}
    for role,anchors in bank.get('provisional',{}).items():
        refs={}
        for a in anchors:
            path=a['path']
            clip=samples(path)[round(a['start']*16000):round(a['end']*16000)]
            vec=residual_identity(clip)
            if vec is not None:refs[path]=(vec,a['group'])
        rows=[]
        for a in anchors:
            if a['group']!='speech':continue
            path=a['path'];full=samples(path)
            pos=[v for p,(v,g) in refs.items() if g=='speech' and p!=path and not match(full,samples(p))]
            neg=[v for v,g in refs.values() if g=='reader']
            if not pos or not neg:continue
            for j in range(int((a['end']-a['start'])//3)):
                start=a['start']+3*j;k=round(start*16000)
                vec=residual_identity(full[k:k+48000])
                if vec is None:continue
                lip=lip_metrics(tracks(path),start,start+3,full)
                own=min(float(vec@v) for v in pos);other=max(float(vec@v) for v in neg)
                eligible=own>.32 and own-other>.18 and lip['score']>.48 and lip['coverage']>=.5
                rows.append(dict(take=a['take'],start=start,similarity=round(own,3),reader=round(other,3),eligible=bool(eligible)))
        report[role]=rows
    return report

def phones(rows,anchors):
    # Mandarin bilabial closure and open nucleus cues, measured on visible frames only.
    from episode import sounds
    out=[]
    for a,b,ch in anchors:
        syll=sounds(ch)
        if len(syll)!=1 or b-a<2:continue
        py=syll[0].lower()
        close=py.startswith(('b','p','m'))
        if not close and 'a' not in py:continue
        onset=rows[max(a-2,0):a+1];nucleus=rows[a+1:min(b+2,len(rows))]
        refs=[r for r in rows[max(0,a-12):b+12] if r is not None]
        if len(refs)<10 or len(onset)<2 or len(nucleus)<2:continue
        if any(r is None for r in onset+nucleus):continue
        if np.ptp([r[0]+r[2]/2 for r in refs])>.10:continue
        lo,hi=np.percentile([r[4] for r in refs],[20,80])
        if hi-lo<.025:continue
        start=min(r[4] for r in onset);peak=max(r[4] for r in nucleus)
        ok=peak>=hi and (not close or (start<=lo+.25*(hi-lo) and peak-start>.03))
        out.append(dict(word=ch,pinyin=py,start=int(a),cue='双唇闭合再打开' if close else '开口韵腹',supported=bool(ok)))
    return out

def bridge(shots,mem,mode):
    from versions import sid,frames,part,cover,audio_signature
    from drama import inspect,proxy
    from continuity321 import source
    props={s['scene']:set(s['props']) for s in mem['states']}
    out=[];edits=[];t=0
    for i,s in enumerate(shots):
        prev=shots[i-1] if i else None
        if prev and sid(prev)!=sid(s) and prev['role'].endswith(' · 动作') and not s['role'].endswith(('动作','反应')) and not prev.get('layers') and not any(q.get(k) for q in (s,prev) for k in ('locked','soundIn','soundOut')) and not any(v.get('pinned') or v.get('lane')!=2 or v.get('points') or v.get('connectionID') for v in s.get('layers') or []):
            shared=props.get(sid(prev),set())&props.get(sid(s),set())
            cues=[u for u in sorted(shared) if u in prev['description'].split(' · ')[0] and u in s['description'].split(' · ')[0]]
            n=frames(s);lead=[16,21,11][mode]
            if cues and n>=lead+24:
                path,f=source(prev);f+=frames(prev)
                if f+lead<=inspect(path)[0]:
                    images=proxy(path)
                    span=images[max(0,(f-5)//5):(f+lead+4)//5]
                    if len(span)>=3 and max(np.mean(abs(a.astype('f')-b)) for a,b in zip(span,span[1:]))<38:
                        first=part(s,0,lead);cover(first,path,f)
                        first['layers'][0]['pinned']=True
                        first['reviewNote']='道具衔接 · '+cues[0]+' · 保留后场原声'
                        out[-1]=dict(out[-1],reviewNote='道具衔接 · 延续动作')
                        out.extend([first,part(s,lead,n)])
                        edits.append(dict(at=t/25,prop=cues[0],frames=lead,shot=len(out)-1))
                        t+=n;continue
        out.append(s);t+=frames(s)
    if audio_signature(shots)!=audio_signature(out):return shots,[]
    return out,edits

def episode_review(plan,versions,audit,best):
    row=audit[best];wind=plan.get('sceneVoice',{}).get('wind',[])
    missing=[dict(scene=s['id'],role=t.get('speaker'),line=t['text'],state=t['status'])
        for s in plan['scenes'] for t in s['turns'] if t.get('status') in ('未匹配','口型补选待听')]
    return dict(version=326,best=best,missing=missing,sceneOrder=row['continuity325'],
        shifts=final_bridges(versions[best]['shots']),conflicts=[dict(shot=d['shot'],at=d['at'],role=d['role']) for d in row['dialogue'] if d['fusion']['state']=='conflict'],
        microphones=[dict(role=d['role'],result=(d.get('separation') or {}).get('joint326')) for d in wind],
        tentative=plan.get('sceneVoice',{}).get('candidates',{}).get('windows326',{}) if plan.get('sceneVoice',{}).get('candidates') else {})

def alternate(shots,inventory,folder):
    """Add validated multichannel masks as reversible production sound choices."""
    from drama import samples
    from location_sound import waveform
    from scipy.io import wavfile
    import hashlib
    records={v['path']:v for v in inventory};report=[]
    for i,s in enumerate(shots):
        path=s.get('audioPath');n=round(s['duration']*25)
        if path not in records or n<75 or s['role'].endswith(('动作','反应')) or s.get('locked'):continue
        peers={v['path']:records[v['path']] for v in s.get('editSources',[]) if v['path'] in records and v.get('track')}
        if not any(p!=path for p in peers):continue
        offset=(round(s['sourceStart']*25)+s.get('audioOffsetFrames',0))*640+s.get('audioRemainder16k',0)
        full=samples(path);x=full[offset:offset+n*640]
        if offset<0 or len(x)!=n*640 or x.std()<.0002:continue
        y,info=reconstruct(x,x,peers,path,s.get('description',''))
        if not info['applied']:continue
        fade=np.linspace(0,1,640)
        y[:640]=y[:640]*fade+x[:640]*(1-fade)
        y[-640:]=y[-640:]*(1-fade)+x[-640:]*fade
        data=full.copy();data[offset:offset+len(x)]=y
        folder.mkdir(exist_ok=True,parents=True)
        dest=folder/('联合同期-'+hashlib.sha256(data.tobytes()).hexdigest()[:16]+'.wav')
        if not dest.exists():wavfile.write(dest,16000,(data.clip(-.999,.999)*32767).astype('<i2'))
        if not any(v['path']==str(dest) for v in s['editSources']):
            s['editSources'].append(dict(path=str(dest),frame=offset//640,sample=offset,video=False,track=True,levels=waveform(y*s.get('productionGain',1.),n)))
        report.append(dict(shot=i+1,role=s['role'],candidate=dest.name,**info))
    return report

def final_bridges(shots):
    at=0;result=[]
    for i,s in enumerate(shots):
        note=s.get('reviewNote') or ''
        if note.startswith('道具衔接 · ') and note.endswith('保留后场原声') and s.get('layers'):
            result.append(dict(shot=i+1,at=at/25,frames=round(s['duration']*25),prop=note.split(' · ')[1]))
        at+=round(s['duration']*25)
    return result

def proof(root,name,shots):
    """Blind higher-resolution follow-up for object transitions in the winning render."""
    import av
    from watchback import ask
    from PIL import Image
    response=[]
    times=np.cumsum([0]+[round(s['duration']*25) for s in shots])
    for mark in final_bridges(shots):
        i=mark['shot']-1
        prior=[k for k in range(max(i-12,0),i) if mark['prop'] in shots[k]['description'] and shots[k].get('layers') and '特写' in (shots[k].get('directorNote') or '')]
        if not prior:continue
        k=prior[-1]
        ids=[int((times[k]+times[k+1])//2),int(times[i]-10),int(times[i+1]-2),int(times[i+1]+5)]
        board=Image.new('RGB',(1120,498))
        with av.open(str(root/name/'roughcut.mp4')) as c:
            for j,target in enumerate(ids):
                c.seek(target*40000)
                frame=next((v for v in c.decode(video=0) if int(round(v.time*25))==target),None)
                if frame is None:break
                board.paste(frame.to_image(width=280,height=498),(j*280,0))
            else:
                file='衔接复检-'+str(i+1)+'.jpg'
                board.save(root/name/file,quality=96)
                detail={}
                for col,question in enumerate(['手中物品的颜色和形状','人物姿态、手的高度和朝向','人物姿态、手的高度和朝向','环境、衣着及手中持物']):
                    tile=board.crop((280*col,0,280*(col+1),498))
                    detail[str(col+1)]=ask(tile,'只看这一张图。请描述'+question+'。不确定写未知。返回 JSON {"visible":"30字内，不推测剧情"}')
                response.append(dict(frames=ids,observation=detail,image=file))
    return response
