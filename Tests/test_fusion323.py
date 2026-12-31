import unittest
import numpy as np
from fusion323 import binding,fuse,suppress
class FusionTests(unittest.TestCase):
    def test_phase(self):
        rng=np.random.default_rng(21)
        amp=rng.uniform(.02,.2,75)
        rows=[[0,0,0,0,float(v)] for v in amp]
        voice=np.repeat(np.roll(amp,1),640)*np.tile([1,-1],75*320)
        self.assertEqual(binding(rows,voice)['lagFrames'],1)
        self.assertEqual(binding(rows,voice)['status'],'consistent')
    def test_invisible(self):
        self.assertEqual(binding([None]*25,np.ones(16000))['status'],'unknown')
    def test_conflict(self):
        m=dict(coverage=1,words=[],motion=.9)
        a=dict(status='consistent')
        for face,v,state in [('supported',{'A':.76,'B':.2},'joint'),('conflict',{'A':.8},'conflict'),('supported',{'A':.3,'B':.7},'conflict'),('uncertain',{},'unverified')]:
            self.assertEqual(fuse(face,{},m,a,'A',v)['state'],state)
    def test_no_proof(self):
        x=np.ones(16000)
        self.assertFalse(suppress(x,[x,x],[x])[1]['applied'])
