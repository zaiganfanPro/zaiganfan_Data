import unittest
import numpy as np
from scipy import signal
from director318 import wind_guard,pause,review_cut,remap_flags

class Director318(unittest.TestCase):
    def test_pause_handles(self):
        self.assertIsNone(pause(np.ones(32000),50,42,.5))
        x=np.ones(180*640)
        self.assertIsNone(pause(x,180,30,.5))
        x=np.random.default_rng(0).normal(size=len(x))
        x[88*640:100*640]*=.01
        self.assertTrue(88<=pause(x,180,30,.5)<100)

    def test_wind(self):
        x=np.random.default_rng(8).normal(0,.08,48001)
        y,meta=wind_guard(x,x)
        self.assertEqual(len(y),len(x))
        self.assertEqual(signal.correlate(x,y).argmax(),len(x)-1)
        self.assertTrue(np.isfinite(y).all())
        self.assertLess(y.std(),x.std())

    def test_flags(self):
        s=dict(assetPath='a',sourceStart=3,duration=2)
        p=dict(shots=[s],watchback=dict(scenes=[dict(shots=[0],vision=dict(weak=[0,1,2,None]))]))
        self.assertEqual(remap_flags(p,[dict(s,assetPath='b'),s])['scenes'][0]['shots'],[1])

    def test_lock(self):
        shot=dict(assetPath='a',duration=10,sourceStart=1,description='对白',role='s · A',locked=True)
        p=dict(inventory=[],scenes=[dict(id='s',turns=[dict(text='对白',speaker='A')])])
        result,report=review_cut(p,[shot],{})
        self.assertEqual(result,[shot])
        self.assertFalse(report['decisions'])
