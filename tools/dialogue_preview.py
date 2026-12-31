"""Derive a noise-reduced reference copy. Keep the original production track untouched."""
import subprocess,sys
from pathlib import Path
import imageio_ffmpeg
import numpy as np
from scipy import signal,ndimage
ff=imageio_ffmpeg.get_ffmpeg_exe()

def reduce_noise(x):
    # Slow background estimate and soft gain floor retain consonants and room tone.
    y=signal.sosfilt(signal.butter(3,90,fs=48000,btype='highpass',output='sos'),x)
    _,_,z=signal.stft(y,fs=48000,nperseg=1920,noverlap=1440)
    power=ndimage.gaussian_filter(np.abs(z)**2,(1,1.1))
    floor=np.quantile(power,.22,axis=1,keepdims=True)
    ratio=power/(floor+1e-11)
    gain=.19+.81*(ratio/(ratio+5))**1.6
    gain=ndimage.gaussian_filter(gain,(1.4,1.5))
    _,result=signal.istft(z*gain,fs=48000,nperseg=1920,noverlap=1440)
    result=result[:len(x)]
    return (result*min(2,.94/(np.max(np.abs(result))+1e-8))).astype('<f4')

def preview(source,dest):
    raw=subprocess.check_output([ff,'-v','error','-nostdin','-i',str(source),'-vn','-ac','1','-ar','48000','-f','f32le','-'])
    x=np.frombuffer(raw,'<f4')
    # Crossfade adjacent noise estimates to avoid resetting the filter on an audible edge.
    hop=48000*30
    overlap=48000
    clean=np.empty_like(x)
    for i in range(0,len(x),hop):
        lo=max(0,i-overlap)
        hi=min(len(x),i+hop)
        block=reduce_noise(x[lo:hi])
        if lo<i:
            ramp=np.linspace(0,1,i-lo)
            clean[lo:i]=clean[lo:i]*(1-ramp)+block[:i-lo]*ramp
        clean[i:hi]=block[i-lo:]
    subprocess.run([ff,'-v','error','-n','-i',str(source),'-f','f32le','-ar','48000','-ac','1','-i','-','-map','0:v:0','-map','1:a:0','-c:v','copy','-c:a','aac','-b:a','160k','-movflags','+faststart',str(dest)],input=clean.tobytes(),check=True)

if __name__=='__main__':preview(Path(sys.argv[1]),Path(sys.argv[2]))

def enhanced_mix(source,dest):
    """Optional local speech isolation for monitoring. Original movie is immutable."""
    import sys
    model=Path.home()/'Library/Application Support/RenamePro/DramaModels/GTCRN'
    if not (model/'gtcrn.onnx').is_file() or not (model/'lib').is_dir():return False
    sys.path.append(str(model/'lib'))
    try:import sherpa_onnx as s
    except (ImportError,OSError):return False
    cfg=s.OfflineSpeechDenoiserConfig(model=s.OfflineSpeechDenoiserModelConfig(
        gtcrn=s.OfflineSpeechDenoiserGtcrnModelConfig(model=str(model/'gtcrn.onnx'))))
    den=s.OfflineSpeechDenoiser(cfg)
    raw=subprocess.check_output([ff,'-v','error','-nostdin','-i',str(source),'-vn','-ac','1','-ar','16000','-f','f32le','-'])
    x=np.frombuffer(raw,'<f4')
    result=np.zeros_like(x)
    for a in range(0,len(x),320000):
        lo=max(0,a-32000);hi=min(len(x),a+352000)
        window=x[lo:hi]
        clean=np.array(den.run(window,16000).samples)
        clean=np.pad(clean,(0,max(0,len(window)-len(clean))))[:len(window)]
        end=min(a+320000,len(x))
        result[a:end]=clean[a-lo:end-lo]
    y=np.zeros_like(x)
    for a in range(0,len(x),192000):
        lo=max(0,a-16000);hi=min(len(x),a+208000)
        block=focus(x[lo:hi],result[lo:hi])
        if a>0:
            ramp=np.linspace(0,1,a-lo)
            y[lo:a]=y[lo:a]*(1-ramp)+block[:a-lo]*ramp
        y[a:hi]=block[a-lo:]
    subprocess.run([ff,'-v','error','-n','-i',str(source),'-f','f32le','-ar','16000','-ac','1','-i','-','-map','0:v:0','-map','1:a:0','-c:v','copy','-ar','48000','-c:a','aac','-b:a','160k','-movflags','+faststart',str(dest)],input=y.tobytes(),check=True)
    return True

def focus(x,clean):
    """Keep timing/phase from the production mic. Blend tonal detail with the neural mask."""
    def band(w):
        return signal.sosfilt(signal.butter(3,[150,6500],fs=16000,btype='bandpass',output='sos'),w).astype('f')
    def level(w,n):
        return np.sqrt(np.maximum(ndimage.uniform_filter1d(w*w,n),0)+1e-10)
    raw=band(x)
    voice=band(clean)
    _,_,z=signal.stft(raw,fs=16000,nperseg=640,noverlap=480)
    power=ndimage.gaussian_filter(abs(z)**2,(.8,1.3))
    floor=np.quantile(power,.35,axis=1,keepdims=True)
    ratio=power/(floor+1e-11)
    # Attenuate broadband handling impacts without gating a whole word.
    impact=np.median(ratio[12:160],axis=0,keepdims=True)
    mask=(ratio/(ratio+3+1.6*impact))**1.25
    _,detail=signal.istft(z*mask,fs=16000,nperseg=640,noverlap=480)
    detail=detail[:len(x)].astype('f')
    def adjust(w,target,cap):
        gain=np.minimum(cap,target/(level(w,12480)+.00035))
        gain=np.minimum(ndimage.uniform_filter1d(gain,4000),target*2.2/(level(w,1200)+.0002))
        return w*gain
    return np.tanh(adjust(voice,.098,78)+adjust(detail,.023,22)+adjust(raw,.020,3.2)).astype('<f4')
