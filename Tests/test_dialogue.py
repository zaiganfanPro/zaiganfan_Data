import unittest,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import numpy as np
from dialogue import compare,search,windows
from dialogue_preview import focus

class DialogueTests(unittest.TestCase):
    def setUp(self):
        self.a=np.array([1.,0.])
        self.b=np.array([0.,1.])
        self.bank={'甲':[(1,self.a),(2,self.a),(3,self.a)],'现场口令':[(4,self.b),(5,self.b)]}
        self.face=dict(coverage=.9,score=.8)
    def test_support(self):
        v=compare(dict(visualRole='甲'),1,self.a,'甲',self.bank,self.face,'我们走吧')
        self.assertEqual(v['state'],'声纹与口型支持')
        self.assertEqual(v['referenceCount'],2)
    def test_same_take(self):
        v=compare(dict(visualRole='甲',sameRecording={2}),1,self.a,'甲',self.bank,self.face,'我们走吧')
        self.assertEqual(v['referenceCount'],1)
        self.assertEqual(v['weight'],0)
    def test_conflict(self):
        v=compare({},1,self.b,'甲',self.bank,dict(coverage=.92,score=.1),'我们走吧')
        self.assertLess(v['weight'],0)
        self.assertIn('疑似',v['state'])
        self.assertEqual(compare({},1,self.b,'甲',self.bank,{},'嗯')['weight'],0)
    def test_cue(self):
        self.assertLess(compare({},1,self.a,'甲',self.bank,self.face,'开机预备')['weight'],0)
        pool={1:dict(independent=[dict(start=0,end=2,text='开机预备'),dict(start=3,end=5,text='快回家')])}
        self.assertFalse(search(dict(text='开机预备'),pool,list))
        self.assertEqual(search(dict(text='快回家'),pool,list)[0]['start'],3)
    def test_audio(self):
        x=np.zeros(32000,dtype='f')
        self.assertFalse(list(windows(x)))
        self.assertFalse(focus(x,x).any())
        x[8000:21000]=np.random.default_rng(7).normal(0,.1,13000)
        self.assertTrue(list(windows(x)))
        mix=focus(x,x)
        self.assertEqual(len(x),len(mix))
        self.assertLessEqual(np.max(abs(mix)),1.)
