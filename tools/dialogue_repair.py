"""Non-generative, audition-only dialogue repair. No spectral samples are invented."""
from drama import *
import dialogue
from scipy import signal,ndimage
from scipy.io import wavfile

def restore(x):
    if len(x)<1024 or np.max(abs(x))<1e-6:return x.copy()
    filtered=signal.sosfiltfilt(signal.butter(3,[110,7350],fs=16000,btype='bandpass',output='sos'),x)
    _,_,bins=signal.stft(filtered,16000,nperseg=640,noverlap=480)
    mag=abs(bins)
    floor=np.percentile(mag,22,axis=1,keepdims=True)
    mask=np.clip(1-1.35*floor/(mag+1e-8),.15,1)
    y=signal.istft(bins*ndimage.gaussian_filter(mask,(1,1)),16000,nperseg=640,noverlap=480)[1][:len(x)]
    envelope=np.sqrt(np.maximum(0,ndimage.uniform_filter1d(y*y,3200)))
    y*=np.clip(.075/(envelope+.0003),.6,4)
    return (y*min(1,.94/(np.max(abs(y))+1e-7))).astype('f')

def rescue(plan,folder):
    from episode import sounds
    from difflib import SequenceMatcher
    folder=Path(folder);folder.mkdir(exist_ok=True,parents=True)
    roles=[(sc['id'],u) for sc in plan['scenes'] for u in sc['turns'] if u.get('status') in ('未匹配','口型补选待听')]
    rows=[]
    for scene,u in roles:
        for v in plan['inventory']:
            if not v.get('audible'):continue
            if 'asset' in u:
                if v['id']!=u['asset']:continue
                a,b=u['start'],u['end']
            elif scene in v['scenes']:a,b=0,len(samples(v['path']))/16000
            else:continue
            p=v['path'];x=samples(p)[round(a*16000):round(b*16000)]
            if len(x)<4800:continue
            y=restore(x)
            name=str(len(rows)+1)+'-'+Path(p).stem[:8]+'.wav'
            wavfile.write(folder/name,16000,(y*32767).astype('<i2'))
            tests=[]
            for rate in [1.,.92,1.08]:
                z=signal.resample_poly(y,100,round(100*rate))
                for length in (48000,80000):
                  for i in range(0,len(z)-7200,32000):
                    phrase=dialogue.decode(z[i:i+length])
                    span=SequenceMatcher(None,sounds(u['text']),sounds(phrase),autojunk=False).find_longest_match().size
                    tests.append(dict(rate=rate,window=length/16000,time=round(a+i*rate/16000,2),text=phrase,span=span))
            rows.append(dict(scene=scene,script=u['text'],file=name,start=a,tests=sorted(tests,key=lambda t:-t['span'])))
    save(folder/'核听结果.json',rows)
    return rows

if __name__=='__main__':
    root=Path(sys.argv[1]);rows=rescue(read(root/'剧情与机位.json'),root/'对白修复试听')
    for row in rows:print(row['file'],row['tests'][:1])
