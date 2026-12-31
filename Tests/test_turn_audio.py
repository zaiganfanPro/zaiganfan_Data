import unittest,numpy as np
from unittest.mock import patch
import target_voice as tv
from performance import tracked_mouth
from turn_repair import sound_angle

class TurnAudio(unittest.TestCase):
    def test_separation_gate(self):
        def ok(role='甲',count=2,lag=0,keep=1):
            return tv.safe_auto(role,count,lag,.8,.69,.34,.66,.37,keep)
        self.assertTrue(ok())
        for q in [ok('甲 / 乙'),ok('待核'),ok(count=1),ok(lag=1),ok(keep=.8)]:self.assertFalse(q)
        x=np.random.default_rng(9).normal(size=32000)
        y=x.copy();y[:8000]=0
        self.assertLess(tv.retention(x,y),.9)
    def test_lip_gap(self):
        a=[.2,.2,.2,.2,.4,.3,0,0];b=[.7,.2,.2,.2,.1,.3,0,0]
        m=tracked_mouth([[a]]+[[]]*7+[[b],[b,a]],10)
        self.assertTrue(np.isnan(m[8]));self.assertEqual(m[9],.4)
    def test_angle(self):
        x=np.random.default_rng(2).normal(size=160000).astype('f')*.02
        with patch('turn_repair.samples',side_effect=[x,np.roll(x,819)]):
            self.assertEqual(sound_angle('a','b',25,150)['offset'],819)
