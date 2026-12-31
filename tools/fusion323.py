"""Joint evidence for camera selection and reversible dialogue cleanup."""
import numpy as np
from scipy import signal,ndimage as nd

def binding(rows,voice):
    n=min(len(rows),len(voice)//640)
    if n<16:return dict(status='unknown',samples=0)
    mouth=np.array([r[4] if r is not None else np.nan for r in rows[:n]])
    energy=np.log1p(300*voice[:n*640].reshape(n,640).std(1))
    valid=np.isfinite(mouth)
    if valid.sum()<max(12,.5*n) or np.ptp(mouth[valid])<.03:return dict(status='unknown',samples=int(valid.sum()))
    scores=[]
    for lag in range(-5,6):
        ids=np.flatnonzero(valid)
        ids=ids[(ids+lag>=0)&(ids+lag<n)]
        a,b=mouth[ids],energy[ids+lag]
        if min(a.std(),b.std())<1e-5:continue
        scores.append((float(np.corrcoef(a,b)[0,1]),lag))
    if not scores:return dict(status='unknown',samples=0)
    corr,lag=max(scores,key=lambda v:v[0]-.02*abs(v[1]))
    return dict(status='consistent' if corr>.25 and abs(lag)<=2 else 'weak',lagFrames=lag,corr=round(corr,3),samples=int(valid.sum()))

def fuse(face,lip,motion,alignment,actor,voices):
    own=voices.get(actor)
    rival=max([v for k,v in voices.items() if k!=actor]+[0.])
    conflict=face=='conflict' or (own is not None and rival>.45 and rival-own>.12)
    active=sum(w['active'] for w in motion['words'])
    mouth=motion['coverage']>=.55 and (alignment['status']=='consistent' or (active>=2 and motion['motion']>.55))
    voice=own is not None and own>.39 and own-rival>.08
    state='conflict' if conflict else 'joint' if voice and mouth and face=='supported' else 'partial' if mouth and (voice or face=='supported') else 'unverified'
    return dict(state=state,voice=voice,mouth=mouth,words=active,sync=alignment,adjustment={'joint':.15,'partial':.07,'conflict':-.24,'unverified':0}[state])

def suppress(y,positive,negative):
    from scene_voice import filter_wind
    from target_voice import retention
    import voice_mask as vm
    report=dict(applied=False)
    if len(positive)<2 or len(negative)<2:return y,report
    z=vm.stft(y);estimates=[]
    for reader in negative[:3]:
        fit=vm.train([filter_wind(a) for a in positive],[filter_wind(reader)])
        if fit and fit[1]>.3:estimates.append(vm.forward(vm.features(vm.bands(z)),fit[0])[2])
    if len(estimates)<2:return y,report
    confidence=np.maximum.reduce(estimates)
    interference=np.clip((.46-confidence)/.36,0,1)
    gate=nd.gaussian_filter(np.pad(interference.repeat(4,axis=1),((0,0),(0,1)),mode='edge'),(3,1.4))
    gain=1-.56*gate
    candidate=signal.istft((z*gain).T,16000,nperseg=512,noverlap=352)[1][:len(y)].astype('f')
    if not np.isfinite(candidate).all() or len(candidate)!=len(y):return y,report
    shift=int(signal.correlate(candidate,y,method='fft').argmax()+1-len(y))
    keep=float(retention(y,candidate))
    report.update(masks=len(estimates),lag=shift,keep=keep,attenuatedFraction=round(float(np.mean(gain<.8)),4))
    if shift or keep<.99 or candidate.std()<.58*y.std():return y,report
    report['applied']=True
    return candidate*min(1.18,y.std()/max(1e-7,candidate.std())),report

def final_audit(plan,shots):
    from copy import deepcopy
    from review317 import review
    from continuity321 import source
    from versions import frames
    from pathlib import Path
    lookup={v['id']:v['path'] for v in plan['inventory']}
    visible={v['path']:v.get('visualRole') for v in plan['inventory']}
    checked=review(plan,deepcopy(shots))['checks']
    rows={q['shot']:q for q in checked}
    risks=[];report=[];cursor=0
    for i,s in enumerate(shots,1):
        start=cursor;cursor+=frames(s)
        if s.get('role','').endswith((' · 动作',' · 反应')):continue
        path,frame=source(s)
        row=rows.get(i,{})
        chosen=next((o for o in row.get('options',[]) if lookup[o['asset']]==path and abs(o['frame']-frame)<=2),None)
        fusion=chosen['fusion'] if chosen else dict(state='unverified')
        flag='待' in s['role'] or fusion['state']=='conflict'
        record=dict(shot=i,at=start/25,role=s['role'],clip=Path(path).name,frame=frame,
                    fusion=fusion,review=flag)
        annotate(record,visible.get(path))
        report.append(record)
        if flag:risks.append(i)
    return dict(dialogue=report,review=risks,conflicts=sum(x['fusion']['state']=='conflict' for x in report))

def annotate(record,visible):
    speaker=record['role'].split(' · ')[1]
    record['visualHint']=visible
    # Dominant face may be a listener. Never use the mismatch alone to remove dialogue.
    record['offscreenCandidate']=bool(visible and speaker!=visible and not record['fusion'].get('mouth'))
    return record
