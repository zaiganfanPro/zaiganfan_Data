import unittest
from unittest.mock import patch
import numpy as np
import identity322 as m
import scene_voice
class Sequence(unittest.TestCase):
    def test_same_cast(self):
        a=np.eye(252)[0]
        with patch.object(m,'bank',return_value={'x':('甲',a,1),'y':('甲',a,2)}):
            first=m.archive({},{});second=m.archive({},first)
        self.assertEqual(second['episodes'],2)
        self.assertEqual(len(second['people']['甲']),2)
        self.assertEqual(len(first['people']['甲']),1)
        p={'previousCast':first,'scenes':[dict(turns=[dict(speaker='乙')])]}
        self.assertEqual(m.series_prior(p),{})
        p['scenes'][0]['turns'].append(dict(speaker='甲'))
        self.assertGreater(m.series_prior(p)['甲'][0],.999)
    def test_return(self):
        states=[dict(scene=i,flashback=i=='b',script={}) for i in 'abc']
        p=dict(scenes=[dict(id=i,turns=[]) for i in 'abc'])
        self.assertEqual(m.story_map(p,dict(states=states))[-1]['resume'],'a')
    def test_order(self):
        def face(x):
            return [x,.5,.2,.3,0,1,0,0,np.arange(224).tolist()]
        chains=m.link([[face(.1),face(.6)],[face(.61),face(.11)],[],[face(.12)]])
        self.assertEqual([len(c) for c in chains],[3,2])
    def test_invalid_reference(self):
        x=np.zeros(16000,'f')
        with patch('performance.isolate',return_value=x):
            out,info=scene_voice.recover322('p',0,x,x)
        self.assertFalse(info['applied'])
    def test_late_reference(self):
        x=np.random.default_rng(5).normal(0,.03,32000).astype('f')
        with patch('performance.isolate',return_value=np.roll(x,2500)):
            out,info=scene_voice.recover322('p',0,x,x)
        self.assertFalse(info['applied'])
