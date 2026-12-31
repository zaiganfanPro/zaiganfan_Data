import unittest
from unittest.mock import patch
import numpy as np
from scipy import signal
import scene_voice as sv

class TestScene(unittest.TestCase):
    def test_sync(self):
        x=np.random.default_rng(3).normal(0,.05,48003).astype('f')
        for mic in [None,x,x[:-1]]:
            y=sv.filter_wind(x,mic)
            self.assertEqual(len(x),len(y))
            self.assertTrue(np.isfinite(y).all())
            self.assertEqual(signal.correlate(x,y).argmax(),len(x)-1)
        self.assertFalse(sv.filter_wind(x*0,x*0).any())

    def test_take(self):
        anchor=dict(path='p',start=0,end=3,token='a',take=1,group='speech')
        with patch.object(sv,'key',return_value='a'),patch.object(sv,'samples',return_value=np.ones(48000)),patch.object(sv,'residual_identity',return_value=np.array([1.])):
            result=sv.verify_candidate(None,'role',{'provisional':{'role':[anchor,anchor]}},{'p':1},set())
            self.assertEqual(result['speech'],[1.])
            self.assertEqual(result['state'],'unverified')

    def test_no_bank(self):
        plan={}
        self.assertIs(sv.resolve(plan),plan)
