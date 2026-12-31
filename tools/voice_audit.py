"""Offline alternate recognition pass. Never prompt ASR with script lines."""
from drama import *
from episode import sounds
import dialogue as dd
from difflib import SequenceMatcher
from scipy.signal import butter,sosfilt
def alternate(v):
    p=v['path'];k=key(p)
    dest=cache/(k+'-alternate313.json')
    if dest.exists():return read(dest)
    x=samples(p); y=dd.clean(p,k)
    raw=sosfilt(butter(3,[230,4200],fs=16000,btype='bandpass',output='sos'),x)
    # Boost quiet speech locally, keeping the independent denoised track for speaker matching.
    n=min(len(raw),len(y))//1600*1600
    def compress(x):
        a=x[:n].reshape(-1,1600)
        level=np.maximum(.00018,a.std(axis=1))
        return x[:n]/np.interp(np.arange(n),np.arange(len(level))*1600+800,level)**.72
    z=compress(raw)+.55*compress(y)
    out=[]
    for a in range(0,n,72000):
        b=min(n,a+120000)
        if b-a<8000 or raw[a:b].std()<.00006:continue
        text=dd.decode(z[a:b])
        if text:out.append(dict(start=a/16000,end=b/16000,text=text))
    save(dest,out);return out
if __name__=='__main__':
    import multiprocessing as mp
    root=Path(sys.argv[1]);plan=read(root/'剧情与机位.json')
    files=[v for v in plan['inventory'] if v['audible']]
    with mp.get_context('spawn').Pool(4) as pool:
        out={}
        for v,rows in zip(files,pool.imap(alternate,files)):
            out[str(v['id'])]=rows
            print(v['id'],len(rows),flush=True)
    save(root/'低声复听.json',out)

def short_windows(v):
    """Independent 2.4 s windows keep brief calls eligible for the short-line gate."""
    p=v['path'];k=key(p);dest=cache/(k+'-short313.json')
    if dest.exists():return read(dest)
    x=dd.clean(p,k);raw=samples(p)
    rows=[]
    for a in range(0,min(len(x),len(raw)),19200):
        b=min(len(x),len(raw),a+38400)
        if b-a<6400:continue
        y=x[a:b];z=raw[a:b]
        if z.std()<.00008:continue
        text=dd.decode(y/(y.std()+.0001)+.42*z/(z.std()+.0001))
        if text:rows.append(dict(start=a/16000,end=b/16000,text=text))
    save(dest,rows);return rows
