"""Export a magnetic FCP timeline with an independent connected production soundtrack."""
from pathlib import Path
from fractions import Fraction
from xml.etree import ElementTree as ET
import math, json, sys, av, os, tempfile

def time(n,d=25):
    value=Fraction(n,d)
    return str(value)+'s'

def segments(timeline):
    runs=[]
    cursor=0
    for c in timeline['clips']:
        s=c['shot'];p=s.get('audioPath')
        shift=s.get('soundIn',0);tail=s.get('soundOut',0)
        start=c['timeline_in']+shift;end=c['timeline_out']+tail
        if start!=cursor or end<=start:raise ValueError('音轨切点不连续')
        cursor=end
        pos=(c['source_in']+s.get('audioOffsetFrames',0)+shift)*640+s.get('audioRemainder16k',0)
        gain=s.get('productionGain',1)
        if not p:continue
        if pos<0:raise ValueError('原声入点越界')
        if runs and runs[-1][0]==p and runs[-1][2]==start and runs[-1][4]==gain and runs[-1][3]+(start-runs[-1][1])*640==pos:
            runs[-1][2]=end
        else:runs.append([p,start,end,pos,gain])
    if cursor!=timeline['target_frames']:raise ValueError('音画时长不符')
    return runs

def export(timeline,out,library=None,title=None):
    root=ET.Element('fcpxml',version='1.14')
    add=ET.SubElement
    opts=add(root,'import-options')
    add(opts,'option',key='copy assets',value='0')
    resources=add(root,'resources')
    formats={};assets={}
    def fmt(w,h,rate):
        ident=(w,h,str(rate))
        if ident not in formats:
            fid='f'+str(len(formats)+1)
            add(resources,'format',id=fid,width=str(w),height=str(h),frameDuration=time(rate.denominator,rate.numerator),colorSpace='1-1-1 (Rec. 709)')
            formats[ident]=fid
        return formats[ident]
    width,height=timeline['width'],timeline['height']
    projectFmt=fmt(width,height,Fraction(25))
    def asset(p):
        if p in assets:return assets[p]
        url=Path(p)
        if not url.is_absolute() or not url.is_file():raise ValueError('原片不可用 '+p)
        aid='r'+str(len(assets)+1)
        with av.open(p) as src:
            vs=src.streams.video;aud=src.streams.audio
            attr=dict(id=aid,name=url.name,start='0s',hasAudio=str(int(bool(aud))),hasVideo=str(int(bool(vs))))
            w=h=0
            if vs:
                v=vs[0];rate=v.average_rate or Fraction(25)
                w,h=v.width,v.height
                if abs(getattr(next(src.decode(v)),'rotation',0))==90:w,h=h,w
                attr.update(format=fmt(w,h,rate),videoSources='1')
                duration=Fraction(v.duration)*v.time_base if v.duration else Fraction(src.duration,1000000)
            else:duration=Fraction(src.duration,1000000)
            if aud:attr.update(audioChannels=str(aud[0].channels),audioSources='1',audioRate=str(aud[0].rate))
            attr['duration']=time(duration,1)  # AV stream duration is already in seconds.
        node=add(resources,'asset',attr)
        add(node,'media-rep',kind='original-media',src=url.as_uri())
        assets[p]=(aid,w,h,duration)
        return assets[p]
    name=title or out.stem
    parent=add(root,'library',location=Path(library).resolve().as_uri()) if library else root
    event=add(parent,'event',name=name)
    project=add(event,'project',name=name)
    seq=add(project,'sequence',format=projectFmt,duration=time(timeline['target_frames']),tcStart='0s',tcFormat='NDF',audioLayout='stereo',audioRate='48k')
    spine=add(seq,'spine')
    parents=[]
    for i,c in enumerate(timeline['clips']):
        s=c['shot'];path=s['assetPath'];aid,w,h,dur=asset(path)
        if not w or Fraction(c['source_out'],25)>dur+Fraction(1,25):raise ValueError('视频不支持或越界 '+path)
        angle=s.get('rotationDegrees',90 if '竖屏' in Path(path).name and w>h else 0)
        if angle%180:w,h=h,w
        scale=max(width/w,height/h)
        label=f"{i+1:02}  "+(s.get('role') or Path(path).stem)
        v=add(spine,'video',ref=aid,name=label,offset=time(c['timeline_in']),start=time(c['source_in']),duration=time(c['timeline_out']-c['timeline_in']))
        if s.get('description'):add(v,'note').text=s['description']
        add(v,'adjust-conform',type='none')
        add(v,'adjust-transform',rotation=str(-angle),scale=f'{scale:.9g} {scale:.9g}')
        for layer in s.get('layers',[]):
            lane=layer['lane'];lp=layer['path']
            lid,lw,lh,ld=asset(lp)
            length=c['timeline_out']-c['timeline_in']
            if Fraction(layer['frame']+length,25)>ld+Fraction(1,25):raise ValueError('连接素材越界')
            child=add(v,'video' if lane>0 else 'audio',ref=lid,name=Path(lp).stem,lane=str(lane-1 if lane>0 else lane),offset=time(c['source_in']),start=time(layer['frame']),duration=time(length))
            if lane>0:
                rot=90 if '竖屏' in Path(lp).name and lw>lh else 0
                if rot:lw,lh=lh,lw
                ratio=min(width/lw,height/lh)*layer.get('scale',.34 if lane>2 else 1)
                x=layer.get('x',.78 if lane>2 else .5);y=layer.get('y',.22 if lane>2 else .5)
                add(child,'adjust-conform',type='none')
                tr=add(child,'adjust-transform',position=f'{(x-.5)*100*width/height:.9g} {(.5-y)*100:.9g}',rotation=str(-rot),scale=f'{ratio:.9g} {ratio:.9g}')
                points=layer.get('points') or []
                if points:
                    if any(a['frame']>=b['frame'] for a,b in zip(points,points[1:])):raise ValueError('关键帧顺序错误')
                    for label in ('position','scale'):
                        anim=add(add(tr,'param',name=label),'keyframeAnimation')
                        for key in points:
                            a=(key['x']-.5)*100*width/height;b=(.5-key['y'])*100
                            scale=min(width/lw,height/lh)*key['scale']
                            value=f'{a:.9g} {b:.9g}' if label=='position' else f'{scale:.9g} {scale:.9g}'
                            add(anim,'keyframe',time=time(key['frame']),value=value,curve='linear',interp='linear')
            else:add(child,'adjust-volume',amount=f"{20*math.log10(max(layer['gain'],1e-5)):.4f}dB")
        parents.append((c,v))
    for p,start,end,pos,gain in segments(timeline):
        aid,w,h,dur=asset(p)
        if Fraction(pos+(end-start)*640,16000)>dur+Fraction(1,25):raise ValueError('录音不足 '+p)
        c,parent=next((c,n) for c,n in parents if c['timeline_in']<=start<c['timeline_out'])
        a=add(parent,'audio',ref=aid,name='原声 · '+Path(p).stem,lane='-1',offset=time(c['source_in']+start-c['timeline_in']),start=time(pos,16000),duration=time(end-start),role='dialogue')
        if gain!=1:add(a,'adjust-volume',amount=f'{20*math.log10(max(gain,1e-5)):.4f}dB')
    ET.indent(root)
    data=b'<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE fcpxml>\n'+ET.tostring(root,encoding='utf-8')
    ET.fromstring(data)
    with tempfile.NamedTemporaryFile(dir=out.parent,delete=False) as tmp:tmp.write(data)
    os.replace(tmp.name,out)
    print(len(assets),'条源文件',len(parents),'个主线镜头',len(segments(timeline)),'段同期声',flush=True)
if __name__=='__main__':
    export(json.loads(Path(sys.argv[1]).read_text()),Path(sys.argv[2]),*sys.argv[3:])
