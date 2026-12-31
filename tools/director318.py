"""Local performance and timing decisions. Keep edits reversible."""
from drama import *
from scipy import signal,ndimage
from copy import deepcopy
import dialogue
from difflib import SequenceMatcher

def wind_guard(x,y):
    # Attenuate sustained low frequencies and soften noise pumping between words.
    if len(y)<16000 or len(x)!=len(y):return y,{}
    f,_,z=signal.stft(y,16000,nperseg=800,noverlap=640)
    e=abs(z)**2
    low=e[f<220].sum(0)
    voice=e[(f>=260)&(f<4200)].sum(0)
    bed=ndimage.percentile_filter(voice,28,161)
    speech=ndimage.gaussian_filter1d(np.clip((voice/(bed+1e-10)-1)/3,0,1),4)
    gust=ndimage.gaussian_filter1d(low/(voice+low+1e-10),6)
    gain=(.67+.33*speech)*(1-np.exp(-(f[:,None]/195)**2)*(.52+.43*gust))
    # Reduce narrow persistent fan bands only while speech energy is low.
    floor=np.percentile(e,22,axis=1)
    bed=ndimage.median_filter(floor,size=13)
    tone=ndimage.gaussian_filter1d(np.clip((floor/(bed+1e-11)-1.8)/6,0,1),.85)
    tone[(f<65)|(f>3600)]=0
    gain*=1-.46*tone[:,None]*(1-.8*speech)
    # Estimate moving rumble from the input before target extraction.
    raw=abs(signal.stft(x,16000,nperseg=800,noverlap=640)[2])**2
    ratio=raw[f<145].sum(0)/(raw[f<1800].sum(0)+1e-10)
    burst=ndimage.gaussian_filter1d(np.clip((ratio-.32)*2,0,1),8)
    gain*=1-.32*burst*(1-.87*speech)*np.exp(-(f[:,None]/335)**2)
    a=signal.istft(z*gain,16000,nperseg=800,noverlap=640)[1][:len(y)].astype('f')
    if not np.isfinite(a).all() or a.std()<.5*y.std():return y,{}
    return a,dict(burstFraction=float((burst>.5).mean()),tonalBins=int((tone>.12).sum()),gust=round(float(gust.mean()),3),floor=round(float(np.median(gain[f>300])),3))

def pause(x,n,span,weight):
    if len(x)!=n*640 or n<span+50:return None
    level=ndimage.gaussian_filter1d(x.reshape(n,640).std(1),2.)
    if not np.isfinite(level).all() or np.ptp(level)<.001:return None
    level=level/(np.percentile(level,90)+1e-6)
    # Leave the beginning and final expression on the speaker.
    points=np.arange(25,n-span-24)
    score=level[points]+.35*level[points+span]+1.1*abs(points/n-(.43+.1*weight))
    return int(points[score.argmin()])

def actor_window(path,start,end,length,occupied):
    from performance import tracks,lip_metrics
    tr=tracks(path);best=None
    for f in range(max(0,start),min(end,len(tr)*5)-length+1,5):
        if any(min(f+length,b)>max(f,a) for a,b in occupied):continue
        m=lip_metrics(tr,f/25,(f+length)/25)
        if m['coverage']<.85 or m['score']>.38 or m.get('width',0)<.11:continue
        faces=[row[0] for row in tr[round(f/5):round((f+length)/5)] if row]
        if not faces or np.ptp([z[0]+z[2]/2 for z in faces])>.09:continue
        change=np.ptp([z[7] for z in faces])
        if change>.42:continue
        merit=.33*m['coverage']+.45*min(1,m['width']/.3)+.22*min(1,float(change)/.12)-.35*m['score']
        # Discount discontinuous tracks, abrupt scale jumps and head reversals.
        if len(faces)>=3:
            centers=np.asarray([[z[0]+z[2]/2,z[1]+z[3]/2] for z in faces])
            steps=np.linalg.norm(np.diff(centers,axis=0),axis=1)
            size=np.array([max(.001,z[2]) for z in faces])
            if steps.max()>.085 or size.max()/size.min()>1.45:continue
            jerk=np.linalg.norm(np.diff(centers,n=2,axis=0),axis=1).mean()
            reversal=np.abs(np.diff([z[7] for z in faces])).sum()-change
            merit-=min(.28,float(jerk*3+reversal*.2+size.std()*.65))
        if not best or merit>best[0]:best=(merit,f,m)
    return best

def review_cut(plan,shots,vision):
    from versions import part,frames,cover
    from collections import defaultdict
    bypath={v['path']:v for v in plan['inventory']}
    scenes={sc['id']:sc for sc in plan['scenes']}
    weak=set()
    for panel in vision.get('scenes',[]):
        ids=panel.get('shots',[]);marks=panel.get('vision',{}).get('weak',[])
        if isinstance(marks,list):
            for j in marks:
                if type(j)==int and 1<=j<=len(ids):weak.add(ids[j-1])
    occupied=defaultdict(list)
    def display(s):
        l=(s.get('layers') or [{}])[0]
        return l.get('path',s['assetPath']),l.get('frame',round(s['sourceStart']*25))
    for s in shots:
        p,f=display(s);occupied[p].append((f,f+frames(s)))
    result=[];decisions=[];cursor=0;last=-300
    for i,src in enumerate(shots):
        s=deepcopy(src);n=frames(s);parts=s['role'].split(' · ');sid=parts[0]
        sc=scenes.get(sid,{});turns=sc.get('turns',[]);direction=sc.get('direction',{})
        line=next((j for j,t in enumerate(turns) if s['description'].startswith(t['text'])),None)
        protected=any(s.get(k) for k in ('locked','soundIn','soundOut','layers'))
        chunk=[s];reason=None
        if line is not None and len(parts)==2 and not protected and n>=180 and cursor-last>125 and s.get('audioPath'):
            u=turns[line];actor=parts[1]
            speed=u.get('dramatic',{}).get('pace')
            intensity=s.get('intensity',.5)
            length=round((1.12 if speed=='紧凑' else 1.68 if speed=='留白' else 1.44)*25)
            a=round(s['sourceStart']*25)+(s.get('audioOffsetFrames') or 0)
            pos=a*640+(s.get('audioRemainder16k') or 0)
            entry=pause(samples(s['audioPath'])[pos:pos+640*n],n,length,intensity)
            opts=[]
            if entry and (i in weak or n>=210) and u['speaker']==actor:
                for j in (line+1,line-1):
                    if not 0<=j<len(turns):continue
                    other=turns[j];role=other['speaker']
                    if actor==role or 'asset' not in other or 'start' not in other or '待听' in other['status']:continue
                    v=next((v for v in bypath.values() if v['id']==other['asset']),None)
                    if not v or v['visualRole']!=role or v['path']==s['assetPath']:continue
                    # Only silent cutaways immediately before/after the listener's performance.
                    lo=round(25*other['start']);hi=round(25*other['end'])
                    from episode import sounds
                    ranges=[(lo-300,lo-3,0.)] if j>line else [(hi+3,hi+250,0.)]
                    # Match an off-camera cue to this turn before selecting the listener.
                    for z in v.get('secondPass',[]):
                        a,b=round(z['start']*25),round(z['end']*25)
                        if not (lo-625<=a<b<lo if j>line else hi<a<b<=hi+625):continue
                        span=SequenceMatcher(None,sounds(u['text']),sounds(z['text']),autojunk=False).find_longest_match().size
                        if span>=3:ranges.append((a,b,.24))
                    for start,end,bonus in ranges:
                        opt=actor_window(v['path'],start,end,length,occupied[v['path']])
                        if not opt:continue
                        merit,f,m=opt
                        if f+length>inspect(v['path'])[0]:continue
                        if any(dialogue.cue.search(z["text"]) and min(z['end'],(f+length)/25)-max(z['start'],f/25)>.22 for z in v.get('secondPass',[])):continue
                        opts.append((merit+.05*(j>line)+bonus,v['path'],f,role))
            if opts:
                merit,p,f,role=max(opts)
                cut=part(s,entry,entry+length);cover(cut,p,f)
                cut['role']=sid+' · '+role+' · 反应'
                cut['reviewNote']='对白停顿处切入听者，原声连续'
                chunk=[part(s,0,entry),cut,part(s,entry+length,n)]
                occupied[p].append((f,f+length));last=cursor+entry
                reason=dict(kind='听者反应',at=last/25,length=length/25,actor=role,source=Path(p).name,frame=f,score=round(merit,3))
        if not reason and not protected and len(parts)==2 and line is not None and 0<i<len(shots)-1:
            left,right=display(shots[i-1]),display(shots[i+1])
            p,f=display(s)
            if left[0]==p==right[0] and abs(left[1]+frames(shots[i-1])-f)<=1 and abs(f+n-right[1])<=1 and n>=58:
                from performance import tracks,lip_metrics
                old=lip_metrics(tracks(p),f/25,(f+n)/25)
                choices=[]
                for o in s.get('editSources',[]):
                    path=o['path']
                    if not o.get('video') or path==p or path not in bypath:continue
                    link=match(samples(p),samples(path)) if bypath[path]['audible'] and bypath[p]['audible'] else None
                    if not link or abs(link['offset']*25+f-o['frame'])>2:continue
                    m=lip_metrics(tracks(path),o['frame']/25,(o['frame']+n)/25)
                    if m['coverage']<.8 or m.get('width',0)<.1:continue
                    if old['score']>.5 and m['score']<old['score']-.15:continue
                    choices.append((abs(old.get('width',0)-m['width']),path,o['frame']))
                if choices:
                    diff,path,start=max(choices)
                    if diff>.045:
                        cover(s,path,start)
                        reason=dict(kind='连续同景换同步机位',at=cursor/25,source=Path(path).name,frame=start)
        if reason:decisions.append(dict(input=i+1,visualFlag=i in weak,**reason))
        result.extend(chunk);cursor+=n
    if sum(frames(s) for s in result)!=cursor:raise ValueError('返修时长变化')
    return result,dict(decisions=decisions,visualFlags=[i+1 for i in sorted(weak)])

def remap_flags(plan,edited):
    # Translate source ranges when insert shots have changed numbering.
    flags=[]
    for panel in (plan.get('watchback') or {}).get('scenes',[]):
        weak=panel.get('vision',{}).get('weak',[])
        if not isinstance(weak,list):continue
        for j in weak:
            if type(j)!=int or not 1<=j<=len(panel['shots']):continue
            old=plan['shots'][panel['shots'][j-1]]
            for k,new in enumerate(edited):
                if new['assetPath']!=old['assetPath']:continue
                a=old['sourceStart'];b=new['sourceStart']
                if min(a+old['duration'],b+new['duration'])>max(a,b)+.1:flags.append(k)
    ids=sorted(set(flags))
    return dict(scenes=[dict(shots=ids,vision=dict(weak=list(range(1,len(ids)+1))))])

def verify_windows(mix,anchors):
    from scene_voice import residual_identity
    profiles=[]
    for q in anchors:
        audio=samples(q['path'])[round(q['start']*16000):round(q['end']*16000)]
        vector=residual_identity(audio)
        if vector is not None:profiles.append((q['group'],vector))
    out=[]
    starts=list(range(0,len(mix)-63999,32000))
    if starts and len(mix)-64000>starts[-1]:
        if len(starts)>1 and len(mix)-64000-starts[-1]<16000:starts.pop()
        starts.append(len(mix)-64000)
    for start in starts:
        u=residual_identity(mix[start:start+64000])
        if u is None:continue
        pos=[float(u@z) for k,z in profiles if k=='speech']
        neg=[float(u@z) for k,z in profiles if k=='reader']
        if len(pos)<2 or not neg:continue
        diff=sorted(pos)[-2]-max(neg)
        out.append(dict(start=start/16000,margin=round(diff,3),risk=bool(diff<-.18 and max(neg)>.42),
                        reliable=bool(sorted(pos)[-2]>.3 and diff>.15)))
    return out
