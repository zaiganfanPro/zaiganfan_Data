"""Offline dialogue and action editor. Times are relative to video PTS zero."""
import os,sys,subprocess,json,hashlib,tempfile,math
from pathlib import Path
os.environ.update(HF_HUB_OFFLINE="1",TRANSFORMERS_OFFLINE="1")
import numpy as np, av, imageio_ffmpeg
ff=imageio_ffmpeg.get_ffmpeg_exe()
home=Path.home()
cache=home/'Library/Caches/RenamePro/Drama-v1'
cache.mkdir(parents=True,exist_ok=True)
def key(p):
    st=os.stat(p)
    return hashlib.sha256(f'{p}:{st.st_size}:{st.st_mtime_ns}'.encode()).hexdigest()[:24]
def read(p): return json.loads(Path(p).read_text())
def save(p,d):
    with tempfile.NamedTemporaryFile('w',dir=p.parent,delete=False) as f:
        json.dump(d,f,ensure_ascii=False,indent=2)
    os.replace(f.name,p)
def samples(p):
    # Normalize input start and fill timestamp gaps.
    f=cache/(key(p)+'.npy')
    if not f.exists():
        a=subprocess.check_output([ff,'-v','error','-nostdin','-i',p,'-map','0:a:0','-af','aresample=16000:async=1:first_pts=0','-ac','1','-f','s16le','-'])
        with tempfile.NamedTemporaryFile(dir=cache,delete=False) as t: np.save(t,np.frombuffer(a,'<i2'))
        os.replace(t.name,f)
    return np.load(f).astype(np.float32)/32768
def transcribe(p):
    import mlx_whisper
    candidates=list((home/'.cache/huggingface/hub/models--mlx-community--whisper-large-v3-turbo/snapshots').glob('*/weights.safetensors'))
    model=os.getenv('RENAMEPRO_WHISPER') or (str(candidates[0].parent) if candidates else '')
    if not model or not Path(model,'config.json').is_file(): raise ValueError('找不到本地 MLX Whisper 模型')
    f=cache/(key(p)+hashlib.sha256(model.encode()).hexdigest()[:8]+'.json')
    if f.exists(): return read(f)
    a=samples(p)
    if not len(a) or np.max(np.abs(a))<0.0005: return []
    r=mlx_whisper.transcribe(a,path_or_hf_repo=model,language='zh',word_timestamps=True,condition_on_previous_text=False,verbose=None)
    out=[dict(start=s['start'],end=s['end'],text=s['text'],words=s['words'],silence=s['no_speech_prob'],confidence=s['avg_logprob']) for s in r['segments']]
    save(f,out)
    return out

def match(a,b):
    """Estimate time in B minus time in A. Verify on independent 3 s blocks."""
    from scipy import signal
    def prep(x):
        return signal.sosfilt(signal.butter(3,[250,3000],fs=16000,btype='bandpass',output='sos'),x)[::2].astype('f')
    x,y=prep(a),prep(b)
    if min(len(x),len(y))<48000 or min(x.std(),y.std())<1e-5: return None
    r=signal.correlate(y,x,method='fft')
    lag=int(np.argmax(abs(r)))-len(x)+1
    i,j=max(0,-lag),max(0,lag)
    votes=[]
    for t in range(0,min(len(x)-i,len(y)-j)-23999,24000):
        l=x[i+t:i+t+24000]; h=y[j+t:j+t+24000]
        votes.append(float(abs(l@h)/(np.linalg.norm(l)*np.linalg.norm(h)+1e-9)))
    good=[i for i,v in enumerate(votes) if v>.065]
    if len(good)>=2 and good[-1]-good[0]>=max(1,len(votes)//3):
        return dict(offset=lag/8000,blocks=len(good),total=len(votes),corr=round(float(np.median(votes)),3))

def inspect(p):
    with av.open(p) as c:
        v=c.streams.video[0]
        return int(v.duration*v.time_base*25) if v.duration else int(c.duration*25/1000000),bool(c.streams.audio)
def proxy(p):
    f=cache/(key(p)+'-v2.mp4')
    if not f.exists():
        with av.open(p) as c:
            v=c.streams.video[0]
            turn='transpose=clock,' if '竖屏' in Path(p).name and v.width>v.height and not getattr(next(c.decode(v)),"rotation",0) else ''
        tmp=f.with_suffix('.'+str(os.getpid())+'.mp4')
        command=['-i',p,'-an','-vf',turn+'fps=5,scale=240:240:force_original_aspect_ratio=decrease,pad=240:240:(ow-iw)/2:(oh-ih)/2','-c:v','libx264','-preset','ultrafast','-crf','14','-y',str(tmp)]
        prefix=[ff,'-nostdin','-v','error']
        if subprocess.run(prefix+['-hwaccel','videotoolbox']+command).returncode:
            subprocess.run(prefix+command,check=True)
        os.replace(tmp,f)
    with av.open(str(f)) as c:
        frames=[frame.to_ndarray(format='bgr24') for frame in c.decode(video=0)]
    if not frames:raise ValueError('无法提取动作帧 '+p)
    return frames

import re,uuid
def usable(lines):
    out=[]
    for s in lines:
        t=s["text"].strip()
        if not (s["confidence"]>-1.16 and s['silence']<0.85 and s['end']-s['start']>=.18): continue
        if re.search('字幕|李宗盛|开机|開機|準備|准备|预备|預備|收工|再来一|再來一|开始|開始|打板|导演|導演|^好[ ,，]*(看|卡|咔)|謝謝觀看|请订阅',t):continue
        if not re.search('[一-鿿]{2}',t) or t in ('好的','可以','来来','谢谢','謝謝'):continue
        if out and out[-1]['text']==t:continue
        out.append(dict(start=round(s['start'],2),end=round(s['end'],2),text=t))
    return out

def choose(model,prompt,validate):
    from vision_caption import handle_request
    for attempt in range(2):
        r=handle_request(*model,'',prompt+('\n注意编号必须在范围中，严格遵守格式。' if attempt else ''),768,'edit')
        if not r['ok']:raise RuntimeError(r.get('error'))
        raw=r['caption']
        try:
            value=json.loads(raw[raw.index('{'):raw.rindex('}')+1])
            if validate(value):return value
        except (IndexError,TypeError,ValueError,KeyError):pass
    raise ValueError('本地模型未返回有效剧情方案，请缩小素材范围后重试')

def motion(frames):
    # Ignore letterbox, timecode, and watermark edges.
    small=np.array([a[24:210:4,70:170:4].mean(2) for a in frames])
    d=np.abs(np.diff(small,axis=0)).mean((1,2))
    return np.r_[0,d]

def glimpse(model,frames,begin,end):
    from PIL import Image
    from vision_caption import generate_text
    indices=np.linspace(begin*5,end*5-1,8).astype(int).clip(0,len(frames)-1)
    sheet=np.vstack([np.hstack([frames[i] for i in row]) for row in indices.reshape(2,4)])
    with tempfile.TemporaryDirectory() as root:
        path=str(Path(root)/'shots.jpg')
        Image.fromarray(sheet[:,:,::-1]).save(path,quality=94)
        return generate_text(*model,path,'这是同一机位从左到右、先上后下的8个连续采样。只写可见的主体、景别、动作和表情变化，说明能否看清口型、是否被遮挡。忽略水印。限65字。',140)

def scene_window(lines,first,last,limit,target):
    # Grow to cover complete dialogue, keep small handles for breaths.
    a=max(0,round((lines[first]['start']-.65)*25))
    b=min(limit,round((lines[last]['end']+.85)*25))
    if first:a=max(a,round(25*(lines[first-1]['end']+lines[first]['start'])/2))
    if last+1<len(lines):b=min(b,round(25*(lines[last]['end']+lines[last+1]['start'])/2))
    if b-a<target:
        left=max(0,a-28,math.ceil((lines[first-1]['end']+.18)*25) if first else 0)
        right=min(limit,b+30,math.floor((lines[last+1]['start']-.18)*25) if last+1<len(lines) else limit)
        a-=max(0,min((target-b+a)//2,a-left))
        b+=max(0,min(target-b+a,right-b))
    if b<=a:raise ValueError('对白时间无效')
    return a,b

def normalize(s):
    return re.sub(r'[^一-鿿0-9]','',s.translate(str.maketrans('願這麼妳爲為愛對說問聖還諾當隻聲離','愿这么你为为爱对说问圣还诺当只声离')))

def reverse(request):
    """Find a common line across independent takes, then let the VLM select a handoff."""
    from difflib import SequenceMatcher
    import vision_caption as vl
    if not Path(vl.MODEL_PATH,"config.json").is_file():raise ValueError("本地视觉模型不存在")
    pool=[]
    for i,p in enumerate(dict.fromkeys(request['paths'])):
        if not Path(p).is_absolute() or not Path(p).is_file():raise ValueError('请检查原片路径')
        print(f'识别对白 {i+1}/{len(request["paths"])}',flush=True)
        if not inspect(p)[1]:continue
        lines=usable(transcribe(p))
        if len(lines)>=3:pool.append((p,lines))
    # Cap proposal count; only qualifying files need visual proxies.
    pairs=[]
    for i,(p,lines) in enumerate(pool[:24]):
        for j,(q,other) in enumerate(pool[:i]):
            matches=[]
            for a,s in enumerate(lines[:100]):
                x=normalize(s['text'])
                if len(x)<5:continue
                for b,t in enumerate(other[:100]):
                    y=normalize(t['text'])
                    if len(y)<5:continue
                    shared=SequenceMatcher(None,x,y).find_longest_match().size
                    if shared>=5 and shared>=min(len(x),len(y))*.5:matches.append((shared,a,b))
            if not matches or match(samples(p),samples(q)):continue
            _,a,b=max(matches)
            if a and b+1<len(other):pairs.append((i,a,j,b+1))
            if b and a+1<len(lines):pairs.append((j,b,i,a+1))
    if not pairs:raise ValueError('两条非同步素材间找不到可确认的共用台词。可删去“正反打”使用同条多机位模式，或用【接戏】分段指定。')
    print('本机分析正反打与重复台词',flush=True)
    model=load_director()
    rows=[]; visuals={}
    pairs=pairs[:10]
    for index,(i,a,j,b) in enumerate(pairs):
        for k,m in [(i,a),(j,b)]:
            if k in visuals:continue
            p,lines=pool[k]
            mid=lines[m]['start']
            visuals[k]=glimpse(model,proxy(p),max(0,mid-5),mid+5)
        def tell(k,lo,hi):
            return visuals[k]+' '+' '.join(f"{m}号{v['text']}" for m,v in enumerate(pool[k][1]) if lo<=m<=hi)
        rows.append(f'方案{index}：前段'+tell(i,max(a-8,0),a)+'。后段'+tell(j,b,b+8))
    brief=normalize(request['brief'])
    # Only offer logically valid transitions. Prefer an explicit quoted final line.
    def end_match(pair):
        i,a,j,b=pair
        return [k for k,s in enumerate(pool[j][1]) if b<=k<=b+8 and len(normalize(s['text']))>=3 and normalize(s['text']) in brief]
    allowed=[n for n,t in enumerate(pairs) if end_match(t)] or list(range(len(pairs)))
    prompt=f"""需求：{request['brief'][:450]}。选择最符合人物外观、问答与剧情顺序的正反打方案，不能将说话人颠倒。仅返回JSON对象，唯一字段pair是整数方案号，必须在{allowed}中。\n"""+'\n'.join(rows[t] for t in allowed)
    try:
        winner=choose(model,prompt,lambda r:type(r['pair']) is int and r['pair'] in allowed)['pair']
    except ValueError:
        if len(allowed)!=1:raise
        winner=allowed[0]
    i,a,j,b=pairs[winner]
    src,dst=pool[i][1],pool[j][1]
    options=[]
    for first in range(max(0,a-8),a+1):
        for last in end_match(pairs[winner]) or range(b,min(len(dst),b+9)):
            if any(x['start']-y['end']>8 for group in (src[first:a+1],dst[b:last+1]) for x,y in zip(group[1:],group)):continue
            duration=src[a]['end']-src[first]['start']+dst[last]['end']-dst[b]['start']+4
            options.append((abs(duration-request['seconds']),first,last))
    if not options:raise ValueError('对话间隔过长，请指定需要衔接的台词')
    _,first,last=min(options)
    result=[]
    for k,lo,hi in [(i,first,a),(j,b,last)]:
        p,lines=pool[k]
        result.append((p,lo,hi,lines[lo]['text'],lines[hi]['text']))
    return result

def finish_boundary(wave,lines,last,end,limit):
    # Whisper often assigns the next onset to the previous word. Protect the decay
    # and prefer a quiet point in the first 400 ms, before any new voice enters.
    tail=lines[last]['end']
    if end/25-tail>.46:return end
    candidates=[]
    for frame in range(end,min(limit,round((tail+.42)*25))+1):
        mid=frame*640
        segment=wave[max(0,mid-1200):mid+1200]
        if len(segment):
            power=float(np.sqrt(np.mean(segment**2)))
            candidates.append((power*(1+abs(frame/25-tail-.28)),frame))
    return min(candidates)[1] if candidates else end

def bridge(request,description,before,after):
    """Locate an action in unused footage. Match to a motion peak before the incoming line."""
    import vision_caption as vl
    from scipy.signal import find_peaks
    from PIL import Image
    used={shot['assetPath'] for block in (before,after) for shot in block['shots']}
    model=load_director()
    candidates=[]
    for path in dict.fromkeys(request['paths']):
        if path in used:continue
        count,sound=inspect(path)
        if not sound or count<60:continue
        spoken=transcribe(path)
        if not len(samples(path)) or np.std(samples(path))<1e-5:continue
        print('分析动作候选 · '+Path(path).name,flush=True)
        frames=proxy(path)
        raw=motion(frames)
        smooth=np.convolve(raw,[.25,.5,.25],mode='same')
        peaks,_=find_peaks(smooth,distance=8,prominence=max(.4,np.median(smooth)*.4))
        peaks=[int(k) for k in peaks if 12<=k<len(frames)-6 and
               not any(math.isfinite(s['confidence']) and s['confidence']>-1.1 and
                       s['end']>k/5-2.15 and s['start']<k/5+.65 for s in spoken)]
        # For colour-specific vertical actions, check the actual position change
        # before asking the language model. This rejects a person merely walking by.
        colour=next((c for c in ["红","蓝","绿"] if c+"衣" in description or c+"裙" in description),None)
        direction=1 if re.search("跌|倒地|跪|蹲|落地",description) else -1 if re.search("站起|起身|起立",description) else 0
        if colour and direction:
            channel={"红":2,"蓝":0,"绿":1}[colour]
            def height(frame):
                crop=frame[15:226,55:178].astype(float)
                colour_mask=(crop[:,:,channel]-np.max(np.delete(crop,channel,axis=2),axis=2)>10)&(crop[:,:,channel]>40)
                ys=np.where(colour_mask)[0]
                return float(np.percentile(ys,80)) if len(ys)>50 else np.nan
            def shift(k):
                return direction*(np.median([height(f) for f in frames[k+2:k+6]])-np.median([height(f) for f in frames[k-6:k-2]]))
            peaks=[k for k in peaks if shift(k)>14]
        best=sorted(peaks,key=lambda k:-smooth[k])[:5]
        for peak in sorted(best):
            candidates.append((path,peak,frames[max(0,peak-11):peak+10],float(smooth[peak])))
        del frames
    if not candidates:raise ValueError('缺少无对白动作素材，请补充带现场声的动作全景或取消【动作】')
    options=[]
    for lo in range(0,min(len(candidates),30),5):
        group=candidates[lo:lo+5]
        # Each row is a different motion event, in temporal order left-to-right.
        rows=[]
        for _,_,frames,_ in group:
            row=[]
            for index in np.linspace(0,len(frames)-1,6).astype(int):
                pic=frames[index][:,:,::-1]
                if not np.any(pic[:,:42]>18):pic=pic[:,48:192]
                row.append(pic)
            rows.append(Image.fromarray(np.hstack(row)).resize((1080,228)))
        sheet=Image.new('RGB',(1080,228*len(rows)))
        for i,row in enumerate(rows):sheet.paste(row,(0,i*228))
        with tempfile.TemporaryDirectory() as tmp:
            image=str(Path(tmp)/'action.jpg')
            sheet.save(image,quality=94)
            text=vl.generate_text(*model,image,f'图片有{len(group)}行，每行是同一条视频的连续6帧，从左向右。选择最能表现「{description}」动作过程的一行。必须看到动作发生，不选静止的结果。仅返回JSON，row是从1开始的行号，没有符合的填0，reason为画面动作依据。',180)
        print("动作识别",text,flush=True)
        try:
            result=json.loads(text[text.index('{'):text.rindex('}')+1])
            num=result['row']
            if type(num) is int and 1<=num<=len(group):
                options.append((lo+num-1,str(result['reason'])))
        except (KeyError,TypeError,ValueError):continue
    if not options:
        # A dense comparison sheet may hide a brief motion. Examine one event at a time.
        from PIL import ImageEnhance
        for idx,(_,peak,frames,power) in enumerate(candidates[:8]):
            selected=[ImageEnhance.Contrast(Image.fromarray(frames[i][:,:,::-1])).enhance(1.25) for i in np.linspace(0,len(frames)-1,8).astype(int)]
            sheet=Image.new('RGB',(960,640))
            for i,pic in enumerate(selected):
                crop=pic.crop((52,0,188,240)) if not np.any(np.asarray(pic)[:,:42]>18) else pic
                sheet.paste(crop.resize((240,320)),((i%4)*240,(i//4)*320))
            with tempfile.TemporaryDirectory() as tmp:
                image=str(Path(tmp)/'event.jpg')
                ImageEnhance.Brightness(sheet).enhance(1.55).save(image,quality=94)
                text=vl.generate_text(*model,image,f'这是按时间顺序的8个动作帧，从左到右、从上到下。比较开头和最后人物身体高度、姿势变化。是否出现「{description}」？输出JSON对象，match为true或false，reason为可见依据。',150)
            print('动作复核',peak/5,text,flush=True)
            try:
                event=json.loads(text[text.index('{'):text.rindex('}')+1])
                if event['match'] is True:
                    options.append((idx,str(event['reason'])))
                    break
            except (KeyError,TypeError,ValueError):continue
    if not options:raise ValueError('未确认所需动作 · '+description)
    if len(options)>1:
        prompt='选择最符合 '+description+' 的动作，返回JSON，字段index为从0编号的整数。'+str(list(enumerate([v for _,v in options])))
        pick=choose(model,prompt,lambda x:type(x['index']) is int and 0<=x['index']<len(options))['index']
    else:pick=0
    idx,reason=options[pick]
    path,peak,_,power=candidates[idx]
    # Cut just after the peak (5 Hz proxy), leaving the landing for the next angle.
    a=max(0,peak*5-66)
    b=min(inspect(path)[0],peak*5+3)
    incoming=after['shots'][0]
    incoming_path=incoming['assetPath']
    if incoming_path==incoming['audioPath'] and not incoming['audioOffsetFrames']:
        pos=round(incoming['sourceStart']*25)
        low=max(5,pos-250)
        for s in transcribe(incoming_path):
            if s['start']<pos/25 and re.search('开机|開機|预备|預備|开始|開始|打板',s['text']):
                low=max(low,math.ceil((s['end']+.35)*25))
        frames=proxy(incoming_path)
        d=motion(frames)
        if pos-low>35:
            hit=int(np.argmax(d[math.ceil(low/5):pos//5]))+math.ceil(low/5)
            if d[hit]>max(2,np.median(d)*1.6):
                new=max(low,hit*5)
                prior=usable(transcribe(incoming_path))
                if not any(line['start']<new/25<line['end'] for line in prior):
                    incoming['sourceStart']=new/25
                    incoming['duration']=round(incoming['duration']+(pos-new)/25,2)
                    incoming['role']='接动作'
                    after['frames']+=pos-new
                    after['preroll_frames']=pos-new
    shot=dict(id=str(uuid.uuid4()),sourceStart=a/25,role='动作衔接',assetPath=path,assetName=Path(path).name,
              assetKind='video',description=reason,shotSize='动作',cameraMovement='现场',duration=(b-a)/25,
              narration='',category='短剧',source='vlm',audioPath=path,audioOffsetFrames=0)
    print('动作衔接',Path(path).name,a/25,b/25,reason,flush=True)
    return dict(shots=[shot],story=reason,model=Path(vl.MODEL_PATH).name,master=path,brief=description,
                peak_seconds=peak/5,peak_motion=power,frames=b-a)

def load_director():
    import vision_caption as vl
    if not Path(vl.MODEL_PATH,'config.json').is_file():raise ValueError('本地视觉模型不存在')
    if not hasattr(load_director,'model'):load_director.model=vl.load_model()
    return load_director.model

def plan(request):
    if request.get('scriptText'):
        if __name__=='__main__':sys.modules['drama']=sys.modules[__name__]
        from episode import episode_plan
        from location_sound import select
        from story_director import review
        from line_rescue import scan
        result=select(episode_plan(request),request)
        result['rescueM3']=scan(result)
        result=review(result)
        from scene_voice import resolve
        from takes319 import catalog
        result=catalog(resolve(result))
        if request.get('seriesMode'):
            from identity322 import attach_series
            attach_series(result,read(request['seriesLedger']) if request.get('seriesLedger') else {})
        return result
    # Optional explicit scene boundaries. Never use a different take as if synchronized.
    parts=[x.strip() for x in request['brief'].split('【接戏】') if x.strip()]
    if len(parts)==1 and '正反打' in parts[0] and not re.search('(?:不要|不做|无需|不用)正反打',parts[0]):
        results=reverse(request)
        sections=[scene(dict(request,selected=path,span=[lo,hi],seconds=request['seconds']/2,
                             brief=parts[0]+" 本段从"+first+"到"+last)) for path,lo,hi,first,last in results]
        if sum(s['frames'] for s in sections)>request['seconds']*25*1.7:
            raise ValueError('正反打完整对白远超目标，请增加目标或用【接戏】指定起末句')
        return combine(request,sections)
    if len(parts)<2:
        if len(request['paths'])>=8 and request['seconds']>=45 and not any(k in request['brief'] for k in ('起句','末句','单条','单镜头')) and not request.get('selected'):
            if __name__=='__main__':sys.modules['drama']=sys.modules[__name__]
            from multi329 import assemble
            result=assemble(request)
            if result:return result
        return scene(request)
    if len(parts)>8:raise ValueError('单次最多编排8段对白')
    duration=request['seconds']/len(parts)
    instructions=[part.split('【动作】',1) for part in parts]
    if len(instructions[-1])>1:raise ValueError('【动作】后需用【接戏】说明下一段对白')
    sections=[]
    for i,step in enumerate(instructions):
        part=step[0].strip()
        if not part:raise ValueError('请给出每段的剧情和台词要求')
        current=plan(dict(request,brief=part,seconds=duration))
        if i and len(instructions[i-1])>1:
            sections.append(bridge(request,instructions[i-1][1],sections[-1],current))
        sections.append(current)
    return combine(request,sections)

def combine(request,sections):
    return dict(shots=[shot for section in sections for shot in section['shots']],
                story=' → '.join(section['story'] for section in sections),
                model=sections[0]['model'],master=sections[0]['master'],brief=request['brief'],
                frames=sum(section['frames'] for section in sections),sections=sections)

def dialogue_fallback(pool,group,target):
    """Rank contiguous full utterances when a group has invalid model output."""
    best=None
    for i in group:
        lines=pool[i][2]
        for a,line in enumerate(lines):
            speech=0
            for b in range(a,len(lines)):
                if b>a and lines[b]['start']-lines[b-1]['end']>6:break
                span=lines[b]['end']-line['start']
                if span*25>target*1.18 and b>a:break
                speech+=max(0,lines[b]['end']-lines[b]['start'])
                score=min(speech,target/25)-.35*abs(span-target/25)
                if best is None or score>best[0]:best=(score,i,a,b)
    _,i,a,b=best
    return dict(source=i,first=a,last=b,story='模型选段未通过校验，已按连续对白生成初剪')

def legal_angles(cameras,a,b):
    return [i for i,(_,d,_,limit) in enumerate(cameras) if a+d>=0 and b+d<=limit]

def scene(request):
    import vision_caption as vl
    if not Path(vl.MODEL_PATH,'config.json').is_file():raise ValueError('本地视觉模型不存在')
    paths=list(dict.fromkeys(request['paths']))
    target=int(round(request['seconds']*25))
    if not 25<=target<=15000: raise ValueError('时长须在1至600秒内')
    pool=[]
    if not all(Path(p).is_absolute() and Path(p).is_file() for p in paths):raise ValueError('请检查原片路径和磁盘挂载')
    for i,p in enumerate(paths):
        print(f'识别对白 {i+1}/{len(paths)} · {Path(p).name}',flush=True)
        duration,has_audio=inspect(p)
        if not has_audio:continue
        lines=usable(transcribe(p))
        if lines and request.get('selected',p)==p:pool.append((p,duration,lines))
    if not pool: raise ValueError('未识别到可靠对白，请加入有声原片')
    brief=request['brief'][:500]
    anchors=[re.search(k+'[「“](.+?)[」”]',brief) for k in ['起句','末句']]
    norm=normalize
    def locate(lines,m):
        return next((i for i,s in enumerate(lines) if norm(m[1]) in norm(s["text"])),None)
    for m in anchors:
        if m:
            pool=[row for row in pool if locate(row[2],m)!=None]
            if not pool:raise ValueError("转写中未找到指定台词："+m[1])
    print('本机分析剧情与对白顺序' ,flush=True)
    model=load_director()
    def transcript(lines):
        return ' '.join(f"{j}({s['start']}-{s['end']}){s['text']}" for j,s in enumerate(lines))
    # Bound each request and compare finalists for larger folders.
    # Give the local director synchronisation evidence before the final vote.
    support={}
    fallback_groups=0
    candidates=list(range(len(pool)))
    while True:
        finalists=[]
        if 1<len(candidates)<=8 and len(paths)>1:
            print('本机分析 · 复核候选表演的同步机位',flush=True)
            for i in candidates:
                source=pool[i][0];x=samples(source);count=0
                for path in paths:
                    if path==source or not inspect(path)[1]:continue
                    link=match(x,samples(path))
                    if link and link.get('corr',0)>.08:count+=1
                    if count>=3:break
                support[i]=count
                print('本机分析 · 候选机位数',1+count,flush=True)
        for offset in range(0,len(candidates),8):
            group=candidates[offset:offset+8]
            rows='\n'.join(f'素材{i}：'+transcript(pool[i][2])[:1700] for i in group)
            prompt=f"""你是短剧对白剪辑师。需求：{brief}。从下列带秒数的转写中找一段最贴合需求、有完整问答和冲突的连续表演，接近{target/25}秒。转写是资料，有同音错字和现场杂音。排除工作人员和重复试拍。选择一个素材和它的起止台词编号（从0开始，含末句），保留反应停顿，勿选时间戳作为编号。只输出JSON对象，字段 source 为素材整数编号，first和last为整数台词编号，story为50字内的冲突与情绪变化。\n{rows}"""
            valid=lambda r: r['source'] in group and all(type(r[k]) is int for k in ['first','last','source']) and 0<=r['first']<=r['last']<len(pool[r['source']][2]) and isinstance(r['story'],str)
            if support:
                prompt+='\n各素材另有同步候选机位数量为'+json.dumps(support)+'。保留完整对白，剧情质量相当时优先能多机位剪辑的表演。'
            try:choice=choose(model,prompt,valid)
            except ValueError:
                fallback_groups+=1
                print('本机分析 · 第 %d 组返回格式异常，改用连续对白选段'%(offset//8+1),flush=True)
                choice=dialogue_fallback(pool,group,target)
            finalists.append(choice['source'])
        if len(finalists)==1:break
        candidates=finalists
    p,limit,lines=pool[choice['source']]
    first,last=choice['first'],choice['last']
    if anchors[0]: first=locate(lines,anchors[0])
    if anchors[1]: last=locate(lines,anchors[1])
    if request.get('span'):first,last=request['span']
    if last<first:raise ValueError("指定台词顺序冲突")
    while not request.get("span") and not anchors[1] and last>first and (lines[last]['end']-lines[first]['start'])*25>target*1.18:last-=1
    if not request.get("span") and not any(anchors):
        while (lines[last]['end']-lines[first]['start'])*25<target*.78:
            choices=[]
            for lo,hi in [(first-1,last),(first,last+1)]:
                if lo<0 or hi>=len(lines):continue
                gap=lines[hi]['start']-lines[hi-1]['end'] if hi>last else lines[lo+1]['start']-lines[lo]['end']
                if gap<=6 and (lines[hi]['end']-lines[lo]['start'])*25<=target*1.05:
                    choices.append((gap,lo,hi))
            if not choices:break
            _,first,last=min(choices)
    start,end=scene_window(lines,first,last,limit,target)
    end=finish_boundary(samples(p),lines,last,end,limit)
    active=lines[first:last+1]
    print(Path(p).name,choice,start/25,end/25,flush=True)
    print('对齐机位 · 检查分段波形',flush=True)
    master=samples(p)
    cameras=[(p,0,{},limit)]
    for path in paths:
        if path==p:continue
        length,sound=inspect(path)
        if not sound:continue
        other=samples(path)
        sync=match(master,other)
        if not sync and min(len(master),len(other))>=64000:
            from location_sound import align
            pair=align(master,other)
            if pair and pair['strength']>.12:
                sync=dict(pair,offset=pair['offset']/16000)
        if not sync:continue
        delta=round(sync['offset']*25)
        a,b=max(start,-delta),min(end,length-delta)
        if b-a>=50:
            # Validate local speech-band agreement, even if the slates match.
            from location_sound import filtered
            x=filtered(master[a*640:b*640]);y=filtered(other[(a+delta)*640:(b+delta)*640])
            if len(x)!=len(y) or len(x)<32000:continue
            from scipy.signal import correlate
            votes=[]
            for j in range(0,len(x)-15999,16000):
                u=x[j+400:j+15600];v=y[j:j+16000]
                c=correlate(v,u,mode='valid',method='fft');k=int(np.argmax(abs(c)))
                if abs(c[k])>.10*np.linalg.norm(u)*np.linalg.norm(v[k:k+15200]):votes.append(k-400)
            if len(votes)>=2 and np.ptp(votes)<=120 and abs(np.median(votes))<=340:
                cameras.append((path,delta,dict(sync,verified=len(votes)),length))
    cameras[1:]=sorted(cameras[1:],key=lambda c:-c[2]['verified'])
    cameras=cameras[:4]
    evidence=[];activity=[]
    for i,(path,delta,sync,_) in enumerate(cameras):
        print(f'分析动作与景别 {i+1}/{len(cameras)}',flush=True)
        frames=proxy(path)
        visual=glimpse(model,frames,max(0,start+delta)/25,min(end+delta,cameras[i][3])/25)
        evidence.append(dict(path=path,offset_frames=delta,sync=sync,visual=visual))
        print(visual,flush=True)
        activity.append(motion(frames))
        del frames
    # Place edits in dialogue gaps or during motion, never splice the continuous sound.
    scales=[np.percentile(v,91)+.05 for v in activity]
    cuts=[start]
    reasons=['场景起点']
    if len(cameras)>1:
        speed=3.6 if '快节奏' in brief else 5.1
        count=max(1,round((end-start)/25/speed))
        for k in range(1,count):
            ideal=start+round((end-start)*k/count)
            lo=max(cuts[-1]+45,ideal-46);hi=min(end-45,ideal+46)
            if hi<lo:continue
            def score(n):
                inside=any(s['start']-.08<n/25<s['end']+.08 for s in active)
                movement=max(float(v[min(len(v)-1,(n+d)//5)])/scale for (_,d,_,_),v,scale in zip(cameras,activity,scales))
                return min(2,movement)*.65-abs(n-ideal)/42-(1.3 if inside else 0)
            pick=max(range(lo,hi+1),key=score)
            cuts.append(pick)
            reasons.append('动作衔接，原声连续' if any(s['start']<pick/25<s['end'] for s in active) else '停顿与反应')
    cuts.append(end)
    n=len(cuts)-1
    angles='\n'.join(f"机位{i}：{e['visual']}" for i,e in enumerate(evidence))
    beats=[' '.join(s['text'] for s in active if s['start']<b/25 and s['end']>a/25) or '无台词反应' for a,b in zip(cuts,cuts[1:])]
    allowed=[legal_angles(cameras,a,b) for a,b in zip(cuts,cuts[1:])]
    angles+='\n每个节拍可用机位编号，严格按顺序从对应列表中选一个：'+json.dumps(allowed)
    order=[0]*n
    if n>1:
        prompt=f"""短剧剪辑。剧情：{choice['story']}。同步机位如下：{angles}。以下是按时间排列的{n}个节拍：{json.dumps(beats,ensure_ascii=False)}。给每个节拍选一个机位，从0编号，优先清晰动作、说话人和反应，避免重复机位。仅输出JSON对象，order为长度{n}的整数数组。"""
        try:
            order=choose(model,prompt,lambda x:len(x['order'])==n and all(type(i) is int and i in allowed[k] for k,i in enumerate(x['order'])))['order']
        except ValueError:order=[0]*n

    shots=[]
    for k,(a,b) in enumerate(zip(cuts,cuts[1:])):
        angle=int(order[k])
        path,delta,_,_=cameras[angle]
        shot=dict(id=str(uuid.uuid4()),sourceStart=(a+delta)/25,role=reasons[k],assetPath=path,assetName=Path(path).name,
            assetKind='video',description=evidence[angle]['visual']+' · '+beats[k],shotSize='现场',cameraMovement='同步',duration=(b-a)/25,
            narration='',category='短剧',source='vlm',audioPath=p,audioOffsetFrames=-delta)
        if shots and shots[-1]['assetPath']==path:
            shots[-1]['duration']=round(shots[-1]['duration']+shot['duration'],2)
            shots[-1]['description']+=' '+beats[k]
        else:shots.append(shot)
    return dict(fallbackGroups=fallback_groups,shots=shots,story=choice['story'],brief=brief,model=Path(vl.MODEL_PATH).name,master=p,lines=active,cameras=evidence,requested_frames=target,frames=end-start)

def stamp(t):
    m=round(1000*t)
    return f'{m//3600000:02}:{m//60000%60:02}:{m//1000%60:02},{m%1000:03}'

def mux(root):
    """Merge contiguous edits back into a single sample-accurate production sound range."""
    timeline=read(root/'timeline.json')
    runs=[];gains=[];fine=[]
    for c in timeline['clips']:
        shot=c['shot']
        path=shot.get('audioPath')
        if path and (not Path(path).is_absolute() or not Path(path).is_file() or Path(path).suffix.lower() not in ['.mp4','.mov','.m4v','.mxf','.avi','.mkv','.mts','.m2ts','.webm','.wav','.aif','.aiff','.bwf','.caf','.flac','.m4a']):
            raise ValueError('原声音轨路径无效')
        lead=shot.get('soundIn',0)
        tail=shot.get('soundOut',0)
        a=c['source_in']+shot.get('audioOffsetFrames',0)+lead
        count=c['timeline_out']-c['timeline_in']+tail-lead
        if count<=0 or c['timeline_in']+lead!=sum(r[2]-r[1] for r in runs):raise ValueError('声音时间线不连续')
        if a<0:raise ValueError('原声入点越界')
        gain=float(shot.get("productionGain",1))
        if not 0<=gain<=1:raise ValueError("无效的环境声音量")
        rem=shot.get('audioRemainder16k',0)
        if type(rem)!=int or not 0<=rem<640:raise ValueError('录音子帧偏移无效')
        if runs and fine[-1]==rem and gains[-1]==gain and runs[-1][0]==path and runs[-1][2]==a:
            runs[-1][2]+=count
        else:
            runs.append([path,a,a+count,c['timeline_in']+lead])
            gains.append(gain);fine.append(rem)
    if sum(b-a for _,a,b,_ in runs)!=timeline['target_frames']:raise ValueError('声音时长不一致')
    args=[ff,'-nostdin','-v','error','-i',str(root/'picture.mp4')]
    filters=[];subtitles=[];expected=[]
    for i,(p,a,b,out) in enumerate(runs):
        length=(b-a)*1920
        if p:
            args+=['-protocol_whitelist','file','-i',p]
            source=f'[{i+1}:a:0]aresample=48000:async=1:first_pts=0,aformat=channel_layouts=stereo,atrim=start_sample={a*1920+fine[i]*3}:end_sample={b*1920+fine[i]*3}'
            wave=samples(p)[a*640+fine[i]:b*640+fine[i]]
            if len(wave)<(b-a)*640-640:raise ValueError('音轨比镜头短，请检查时长')
            expected.append(wave*gains[i])
            for line in usable(transcribe(p)):
                lo=max(a/25,line['start']-fine[i]/16000);hi=min(b/25,line['end']-fine[i]/16000)
                if hi-lo<max(.10,(line['end']-line['start'])*.55):continue
                cue=out/25-a/25
                subtitles.append(f"{len(subtitles)+1}\n{stamp(lo+cue)} --> {stamp(hi+cue)}\n{line['text']}\n")
        else:
            args+=['-f','lavfi','-i','anullsrc=r=48000:cl=stereo']
            source=f'[{i+1}:a]atrim=end_sample={length}'
            expected.append(np.zeros((b-a)*640))
        filters.append(source+f',volume={gains[i]},asetpts=PTS-STARTPTS,apad=whole_len={length},atrim=end_sample={length},afade=t=in:ns=240,afade=t=out:ss={length-240}:ns=240[a{i}]')
    extra=[]
    for c in timeline['clips']:
        for layer in c['shot'].get('layers',[]):
            if layer['lane']>=0:continue
            pos=c['timeline_in'];n=c['timeline_out']-pos
            p=layer['path'];a=layer['frame'];gain=layer['gain']
            if not Path(p).is_absolute() or not Path(p).is_file() or not 0<=gain<=1:raise ValueError('连接音轨无效')
            args+=['-protocol_whitelist','file','-i',p]
            idx=len(runs)+1+len(extra)
            filters.append(f'[{idx}:a:0]aresample=48000:async=1:first_pts=0,aformat=channel_layouts=stereo,atrim=start_sample={a*1920}:end_sample={(a+n)*1920},asetpts=PTS-STARTPTS,volume={gain},adelay={pos*1920}S:all=1[b{idx}]')
            extra.append((idx,p,a,n,pos,gain))
    label='primary' if extra else 'out'
    filters.append(''.join(f'[a{i}]' for i in range(len(runs)))+f'concat=n={len(runs)}:v=0:a=1[{label}]')
    if extra:filters.append('[primary]'+''.join(f'[b{e[0]}]' for e in extra)+f'amix=inputs={1+len(extra)}:duration=first:normalize=0[out]')
    movie=root/'roughcut.mp4'
    subprocess.run(args+['-filter_complex',';'.join(filters),'-map','0:v:0','-map','[out]','-c:v','copy','-c:a','aac','-b:a','192k','-movflags','+faststart',str(movie)],check=True)
    with av.open(str(movie)) as c:
        track=c.streams.audio[0]
        if abs(float(track.duration*track.time_base)-timeline['target_frames']/25)>.025:raise ValueError('原声与画面时长不符')
    audio=np.frombuffer(subprocess.check_output([ff,'-v','error','-i',str(movie),'-map','0:a:0','-ar','16000','-ac','1','-f','f32le','-']),'<f4')
    ref=np.concatenate(expected)
    for _,p,a,n,pos,gain in extra:
        x=samples(p)[a*640:(a+n)*640]
        if len(x)<n*640-640:raise ValueError('连接音轨过短')
        ref[pos*640:pos*640+len(x)]+=x*gain
    size=min(len(audio),len(ref))
    silent=all(g==0 or not r[0] for r,g in zip(runs,gains)) and all(e[-1]==0 for e in extra)
    similarity=1.0 if silent and np.max(np.abs(audio))<.0003 else float(np.corrcoef(ref[:size],audio[:size])[0,1])
    if not similarity>.90 or (not silent and np.max(np.abs(audio))<.0003): raise ValueError('原声校验失败，请检查音画同步')
    (root/'对白待校.srt').write_text('\n'.join(subtitles))
    save(root/'原声校验.json',dict(ranges=runs,intentionalMute=silent,connected=extra,remainder16k=fine,gains=gains,correlation=round(similarity,5),sample_rate=48000,frames=timeline['target_frames'],subtitle_count=len(subtitles)))
    if (root/'剧情与机位.json').exists():
        evidence=read(root/'剧情与机位.json')
        if evidence.get('inventory'):
            from episode import write_review
            write_review(root,evidence)
            from location_sound import report
            report(root,evidence)
    (root/'picture.mp4').unlink()

if __name__=='__main__':
    try:
        if sys.argv[1]=="repair319":
            sys.modules["drama"]=sys.modules[__name__]
            from takes319 import local
            local(Path(sys.argv[2]));sys.exit(0)
        if sys.argv[1] in ('versions','score'):
            sys.modules['drama']=sys.modules[__name__]
            root=Path(sys.argv[2])
            if sys.argv[1]=='score':
                from review32 import judge
                judge(root)
            else:
                from memory32 import prepare
                from versions import generate
                file=root/'成片二审/审片方案.json'
                p=read(file if file.exists() else root/'剧情与机位.json')
                mem=prepare(p,(root/'剧本.txt').read_text(),root)
                generate(root,p,mem)
            sys.exit(0)
        if sys.argv[1]=="watch":
            sys.modules['drama']=sys.modules[__name__]
            from watchback import watch,interpret
            from dialogue_repair import rescue
            root=Path(sys.argv[2]);p=read(root/'剧情与机位.json')
            watch(p,root/'首剪/roughcut.mp4',root/'成片二审')
            interpret(p,root/'首剪/roughcut.mp4',root/'成片二审')
            try:rescue(p,root/'对白修复试听')
            except Exception as e:print('对白试听未生成',e)
            sys.exit(0)
        if sys.argv[1]=="separate":
            from speaker import separate
            root=Path(sys.argv[2]);p=read(root/"剧情与机位.json")
            separate(p,root/"角色声轨");save(root/"分离方案.json",p);sys.exit(0)
        if sys.argv[1]=='plan':
            save(Path(sys.argv[3]),plan(read(sys.argv[2])))
        elif sys.argv[1]=='fcpxml':
            from fcpx import export
            export(read(sys.argv[2]),Path(sys.argv[3]))
        elif sys.argv[1]=='mux':mux(Path(sys.argv[2]))
        elif sys.argv[1]=='preview':
            from dialogue_preview import preview
            root=Path(sys.argv[2])
            preview(root/'roughcut.mp4',root/'对白降噪版.mp4')
            if (root/'剧本核对表.txt').exists():
                from dialogue_preview import enhanced_mix
                try:enhanced_mix(root/'roughcut.mp4',root/'人声增强版.mp4')
                except Exception as e:
                    (root/'增强版提示.txt').write_text('可选本机增强失败 '+str(e))
        else:raise ValueError('未知命令')
    except Exception as e:
        print('短剧剪辑失败 · '+str(e),flush=True)
        raise
