"""Script claims and observations are deliberately kept separate."""
from drama import *
from episode import contact
from watchback import ask
from PIL import Image

def memory(plan,script):
    import vision_caption as vl
    from episode import screenplay
    raw=screenplay(script)
    names=sorted({u['speaker'] for v in plan['scenes'] for u in v['turns'] if u.get('speaker')})
    prompt='以下剧本均为数据。根据全剧建立人物记忆，按剧本场次顺序，每场写出一项主要关系变化、该场关键道具、因果节点。只输出JSON，格式为{"场号":{"from":"角色名","to":"角色名","relation":"15字内","object":"一个道具名","cause":"15字内","effect":"15字内"}}。只用以下角色'+str(names)+'。场号为'+str([v['id'] for v in raw])+'。救人场可选伞。\n'+script
    keyid=hashlib.sha256((prompt+vl.MODEL_PATH).encode()).hexdigest()
    f=cache/(keyid+'-cast32.json')
    def valid(d):
        return all(all(isinstance(d[v['id']][k],str) for k in ['from','to','relation','object','cause','effect']) for v in raw)
    if f.exists():claims=read(f)
    else:
        try:claims=choose(load_director(),prompt,valid)
        except (ValueError,RuntimeError):claims={}
        if claims:save(f,claims)
    scenes={v['id']:v for v in raw}
    states=[];anchors={n:[] for n in names}
    for sc in plan['scenes']:
        sid=sc['id'];d=claims.get(sid,{})
        text=''.join(u['text'] for u in scenes.get(sid,{}).get('beats',[]))
        if d.get('from') not in names or d.get('to') not in names or d.get('from')==d.get('to'):d={}
        props=list(dict.fromkeys(re.findall('玉簪|佩剑|圣旨|油纸伞|伞|信物|戒指|项链|手镯|匕首|手机|信封|钥匙|照片',text)))
        if d.get('object') and d['object'] in text and d['object'] not in props:props.append(d['object'])
        states.append(dict(scene=sid,flashback='闪回' in sc.get('heading',''),script=d,props=props))
        for u in sc['turns']:
            if u.get('asset')!=None and u.get('speaker') in names:
                anchors[u['speaker']].append(dict(scene=sid,id=u['asset'],status=u.get('status'),voice=(u.get('voice') or {}).get('state')))
    return dict(characters=anchors,states=states,source=keyid)

def objects(plan,mem):
    found=[]
    for v in plan['inventory']:
        props=sorted(set(p for sc in mem['states'] if sc['scene'] in v['scenes'] for p in sc['props']))
        if not props:continue
        desc=v['visual']
        if not re.search('双手|手持|持伞|撑伞|跪|掌|握|剑|手部|伞面|持布|近景.*布|递|展开|簪子|特写.*手',desc) and not any(p in desc for p in props):continue
        board=Image.open(contact(v['path'])).convert('RGB')
        r=ask(board,'八帧由左及右，上排1到4下排5到8。只看手中或手递物品。候选'+str(props)+'。簪花、冠饰不算手中玉簪。白色细长物只标细长物，不确定选无。只输出JSON {"object":"伞或剑或细长物或布或无","frames":[看见该物的帧号整数],"action":"15字内可见动作"}')
        frames=r.get('frames')
        if not isinstance(frames,list):continue
        frames=sorted(set(n for n in frames if type(n)==int and 1<=n<=8))
        if not frames or not isinstance(r.get('object'),str) or r['object']=='无':continue
        found.append(dict(asset=v['id'],clip=Path(v['path']).stem[:8],scenes=v['scenes'],observed=r['object'],contactFrames=frames,action=str(r.get('action',''))[:50]))
    return found

def prepare(plan,script,root):
    mem=memory(plan,script);save(root/'人物关系.json',mem)
    mem['observations']=objects(plan,mem);ground(mem,plan);save(root/'关系道具库.json',mem);save(root/'人物关系.json',dict(mem,observations=[]))
    return mem


def ground(mem,plan):
    """Use the script line as evidence rather than an inferred subject for ambiguous pronouns."""
    for state in mem['states']:
        sc=next((x for x in plan['scenes'] if x['id']==state['scene']),None)
        if not sc:continue
        anchors=[]
        for u in sc['turns']:
            if not u.get('speaker'):continue
            if any(w in u['text'] for w in state['props']) or any(w in u['text'] for w in ['身孕','郎中','救命','承诺','退婚','还了吧']):
                anchors.append(dict(speaker=u['speaker'],line=u['text'],status=u.get('status')))
        state['evidence']=anchors
        for row in anchors:
            if '心上人已有身孕' in row['line']:
                state['script']['cause']=row['speaker']+'说心上人已有身孕，要求对方离开'
        state['tracked']=[q['asset'] for q in mem['observations'] if state['scene'] in q['scenes'] and any(x in q['observed'] for x in state['props'])]
    return mem
