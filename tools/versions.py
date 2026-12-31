"""M3.2: alternate visual edits over intact production dialogue runs."""
from drama import *
from copy import deepcopy
from functools import lru_cache
from coverage_edit import portion
from performance import tracks,lip_metrics

NAMES=('剧情完整版','情绪强化版','快节奏版')
def frames(s):return round(s['duration']*25)
def sid(s):return s.get('role','').split(' · ')[0]
def part(s,a,b):
    if not 0<=a<b<=frames(s):raise ValueError('无效剪辑范围')
    if a==0 and b==frames(s):return deepcopy(s)
    r=portion(s,a,b)
    for layer in r.get('layers',[]):layer['frame']+=a
    return r
def cover(s,path,start):
    s['layers']=[dict(path=path,frame=start,lane=2,gain=1)]
def width(o,n):
    return lip_metrics(faces(o['path']),o['frame']/25,(o['frame']+n)/25).get('width',0)
@lru_cache(12)
def faces(p):return tracks(p)

def memory_detail(plan,mem):
    # Recover a thin pale handheld object missed by whole-frame captions.
    import cv2
    details={}
    for state in mem['states']:
        if '玉簪' not in state['props']:continue
        sc=state['scene']
        for v in plan['inventory']:
            if sc not in v['scenes'] or not re.search('双手.*布|手持布|展开.*布',v['visual']):continue
            p=v['path'];seq=proxy(p);scores=[]
            for x in seq:
                g=cv2.cvtColor(x[55:185,57:183],cv2.COLOR_BGR2GRAY)
                thin=cv2.morphologyEx(g,cv2.MORPH_TOPHAT,np.ones((11,11),np.uint8))
                lines=cv2.HoughLinesP((thin>19).astype('uint8'),1,np.pi/180,17,minLineLength=20,maxLineGap=6)
                scores.append(max([np.hypot(x2-x1,y2-y1) for x1,y1,x2,y2 in (lines.reshape(-1,4) if lines is not None else []) if abs(x2-x1)>abs(y2-y1)]+[0]))
            if len(scores)<12:continue
            run=np.convolve(scores,np.ones(10)/10,'valid');k=int(run.argmax())
            if run[k]<15:continue
            row=dict(asset=v['id'],clip=Path(p).stem[:8],scenes=[sc],observed='手中浅色细长物（剧本玉簪候选）',start=k/5,end=(k+10)/5,score=round(float(run[k]),2))
            mem['observations'].append(row)
            if sc not in details or details[sc]['score']<row['score']:details[sc]=row
    return details

def action_handles(source,i):
    """Shorten only exposed ends. Keep adjacent production audio sample-contiguous."""
    s=source[i];n=frames(s)
    if n<42 or not s['role'].endswith(' · 动作') or any(s.get(k) for k in ('locked','layers','soundIn','soundOut')):
        return 0,n
    def sample(x):
        return (round(x['sourceStart']*25)+(x.get('audioOffsetFrames') or 0))*640+(x.get('audioRemainder16k') or 0)
    def linked(k):
        if not 0<=k<len(source) or not s.get('audioPath'):return False
        t=source[k]
        if t.get('audioPath')!=s['audioPath']:return False
        a,b=(t,s) if k<i else (s,t)
        return abs(sample(a)+frames(a)*640-sample(b))<=640
    amount=min((n-34)//2,round(n*.10))
    return (0 if linked(i-1) else amount,n if linked(i+1) else n-amount)

def build(plan,mem,mode,details):
    idx={v['id']:v for v in plan['inventory']}
    states={v['scene']:v for v in mem['states']}
    cues={(sc['id'],u['text']):u for sc in plan['scenes'] for u in sc['turns']}
    source=plan['shots'];out=[];curve=[];changes=[];pos=0;prev=.25;shown=set()
    for i,s in enumerate(source):
        n=frames(s);sc=sid(s);role=s['role'];desc=s['description'].split(' · ')[0]
        state=states.get(sc,{})
        line=cues.get((sc,desc),{});mood=line.get('dramatic',{})
        action=role.endswith(' · 动作');pivot=bool(re.search('承诺|还了吧|退婚|怀孕|救命|圣旨|提剑|质问',desc))
        level=min(1,.17+.17*mood.get('weight',1)+.15*('！' in desc)+.2*pivot+.12*(mood.get('pace')=='紧凑'))
        intensity=round(.24*prev+.76*level,3);prev=intensity
        chunk=[deepcopy(s)];reason=''
        protected=s.get('locked') or s.get('soundIn') or s.get('soundOut')
        if not protected and not s.get('layers'):
            if action and mode==1:
                a,b=action_handles(source,i)
                if (a,b)!=(0,n):
                    chunk=[part(s,a,b)];reason='收紧动作，保留相邻同期声'
            elif action and mode==2 and n>=42:
                # Only tighten non-dialogue handles. Never remove a portion of a shared dialogue roll.
                near=[q for q in source[max(0,i-1):i+2] if not q['role'].endswith(' · 动作')]
                shared=any(q.get('audioPath')==s.get('audioPath') for q in near)
                if not shared and ('玉簪' not in desc or mode==2):
                    retain=.69 if mode==2 else (.84 if not pivot else 1)
                    count=max(33,round(n*retain))
                    if count<n:
                        a=round((n-count)*.5)
                        chunk=[part(s,a,a+count)];reason='压缩动作两侧余量'
            elif line and '玉簪' in desc and sc in details and sc not in shown and n>=70 and (i+1==len(source) or not source[i+1]['description'].startswith(desc)):
                d=details[sc];p=idx[d['asset']]['path']
                count=[47,36,31][mode];a=min(n-count-10,round(n*.38))
                f=round(d['start']*25)
                if a>=12 and f+count<=inspect(p)[0]:
                    mid=part(s,a,a+count);cover(mid,p,f)
                    chunk=[part(s,0,a),mid,part(s,a+count,n)]
                    shown.add(sc);reason='家传信物特写，保留同期主声'
            elif line and n>=48 and '待' not in role and '反应' not in role:
                views=[o for o in s.get('editSources',[]) if o['video']]
                if mode==1 and len(views)>1 and intensity>=.42:
                    current=next((o for o in views if o['path']==s['assetPath']),None)
                    pick=max(views,key=lambda o:width(o,n))
                    conflict=False
                    for j in (i-1,i+1):
                        if not 0<=j<len(source):continue
                        adj=source[j];layer=(adj.get('layers') or [{}])[0]
                        if layer.get('path',adj['assetPath'])==pick['path']:
                            diff=layer.get('frame',round(adj['sourceStart']*25))-pick['frame']
                            conflict |= abs(diff-(n if j>i else -frames(adj)))>2
                    if current and not conflict and width(pick,n)>width(current,n)+.065:
                        cover(chunk[0],pick['path'],pick['frame']);reason='情绪升高，优先保留近景'
                if mode==2 and len(views)>1 and n>=103:
                    alt=next((o for o in views if o['path']!=s['assetPath']),None)
                    if alt:
                        lo=round(n*.35);hi=round(n*.65);a=n//2
                        src=next((q for q in s['editSources'] if q['path']==s.get('audioPath') and q.get('levels')),None)
                        if src and len(src['levels'])>=n:a=lo+int(np.argmin(src['levels'][lo:hi]))
                        middle=part(s,a,n);cover(middle,alt['path'],alt['frame']+a)
                        chunk=[part(s,0,a),middle];reason='停顿换机，原声连续'
        if reason:changes.append(dict(input=i,start=pos/25,reason=reason,savedFrames=n-sum(map(frames,chunk))))
        if not chunk:continue
        curve.append(dict(time=pos/25,scene=sc,role=role,intensity=intensity,intent=mood.get('intent','动作' if action else '对白'),sourceIndex=i))
        for q in chunk:
            relation=state.get('script',{}).get('relation','')
            q['intensity']=intensity
            q['directorNote']=f"{NAMES[mode]} · {relation} · 情绪 {round(intensity*100)} · "+(reason or mood.get('intent','保持表演'))
            out.append(q);pos+=frames(q)
    if not out:raise ValueError('没有可用画面')
    from joint326 import bridge
    out,bridges=bridge(out,mem,mode)
    return dict(shots=out,bridges326=bridges,frames=pos,model=plan['model'],master=plan['master'],brief=plan['brief'],story=plan['story'],curve=curve,changes=changes)
def audio_signature(shots):
    runs=[]
    for s in shots:
        pos=round(s.get('sourceStart',0)*25)*640+(s.get('audioOffsetFrames') or 0)*640+(s.get('audioRemainder16k') or 0)
        key=(s.get('audioPath'),s.get('productionGain'),s.get('soundIn') or 0,s.get('soundOut') or 0)
        if runs and runs[-1][0]==key and runs[-1][2]==pos:runs[-1][2]+=frames(s)*640
        else:runs.append([key,pos,pos+frames(s)*640])
    return runs

def refine(plan,shots):
    from review317 import review
    result=deepcopy(shots); history=[]; seen=set()
    for i in range(3):
        candidate=deepcopy(result)
        report=review(plan,candidate)
        changes=report['repairs']
        if not changes:break
        if any(x['shot'] in seen for x in changes) or audio_signature(result)!=audio_signature(candidate):break
        seen.update(x['shot'] for x in changes)
        history.append(changes);result=candidate
    report.update(rounds=history,repairs=[x for group in history for x in group])
    return result,report

def generate(root,plan,mem):
    mem['observations']=[x for x in mem['observations'] if 'score' not in x]
    details=memory_detail(plan,mem)
    save(root/'关系道具库.json',mem)
    print('道具',details,flush=True)
    for mode,name in enumerate(NAMES):
        v=build(plan,mem,mode,details)
        if (plan.get("voiceLibrary") or {}).get("independent"):
            v["shots"],report=refine(plan,v["shots"])
            save(root/(name+"复审.json"),report)
        if mode==1 and (plan.get("voiceLibrary") or {}).get("independent"):
            save(root/"自动审片.json",report)
            from director318 import review_cut,remap_flags
            updated,decisions=review_cut(plan,deepcopy(v["shots"]),remap_flags(plan,v["shots"]))
            if audio_signature(updated)==audio_signature(v["shots"]):v["shots"]=updated
            else:decisions=dict(decisions=[],rollback="同期声时间变化")
            save(root/"导演返修.json",decisions)
        if (plan.get("voiceLibrary") or {}).get("independent"):
            from continuity321 import repair
            v["shots"],history=repair(v["shots"])
            save(root/(name+"动作返修.json"),history)
        if (plan.get('voiceLibrary') or {}).get('independent'):
            from joint326 import alternate,final_bridges
            v['bridges326']=final_bridges(v['shots']);v['jointChoices326']=alternate(v['shots'],plan['inventory'],root.resolve()/'联合同期')
        save(root/(name+'.json'),v)
        print(name,v['frames'],len(v['shots']),flush=True)
if __name__=='__main__':
    d=Path(sys.argv[1]);p=read(d/'剧情与机位.json');base=read(Path(sys.argv[2])/'成片二审/审片方案.json')
    if all(all(x.get(k)==y.get(k) for k in ['assetPath','sourceStart','duration','audioPath','audioOffsetFrames']) for x,y in zip(p['shots'],base['shots'])) and len(p['shots'])==len(base['shots']):
        for x,y in zip(p['shots'],base['shots']):
            if y.get('reviewNote','').startswith('二审换景'):x.update(layers=y['layers'],reviewNote=y['reviewNote'])
    generate(d,p,read(d/'关系道具库.json'))
