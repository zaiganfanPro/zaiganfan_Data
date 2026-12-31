"""Track face continuity across scale changes, using only this episode's anchors."""
from performance import tracks,portrait,unit
import numpy as np
from functools import lru_cache
from scipy.optimize import linear_sum_assignment

def link(rows):
    chains=[]
    for t,row in enumerate(rows):
        active=[c for c in chains if t-c[-1][0]<=3]
        faces=[(f,portrait(f)) for f in row if f[2]>=.072 and abs(f[7])<1.15]
        if not faces:continue
        costs=np.ones((len(active),len(faces)))*10
        for i,c in enumerate(active):
            prev,a,u=c[-1]
            for j,(b,v) in enumerate(faces):
                gap=t-prev
                drift=np.hypot(a[0]+a[2]/2-b[0]-b[2]/2,a[1]+a[3]/2-b[1]-b[3]/2)
                ratio=abs(np.log(b[2]/a[2]))
                if drift>.14*gap or ratio>.58 or u@v<.12:continue
                costs[i,j]=1-u@v+drift*2+.35*ratio
        assigned=set()
        for i,j in zip(*linear_sum_assignment(costs)):
            if costs[i,j]>.88:continue
            active[i].append((t,*faces[j]));assigned.add(j)
        chains.extend([[(t,*face)] for j,face in enumerate(faces) if j not in assigned])
    return chains

@lru_cache(140)
def trace(path):
    return link(tracks(path))

def bank(plan):
    out={}
    for v in plan['inventory']:
        role=v.get('visualRole')
        if not role or not v.get('audible'):continue
        chains=[c for c in trace(v['path']) if len(c)>=6]
        if not chains:continue
        c=max(chains,key=lambda c:sum(z[1][2] for z in c))
        proto=unit(np.median([z[2] for z in c],axis=0))
        out[v['path']]=(role,proto,v['id'])
    return out

def evidence(path,start,n,actor,anchors,prior=None):
    lo,hi=round(start/5),round((start+n)/5)
    candidates=[]
    for c in trace(path):
        part=[z for z in c if lo<=z[0]<hi]
        if len(part)<3:continue
        rep=unit(np.median([z[2] for z in part],axis=0))
        sims={}
        for p,(name,proto,idx) in anchors.items():
            if p!=path:sims.setdefault(name,[]).append(float(rep@proto))
        ranks={k:sorted(v)[-2] for k,v in sims.items() if len(v)>=2}
        inherited=None
        if prior and actor in prior:
            inherited=float(rep@prior[actor])
            # Require at least one current-episode view. An older episode cannot decide alone.
            if sims.get(actor) and actor not in ranks:ranks[actor]=min(max(sims[actor]),inherited)
        if actor not in ranks:continue
        own=ranks[actor];other=max([v for k,v in ranks.items() if k!=actor]+[0])
        coverage=len(part)/max(1,hi-lo)
        margin=own-other
        if inherited is not None:
            margin+=float(np.clip(inherited-own,-.2,.2))*.22
        stable=coverage>=.55 and own>.58 and margin>.055
        candidates.append(dict(previousSimilarity=round(inherited,3) if inherited is not None else None,coverage=round(coverage,3),margin=round(margin,3),similarity=round(own,3),
             state='supported' if stable else 'conflict' if other>.65 and margin<-.12 and coverage>.5 else 'uncertain'))
    return max(candidates,key=lambda v:v['similarity']+.2*v['coverage'],default=dict(state='unknown'))

def story_map(plan,mem):
    previous=None;present=None;objects={};history={};out=[]
    scenes={s['id']:s for s in plan['scenes']}
    for state in mem['states']:
        sid=state['scene'];sc=scenes[sid];back=state.get('flashback',False)
        roles=sorted({u['speaker'] for u in sc['turns']})
        entry=dict(scene=sid,mode='闪回' if back else '现实',previous=previous,
                   resume=present if not back and out and out[-1]['mode']=='闪回' else None,
                   roles={n:history.get(n) for n in roles},props={n:objects.get(n) for n in state.get('props',[])},
                   pending=[u['text'] for u in sc['turns'] if any(k in u.get('status','') for k in ('未匹配','待核','待听','代念'))],
                   intent=state['script'])
        out.append(entry)
        if not back:present=sid
        previous=sid
        for n in roles:history[n]=sid
        for n in state.get('props',[]):objects[n]=sid
    return out

def archive(plan,prior):
    # Cross-episode memory carries consensus descriptors, never cut ranges or files.
    people=dict(prior.get('people',{}));groups={}
    for role,vec,idx in bank(plan).values():
        groups.setdefault(role,[]).append(vec)
    for role,rows in groups.items():
        if len(rows)<2:continue
        med=unit(np.median(rows,axis=0))
        strong=[v for v in rows if v@med>.63]
        if len(strong)<2:continue
        proto=unit(np.median(strong,axis=0))
        old=people.get(role,[])
        people[role]=(old+[np.round(proto,5).tolist()])[-4:]
    return dict(people=people,episodes=prior.get('episodes',0)+1)

def series_prior(plan):
    previous=plan.get('previousCast',{})
    roles={u['speaker'] for sc in plan.get('scenes',[]) for u in sc.get('turns',[])}
    return {k:unit(np.mean(rows,axis=0)) for k,rows in previous.get('people',{}).items()
            if k in roles and rows and all(len(row)==252 and np.isfinite(row).all() for row in rows)}

def attach_series(plan,prior):
    plan['previousCast']=prior
    plan['castLedger']=archive(plan,prior)
    from neural325 import voice_memory
    from review317 import profile
    plan['castLedger']['voice325']=voice_memory(profile(plan),prior)
    return plan
