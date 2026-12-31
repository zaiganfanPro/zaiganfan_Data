"""Blind scene evidence, then a joint rubic over anonymized completed renders."""
from drama import *
from versions import NAMES,frames,sid
from watchback import grid,ask
from PIL import Image
import dialogue

def observe(root,name):
    src=read(root/(name+'.json'))
    folder=root/name;movie=folder/'roughcut.mp4'
    targets={};blocks={};n=0
    for i,s in enumerate(src['shots']):
        length=frames(s)
        block=blocks.setdefault(sid(s),dict(start=n,indices=[]))
        block['indices'].append(i)
        targets[n+length//2]=i
        n+=length;block['end']=n
    transitions={}
    for b in blocks.values():
        for j in b['indices'][1:]:
            prev,shot=src['shots'][j-1:j+1]
            if not any(any(label in s.get('role','') for label in ('动作','反应')) for s in (prev,shot)):continue
            point=sum(frames(a) for a in src['shots'][:j])
            if min(frames(prev),frames(shot))>=7:transitions[j]=[point-7,point-1,point,point+6]
    edges={f:None for times in transitions.values() for f in times}
    pictures={};last=None;frozen=0;issues=[]
    with av.open(str(movie)) as f:
        track=f.streams.video[0];track.thread_type='AUTO';track.thread_count=5
        for i,frame in enumerate(f.decode(video=0)):
            if abs(float(frame.pts*frame.time_base)-i/25)>.002:raise ValueError('时间戳异常')
            if i in edges:
                edges[i]=frame.to_image(width=140 if frame.width<frame.height else 252,height=252 if frame.width<frame.height else 140)
            if i in targets:
                pictures[targets[i]]=frame.to_image(width=140 if frame.width<frame.height else 252,height=252 if frame.width<frame.height else 140)
            if i%5==0:
                x=frame.to_ndarray(width=60,height=84,format='gray').astype(float)[8:-8,5:-5]
                if x.max()<6:issues.append(['暗场',i])
                frozen=frozen+1 if last is not None and abs(last-x).mean()<.1 else 0
                if frozen==4:issues.append(['近静止',i])
                last=x
        if i+1!=n or not f.streams.audio:raise ValueError('成片不完整')
        audio=f.streams.audio[0]
        if abs(audio.duration*float(audio.time_base)-n/25)>.025:raise ValueError('音画时长不符')
    pcm=samples(str(movie.resolve()))
    for num,b in enumerate(blocks.values()):
        text=[]
        for p in range(b['start']*640,b['end']*640,144000):
            y=pcm[p:min(p+160000,b['end']*640)]
            if len(y)>=8000:text.append(dialogue.decode(y))
        b['audio']=text
        board=grid([pictures[k] for k in b['indices']],5)
        board.save(folder/('场次'+str(num+1)+'.jpg'),quality=93)
        b['visible']=ask(board,'这是成片按时间排列的镜头中帧。只观察画面，禁止推测身份或台词。输出 JSON {"event":"40字内描述动作顺序及人物关系线索","object":"看到的手持物或未知","emotion":"描述情绪变化","problem":"具体的衔接问题，或未发现"}')
        cuts=[j for j in b['indices'] if j in transitions]
        if cuts:
            board=grid([edges[t] for j in cuts for t in transitions[j]],4,True)
            board.save(folder/('切点'+str(num+1)+'.jpg'),quality=93)
            obs=ask(board,'每行独立。前两帧是切出镜头末尾，后两帧是切入镜头开始。只报告可见动作方向、人物姿态或表演是否出现突变，不把正常正反打当错误。返回 JSON {"risk":[有明确证据的行号整数],"note":"40字以内说明，无法确定时写证据不足"}')
            marks=obs.get('risk',[])
            b['visible']['cutEvidence']=dict(note=str(obs.get('note','证据不足'))[:90],shots=[cuts[j-1]+1 for j in (marks if isinstance(marks,list) else []) if type(j)==int and 1<=j<=len(cuts)])
    result=dict(frames=n,issues=issues,shots=len(pictures),scenes=blocks)
    save(folder/'成片观察.json',result)
    return result

def coverage(shots):
    out={}
    for s in shots:
        role=s.get('role','').split(' · ')
        if len(role)<2 or role[1]=='动作':continue
        key=role[0]+' '+s.get('description','').split(' · ')[0]
        out[key]=out.get(key,0)+frames(s)
    return out

def diagnose(base,versions,reports,scores):
    expected=coverage(base)
    for name,shots in versions.items():
        observed=coverage(shots)
        missing={k:n-observed.get(k,0) for k,n in expected.items() if observed.get(k,0)<n}
        issues=reports[name]['issues']
        score=scores[name]
        penalty=min(12,sum(2 if v[0]=='暗场' else .5 for v in issues))
        score.update(raw=score['total'],shortFrames=missing,issues=issues,
                     total=max(0,score['total']-penalty),dialogueGroups=len(observed))
    return max(scores,key=lambda n:(-sum(scores[n]['shortFrames'].values()),scores[n]['total'],scores[n]['因果'],scores[n]['情绪']))

def judge(root):
    import vision_caption as vl
    mem=read(root/'关系道具库.json')
    mapping=['C','A','B']
    data={};evidence={}
    plan=read(root/'剧情与机位.json')
    for label,name in zip(mapping,NAMES):
        file=root/name/'成片观察.json'
        report=read(file) if file.exists() and file.stat().st_mtime_ns>(root/name/'roughcut.mp4').stat().st_mtime_ns else observe(root,name)
        data[label]=report
        evidence[label]=[dict(scene=sc,seconds=round((v['end']-v['start'])/25,2),lengths=[],visual=v['visible'],audio=' '.join(v['audio'])[:280]) for sc,v in report['scenes'].items()]
        shots=read(root/(name+'.json'))['shots']
        for e in evidence[label]:
            e['lengths']=[s['duration'] for s in shots if sid(s)==e['scene']]
    goals=[dict(id=sc['scene'],relation=sc['script'].get('relation'),cause=sc['script'].get('cause'),effect=sc['script'].get('effect'),props=sc['props']) for sc in mem['states']]
    from identity322 import story_map
    arc=story_map(plan,mem)
    save(root/'剧情脉络.json',arc)
    for e,t in zip(goals,arc):
        e.update(mode=t['mode'],resume=t['resume'],lastSeen=t['roles'],propOrigins=t['props'],pending=t['pending'])
    dims=['因果' ,'道具','情绪','节奏']
    criteria=['按顺序追踪角色动机；检查闪回起因、道具回收和返回现实后的行动回应。pending台词仅为待核目标，不当作实证','看关键物件是否可辨、前后呼应。仅有台词不算视觉证据','看反应、留白和情绪变化是否有支撑，结合切点前后四帧表演连续性','看镜头时长序列是否匹配场景，留意停滞及跳切，结合cutEvidence中的动作方向和姿态']
    vote={k:{} for k in mapping}
    model=load_director()
    for i,d in enumerate(dims):
        order=dict(zip('ABC',mapping[i%3:]+mapping[:i%3]))
        prompt=f"""你是短剧审片师。仅评价{d}。{criteria[i]}。下面是目标和三个匿名成片的观察数据，转写可能有同音错字或重复，视觉仅抽帧，不要把目标当成实证。统一尺度0至10整数，5为基本可理解但缺环节，8为连贯，10需明确证据。相同表现可同分。"""+'只返回 JSON {"A":{"value":整数,"why":"25字以内具体依据"},"B":同格式,"C":同格式}。'+json.dumps([goals,{k:evidence[l] for k,l in order.items()}],ensure_ascii=False)
        def valid(v):
            return all(type(v[k]['value']) is int and 0<=v[k]['value']<=10 and isinstance(v[k]['why'],str) for k in order)
        result=choose(model,prompt,valid)
        for k,l in order.items():
            vote[l][d]=result[k]['value']
            vote[l]['评语']=vote[l].get('评语','')+d+'·'+result[k]['why']+' '
        print(d,result,flush=True)
    scores={}
    for l,name in zip(mapping,NAMES):
        v=vote[l]
        scores[name]=dict(v,total=round(sum(v[d] for d in dims)*2.5,1),seconds=data[l]['frames']/25,shots=data[l]['shots'])
    if (plan.get('voiceLibrary') or {}).get('independent'):
        from fusion323 import final_audit
        audit={}
        for name in NAMES:
            row=final_audit(plan,read(root/(name+'.json'))['shots'])
            from neural325 import sequence
            arc=sequence(plan,read(root/(name+'.json'))['shots'])
            row['continuity325']=arc
            audit[name]=row
            scores[name]['jointChecks']=sum(q['fusion']['state']=='joint' for q in row['dialogue'])
            scores[name]['reviewCount']=len(row['review'])
            scores[name]['modelScore']=scores[name]['total']
            scores[name]['total']=max(0,scores[name]['total']-min(5,.5*row['conflicts'])-min(12,3*len(arc['backward'])+4*len(arc['missing'])))
        save(root/'对白联合复核.json',audit)
    winner=diagnose(plan['shots'],{n:read(root/(n+'.json'))['shots'] for n in NAMES},dict(zip(NAMES,[data[l] for l in mapping])),scores)
    if (plan.get('voiceLibrary') or {}).get('independent'):
        from joint326 import episode_review
        save(root/'分集待复核.json',episode_review(plan,{winner:read(root/(winner+'.json'))},audit,winner))
    save(root/'模型评分.json',dict(recommended=winner,model=Path(vl.MODEL_PATH).name,scores=scores,evidence=evidence,goals=goals))
    from joint326 import proof
    try:
        save(root/'剧情道具二次复检.json',{winner:proof(root,winner,read(root/(winner+'.json'))['shots'])})
    except (ValueError,RuntimeError,OSError) as err:
        print('道具复检未完成',str(err),flush=True)
    print(scores,flush=True)
if __name__=='__main__':judge(Path(sys.argv[1]))
