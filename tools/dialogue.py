"""Offline second-pass dialogue and project-scoped voice comparisons."""
import sys,re
from functools import lru_cache
from pathlib import Path
import numpy as np
from drama import samples,cache,key,read,save,home
base=home/'Library/Application Support/RenamePro/DramaModels'
models=base/'Dialogue'
sys.path.append(str(base/'GTCRN/lib'))
@lru_cache(None)
def engine():
    if not all(p.is_file() for p in (models/'camp.onnx',models/'tokens.txt',models/'model.int8.onnx',base/'GTCRN/gtcrn.onnx')):
        raise FileNotFoundError('未安装本地对白模型')
    import sherpa_onnx as s
    den=s.OfflineSpeechDenoiser(s.OfflineSpeechDenoiserConfig(model=s.OfflineSpeechDenoiserModelConfig(gtcrn=s.OfflineSpeechDenoiserGtcrnModelConfig(model=str(base/'GTCRN/gtcrn.onnx')))))
    asr=s.OfflineRecognizer.from_sense_voice(model=str(models/'model.int8.onnx'),tokens=str(models/'tokens.txt'),language='zh',num_threads=2)
    speaker=s.SpeakerEmbeddingExtractor(s.SpeakerEmbeddingExtractorConfig(model=str(models/'camp.onnx'),num_threads=1))
    return den,asr,speaker

@lru_cache(6)
def clean(p,version):
    f=cache/(version+'-gt16.npy')
    if f.exists():return np.load(f)
    x=samples(p)
    y=np.zeros_like(x)
    for a in range(0,len(x),320000):
        lo=max(0,a-32000);hi=min(len(x),a+352000)
        block=np.asarray(engine()[0].run(x[lo:hi],16000).samples)
        end=min(a+320000,len(x),lo+len(block))
        y[a:end]=block[a-lo:end-lo]
    import tempfile,os
    with tempfile.NamedTemporaryFile(dir=cache,delete=False) as t:np.save(t,y)
    os.replace(t.name,f)
    return y

def decode(x):
    asr=engine()[1];st=asr.create_stream()
    st.accept_waveform(16000,np.clip(x*(.095/(x.std()+1e-6)),-1,1).astype('f'))
    asr.decode_stream(st)
    return re.sub(r'<\|.*?\|>','',st.result.text).strip()

def windows(y):
    n=len(y)//1600
    if n<4:return
    e=y[:1600*n].reshape(n,1600).std(1)
    mask=np.where(e>max(.00025,np.quantile(e,.26)*2.4))[0]
    for g in np.split(mask,np.where(np.diff(mask)>6)[0]+1):
        if len(g)<3:continue
        for i in range(0,len(g),85):
            yield max(0,int(g[i])-3)/10,min(n,int(g[min(i+84,len(g)-1)])+5)/10

def scan(p):
    version=key(p);f=cache/(version+'-sense2.json')
    if f.exists():return read(f)
    y=clean(p,version)
    rows=[]
    for a,b in windows(y):
        text=decode(y[round(a*16000):round(b*16000)])
        if text:rows.append(dict(start=a,end=b,text=text))
    save(f,rows)
    return rows

def embed(y):
    if len(y)<16000 or y.std()<.00025:return
    sp=engine()[2];st=sp.create_stream()
    st.accept_waveform(16000,np.clip(y*(.08/y.std()),-1,1).astype('f'))
    if not sp.is_ready(st):return
    v=np.asarray(sp.compute(st))
    if np.isfinite(v).all() and np.linalg.norm(v)>0:return v/np.linalg.norm(v)

@lru_cache(450)
def vector(p,version,a,b):
    y=clean(p,version)[round(a*16000):round(b*16000)]
    if len(y)<16000:return
    rms=y[:len(y)//800*800].reshape(-1,800).std(1)
    keep=rms>max(.00035,np.percentile(rms,80)*.12)
    if keep.sum()<20:return
    return embed(y[:len(rms)*800].reshape(-1,800)[np.convolve(keep.astype(int),[1,1,1],mode='same')>0].flatten())

cue=re.compile('开机|预备|准备开始|收音|走一遍|再来一|看镜头|打板|对台词')
def search(turn,pool,sounds):
    from difflib import SequenceMatcher
    target=sounds(turn['text'])
    result=[]
    for i,v in pool.items():
        rows=v.get('independent',[])
        for j,row in enumerate(rows):
            text=''
            for part in rows[j:j+5]:
                if cue.search(part['text']) or part['end']-row['start']>max(5,len(target)*.78):break
                text+=part['text']
                seq=sounds(text)
                if len(seq)>len(target)*1.6:break
                score=SequenceMatcher(None,target,seq,autojunk=False).ratio()
                if score>=(.66 if len(target)<=5 else .26):
                    result.append(dict(asset=i,start=row['start'],end=part['end'],heard=text,score=round(score,3)))
    return sorted(result,key=lambda x:x['score'],reverse=True)[:5]

def prepare(records,scenes,candidates,sounds):
    try:engine()
    except (ImportError,OSError,RuntimeError,ValueError) as e:
        print('未启用声纹',str(e),flush=True)
        return None
    import performance as pf
    anchors={};crew=[]
    for i,v in records.items():
        if not v['has'] or samples(v['path']).std()<.0001:continue
        print('本机复听',i+1,'/',len(records),flush=True)
        v['independent']=scan(v['path'])
        for row in v['independent']:
            if cue.search(row['text']) and 1.4<row['end']-row['start']<6:
                crew.append((i,row['start'],row['end']))
                break
    for sc in scenes:
        pool={i:v for i,v in records.items() if sc['id'] in v['scenes']}
        for t in sc['beats']:
            if 'speaker' not in t or len(sounds(t['text']))<6:continue
            opts=candidates(t['text'],pool)
            for score,i,l,r,_ in opts:
                if score<.56:break
                v=pool[i];name=t['speaker']
                repeated=any(sim>.94 and any(k==j and q>.57 for q,k,*_ in opts) for sim,j in v.get('links',[]))
                if not v.get('track') or (v.get('visualRole')!=name and not (repeated and not v.get('visualRole'))):continue
                a,b=v['lines'][l]['start'],v['lines'][r]['end']
                if b-a<1.25 or b-a>19:continue
                m=pf.evidence(v,l,r)
                if m['score']<.57 or m['coverage']<.65:continue
                if repeated and not v.get('visualRole'):
                    for sim,k in v['links']:
                        if sim<=.94:continue
                        for q,h,u,w,_ in opts:
                            if h==k and q>.57 and pf.evidence(pool[h],u,w)['score']>.5:
                                anchors.setdefault(name,{})[k]=(q,pool[h]['lines'][u]['start'],pool[h]['lines'][w]['end'])
                item=(score+.32*m['score'],a,b)
                d=anchors.setdefault(name,{})
                if i not in d or item>d[i]:d[i]=item
    class References(dict):pass
    bank=References()
    for name,options in anchors.items():
        bank[name]=[(i,a,b) for i,(_,a,b) in options.items()]
    bank['现场口令']=crew[:10]
    for name,refs in bank.items():
        rows=[]
        for i,a,b in refs:
            p=records[i]['path']
            vec=vector(p,key(p),a,b)
            if vec is not None:rows.append((i,vec))
        bank[name]=rows
    bank.spans={(name,i):(a,b) for name,d in anchors.items() for i,(_,a,b) in d.items()}
    # A second camera on the same performance must not count as independent evidence.
    from drama import match
    for name,rows in bank.items():
        if name=='现场口令':continue
        for j,(i,_) in enumerate(rows):
            for k,_ in rows[:j]:
                v,w=records[i],records[k]
                if not set(v['scenes']).intersection(w['scenes']) or abs(v['n']-w['n'])>.4*max(v['n'],w['n']):continue
                result=match(samples(v['path']),samples(w['path']))
                if result and result['blocks']>=3:
                    v.setdefault('sameRecording',set()).add(k)
                    w.setdefault('sameRecording',set()).add(i)
    print('声纹参照', {n:[i for i,_ in r] for n,r in bank.items()},flush=True)
    bank.peers={i:v.get('sameRecording',set()) for i,v in records.items()}
    return bank

def compare(v,i,vec,name,bank,lip,heard):
    scores={}
    skip=v.get('sameRecording',set())|{i}
    for role,refs in bank.items():
        sims=sorted([float(vec@u) for k,u in refs if k not in skip],reverse=True) if vec is not None else []
        if sims:scores[role]=round(float(np.mean(sims[:2])),3)
    own=scores.get(name,0);other=max([s for n,s in scores.items() if n!=name]+[0])
    count=sum(k not in skip for k,_ in bank.get(name,[]))
    state='证据不足';weight=0
    visible=lip.get('coverage',0)>.52
    speaking=visible and lip.get('score',0)>.54 and v.get('visualRole')==name
    if cue.search(heard):
        state='含现场口令，待复听';weight=-.18
    elif len(re.findall('[一-鿿]',heard))>=3 and vec is not None:
        if count>=2 and own>=.54 and own-other>=.055:
            state='声纹与口型支持' if speaking else '声纹相近，口型未确认'
            weight=.075 if speaking else .025
        elif visible and not speaking and count>=2 and own<.46 and other-own>.11 and other>.57:
            state='声纹冲突，疑似代念或串音';weight=-.14
        elif visible and lip.get('score',0)<.35:
            state='画外声或代念待核'
        elif speaking:state='口型支持，声纹未确认'
    return dict(state=state,similarity=scores,referenceCount=count,weight=weight,independent=heard)

def assess(bank,i,v,a,b,name,lip):
    if bank is None:return {}
    p=v['path'];version=key(p)
    # Exclude synchronous angles before choosing one representative per take.
    skip={i}|set(bank.peers.get(i,()))|set(v.get('sameRecording',()))
    skip.update(j for sim,j in v.get('links',[]) if sim>=.94)
    grouped={}
    for role,refs in bank.items():
        keep=[];seen=set()
        for k,vec in refs:
            if k in seen or k in skip:continue
            keep.append((k,vec))
            seen.add(k);seen.update(bank.peers.get(k,()))
        grouped[role]=keep
    rows=[s['text'] for s in v.get('independent',[]) if min(s['end'],b)-max(s['start'],a)>.45*(s['end']-s['start'])]
    import performance as pf
    result=compare(v,i,vector(p,version,a,b),name,grouped,lip,' '.join(rows))
    excluded={i}|set(bank.peers.get(i,()))
    refs={r:[(k,u) for k,u in items if k not in excluded] for r,items in grouped.items()}
    trace=[]
    votes=window_votes(p,version,a,b,name,refs,v,trace)
    result['windowEvidence']=trace
    sync={}
    if v.get('track') and b-a>=1 and lip.get('coverage',0)>.25:
        sync=pf.fine_sync(p,a,b,lip.get('face',0))
    return refine(result,votes,name,sync)

def recover(turns,hits,pool,sounds,bank):
    import performance as pf
    reviews={}
    for j,t in enumerate(turns):
        if hits[j]:continue
        matches=search(t,pool,sounds)
        # A second, unprompted decode can find weak words. Require independent verification.
        extra={}
        for i,v in pool.items():
            if 'independent' not in v:continue
            extra[i]=dict(independent=[r for r in whitened(v['path']) if r['confidence']>-.85 and r['silence']<.65 and not re.search(r'(.{2,})\1\1',r['text'])])
        for candidate in search(t,extra,sounds):
            candidate['pass']='频谱抑噪'
            matches.append(candidate)
        from voice_audit import alternate,short_windows
        for i,v in pool.items():
            if 'independent' not in v:continue
            for row in (short_windows(v) if len(sounds(t["text"]))<=5 else alternate(v)):
                for hit in search(t,{i:{'independent':[row]}},sounds):
                    hit['pass']='低声复听'
                    matches.append(hit)
        matches.sort(key=lambda x:x['score'],reverse=True)
        reviews[j]=matches
        for x in matches:
            if x['score']<(.99 if len(sounds(t['text']))<=5 else .74):break
            i=x['asset'];v=pool[i];a=x['start'];b=x['end']
            if x.get('pass'):
                check=decode(clean(v['path'],key(v['path']))[round(a*16000):round(b*16000)])
                from difflib import SequenceMatcher
                if cue.search(check) or SequenceMatcher(None,sounds(t['text']),sounds(check)).ratio()<.78:continue
            if any(l['start']<b and l['end']>a for l in v['lines']):continue
            m=pf.lip_metrics(v.get('track',[]),a,b)
            if v.get('visualRole')!=t['speaker'] or m['score']<.55:continue
            audit=assess(bank,i,v,a,b,t['speaker'],m)
            if audit.get('weight',0)<0:continue
            if x.get('pass')=='低声复听' and (audit.get('referenceCount',0)<2 or
                    audit.get('similarity',{}).get(t['speaker'],0)<.54 or
                    audit.get('sync',{}).get('state')!='同步支持'):continue
            idx=sum(l['start']<a for l in v['lines'])
            v['lines'].insert(idx,dict(start=a,end=b,text=x['heard']))
            for k,h in enumerate(hits):
                if h and h[1]==i:hits[k]=(h[0],i,h[2]+int(h[2]>=idx),h[3]+int(h[3]>=idx),h[4])
            hits[j]=(x['score'],i,idx,idx,x['heard'])
            x['recovered']=True
            break
    return reviews

def report(root,plan):
    if plan.get('voiceAnchors') is None:
        (root/'声纹复核.txt').write_text('未载入本地声纹模型，沿用口型和转写结果。')
        return
    from drama import stamp
    assets={x['id']:x for x in plan['inventory']}
    rows=['整集现场对白复核',f"扫描 {len(assets)} 条，有效录音 {sum(x['audible'] for x in assets.values())} 条。",
          '声纹来自本集候选片段，未经演员本人注册。相似度不是身份概率。口型弱可能是画外音，代念须复听。时间均为源片时间。',
          '声纹参考素材（自动推测，同步机位合并计分）']
    if plan.get('voiceLibrary'):
        lib=plan['voiceLibrary']
        rows.append(f"本机库 {lib['file']} · 本次引用其他素材 {lib['reused']} 条 · "+'  '.join(f"{name} {count}" for name,count in lib['counts'].items()))
    def label(i):return Path(assets[i]['path']).stem.split('_')[0]
    for role,ids in plan['voiceAnchors'].items():
        rows.append(role+'  '+'、'.join(label(i) for i in ids))
    for sc in plan['scenes']:
        rows.extend(['',sc['id']+' '+sc.get('heading','')])
        for t in sc['turns']:
            if 'speaker' not in t:continue
            v=t.get('voice',{})
            rows.append(f"【{v.get('state','未匹配')}】{t['speaker']}  {t['text']}")
            if 'asset' in t:
                rows.append(f"  {label(t['asset'])}  {stamp(t['start'])} – {stamp(t['end'])}  {t['status']}")
            if 'independent' in v:
                rows.append('  无提示识别草稿  '+(v['independent'] or '无可用文字'))
                rows.append('  可比参考数 '+str(v['referenceCount'])+'  '+'  '.join(f'{n} {s:.2f}' for n,s in v['similarity'].items()))
            if 'votes' in v:
                sync=v['sync']
                rows.append('  分窗领先参考 '+('、'.join(v['votes']) or '不足')+' · 25 fps 口型 '+sync.get('state','不可判定')+' · 有效帧 '+str(sync.get('frames',0))+' · 相关峰帧差 '+str(sync.get('peakFrames','—')))
            if v.get('windowEvidence'):
                spans=['%.2f–%.2f %s'%(x['start'],x['end'],x['accepted']) for x in v['windowEvidence'] if x['accepted']]
                rows.append('  双参照通过区间（源秒）  '+('、'.join(spans) or '无'))
            if 'search' in t:
                rows.append('  同场二次检索  '+('、'.join(f"{label(r['asset'])} {r['score']:.2f}" for r in t['search'][:3]) or '无近音候选')+'（近音分数不代表已找回）')
            for c in t.get('performance',{}).get('candidates',[]):
                if c['asset']!=t.get('asset') and c.get('possibleReader'):
                    rows.append('  备选复听  '+label(c['asset'])+'  '+c.get('voice',{}).get('state','口型弱'))
    (root/'声纹复核.txt').write_text('\n'.join(rows))

def library(bank,records,request,folder=None):
    """Retain project-scoped references. Never train a speaker on a past prediction."""
    import hashlib,fcntl
    if bank is None:return
    if request.get("independent", False) and folder is None:
        roles={}
        for name,refs in bank.items():
            seen=set()
            for i,vec in refs:
                if i in seen or (name,i) not in bank.spans:continue
                group={i}|set(bank.peers.get(i,()))
                seen.update(group)
                a,b=bank.spans[name,i]
                roles.setdefault(name,[]).append(dict(keys=[key(records[j]['path']) for j in sorted(group)],
                    path=records[i]['path'],start=a,end=b,embedding=vec.tolist()))
        return dict(file=None,reused=0,counts={n:len(rows) for n,rows in roles.items()},independent=True,roles=roles)
    script=Path(request.get('script') or records[0]['path'])
    label=(request.get('voiceProject') or '').strip()
    identity=('name:'+label if label else 'folder:'+str(script.parent.resolve()))
    tag=hashlib.sha256(identity.encode()).hexdigest()[:16]
    name=re.sub(r'[^\w-]','_',label or script.parent.parent.name or '本机项目')[:42]
    folder=folder or base.parent/'VoiceBanks'
    folder.mkdir(mode=0o700,parents=True,exist_ok=True)
    f=folder/(name+'-'+tag+'.json')
    with open(folder/(tag+'.lock'),'a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        old=read(f) if f.exists() else {}
        rows=old.get('roles',{}) if old.get('model')=='camp-zh-16k-v1' else {}
        current={i:key(v['path']) for i,v in records.items()}
        known=set(current.values());loaded=0
        for role,refs in list(bank.items()):
            if role=='现场口令':continue
            group=rows.setdefault(role,[])
            skip=set()
            for i,vec in refs:
                if i in skip:continue
                peers=bank.peers.get(i,set())
                skip.update(peers)
                ids=[current[i]]+[current[j] for j in sorted(peers)]
                group[:]=[r for r in group if not set(r['keys']).intersection(ids)]
                a,b=getattr(bank,'spans',{}).get((role,i),(0,0))
                group.append(dict(keys=ids,source=Path(records[i]['path']).name,path=records[i]['path'],start=a,end=b,embedding=vec.tolist()))
            rows[role]=group[-24:]
        prefs=f.with_suffix('.roles.json')
        rules=read(prefs) if prefs.exists() else {}
        def target(role,keys):
            return next((rules[k] for k in keys if k in rules),role)
        adjusted={}
        for role,refs in bank.items():
            for i,vec in refs:
                dest=role if role=='现场口令' else target(role,[current[i]]+[current[k] for k in sorted(bank.peers.get(i,()))])
                if dest:adjusted.setdefault(dest,[]).append((i,vec))
        bank.clear();bank.update(adjusted)
        for role,group in rows.items():
            for r in group:
                if known.intersection(r['keys']):continue
                v=np.asarray(r['embedding'],dtype=float)
                if v.shape!=(engine()[2].dim,) or not np.isfinite(v).all() or abs(np.linalg.norm(v)-1)>.01:continue
                dest=target(role,r['keys'])
                if not dest:continue
                loaded+=1
                bank.setdefault(dest,[]).append((-loaded,v))
        save(f,dict(model='camp-zh-16k-v1',roles=rows))
        return dict(file=f.name,reused=loaded,counts={n:len(g) for n,g in rows.items()})


def whitened(p):
 import mlx_whisper
 from scipy import signal,ndimage
 f=cache/(key(p)+'-whiten1.json')
 if f.exists():return read(f)
 import os
 model=os.getenv('RENAMEPRO_WHISPER') or str(next((home/'.cache/huggingface/hub/models--mlx-community--whisper-large-v3-turbo/snapshots').glob('*/weights.safetensors')).parent)
 x=samples(p)
 freq,_,z=signal.stft(x,16000,nperseg=512,noverlap=384)
 noise=np.percentile(abs(z),35,axis=1)[:,None]+1e-6
 z*=np.clip(1-1.4*noise/(abs(z)+1e-7),.05,1)**1.5*(freq[:,None]>175)
 y=signal.istft(z,16000,nperseg=512,noverlap=384)[1][:len(x)]
 y=.1*y/np.sqrt(np.maximum(ndimage.uniform_filter1d(y*y,8000),0)+1e-9)
 r=mlx_whisper.transcribe(y.astype('f'),path_or_hf_repo=model,language='zh',temperature=0.,condition_on_previous_text=False,verbose=None)
 rows=[dict(start=s['start'],end=s['end'],text=s['text'],confidence=s['avg_logprob'],silence=s['no_speech_prob']) for s in r['segments']]
 save(f,rows)
 return rows

def supported_window(vec,refs,skip):
    # A single unusually close template must not establish an actor or a reader.
    scores={}
    for k,u in refs:
        if k not in skip:scores[k]=max(scores.get(k,-1.),float(vec@u))
    pair=sorted(scores.values(),reverse=True)[:2]
    return len(pair)==2 and pair[1]>=.48

def window_votes(p,version,a,b,name,grouped,v,trace=None):
    votes=[]
    for t in np.arange(a,b-1.49,1.6):
        vec=vector(p,version,round(float(t),3),round(min(b,float(t)+2.4),3))
        if vec is None:continue
        ref=compare(v,-999999,vec,name,grouped,{},'')['similarity']
        best=max(ref,key=ref.get,default=None)
        margin=ref.get(best,0)-max([0]+[x for k,x in ref.items() if k!=best])
        strong=bool(best and ref[best]>=.55 and margin>=.07 and
                    supported_window(vec,grouped[best],v.get('sameRecording',set())))
        if trace is not None:
            trace.append(dict(start=round(float(t),3),end=round(min(b,float(t)+2.4),3),
                              scores=ref,margin=round(margin,3),accepted=best if strong else None))
        if strong:votes.append(best)
    return votes

def refine(result,votes,name,sync):
    result.update(votes=votes,sync=sync)
    own=votes.count(name);crew=votes.count('现场口令')
    if sync and sync['state']!='同步支持':
        if result.get('state')=='声纹与口型支持':result['state']='声纹相近，逐帧口型未确认'
        if result.get('state')=='口型支持，声纹未确认':result['state']='有嘴部运动，声纹与同步待核'
    if result['weight']<0:return result
    # Conflicting actor evidence is a review flag, never an automatic removal.
    if crew>=2 and own>=2:
        result.update(weight=0,state='角色与现场声交替，保留复核')
    elif crew>=2 and crew>own and sync.get('state')!='同步支持':
        result.update(weight=-.35,state='多段接近现场口令，疑似代念')
    elif sync.get('state')=='同步支持' and own>=2 and own>len(votes)/2 and result['referenceCount']>=2:
        result.update(weight=.16,state='分段声纹与口型支持')
    elif sync.get('state') in ('偏移待核','嘴部运动弱') and result['weight']>0:
        result.update(weight=.01,state='声纹相近，口型需复核')
    return result

def quarantine(plan):
    """Set aside a complete single-take reader line only. Leave shared and split takes intact."""
    paths={v['id']:v['path'] for v in plan['inventory']}
    shots=plan['shots']
    for scene in plan['scenes']:
        for t in scene['turns']:
            w=t.get('voice',{})
            if w.get('weight',0)>-.35 or w.get('votes',[]).count('现场口令')<2:continue
            if w.get('similarity',{}).get('现场口令',0)<.6 or w.get('sync',{}).get('state')=='同步支持':continue
            if any(u is not t and u.get('asset')==t.get('asset') and u['start']<t['end'] and t['start']<u['end'] for u in scene['turns']):continue
            for j,s in enumerate(shots):
                if len(shots)<=1 or s.get('locked') or s.get('soundIn') or s.get('soundOut'):continue
                if s.get('audioPath')!=paths[t['asset']] or not s['description'].startswith(t['text']):continue
                a=s['sourceStart']+s['audioOffsetFrames']/25
                if abs(a-t['start'])>.02 or abs(a+s['duration']-t['end'])>.02:continue
                plan.setdefault('readerReview',[]).append(dict(index=j,shot=shots.pop(j),reason=w.get('state','疑似代念')))
                t['status']='疑似代念，整条移至备选'
                plan['frames']-=round(s['duration']*25)
                break
