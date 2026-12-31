"""Bounded visual slips on non-speaking cutaways. Keep the production clock fixed."""
from drama import *
from functools import lru_cache
from copy import deepcopy

def source(s):
    layer=next((v for v in s.get('layers') or [] if v['lane']==2),None)
    return (layer['path'],layer['frame']) if layer else (s['assetPath'],round(s['sourceStart']*25))

@lru_cache(512)
def motion(p,f):
    import cv2
    from watchback import view,at
    v=view(p)
    def frame(i):return cv2.cvtColor(at(v,i)[:,57:183],cv2.COLOR_BGR2GRAY)
    a,b=frame(f),frame(f+1)
    flow=cv2.calcOpticalFlowFarneback(a,b,None,.5,3,17,3,5,1.2,0)
    speed=np.linalg.norm(flow,axis=2)
    yy,xx=np.mgrid[0:a.shape[0],0:a.shape[1]]
    mass=np.clip(speed-.4,0,8)*np.sin(np.pi*xx/a.shape[1])
    w=mass/(mass.sum()+1e-6)
    return np.array([(flow[:,:,0]*w).sum(),(flow[:,:,1]*w).sum(),(xx*w).sum()/126,(yy*w).sum()/240,np.mean(a)/255,np.mean(mass)])

def distance(a,b):
    va,vb=a[:2],b[:2]
    u,v=np.linalg.norm(va),np.linalg.norm(vb)
    direction=(1-np.dot(va,vb)/(u*v+.01))*min(1.,u,v)
    return float(.42*direction+.23*abs(np.log1p(u)-np.log1p(v))+.3*np.linalg.norm(a[2:4]-b[2:4])+abs(a[4]-b[4])+.15*abs(a[5]-b[5]))

def repair(shots):
    from versions import frames,sid,audio_signature
    result=deepcopy(shots);seen=set();history=[]
    def edge(i,shift=0):
        s=result[i];path,f=source(s);f+=shift
        return motion(path,round(f/5)),motion(path,round((f+frames(s)-6)/5))
    for iteration in range(3):
        edits=[]
        for i,s in enumerate(result):
            if i in seen or any(abs(i-e['shot']+1)<=1 for e in edits):continue
            if '道具衔接' in (s.get('reviewNote') or ''):continue
            if not s.get('role','').endswith(' · 动作') or any(s.get(k) for k in ('layers','locked','soundIn','soundOut')):continue
            p,f=source(s);count=frames(s)
            if p==s.get('audioPath') or count<25:continue
            links=[j for j in (i-1,i+1) if 0<=j<len(result) and sid(result[j])==sid(s) and source(result[j])[0]!=p]
            if not links:continue
            def cost(delta):
                a,b=edge(i,delta)
                return sum(distance(edge(j)[1],a) if j<i else distance(b,edge(j)[0]) for j in links)/len(links)
            before=cost(0);choices=[]
            for d in (-10,-5,5,10):
                if f+d<0 or f+d+count>inspect(p)[0]:continue
                if any(source(t)[0]==p and min(f+d+count,source(t)[1]+frames(t))>max(f+d,source(t)[1]) for j,t in enumerate(result) if i!=j):continue
                choices.append((cost(d)+.009*abs(d),d))
            if not choices:continue
            value,d=min(choices)
            if value+.085>=before:continue
            s['layers']=[dict(path=p,frame=f+d,lane=2,gain=1)]
            s['reviewNote']=f'动作衔接 · 画面滑移 {d:+d} 帧，保留同期声'
            edits.append(dict(shot=i+1,shift=d,before=round(before,3),after=round(cost(0),3)))
            seen.add(i)
        if not edits:break
        history.append(edits)
    if audio_signature(shots)!=audio_signature(result):raise ValueError('动作返修改变同期声')
    return result,history
