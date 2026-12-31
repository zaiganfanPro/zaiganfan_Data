import unittest,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from speaker import dictionary,estimate
import numpy as np
class SpeakerMask(unittest.TestCase):
    def test_mask(self):
        t=np.arange(48000)/16000
        a=(np.sin(t*2*np.pi*310)*(.55+.23*np.sin(20*t))).astype('f')
        b=(np.sin(t*2*np.pi*720)*(.51+.19*np.sin(31*t))).astype('f')
        x=a+b
        w,v=dictionary(a),dictionary(b)
        y=estimate(x,x,w,v)
        self.assertEqual(y.shape,x.shape)
        self.assertTrue(np.isfinite(y).all())
        self.assertGreater(abs(a@y)/abs(b@y),abs(a@x)/abs(b@x)*1.35)
        z=estimate(x,x,v,w)
        self.assertGreater(abs(b@z)/abs(a@z),1.25)
        self.assertFalse(estimate(x*0,x*0,w,v).any())
    def test_silent_reference(self):
        self.assertIsNone(dictionary(np.zeros(16000)))
