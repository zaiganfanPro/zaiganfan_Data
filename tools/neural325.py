"""Episode-local temporal masking with time-disjoint validation and dry fallback."""
import numpy as np
from scipy import signal,ndimage
import voice_mask as vm

def train(refs,readers):
    from scene_voice import filter_wind
    groups=[]
    for pool in (refs,readers):
        pairs=[]
        for x in pool:
            if len(x)<48000 or not np.isfinite(x).all():continue
            a,b=filter_wind(x[:-16800]),filter_wind(x[-16000:])
            if min(a.std(),b.std())<.0002:continue
            pairs.append((vm.stft(a),vm.stft(b)))
        if len(pairs)<2:return None
        groups.append(pairs)
    import mlx.core as mx,mlx.nn as nn,mlx.optimizers as optim
    rng=np.random.default_rng(325)
    def norm(x):return x/(np.mean(abs(x)**2)**.5+1e-8)
    def draw(pool):
        x=pool[rng.integers(len(pool))][0]
        j=rng.integers(len(x)-39)
        return norm(x[j:j+40])
    def feat(z):
        b=vm.bands(z)
        return np.log(.01+b/(b.mean(-1,keepdims=True)+1e-7)).astype('f')
    pos,neg=groups
    a=np.stack([draw(pos) for _ in range(640)])
    b=np.stack([draw(neg)*rng.uniform(.35,1.8) for _ in range(640)])
    def energy(x):return vm.bands(x.reshape(-1,257)).reshape(640,40,64)
    X=mx.array(feat((a+b).reshape(-1,257)).reshape(640,40,64))
    T=mx.array((energy(a)/(energy(a)+energy(b)+1e-7)).astype('f'))
    mx.random.seed(325)
    net=nn.Sequential(nn.Conv1d(64,96,5,padding=2),nn.GELU(),nn.Conv1d(96,64,3,padding=2,dilation=2),nn.GELU(),nn.Conv1d(64,64,1),nn.Sigmoid())
    opt=optim.Adam(.002)
    loss=nn.value_and_grad(net,lambda model,x,y:mx.mean((model(x)-y)**2))
    for _ in range(160):
        i=mx.array(rng.integers(640,size=24,dtype=np.int32))
        _,grads=loss(net,X[i],T[i])
        opt.update(net,grads)
        mx.eval(net.parameters(),opt.state)
    def mask(z):
        return np.asarray(net(mx.array(feat(z)[None]))[0])
    scores=[]
    for _,u in pos:
        for _,v in neg:
            u,v=norm(u),norm(v)
            z=u+v;truth=vm.bands(u);mix=vm.bands(z)
            def err(y):
                return np.mean((truth-y*(np.sum(y*truth)/(np.sum(y*y)+1e-9)))**2)
            scores.append(round(float(10*np.log10((err(mix)+1e-9)/(err(mix*(.35+.65*mask(z)))+1e-9))),3))
    return mask,scores

def separate(y,refs,negative,text):
    from dialogue324 import wordscore
    from scene_voice import residual_identity
    from target_voice import retention
    info=dict(applied=False,attempts=[])
    if len(refs or [])<2 or len(negative or [])<2:return y,info
    try:fit=train(refs,negative)
    except (ImportError,RuntimeError) as e:
        info['error']=str(e);return y,info
    if not fit:return y,info
    mask,scores=fit;info['holdoutDB']=scores
    if not all(np.isfinite(s) and s>0 for s in scores):return y,info
    before=wordscore(y,text);info['before']=before
    z=vm.stft(y)
    m=ndimage.gaussian_filter(mask(z),(1.5,.6))
    m=np.pad(m.repeat(4,axis=1),((0,0),(0,1)),mode='edge')
    u=residual_identity(y)
    if u is None:return y,info
    for strength in (.65,.35):
        v=signal.istft((z*(1-strength*(1-m))).T,16000,nperseg=512,noverlap=352)[1][:len(y)].astype('f')
        if not np.isfinite(v).all() or v.std()<.35*y.std():continue
        v*=min(y.std()/(v.std()+1e-8),1.45)
        lag=int(np.argmax(signal.correlate(v,y,method='fft'))+1-len(y))
        after=wordscore(v,text);keep=float(retention(y,v));w=residual_identity(v)
        sim=float(u@w) if w is not None else 0.
        info['attempts'].append(dict(strength=strength,lag=lag,similarity=sim,keep=keep,after=after))
        if lag==0 and keep>=.99 and sim>=.9 and max(abs(v))<.98 and after['span']>=max(1,before['span']) and after['ratio']>=before['ratio']:
            info.update(applied=True,strength=strength)
            return v,info
    return y,info

def syllables(rows,audio,anchors):
    # Compare local mouth aperture with audio energy. Missing faces give no vote.
    n=min(len(rows),len(audio)//640)
    energy=np.log1p(200*audio[:n*640].reshape(n,640).std(1))
    checks=[]
    for a,b,ch in anchors:
        ids=np.arange(max(a-3,0),min(b+3,n))
        ids=np.array([i for i in ids if rows[i] is not None],dtype=int)
        if len(ids)<6 or sum((ids>=a)&(ids<b))<max(1,.6*(b-a)):continue
        mouth=np.array([rows[i][4] for i in ids])
        if np.ptp([rows[i][0]+rows[i][2]/2 for i in ids])>.09 or np.ptp(mouth)<.031:continue
        scores=[]
        for lag in range(-4,5):
            ok=(ids+lag>=0)&(ids+lag<n)
            x,y=mouth[ok],energy[ids[ok]+lag]
            if len(x)<6 or min(x.std(),y.std())<1e-5:continue
            scores.append((float(np.corrcoef(x,y)[0,1]),lag))
        if scores:
            c,k=max(scores,key=lambda s:s[0]-.035*abs(s[1]))
            checks.append(dict(word=ch,start=int(a),end=int(b),lag=int(k),corr=round(c,3),aligned=bool(c>.35 and abs(k)<=2)))
    return dict(anchors=len(anchors),checked=checks,support=sum(int(q['aligned']) for q in checks))

def consensus(entries,vec):
    # Each source can vote once. Limit influence from repeated takes in a single scene.
    scenes={}
    for sid,path,emb in entries:
        scenes.setdefault(sid,{})[path]=emb
    scores=[]
    for bank in scenes.values():
        med=np.median(list(bank.values()),axis=0)
        if np.linalg.norm(med)>.001:scores.append(float(vec@(med/np.linalg.norm(med))))
    return round(float(np.median(scores)),3) if scores else None

def sequence(plan,shots):
    order=[s['id'] for s in plan['scenes']]
    cuts=[];back=[];seen=set()
    for i,s in enumerate(shots):
        sid=s['role'].split(' · ')[0]
        if sid not in order or (cuts and sid==cuts[-1]):continue
        if cuts and order.index(sid)<order.index(cuts[-1]):back.append(i+1)
        seen.add(sid);cuts.append(sid)
    return dict(transitions=cuts,backward=back,missing=[q for q in order if q not in seen])

def voice_memory(groups,previous):
    """Only persist project-local role evidence, never source ranges."""
    out={}
    for role,rows in previous.get('voice325',{}).items():
        valid=[]
        for row in rows[-4:]:
            v=np.asarray(row,dtype=float)
            if v.shape==(192,) and np.isfinite(v).all() and .98<np.linalg.norm(v)<1.02:
                valid.append(row)
        if valid:out[role]=valid
    for role,entries in groups.items():
        if len({q[0] for q in entries})<2 or len({q[1] for q in entries})<2:continue
        centers=[]
        for scene in sorted(set(q[0] for q in entries)):
            group={path:v for sid,path,v in entries if sid==scene}
            center=np.median(list(group.values()),axis=0)
            centers.append(center/(np.linalg.norm(center)+1e-8))
        z=np.stack(centers)
        if z.shape[1]!=192 or not np.isfinite(z).all() or np.min(z@z.T)<.48:continue
        proto=z.mean(0);proto/=np.linalg.norm(proto)
        history=out.get(role,[])
        if history and np.median(np.asarray(history)@proto)<.43:continue
        out[role]=(history+[np.round(proto,6).tolist()])[-4:]
    return out

def inherited(plan):
    roles={t.get('speaker') for sc in plan.get('scenes',[]) for t in sc.get('turns',[])}
    return {k:np.mean(v,axis=0) for k,v in voice_memory({},plan.get('previousCast') or {}).items() if k in roles}
