from pathlib import Path
import av,json,sys,numpy as np
for directory in sys.argv[1:]:
    folder=Path(directory)
    timeline=json.loads((folder/'timeline.json').read_text())
    report=json.loads((folder/'原声校验.json').read_text())
    assert report['correlation']>.9
    n=timeline['target_frames']
    assert sum(x[2]-x[1] for x in report['ranges'])==n
    for clip in timeline['clips']:
        s=clip['shot']
        p,a,b,t=next(r for r in report['ranges'] if r[3]<=clip['timeline_in']<r[3]+r[2]-r[1])
        assert s['audioPath']==p and a+clip['timeline_in']-t==clip['source_in']+s['audioOffsetFrames']
    for f in folder.glob('*.mp4'):
        with av.open(str(f)) as c:
            v=c.streams.video[0]
            frames=[round(float(x.time)*25,4) for x in c.decode(video=0)]
            assert frames==list(range(n))
            assert (v.width,v.height)==(timeline['width'],timeline['height'])
        with av.open(str(f)) as c:
            a=c.streams.audio[0]
            assert abs(float(a.duration*a.time_base)-n/25)<.025
            assert a.rate==48000 and a.name=='aac'
            rms=np.array([np.std(x.to_ndarray()) for x in c.decode(audio=0)])
            assert rms.max()>.002
            print(folder.name,f.name,n,'帧',round(n/25,2),'秒',a.rate,'Hz',len(c.streams.subtitles),'字幕轨',len(rms),'音频帧')
