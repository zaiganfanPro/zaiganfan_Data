"""Rebuild a reviewed dialogue turn from its own take. No generated speech."""
from drama import *
from location_sound import strip,waveform
from copy import deepcopy
import uuid
from scipy.signal import correlate

def sound_angle(path,other,first,count):
    master=samples(path);alt=samples(other)
    sync=match(master,alt)
    if not sync or sync['blocks']<3:return
    a=first*640;end=a+count*640
    estimate=int(round(sync['offset']*16000))
    if a+estimate<128 or end+estimate+128>len(alt):return
    votes=[]
    for t in range(a,end-15999,16000):
        x=master[t:t+16000];y=alt[t+estimate-128:t+estimate+16128]
        c=correlate(y,x,mode='valid',method='fft');j=int(np.argmax(abs(c)))
        score=float(abs(c[j])/(np.linalg.norm(x)*np.linalg.norm(y[j:j+16000])+1e-9))
        if score>.17:votes.append(estimate+j-128)
    if len(votes)<3 or np.ptp(votes)>90:return
    offset=int(np.median(votes));lo=a+offset
    return dict(path=other,sample=lo,offset=offset,votes=votes,
                clipping=float(np.mean(abs(alt[lo:lo+count*640])>.998)))

def turn(template,role,line,path,start,end,angles=()):
    a=round(start*25);n=round(end*25)-a
    if n<=0 or a<0 or a+n>inspect(path)[0]:raise ValueError('对白范围越界')
    x=samples(path)[a*640:(a+n)*640]
    if len(x)!=n*640:raise ValueError('同期声不足')
    sources=[dict(path=path,sample=a*640,offset=0,clipping=float(np.mean(abs(x)>.998)))]
    for alt in angles:
        link=sound_angle(path,alt,a,n)
        if link:sources.append(link)
    best=min(sources,key=lambda s:s['clipping'])
    if best['clipping']+.001>=sources[0]['clipping']:best=sources[0]
    s={k:deepcopy(template[k]) for k in ('assetKind','category','source','bankFile','shotSize') if k in template}
    offset,rem=divmod(best['offset'],640)
    y=samples(best['path'])[best['sample']:best['sample']+640*n]
    gain=min(1.,.84/(max(abs(y))+1e-6),.125/(np.percentile(y.reshape(n,640).std(1),90)+.0001))
    s.update(id=str(uuid.uuid4()),role=role,description=line,assetName=Path(path).name,assetPath=path,sourceStart=a/25,
             audioPath=best['path'],audioOffsetFrames=offset,audioRemainder16k=rem,productionGain=round(float(gain),6),
             duration=n/25,cameraMovement='同步',narration='',editSources=[])
    for src in sources:
        pos=src['sample'];f=round(pos/640);p=src['path']
        o=dict(path=p,frame=f,sample=pos,track=True,video=f>=0 and f+n<=inspect(p)[0],
               levels=waveform(samples(p)[pos:pos+640*n]*s['productionGain'],n))
        if o['video']:o['thumbnail']=strip(p,f,n)
        s['editSources'].append(o)
    return s,dict(role=role,source=path,start=a/25,end=(a+n)/25,selected=best,options=sources)
