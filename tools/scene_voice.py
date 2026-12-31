"""Project-local take evaluation. Preserve original sample grid and dry options."""
from drama import *
from scipy import signal,ndimage as nd
from scipy.io import wavfile

def filter_wind(x,other=None,rate=16000):
    # Two microphone coherence protects dialogue without adding delayed sound.
    n=round(rate*.048);hop=round(rate*.008)
    def spec(v):return signal.stft(v,rate,nperseg=n,noverlap=n-hop)
    f,t,z=spec(x)
    power=abs(z)**2
    slow=nd.gaussian_filter(power,(1.1,2))
    floor=np.quantile(slow,.29,axis=1,keepdims=True)
    local=nd.minimum_filter1d(nd.uniform_filter1d(slow,26,axis=1),104,axis=1)
    noise=.62*floor+.38*np.clip(local,floor*.4,floor*2.4)
    ratio=slow/(noise+1e-12)
    gain=np.clip((ratio-1.4)/(ratio+.8),0,1)
    if other is not None and len(other)==len(x):
        zz=spec(other)[2]
        smooth=lambda v:nd.gaussian_filter(v,(1.4,4.2))
        cross=z*zz.conj()
        coh=abs(smooth(cross.real)+1j*smooth(cross.imag))/(np.sqrt(smooth(power)*smooth(abs(zz)**2))+1e-12)
        support=np.clip((coh-.25)/.55,0,1)
        gain=.56*gain+.44*support
        # Only combine phase-consistent bins at the estimated fractional-frame lag.
        scale=np.clip(np.sqrt(smooth(power)/(smooth(abs(zz)**2)+1e-10)),.5,2.)
        z=.86*z+.14*zz*scale
    gain=nd.gaussian_filter(np.clip(gain,0,1),(1.5,2.7))
    # The broad wind bed moves slowly. Prefer narrow harmonics over broad-band gusts.
    local_peak=slow/(nd.gaussian_filter(slow,(7,1))+1e-10)
    harmonic=nd.gaussian_filter(np.clip((local_peak-.95)/1.55,0,1),(1.1,1.5))
    gain=np.clip(gain*(.4+1.25*harmonic)+.3*harmonic,0,1)
    mask=(.16+.84*gain)*np.interp(f,[0,90,180,260,5800,7900],[.02,.06,.4,1,.75,.25])[:,None]
    y=signal.istft(z*mask,rate,nperseg=n,noverlap=n-hop)[1][:len(x)]
    return y.astype('f')

def profile_file(plan):
    import dialogue
    name=(plan.get('voiceLibrary') or {}).get('file')
    if name:return dialogue.base.parent/'VoiceBanks'/('scene315-'+Path(name).stem+'.json')

def learn_review(plan,shots):
    """Index single-role ranges from a previous cut. Do not enroll as verified actors."""
    refs=[]
    for sc in plan['scenes']:
        for t in sc['turns']:
            if t.get('status')!='连续原声待核':continue
            for s in shots:
                if not s.get('description','').startswith(t['text']) or not s.get('role','').startswith(sc['id']+' · '):continue
                if ' / ' in s['role'] or s.get('locked'):continue
                path=s['assetPath'];a=round(s['sourceStart']*25);b=a+round(s['duration']*25)
                if refs and refs[-1]['path']==path and refs[-1]['end']==a and refs[-1]['line']==t['text']:
                    refs[-1]['end']=b;continue
                refs.append(dict(path=path,token=key(path),start=a,end=b,line=t['text'],scene=sc['id'],speaker=t['speaker']))
    return refs

def residual_identity(x):
    # Compare high-contrast speech against the *same recording's* background.
    import dialogue
    y=filter_wind(x)
    n=len(y)//1600
    if n<25:return None
    rows=y[:n*1600].reshape(n,1600)
    energy=rows.std(1)
    k=max(11,n//3);idx=np.argsort(energy)
    lo=dialogue.embed(rows[np.sort(idx[:k])].flatten())
    hi=dialogue.embed(rows[np.sort(idx[-k:])].flatten())
    if hi is None or lo is None:return None
    d=hi-lo*(lo@hi)
    return d/np.linalg.norm(d) if np.linalg.norm(d)>.08 else None

def contrast(x):
    z=abs(signal.stft(x,16000,nperseg=640,noverlap=480)[2])[9:155]
    energy=np.mean(z*z,axis=0)
    return float(10*np.log10((np.percentile(energy,90)+1e-10)/(np.percentile(energy,25)+1e-10)))

def render_voice(shots,idx,peer=None,refs=None,negative=None,records=None):
    from location_sound import waveform
    s=shots[idx];p=s['audioPath'];n=round(s['duration']*25)
    pos=(round(s['sourceStart']*25)+s.get('audioOffsetFrames',0))*640+s.get('audioRemainder16k',0)
    x=samples(p)[pos:pos+n*640]
    if len(x)!=n*640 or len(x)<16000 or x.std()<.0002:return
    other=None
    if peer:
        a=peer['sample'];other=samples(peer['path'])[a:a+len(x)]
    separation=None
    if refs is not None:
        from independent_voice import guided
        y,separation=guided(x,refs)
        if negative:
            from review317 import target_mask
            y,separation['conditional']=target_mask(y,refs,negative)
    else:y=filter_wind(x,other)
    if not np.isfinite(y).all() or y.std()<x.std()*.08:return
    gain=min(1.45,.82/(np.max(abs(y))+.0001))
    y=.08*x+.92*gain*y if separation else .16*x+.84*gain*y
    if separation and refs:
        from director318 import wind_guard
        y,separation["windGuard"]=wind_guard(x,y)
    if separation:
        y,separation['adaptive321']=adaptive321(x,y,refs,negative)
        y,separation['deepFilter322']=recover322(p,pos,x,y)
        if refs and negative:
            from fusion323 import suppress
            y,separation['overlap323']=suppress(y,refs,negative)
        from dialogue324 import repair
        y,separation['repair324']=repair(y,refs,negative,s.get('description',''))
        from neural325 import separate
        y,separation['neural325']=separate(y,refs,negative,s.get('description',''))
        if records:
            from joint326 import reconstruct
            y,separation['joint326']=reconstruct(x,y,records,p,s.get('description',''))
    c=signal.correlate(y,x,method='fft')
    lag=int(abs(c).argmax()+1-len(x))
    if lag!=0:return
    # Keep the dry waveform in the handles. Preserve the source sample offset for trimming.
    f=np.linspace(0,1,640);y[:640]=x[:640]*(1-f)+y[:640]*f;y[-640:]=x[-640:]*f+y[-640:]*(1-f)
    data=samples(p).copy();data[pos:pos+len(y)]=np.clip(y,-.98,.98)
    root=cache.parent/'SceneVoice326';root.mkdir(parents=True,exist_ok=True)
    token=hashlib.sha256((key(p)+str((pos,n,peer))).encode()+y.tobytes()).hexdigest()[:18]
    dest=root/(Path(p).stem[:10]+'-'+token+'.wav')
    if not dest.exists():
        with tempfile.NamedTemporaryFile(dir=root,delete=False) as temp:
            wavfile.write(temp,48000,(signal.resample_poly(data,3,1).clip(-.999,.999)*32767).astype('<i2'))
        os.replace(temp.name,dest)
    s['editSources'].append(dict(path=str(dest),frame=pos//640,sample=pos,video=False,track=True,levels=waveform(y*s.get('productionGain',1),n)))
    s['audioPath']=str(dest)
    return dict(source=p,path=str(dest),role=s['role'],pos=pos,frames=n,lag=lag,peer=peer,separation=separation,
        rmsDB=round(float(20*np.log10(y.std()/x.std())),2),before=round(contrast(x),2),after=round(contrast(y),2))

def resolve(plan):
    """Split only a complete shared run whose source options were reviewed on this project."""
    from turn_repair import turn,sound_angle
    from copy import deepcopy
    import dialogue
    if 'sceneVoice' in plan:return plan
    independent=(plan.get('voiceLibrary') or {}).get('independent')
    if independent:
        from independent_voice import discover
        bank=discover(plan);from joint326 import expand;bank['windows326']=expand(bank,plan['inventory'])
    else:
        profile=profile_file(plan)
        if not profile or not profile.exists():return plan
        bank=read(profile)
    records={v['path']:v for v in plan['inventory']}
    if not independent and not any(q.get("path") in records and q.get("token")==key(q["path"]) for q in bank.get("refs",[])):return plan
    shots=deepcopy(plan['shots']);audit=[];denoised=[]
    for sc in plan['scenes']:
        group=[t for t in sc['turns'] if t.get('status')=='连续原声待核']
        if len(group)<2 or len({t.get('asset') for t in group})!=1:continue
        text=''.join(t['text'] for t in group)
        ids=[i for i,s in enumerate(shots) if s['role'].startswith(sc['id']+' · ') and ' / ' in s['role'] and s['description'].startswith(text)]
        if not ids:continue
        start,end=ids[0],ids[-1]+1
        block=shots[start:end]
        if any(s.get('locked') or s.get('soundIn') or s.get('soundOut') or s.get('layers') or (' / ' not in s['role'] and '反应' not in s['role']) for s in block):continue
        new=[];rows=[]
        for t in group:
            refs=[q for q in bank['refs'] if q['scene']==sc['id'] and t['text']==q['line'] and q['speaker']==t['speaker'] and q['path'] in records and q['token']==key(q['path'])]
            candidates=t.get('performance',{}).get('candidates',[])
            rejected={q['asset'] for q in candidates if q.get('possibleReader')}
            opts=[]
            for ref in refs:
                path=ref['path'];a=ref['start'];b=ref['end'];n=b-a
                if records[path]['id'] in rejected or n<25:continue
                if any(dialogue.cue.search(q['text']) and min(b/25,q['end'])-max(a/25,q['start'])>.5 for q in records[path]['secondPass']):continue
                peers={v['path'] for v in records.values() if v['id'] in {k for sim,k in records[path]['linkedViews'] if sim>=.94}}
                peers.update(s['audioPath'] for s in block if s.get('audioPath') in records)
                peers.discard(path)
                s,meta=turn(block[0],sc['id']+' · '+t['speaker'],t['text'],path,a/25,b/25,sorted(peers))
                source=meta['selected'];k=source['sample']
                x=samples(source['path'])[k:k+n*640]
                meta['excluded']=sorted(rejected)
                meta['contrast']=round(contrast(x),2)
                decision=verify_candidate(x,t['speaker'],bank,records,{path,source['path']}|peers)
                meta['identity']=decision
                if decision['state']=='reader':continue
                score=meta['contrast']-50*source['clipping']+decision['margin']
                if independent:
                    from difflib import SequenceMatcher
                    from episode import sounds
                    heard=dialogue.decode(filter_wind(x))
                    phonetic=SequenceMatcher(None,sounds(t['text']),sounds(heard)).ratio()
                    lip=ref['lip']
                    score=min(meta['contrast'],10)*.1+3*decision['margin']+.6*(decision.get('confidenceCoverage',.5)-.5)+lip['score']+lip.get('width',0)+4*phonetic-10*source['clipping']
                    if ref['origin']=='adjacent' and n/25<len(sounds(t['text']))/2.9:continue
                    meta.update(origin=ref['origin'],heard=heard,lip=lip,score=score)
                opts.append((score,s,meta))
            if not opts:break
            _,s,meta=max(opts,key=lambda x:x[0])
            if (plan['voiceLibrary'].get('counts') or {}).get(t['speaker'],0)<2:
                s['role']+=' · 待核'
            new.append(s);rows.append(meta)
        if len(new)!=len(group):continue
        for j,(s,meta) in enumerate(zip(new,rows)):
            alt=next((a for a in meta['options'] if a['path']!=s['audioPath'] and len(a.get('votes',[]))>=3),None)
            if independent and meta['identity']['state']=='provisional':
                paths={a['path'] for a in meta['options']}
                refs=[samples(q['path'])[round(q['start']*16000):round(q['end']*16000)] for q in bank['provisional'][group[j]['speaker']] if q['group']=='speech' and q['path'] not in paths]
                neg=[]
                for q in bank['provisional'][group[j]['speaker']]:
                    if q['group']!='reader' or q['path'] in paths:continue
                    other=samples(q['path'])
                    if any(match(samples(p),other) for p in paths):continue
                    neg.append(other[round(q['start']*16000):round(q['end']*16000)])
                    if len(neg)>=3:break
                info=render_voice(new,j,refs=refs,negative=neg,records=records)
                if info:denoised.append(info)
            elif alt and meta['selected']['clipping']<.003:
                info=render_voice(new,j,alt)
                if info:denoised.append(info)
        # Preserve a reaction on the listener without breaking the speaker's production audio.
        from versions import part
        reaction=next((s for s in block if '反应' in s['role']),None)
        if reaction:
            n=round(new[0]['duration']*25);length=round(reaction['duration']*25);a=n//2-length//2
            if a>=20:
                base=new[0];mid=part(base,a,a+length)
                mid['layers']=[dict(path=reaction['assetPath'],frame=round(reaction['sourceStart']*25),gain=1,lane=2)]
                mid['role']=reaction['role']
                new[:1]=[part(base,0,a),mid,part(base,a+length,n)]
        shots[start:end]=new;audit+=rows
    for i,s in enumerate(shots):
        if s['role'].endswith('待听') and s.get('audioPath') in records and not any(s.get(k) for k in ('locked','soundIn','soundOut')):
            info=render_voice(shots,i,refs=[] if independent else None,records=records)
            if info:denoised.append(info)
    if audit or denoised:
        cursor=0;runs=[]
        for shot in shots:
            n=round(shot['duration']*25)
            if shot.get('audioPath') and not shot['role'].endswith('动作'):
                a=round(shot['sourceStart']*25)+shot.get('audioOffsetFrames',0)
                runs.append(dict(master=shot['audioPath'],selected=shot['audioPath'],start=a,end=a+n,
                                 offsetSamples=shot.get('audioRemainder16k',0),timeline=cursor,choices=[]))
            cursor+=n
        if plan.get('soundSelection'):plan['soundSelection']['runs']=runs
        plan['sceneVoice']=dict(turns=audit,wind=denoised,independent=independent,candidates=bank if independent else None)
        plan['shots']=shots;plan['frames']=sum(round(s['duration']*25) for s in shots)
    return plan

def verify_candidate(x,speaker,bank,records,excluded):
    anchors=bank.get('provisional',{}).get(speaker,[])
    res=dict(state='unverified',margin=0.,speech=[],reader=[])
    if not anchors:return res
    u=residual_identity(x)
    if u is None:return res
    used=set()
    for q in anchors:
        path=q['path']
        if path in excluded or path not in records or key(path)!=q['token'] or q['take'] in used:continue
        other=samples(path)[round(q['start']*16000):round(q['end']*16000)]
        vec=residual_identity(other)
        if vec is None:continue
        used.add(q['take'])
        res[q['group']].append(round(float(u@vec),3))
    if len(res['speech'])>=2 and res['reader']:
        pos=min(sorted(res['speech'])[-2:]);neg=max(res['reader'])
        res['margin']=round(pos-neg,3)
        if x is not None and len(x)>=64000:
            from director318 import verify_windows
            valid=[q for q in anchors if q["take"] in used and q["path"] not in excluded and q["path"] in records and key(q["path"])==q["token"]]
            res["windows"]=verify_windows(x,list({q["take"]:q for q in valid}.values()))
            reliable=[w for w in res["windows"] if w["reliable"]]
            res['confidenceCoverage']=round(len(reliable)/max(1,len(res["windows"])),3)
            res['uncertain']=[w["start"] for w in res["windows"] if not w["reliable"]]
            if any(w["risk"] for w in res["windows"]):
                res["state"]="unverified"
                if not (neg>.42 and neg-pos>.18):return res
        if neg>.42 and neg-pos>.18:res['state']='reader'
        elif pos>.30 and pos-neg>.15 and (not res.get("windows") or sum(w["reliable"] for w in res["windows"])*2>=len(res["windows"])):res['state']='provisional'
    return res

def adaptive321(x,y,refs,negative):
    """Local spectral floor, independent reader masks and conservative overlap attenuation."""
    import voice_mask as vm
    from target_voice import retention
    z=vm.stft(y)
    power=abs(z)**2
    floor=nd.percentile_filter(power,22,size=(101,1))
    snr=nd.gaussian_filter(power,(2,1))/(floor+1e-11)
    foreground=np.clip((snr-2)/(snr+6),0,1)
    raw=abs(vm.stft(x))**2
    rumble=nd.gaussian_filter1d(raw[:,:6].sum(1)/(raw[:,:95].sum(1)+1e-10),6)
    freq=np.arange(z.shape[1])*16000/512
    gain=(.64+.36*foreground)*(1-.54*rumble[:,None]*np.exp(-(freq/350)**2))
    scores=[];masks=[]
    if len(refs)>=2:
        positive=[filter_wind(u) for u in refs]
        for other in (negative or [])[:3]:
            fit=vm.train(positive,[filter_wind(other)])
            if fit and fit[1]>.2:
                scores.append(fit[1])
                masks.append(vm.forward(vm.features(vm.bands(z)),fit[0])[2])
    if masks:
        # Require agreement before attenuating bins shared with other voices.
        trust=np.max(masks,axis=0)
        trust=np.pad(trust.repeat(4,axis=1),((0,0),(0,1)),mode='edge')
        gain*=.53+.47*np.clip((trust-.18)/.54,0,1)
    gain=nd.gaussian_filter(gain,(2,1))
    a=signal.istft((gain*z).T,16000,nperseg=512,noverlap=352)[1][:len(y)].astype('f')
    meta=dict(validation=scores,rumble=float(rumble.mean()),applied=False)
    if len(a)!=len(y) or not np.isfinite(a).all() or a.std()<.42*y.std():return y,meta
    lag=int(np.argmax(signal.correlate(a,y,method='fft'))+1-len(y))
    keep=float(retention(y,a))
    meta.update(lag=lag,keep=keep)
    if lag or keep<.96:return y,meta
    meta['applied']=True
    return a*min(1.32,y.std()/max(a.std(),1e-8)),meta

def recover322(path,pos,x,y):
    """Use independent neural estimate for time-frequency support, never synthesize or shift words."""
    from performance import isolate
    from target_voice import retention
    meta=dict(applied=False)
    try:
        z=isolate(path)[pos:pos+len(x)]
    except (ImportError,OSError,ValueError,RuntimeError) as err:
        meta['error']=str(err)[:100];return y,meta
    if len(z)!=len(x) or z.std()<1e-6 or np.array_equal(x,z):return y,meta
    lag=int(np.argmax(signal.correlate(z,x,method='fft'))+1-len(x))
    meta['estimateLag']=lag
    if abs(lag)>1280:return y,meta
    aligned=np.roll(z,-lag)
    if lag>0:aligned[-lag:]=0
    if lag<0:aligned[:-lag]=0
    def transform(t):return signal.stft(t,16000,nperseg=640,noverlap=480)[2]
    mix=transform(y)
    strength=abs(transform(aligned))*x.std()/(aligned.std()+1e-8)
    original=abs(transform(x))
    support=nd.gaussian_filter(np.clip(strength/(original+1e-7),0,1),(1.1,2))
    excess=np.clip((strength/(nd.percentile_filter(strength,28,(1,121))+1e-7)-1)/4,0,1)
    gain=.36+.64*np.sqrt(support*nd.gaussian_filter(excess,(1.5,2.5)))
    out=signal.istft(mix*gain,16000,nperseg=640,noverlap=480)[1][:len(y)].astype('f')
    keep=float(retention(y,out));shift=int(np.argmax(signal.correlate(out,y,method='fft'))+1-len(y))
    meta.update(retained=keep,lag=shift,contrastBefore=float(contrast(y)),contrastAfter=float(contrast(out)))
    if not np.isfinite(out).all() or shift or keep<.985 or contrast(out)<contrast(y)-.1:return y,meta
    meta['applied']=True
    return out*min(1.5,y.std()/max(1e-7,out.std())),meta
