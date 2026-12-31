"""Run with python3 Tests/cut.py path/to/timeline.json path/to/still.jpg"""
import json,sys,tempfile,subprocess,uuid
from pathlib import Path
app=Path(__file__).resolve().parents[1]/'build/RenamePro.app/Contents/MacOS/RenamePro'
plan=json.loads(Path(sys.argv[1]).read_text())
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    src=root/'input.json'
    out=root/'output'
    def run(payload,ok=False):
        src.write_text(json.dumps(payload))
        result=subprocess.run([app,'--cut',src,out],capture_output=True,text=True,timeout=120)
        print(result.stdout.strip())
        assert result.returncode == int(not ok),result
        assert not list(root.glob('.cut-*'))
    plan['clips'][0]['timeline_out']+=1
    run(plan)
    shots=[x['shot'] for x in plan['clips'][:2]]
    for s in shots: s.update(duration=0.4,sourceStart=0.2)
    run([shots[0],shots[0]])
    run([dict(shots[0],sourceStart=86400)])
    run([dict(shots[0],assetPath=str(root/'missing.mp4'))])
    assert not out.exists()
    shots.append(dict(shots[0],id=str(uuid.uuid4()),assetKind='image',assetName=Path(sys.argv[2]).name,assetPath=str(Path(sys.argv[2]).resolve()),sourceStart=0))
    run(shots,True)
    previous=(out/'roughcut.mp4').read_bytes()
    timeline=json.loads((out/'timeline.json').read_text())
    assert timeline['target_frames']==30 and timeline['width']==1920
    run(timeline)
    assert previous==(out/'roughcut.mp4').read_bytes()
    print('PASS · 篡改时间线、重复 ID、源越界、文件缺失、横屏视频图片混剪、旧成片保护')
