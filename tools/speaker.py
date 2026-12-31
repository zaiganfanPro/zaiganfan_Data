"""Offline supervised NMF experiment. Estimate masks only; never synthesize missing dialogue."""
from pathlib import Path
import sys, os, hashlib
import numpy as np
from scipy import signal, ndimage
from scipy.io import wavfile
import dialogue
from drama import read, save, samples, key
from location_sound import waveform

def spectrum(x):
    return signal.stft(x,16000,nperseg=512,noverlap=352)[2]

def dictionary(y,rank=12):
    x=np.abs(spectrum(y)).astype('f')
    energy=np.linalg.norm(x,axis=0)
    x=x[:,energy>max(1e-6,np.percentile(energy,40))]
    if x.shape[1]<rank:return None
    x=x/(np.linalg.norm(x,axis=0)+1e-8)
    w=x[:,np.linspace(0,x.shape[1]-1,rank).astype(int)].copy()
    h=np.ones((rank,x.shape[1]),'f')/rank
    for _ in range(26):
        h*= (w.T@x)/(w.T@w@h+1e-7)
        w*= (x@h.T)/(w@(h@h.T)+1e-7)
        w/=np.linalg.norm(w,axis=0)+1e-8
    return w

def estimate(x,den,target,other):
    z=spectrum(x)
    a=abs(z);clean=abs(spectrum(den))
    ambient=np.percentile(a,22,axis=1,keepdims=True).astype('f')
    w=np.hstack([target,other,ambient/(np.linalg.norm(ambient)+1e-9)])
    h=np.maximum(w.T@clean,1e-9)
    cross=h.copy();gram=w.T@w
    for _ in range(22):h*=cross/(gram@h+1e-10)
    t=target.shape[1]
    wanted=target@h[:t];rest=w[:,t:]@h[t:]
    mask=ndimage.gaussian_filter(wanted/(wanted+rest+1e-9),(1.25,2))
    # The mixture phase retains original timing even if denoiser phase differs.
    speech=np.clip(clean/(a+1e-8),0,1)
    mask=(.22+.78*speech)*(.45+.55*np.sqrt(mask))
    return signal.istft(z*mask,16000,nperseg=512,noverlap=352)[1][:len(x)].astype('f')

def training(plan,clips=None):
    lib=plan.get('voiceLibrary') or {}
    rules={};rows=[]
    if lib.get('independent'):
        groups=lib.get('roles',{})
    elif lib.get('file'):
        path=dialogue.base.parent/'VoiceBanks'/Path(lib['file']).name
        prefs=path.with_suffix('.roles.json')
        rules=read(prefs) if prefs.exists() else {}
        groups=read(path)['roles']
    else:return []
    for role,refs in groups.items():
        for r in refs:
            label=next((rules[k] for k in r['keys'] if k in rules),role)
            p=r['path']
            if not label or not Path(p).exists() or key(p) not in r['keys']:continue
            y=dialogue.clean(p,key(p))[round(r['start']*16000):round(r['end']*16000)]
            if len(y)<16000:continue
            if clips is not None:clips.append((label,set(r['keys']),y))
            w=dictionary(y)
            if w is not None:rows.append((label,set(r['keys']),w,np.array(r['embedding'])))
    for v in plan['inventory']:
        for seg in v.get('secondPass',[]):
            if not dialogue.cue.search(seg['text']) or not 1.2<seg['end']-seg['start']<4:continue
            p=v['path'];y=dialogue.clean(p,key(p))[round(seg['start']*16000):round(seg['end']*16000)]
            if clips is not None:clips.append(('现场',{key(p)},y))
            w=dictionary(y,6);vec=dialogue.embed(y)
            if w is not None and vec is not None:rows.append(('现场', {key(p)},w,vec))
            break
        if sum(r[0]=='现场' for r in rows)>=6:break
    return rows

def separate(plan,folder):
    folder=Path(folder).resolve();folder.mkdir(parents=True,exist_ok=True)
    import voice_mask,target_voice
    clips=[];nets={}
    rows=training(plan,clips)
    report=[];outputs={};cursor=0
    bytime={}
    for s in plan['shots']:
        bytime[cursor]=s
        cursor+=round(s['duration']*25)
    for r in plan['soundSelection']['runs']:
        t=r['timeline'];s=bytime[t];p=r['selected'];role=(s.get('role') or '').split(' · ')[1:2]
        if not role:continue
        role=role[0]
        # Do not process a shared source range as one character.
        roles={q.get('role','').split(' · ')[1] for k,q in bytime.items()
               if t<=k<t+r['end']-r['start'] and ' · ' in q.get('role','') and not q['role'].endswith(('反应','动作'))}
        if len(roles)>1 or ' / ' in role:continue
        if any(q.get('locked') for k,q in bytime.items() if t<=k<t+r['end']-r['start']):continue
        exclude={key(p),key(r['master']),key(s['assetPath'])}
        refs=[row for row in rows if not row[1]&exclude]
        own=[row for row in refs if row[0]==role]
        if not own:continue
        a=r['start']*640+r.get('offsetSamples',0);b=r['end']*640+r.get('offsetSamples',0)
        x=samples(p)[a:b];den=dialogue.clean(p,key(p))[a:b]
        if len(x)<16000 or len(x)!=len(den) or np.std(den)<.00015:continue
        vec=dialogue.embed(den)
        if vec is None:continue
        score=lambda items:max([float(vec@u) for _,_,_,u in items]+[0.])
        target=score(own);rival=score([u for u in refs if u[0]!=role])
        other=[w for n,_,w,_ in refs if n!=role]
        if not other:continue
        keep=[i for i,(_,keys,_) in enumerate(clips) if not keys&exclude]
        identity=(role,tuple(keep))
        if identity not in nets:
            nets[identity]=voice_mask.train([clips[i][2] for i in keep if clips[i][0]==role],
                                             [clips[i][2] for i in keep if clips[i][0]!=role])
        net=nets[identity]
        if not net:continue
        weights,metric=net
        y=voice_mask.apply(x,den,weights)
        model="mask-MLP-1";lag=None;correlation=None;post=None;opponent=None
        try:
            separated=target_voice.extract(x,[clips[i][2] for i in keep if clips[i][0]==role])
        except Exception as exc:
            print("WeSep 暂不可用",str(exc)[:180],flush=True);separated=None
        if separated is not None:
            y,lag,correlation=separated
            model="WeSep BSRNN ECAPA"
            cleaned=np.asarray(dialogue.engine()[0].run((y*(x.std()/y.std())).astype("f"),16000).samples,dtype="f")
            embedding=dialogue.embed(cleaned)
            if embedding is not None:
                post=max(float(embedding@u) for _,_,_,u in own)
                opponent=max(float(embedding@u) for n,_,_,u in refs if n!=role)
        if not np.isfinite(y).all() or y.std()<1e-6:continue
        y*=min(4,.84/(np.max(abs(y))+1e-8),max(.05,min(.115,x.std()))/y.std())
        retention=target_voice.retention(x,y)
        auto=len(own)>=2 and retention>=.94 and '待核' not in s['role'] and metric>0 and target>=.48 and target>=rival+.025 and '待听' not in s['role']
        if separated is not None:
            auto=target_voice.safe_auto(s['role'],len(own),lag,correlation,post,opponent,target,rival,retention)
        # Preserve ambience and unvoiced consonants in the edit.
        mix=.42*x+.58*y if auto else y
        fade=min(640,len(x)//2)
        f=np.linspace(0,1,fade);mix[:fade]=x[:fade]*(1-f)+mix[:fade]*f;mix[-fade:]=x[-fade:]*f+mix[-fade:]*(1-f)
        if p not in outputs:outputs[p]=samples(p).copy()
        outputs[p][a:b]=mix
        report.append(dict(retention=retention,validationDB=metric,model=model,lag=lag,correlation=correlation,post=post,opponent=opponent,time=t/25,role=role,path=p,start=a,end=b,referenceCount=len(own),target=round(target,3),other=round(rival,3),used=bool(auto),heard=dialogue.decode(y),raw=dialogue.decode(den)))
        print(role,t/25,round(target,2),auto,report[-1]['heard'][:28],flush=True)
    for p,pcm in outputs.items():
        path=folder/('神经-'+Path(p).stem[:10]+'-'+key(p)[:8]+'.wav')
        wavfile.write(path,48000,(np.clip(signal.resample_poly(pcm,3,1),-.999,.999)*32767).astype('<i2'))
        for r in report:
            if p!=r['path']:continue
            r['output']=str(path)
            for k,s in bytime.items():
                if not r['time']*25-.01<=k<r['time']*25+(r['end']-r['start'])/640-.01 or s['audioPath']!=p:continue
                pos=(round(s['sourceStart']*25)+s['audioOffsetFrames'])*640+s.get('audioRemainder16k',0)
                n=round(s['duration']*25)
                if pos<r['start'] or pos+n*640>r['end']:continue
                opt=dict(path=str(path),sample=pos,frame=pos//640,track=True,video=False,levels=waveform(pcm[pos:pos+n*640]*s.get('productionGain',1),n))
                s.setdefault('editSources',[]).append(opt)
                if r['used']:s['audioPath']=str(path)
    save(folder/'分离评估.json',report)
    return report

if __name__=='__main__':
    root=Path(sys.argv[1]);p=read(root/'剧情与机位.json')
    separate(p,root/'角色声轨')
    save(root/'分离方案.json',p)
