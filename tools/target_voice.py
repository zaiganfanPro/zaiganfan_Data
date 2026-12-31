"""Offline WeSep extraction. Never fetch models or send audio from the editor."""
import sys,hashlib
from functools import lru_cache
import numpy as np
from scipy.signal import correlate
import dialogue

@lru_cache(None)
def runtime():
    base=dialogue.base/'WeSep'
    model=base/'model.onnx'
    if not model.exists():return
    if hashlib.sha256(model.read_bytes()).hexdigest()!='257d6c0c990fd833d2fa6b19a8e020c9f2ced38deb9bc087401b8a83a7600712':
        raise ValueError('WeSep 模型校验失败')
    sys.path.append(str(base/'lib'))
    import onnxruntime as ort
    opt=ort.SessionOptions();opt.intra_op_num_threads=4;opt.inter_op_num_threads=1
    return ort.InferenceSession(str(model),opt,providers=['CPUExecutionProvider'])

def extract(x,refs):
    if not refs or not 16000<=len(x)<=960000:return
    # Balance independent enrolments. The longest take must not crowd out the rest.
    keep=[x for x in refs if len(x)>=16000 and np.isfinite(x).all() and x.std()>.0002][:6]
    if not keep:return
    budget=128000//len(keep)
    ref=np.concatenate([x[:budget]/max(float(x[:budget].std()),.0002) for x in keep])
    if len(ref)<48000 or ref.std()<.0002:return
    rt=runtime()
    if rt is None:return
    def norm(z):return np.clip(z*.075/(z.std()+1e-7),-1,1).astype('f')[None,:]
    y=rt.run(['target'],dict(mixture=norm(x),reference=norm(ref)))[0].flatten()
    if len(y)!=len(x) or not np.isfinite(y).all() or y.std()<1e-6:return
    c=correlate(y,x,method='fft')
    i=int(np.argmax(abs(c)))
    if c[i]<0:y=-y
    corr=abs(c[i])/(np.linalg.norm(x)*np.linalg.norm(y)+1e-8)
    return y,int(i+1-len(x)),round(float(corr),4)

def retention(x,y):
    """Conservative speech dropout detector, independent of peak amplitude."""
    size=min(len(x),len(y))//1600
    if size<10:return 0.
    def rms(z):return np.std(z[:size*1600].reshape(size,1600),axis=1)
    a,b=rms(x),rms(y)
    active=a>max(.0003,float(np.percentile(a,80))*.15)
    if not active.any():return 0.
    ratio=b[active]/(a[active]+1e-8)
    return round(float(np.mean(ratio>max(1e-6,.15*np.median(ratio)))),4)

def safe_auto(role,own,lag,corr,post,opponent,target,rival,keep):
    return bool(not any(x in role for x in ('待听','待核',' / ')) and own>=2
                and lag==0 and corr>.42 and keep>=.94 and post is not None
                and post>.43 and post>opponent+.04 and post>=target-.07 and target>rival)
