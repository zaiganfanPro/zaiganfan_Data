"""Per-role local spectral masking network. Training and held-out windows are disjoint."""
import numpy as np
from scipy import signal,ndimage
from scipy.special import expit

def stft(y):
    return signal.stft(y,16000,nperseg=512,noverlap=352)[2].T

def bands(x):
    return np.sqrt((abs(x[:,:256]).reshape(-1,64,4)**2).mean(2))

def features(a):
    f=np.log(.01+a/(a.mean(1,keepdims=True)+1e-7))
    return np.hstack((f,ndimage.uniform_filter1d(f,7,axis=0,mode='nearest'))).astype('f')

def examples(positive,negative,rng,blocks):
    def draw(pool):
        y=pool[rng.integers(len(pool))]
        start=rng.integers(len(y)-24+1)
        a=y[start:start+24]
        return a/(np.sqrt(np.mean(abs(a)**2))+1e-7)
    a=np.vstack([draw(positive) for _ in range(blocks)])
    b=np.vstack([draw(negative)*rng.uniform(.4,1.7) for _ in range(blocks)])
    x=bands(a+b);target=bands(a);noise=bands(b)
    return features(x),target/(target+noise+1e-7),x,target

def forward(x,weights):
    w,b,v,c,u,d=weights
    h=np.tanh(x@w+b)
    g=np.tanh(h@v+c)
    return h,g,expit(g@u+d)

def train(positive,negative):
    rng=np.random.default_rng(330)
    def split(rows):
        a=[];b=[]
        for y in rows:
            k=int(len(y)*.75)
            if len(y)-k<4800:continue
            a.append(stft(y[:k]));b.append(stft(y[k:]))
        return a,b
    pos,testP=split(positive);neg,testN=split(negative)
    if not pos or not neg:return None
    x,y,_,_=examples(pos,neg,rng,180)
    z,_,mix,truth=examples(testP,testN,rng,45)
    weights=[]
    for a,b in [(128,96),(96,64),(64,64)]:
        weights.extend([rng.normal(0,a**-.5,(a,b)).astype('f'),np.zeros(b,'f')])
    m=[np.zeros_like(p) for p in weights];v=[p.copy() for p in m]
    for step in range(240):
        ix=rng.integers(len(x),size=96)
        h,g,hat=forward(x[ix],weights)
        du=(hat-y[ix])/len(ix)
        dg=(du@weights[4].T)*(1-g*g)
        dh=(dg@weights[2].T)*(1-h*h)
        grads=[x[ix].T@dh,dh.sum(0),h.T@dg,dg.sum(0),g.T@du,du.sum(0)]
        for i,grad in enumerate(grads):
            m[i]=.9*m[i]+.1*grad
            v[i]=.999*v[i]+.001*grad**2
            weights[i]-=.0015*m[i]/(np.sqrt(v[i])+1e-7)
    pred=forward(z,weights)[2]*mix
    # Compare against a constant attenuation baseline, not just the loud mixture.
    fixed=mix*(np.sum(mix*truth)/(np.sum(mix**2)+1e-9))
    improvement=float(10*np.log10((np.mean((fixed-truth)**2)+1e-9)/(np.mean((pred-truth)**2)+1e-9)))
    return weights,round(improvement,3)

def apply(x,den,weights):
    z=stft(x);d=stft(den)
    mask=forward(features(bands(d)),weights)[2]
    mask=ndimage.gaussian_filter(np.pad(mask.repeat(4,axis=1),((0,0),(0,1)),mode='edge'),(1.,1.4))
    speech=np.clip(abs(d)/(abs(z)+1e-8),0,1)
    out=z*(.2+.8*speech)*(.25+.75*mask)
    return signal.istft(out.T,16000,nperseg=512,noverlap=352)[1][:len(x)].astype('f')
