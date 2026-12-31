import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import numpy as np
from performance import sync_score
from dialogue import refine

class FrameEvidence(unittest.TestCase):
    def test_lag(self):
        rng=np.random.default_rng(77)
        x=rng.uniform(0,.25,200)
        wave=rng.normal(size=(200,640))
        for lag,state in [(1,'同步支持'),(7,'偏移待核')]:
            y=wave*np.roll(x,lag)[:,None]
            self.assertEqual(sync_score(x,y.flatten())['state'],state)
        self.assertEqual(sync_score(x*0,y.flatten())['state'],'嘴部运动弱')
        self.assertEqual(sync_score(x*np.nan,y.flatten())['state'],'遮挡或画外')
    def test_reader(self):
        def apply(votes,state):
            return refine(dict(referenceCount=2,weight=0),votes,'甲',dict(state=state))['weight']
        self.assertLess(apply(['现场口令']*2,'嘴部运动弱'),0)
        self.assertEqual(apply(['现场口令'],'遮挡或画外'),0)
        self.assertGreater(apply(['甲']*2,'同步支持'),0)
    def test_quarantine(self):
        from dialogue import quarantine
        s=dict(description='回来吧',audioPath='take',sourceStart=1.,audioOffsetFrames=0,duration=3.)
        t=dict(asset=1,start=1.,end=4.,text='回来吧',voice=dict(weight=-.35,votes=['现场口令']*2,similarity={'现场口令':.66},sync={'state':'同步支持'}))
        p=dict(inventory=[dict(id=1,path='take')],shots=[s,dict(locked=True)],frames=125,scenes=[dict(turns=[t])])
        quarantine(p)
        self.assertEqual(len(p['shots']),2)
        t['voice']['sync']['state']='相关性不足'
        quarantine(p)
        self.assertEqual(p['frames'],50)
        self.assertEqual(p['readerReview'][0]['shot'],s)
