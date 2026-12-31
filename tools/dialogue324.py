"""Source-phase reconstruction. Keep the original when held-out voice or word checks fail."""
import numpy as np
from scipy import signal,ndimage as nd
from difflib import SequenceMatcher

def spectrum(x):
    return signal.stft(x,16000,nperseg=640,noverlap=480)[2]

def dictionary(clips):
    # Balance takes by selecting the same number of speech frames in each.
    rows=[]
    for x in clips:
        z=abs(spectrum(x));energy=np.linalg.norm(z,axis=0)
        active=np.where(energy>np.percentile(energy,48))[0]
        if len(active)<12:continue
        x=z[:,active]/(energy[active]+1e-8)
        centers=x[:,np.linspace(0,len(active)-1,12).astype(int)]
        for _ in range(7):
            assignment=(centers.T@x).argmax(0)
            for j in range(12):
                mask=assignment==j
                if mask.any():
                    u=x[:,mask].mean(1)
                    centers[:,j]=u/(np.linalg.norm(u)+1e-8)
        rows.append(centers)
    if len(rows)<2:return None
    return np.hstack(rows).astype('f')

def mask(z,a,b):
    D=np.hstack([a,b])
    target=D.T@abs(z)
    h=target.copy()
    gram=D.T@D
    for _ in range(20):
        h*=target/(gram@h+1e-8)
    p=a@h[:a.shape[1]]
    n=b@h[a.shape[1]:]
    return nd.gaussian_filter(p*p/(p*p+n*n+1e-12),(1.6,2.8))

def fit(refs,others):
    from scene_voice import filter_wind
    if len(refs)<2 or len(others)<2:return None
    p,n=([filter_wind(x) for x in group if len(x)>=48000 and x.std()>.0002] for group in (refs,others))
    a,b=(dictionary([x[:-16000] for x in group]) for group in (p,n))
    if a is None or b is None:return None
    results=[]
    for x,y in zip(p,n):
        u,v=[q[-16000:]/(q[-16000:].std()+1e-7) for q in (x,y)]
        mix=spectrum(u+v);truth=abs(spectrum(u))
        prior=abs(mix)
        estimate=prior*(.32+.68*mask(mix,a,b))
        def error(m):
            scale=np.sum(m*truth)/(np.sum(m*m)+1e-9)
            return np.mean((truth-m*scale)**2)
        results.append(round(float(10*np.log10((error(prior)+1e-10)/(error(estimate)+1e-10))),3))
    return a,b,results

def wordscore(x,line):
    from episode import sounds
    import dialogue
    heard=dialogue.decode(x)
    match=SequenceMatcher(None,sounds(line),sounds(heard),autojunk=False)
    return dict(heard=heard,ratio=round(match.ratio(),3),span=match.find_longest_match().size)

def repair(y,refs,others,line):
    from target_voice import retention
    from scene_voice import residual_identity
    if len(y)<16000 or not np.isfinite(y).all() or y.std()<.0001:return y,dict(applied=False)
    z=spectrum(y)
    mag=abs(z)
    # Repeating spectral components across neighbouring seconds, with consonant protection.
    floor=nd.percentile_filter(mag,35,(1,191))
    smooth=nd.gaussian_filter(mag,(1,2))
    noise=np.clip(floor/(smooth+1e-8),0,1)
    gains=1-.47*noise**1.3
    fitted=fit(refs or [],others or [])
    info=dict(validation=[],applied=False,supervised=False,attempts=[])
    if fitted is not None:
        a,b,db=fitted;info['validation']=db
        if len(db)>=2 and min(db)>0:
            gains*=.5+.5*mask(z,a,b)
            info['supervised']=True
    before=wordscore(y,line);info['before']=before
    ref=residual_identity(y)
    for strength in (.85,.45):
        g=1-strength*(1-gains)
        v=signal.istft(z*g,16000,nperseg=640,noverlap=480)[1][:len(y)].astype('f')
        if len(v)!=len(y) or not np.isfinite(v).all() or v.std()<.38*y.std():continue
        v*=min(1.45,y.std()/max(v.std(),1e-8))
        lag=int(np.argmax(signal.correlate(v,y,method='fft'))+1-len(y))
        keep=float(retention(y,v));candidate=residual_identity(v)
        sim=float(ref@candidate) if ref is not None and candidate is not None else None
        after=wordscore(v,line)
        info['attempts'].append(dict(strength=strength,lag=lag,keep=keep,similarity=sim,after=after))
        if lag or keep<.99 or (ref is not None and (sim is None or sim<.8)):continue
        if after['span']<before['span'] or after['ratio']<before['ratio'] or max(abs(v))>.985:continue
        info.update(applied=True,strength=strength)
        return v,info
    return y,info
