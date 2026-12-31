import unittest
import numpy as np
from joint326 import align,band,phones,episode_review

class Test326(unittest.TestCase):
    def setUp(self):
        self.rng=np.random.default_rng(326)
        self.x=self.rng.normal(size=6*16000).astype('f')

    def test_offset(self):
        z=np.pad(-.4*self.x+self.rng.normal(size=len(self.x)),(673,250))
        q=align(band(self.x),band(z))
        self.assertEqual(q['sample'],673)
        self.assertLess(q['corr'],0)
        self.assertFalse(q['duplicate'])

    def test_duplicate(self):
        self.assertTrue(align(band(self.x),band(self.x*.3))['duplicate'])

    def test_reject(self):
        self.assertIsNone(align(band(self.x),band(self.rng.normal(size=len(self.x)))))
        self.assertIsNone(align(band(self.x),band(self.x[:-1])))
        self.assertIsNone(align(band(self.x),np.zeros_like(self.x)))

    def test_viseme(self):
        rows=[[.2,0,.2,0,.02 if i<10 else .12] for i in range(22)]
        self.assertTrue(phones(rows,[(9,14,'妈')])[0]['supported'])
        self.assertEqual(phones([None]*22,[(9,14,'妈')]),[])
        self.assertEqual(phones(rows,[(9,14,'你')]),[])

    def test_review(self):
        scene=dict(id='1',turns=[dict(text='走',status='未匹配')])
        r=episode_review(dict(scenes=[scene]),{'a':{'shots':[]}},{'a':dict(dialogue=[],continuity325={})},'a')
        self.assertEqual(r['missing'][0]['line'],'走')
