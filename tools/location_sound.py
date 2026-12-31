"""Production sound selection. All offsets measured in 16 kHz samples."""
from pathlib import Path
import re,hashlib
from functools import lru_cache
from collections import defaultdict
import numpy as np
from scipy import signal
from drama import key,cache,read,save,samples
RATE=16000
AUDIO={'.wav','.aif','.aiff','.caf','.m4a','.flac','.bwf'}
def excluded(p):
    return bool(re.search(r'配音|后配|旁白|音效|音乐|\b(?:adr|dub|music|sfx)\b',str(p),re.I))

def filtered(x):
    return signal.sosfilt(signal.butter(3,[280,3300],fs=RATE,btype='bandpass',output='sos'),x).astype('f')

def align(x,y):
    # Independent sections must agree on lag. Envelopes or ASR similarity alone are insufficient.
    if min(len(x),len(y))<RATE*4:return
    a,b=filtered(x),filtered(y)
    if min(a.std(),b.std())<1e-5:return
    if len(a)>len(b):
        r=align(y,x)
        if r:r['offset']=-r['offset']
        return r
    small=a[::4];big=b[::4]
    block=min(len(small)//4,12000)
    peaks=[]
    for t in np.unique(np.linspace(0,len(small)-block,min(22,len(small)//block),dtype=int)):
        part=small[t:t+block]
        if part.std()<1e-5:continue
        corr=signal.correlate(big,part,mode='valid',method='fft')
        idx=int(np.argmax(abs(corr)))
        strength=abs(corr[idx])/(np.linalg.norm(part)*np.linalg.norm(big[idx:idx+block])+1e-9)
        if strength>.072:peaks.append((int(idx-t)*4,float(strength),int(t)*4))
    if len(peaks)<3:return
    group=max(([p for p in peaks if abs(p[0]-lag)<=160] for lag,_,_ in peaks),key=lambda g:(len(g),sum(p[1] for p in g)))
    if len(group)<3 or group[-1][2]-group[0][2]<2*block*4:return
    lag=round(np.median([p[0] for p in group]))
    center=sorted(group,key=lambda p:-p[1])[0][2]
    lo=max(center,200-lag);hi=min(center+block*4,len(b)-lag-200)
    if hi<=lo:return
    lag+=int(np.argmax(abs(signal.correlate(b[lo+lag-200:hi+lag+200],a[lo:hi],mode='valid',method='fft'))))-200
    return dict(offset=lag,blocks=len(group),span=round((group[-1][2]-group[0][2])/RATE,2),strength=round(float(np.median([p[1] for p in group])),3))

@lru_cache(12)
def wave(p,version):return samples(p)
def audio(p):return wave(p,key(p))
def pair(p,q):
    a,b=sorted([p,q])
    f=cache/(key(a)+key(b)+'-location-v1.json')
    if f.exists():r=read(f)
    else:
        r=align(audio(a),audio(b))
        save(f,r)
    if r and p!=a:return dict(r,offset=-r['offset'])
    return r

def scan(records,paths,external):
    links=defaultdict(list)
    for p in dict.fromkeys(paths):
        print('本机分析 同期录音',Path(p).name,flush=True)
        for q in external+list(records):
            if p==q:continue
            if q in records:
                if not set(records[p]['scenes']).intersection(records[q]['scenes']):continue
                if not records[q]['audible']:continue
                if min(len(audio(p)),len(audio(q)))<64000:continue
            m=pair(p,q)
            if m:links[p].append(dict(path=q,**m))
    return links

def quality(p,a,b):
    import dialogue
    x=audio(p)[a:b]
    y=dialogue.clean(p,key(p))[a:b]
    if len(y)<16000 or np.std(y)<.00015:return dict(score=-99,heard='')
    def rms(z):
        return z[:len(z)//800*800].reshape(-1,800).std(1)
    speech=rms(y);raw=rms(x)
    level=np.percentile(speech,85)
    active=speech>max(.0003,.22*level)
    clip=float(np.mean(np.abs(x)>.995))
    ratio=float(20*np.log10((np.median(speech[active])+.00001)/(np.median(raw[active])+.0001)))
    burst=float(20*np.log10((np.percentile(raw,99)+.00001)/(np.median(raw)+.00001)))
    score=ratio-.28*max(0,burst-11)-min(10,clip*450)
    return dict(score=round(score,2),clip=round(clip,5),burst=round(burst,1),ratio=round(ratio,1),heard=dialogue.decode(y))


def select(plan,request):
    import dialogue
    if not plan.get("soundSelection"):dialogue.quarantine(plan)
    inventory={v['path']:v for v in plan['inventory']}
    external=[];ignored=[]
    for p in sorted(set(request.get('recordings') or [])):
        if excluded(p) or Path(p).suffix.lower() not in AUDIO or not Path(p).is_file():
            ignored.append(p);continue
        try:
            if audio(p).std()>.0001:external.append(p)
            else:ignored.append(p)
        except (OSError,ValueError, __import__('subprocess').CalledProcessError):ignored.append(p)
    groups=[];cursor=0
    for s in plan['shots']:
        p=s['audioPath'];a=round(s['sourceStart']*25)+s['audioOffsetFrames'];n=round(s['duration']*25)
        if p and 'productionGain' not in s and s['cameraMovement']!='动作':
            if groups and groups[-1][0]==p and groups[-1][2]==a and groups[-1][3]+a-groups[-1][1]==cursor:
                groups[-1][2]+=n;groups[-1][4].append(s)
            else:groups.append([p,a,a+n,cursor,[s]])
        cursor+=n
    links=scan(inventory,[g[0] for g in groups],external)
    summary=dict(external=external,excluded=ignored,links=links,runs=[])
    for p,a,b,t,shots in groups:
        entry=dict(master=p,start=a,end=b,timeline=t,choices=[],selected=p)
        summary['runs'].append(entry)
        if not links.get(p) or not plan.get('voiceAnchors'):continue
        src=quality(p,a*640,b*640);entry['original']=src
        best=src['score']+2.5;shift=0
        for link in links[p]:
            q=link['path'];d=link['offset'];lo=a*640+d;hi=b*640+d
            if lo<0 or hi>len(audio(q)):continue
            alt=quality(q,lo,hi)
            entry['choices'].append(dict(path=q,**alt))
            if dialogue.cue.search(alt['heard']):continue
            if src.get('clip',0)>.004 and alt.get('clip',1)<src['clip']*.8 and q in inventory:
                from turn_repair import sound_angle
                refined=sound_angle(p,q,a,b-a)
                if refined:
                    d=refined['offset'];lo=a*640+d;hi=b*640+d
                    alt=quality(q,lo,hi)
                    if dialogue.cue.search(alt['heard']):continue
            if alt['score']<=best:continue
            if len(alt['heard'])<max(3,len(src['heard'])*.72):continue
            # Demand local acoustic agreement as well as whole-take synchronization.
            x=filtered(audio(p)[a*640:b*640]);y=filtered(audio(q)[lo:hi])
            votes=[]
            for k in range(0,len(x)-7999,8000):
                z=x[k:k+8000];w=y[k:k+8000]
                r=signal.correlate(z,w,method='fft')
                votes.append(float(abs(r[7999-240:8000+240]).max()/(np.linalg.norm(z)*np.linalg.norm(w)+1e-8)))
            if sum(v>.095 for v in votes)<2:continue
            entry.update(selected=q,offsetSamples=d,localMatches=sum(v>.095 for v in votes))
            best=alt['score'];shift=d
        if entry['selected']!=p:
            frames,rem=divmod(shift,640)
            for s in shots:
                s['audioPath']=entry['selected'];s['audioOffsetFrames']+=frames;s['audioRemainder16k']=rem
    plan['soundSelection']=summary
    balance_runs(plan)
    edit_sources(plan)
    return plan

def report(root,plan):
    m=plan.get('soundSelection')
    if not m:return
    rows=['同期录音复核 · 保留整段原声，换轨不改画面','时间为成片秒数，偏移为候选录音相对原机位的秒数。分值综合降噪后的人声占比、突发干扰和削波，只用于比较同期录音。']
    for p in m['excluded']:rows.append('排除配音或不可用录音  '+Path(p).name)
    for p in m['external']:
        rows.append('独立录音  '+Path(p).name+('  已同步' if any(q['path']==p for links in m['links'].values() for q in links) else '  未验证同步'))
    for r in m['runs']:
        p=r['master'];q=r['selected']
        rows.append(f"\n{r['timeline']/25:.2f} – {(r['timeline']+r['end']-r['start'])/25:.2f} 秒  {Path(p).stem.split('_')[0]}  "+('沿用' if p==q else '换用 '+Path(q).name))
        if not r['choices']:rows.append('  无完整覆盖且同步可信的其他录音')
        for c in r['choices']:
            link=next(x for x in m['links'][p] if x['path']==c['path'])
            rows.append(f"  {Path(c['path']).name}  {link['offset']/16000:+.5f} 秒  {link['blocks']} 处同步  原轨 {r['original']['score']}  候选 {c['score']}")
    (root/'同期录音复核.txt').write_text('\n'.join(rows))

def waveform(x,n):
    # One RMS/peak blend per timeline frame. A shared absolute scale preserves silence.
    frames=np.pad(x[:n*640],(0,max(0,n*640-len(x)))).reshape(n,640)
    level=np.sqrt(np.mean(frames**2,axis=1))*.75+np.max(abs(frames),axis=1)*.25
    return np.clip((20*np.log10(level+1e-7)+65)*255/65,0,255).round().astype(int).tolist()

@lru_cache(6)
def thumbnails(path):
    from drama import proxy
    return proxy(path)

def strip(path,start,n):
    from PIL import Image
    import io,base64
    frames=thumbnails(path)
    out=Image.new('RGB',(4*56,96))
    for i in range(4):
        idx=min(len(frames)-1,round((start+n*(i+.5)/4)/5))
        frame=Image.fromarray(frames[idx][:,:,::-1])
        out.paste(frame.crop((52,3,188,237)).resize((56,96)),(i*56,0))
    buf=io.BytesIO()
    out.save(buf,format='JPEG',quality=82)
    return base64.b64encode(buf.getvalue()).decode()

def edit_sources(plan):
    m=plan['soundSelection']
    inventory={v['path'] for v in plan['inventory']}
    cursor=0
    for s in plan['shots']:
        n=round(s['duration']*25);first=round(s['sourceStart']*25)
        sound=(first+s['audioOffsetFrames'])*640+s.get('audioRemainder16k',0)
        options=[]
        def add(path,pos,video,track):
            if not path or pos<0:return
            vframe=round(pos/640)
            if video and vframe+n>__import__('drama').inspect(path)[0]:video=False
            if track and pos+n*640>len(audio(path))+640:track=False
            if not (video or track):return
            opt=dict(path=path,frame=vframe,sample=pos,video=video,track=track)
            if track:
                pcm=audio(path)
                gain=s.get('productionGain',1)
                opt['levels']=waveform(pcm[pos:pos+n*640]*gain,n)
                pre=min(pos//640,100);end=pos+n*640
                post=min(max(0,(len(pcm)-end)//640),100)
                opt['preRoll']=waveform(pcm[pos-pre*640:pos]*gain,pre) if pre else []
                opt['postRoll']=waveform(pcm[end:end+post*640]*gain,post) if post else []
            if video:opt['thumbnail']=strip(path,vframe,n)
            options.append(opt)
        run=next((r for r in m['runs'] if r['timeline']<=cursor and cursor+n<=r['timeline']+r['end']-r['start']),None)
        if run:
            master=run['master'];pos=(cursor-run['timeline']+run['start'])*640
            add(master,pos,True,True)
            for q in m['links'].get(master,[]):
                add(q['path'],pos+q['offset'],q['path'] in inventory,True)
        if not any(o['video'] and o['path']==s['assetPath'] and o['frame']==first for o in options):
            add(s['assetPath'],first*640,True,False)
        if s.get('audioPath') and not any(o['track'] and o['path']==s['audioPath'] and o['sample']==sound for o in options):
            add(s['audioPath'],sound,False,True)
        s['editSources']=options
        s['bankFile']=(plan.get('voiceLibrary') or {}).get('file')
        cursor+=n

def balance_runs(plan):
    """Attenuate loud takes as a unit, keeping original dynamics across reverse angles."""
    cursor=0
    for shot in plan['shots']:
        n=round(shot['duration']*25)
        for run in plan['soundSelection']['runs']:
            t=run['timeline']
            if not t<=cursor<cursor+n<=t+run['end']-run['start']:continue
            if 'mixGain' not in run:
                p=run['selected'];offset=run.get('offsetSamples',0)
                x=audio(p)[run['start']*640+offset:run['end']*640+offset]
                if len(x)<1600:continue
                level=float(np.percentile(x[:len(x)//1600*1600].reshape(-1,1600).std(1),82))
                run['mixGain']=round(min(1.,.105/max(level,.0001),.88/max(float(np.max(abs(x))),.001)),5)
            if run['mixGain']<1:shot['productionGain']=run['mixGain']
            break
        cursor+=n
