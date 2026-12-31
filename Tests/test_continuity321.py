import unittest
import numpy as np
from unittest.mock import patch
from scene_voice import adaptive321
from continuity321 import repair,distance
from versions import audio_signature

class Cuts321(unittest.TestCase):
    def test_opposite(self):
        x=np.array([2.,.2,.4,.5,.3,.5])
        y=x.copy();y[0]*=-1
        self.assertGreater(distance(x,y),distance(x,x)+.4)

    def test_voice_handles(self):
        x=np.random.default_rng(43).normal(0,.08,32320).astype('f')
        x+=np.sin(np.arange(len(x))*2*np.pi*96/16000)*.24
        a,report=adaptive321(x,x,[],[])
        self.assertTrue(report['applied'])
        self.assertGreater(report['rumble'],.65)
        self.assertEqual(report['lag'],0)
        self.assertEqual(len(a),len(x))
        self.assertTrue(np.isfinite(a).all())

    def test_anchors(self):
        s=dict(role='1 · 动作',sourceStart=1.,duration=2.,assetPath='a',audioPath='b')
        q=dict(s,assetPath='c',role='1 · 对白')
        for prop in (dict(locked=True),dict(soundIn=1),dict(audioPath='a'),dict(layers=[dict(lane=2,path='z',frame=5)])):
            base=[q,dict(s,**prop)]
            self.assertEqual(repair(base),(base,[]))

    @patch('continuity321.inspect',return_value=(500,True))
    @patch('continuity321.motion')
    def test_converges(self,m,_):
        m.side_effect=lambda p,i:np.array([(-2 if p=='b' and i==5 else 2),.1,.5,.5,.5,.5])
        s=dict(role='1 · 动作',sourceStart=1.,duration=2.,assetPath='b',audioPath='a')
        base=[dict(s,assetPath='a',role='1 · 对白'),s]
        out,rounds=repair(base)
        self.assertEqual(len(rounds),1)
        self.assertEqual(audio_signature(base),audio_signature(out))
        self.assertEqual(repair(out),(out,[]))
