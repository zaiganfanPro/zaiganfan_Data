"""Choose one synchronized alternate view near a pause in a long, single-role turn."""
from pathlib import Path
from copy import deepcopy
import uuid,numpy as np
from drama import samples
from location_sound import strip

def portion(s,a,b):
    q=deepcopy(s);q['id']=str(uuid.uuid4())
    q['sourceStart']=round(s['sourceStart']*25+a)/25;q['duration']=(b-a)/25
    if a:q.pop('soundIn',None)
    if b<round(s['duration']*25):q.pop('soundOut',None)
    for o in q['editSources']:
        o['frame']+=a;o['sample']+=a*640
        if o.get('video'):o['thumbnail']=strip(o['path'],o['frame'],b-a)
        if 'levels' in o:
            levels=o['levels']
            o['preRoll']=(o.get('preRoll',[])+levels[:a])[-100:]
            o['postRoll']=(levels[b:]+o.get('postRoll',[]))[:100]
            o['levels']=levels[a:b]
    return q

def cut(plan):
    roles={r['path']:r.get('visualRole') for r in plan['inventory']}
    from drama import proxy
    import cv2
    intentions={u['text']:u.get('dramatic',{}) for sc in plan.get('scenes',[]) for u in sc.get('turns',[])}
    result=[];log=[];t=0;last=-500
    decisions=[]

    for s in plan['shots']:
        n=round(s['duration']*25);start=t;t+=n
        role=s.get('role','').split(' · ')[-1]
        choice=next((o for o in s.get('editSources',[]) if o['video'] and o['path']!=s['assetPath'] and roles.get(o['path'])==role),None)
        if not choice or n<100 or start-last<100 or not s.get('audioPath') or s.get('locked') or s.get('layers') or s.get('soundIn') or s.get('soundOut'):
            result.append(s);continue
        pos=(round(s['sourceStart']*25)+s['audioOffsetFrames'])*640+s.get('audioRemainder16k',0)
        x=samples(s['audioPath'])[pos:pos+n*640]
        if len(x)!=n*640:result.append(s);continue
        e=np.convolve(x.reshape(n,640).std(1),np.ones(6)/6,'same')
        text=s.get('description','').split(' · ')[0]
        cue=intentions.get(text,{})
        urgent=cue.get('pace')=='紧凑' or text.endswith(('！','？'))
        if n<112 and not urgent:result.append(s);continue
        frames=proxy(choice['path'])
        def gray(i):
            return cv2.cvtColor(frames[min(len(frames)-1,(choice['frame']+i)//5)][30:210,65:175],cv2.COLOR_BGR2GRAY)
        def valley(lo,hi):
            def cost(i):
                motion=cv2.absdiff(gray(i),gray(i-5)).mean()/32
                return e[i]/(np.mean(e)+1e-7)+.32*min(2,motion)+.1*abs(i-(lo+hi)/2)/(hi-lo)
            return min(range(lo,hi),key=cost)
        a=valley(max(30,int(n*.21)),int(n*(.39 if urgent else .46)))
        b=valley(max(a+35,int(n*.61)),min(n-24,int(n*.80))) if n>=175 else n
        focus=float(cv2.Laplacian(gray((a+b)//2),cv2.CV_64F).var())
        if focus<6 or b-a<35 or (n<175 and e[a]>.78*np.mean(e)):
            result.append(s);continue
        decisions.append(dict(inFrame=start+a,outFrame=start+b,role=role,intent=cue.get('intent','对白'),pace=cue.get('pace','自然'),pauseRatio=round(float(e[a]/(np.mean(e)+1e-7)),3),sharpness=round(focus,1),camera=Path(choice['path']).stem[:8]))
        last=start+b
        middle=portion(s,a,b)
        middle['layers']=[dict(path=choice['path'],frame=choice['frame']+a,lane=2,gain=1)]
        result.extend([portion(s,0,a),middle])
        if b<n:result.append(portion(s,b,n))
        log.append([start+a,start+b,Path(choice['path']).name])
    plan['directorDecisions']=decisions;plan['shots']=result;plan['coverageEdits']=log
    return log
