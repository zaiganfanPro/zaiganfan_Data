import unittest,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from unittest.mock import patch
import numpy as np
import watchback
from dialogue_repair import restore

class M31(unittest.TestCase):
    def test_silent(self):
        x=np.zeros(16001,dtype='f')
        self.assertFalse(restore(x).any())
    def test_same_length_and_sync(self):
        rng=np.random.default_rng(1)
        x=rng.normal(0,.007,21007)
        x[3500]=1
        y=restore(x)
        self.assertTrue(np.isfinite(y).all())
        self.assertEqual(len(x),len(y))
        self.assertLessEqual(abs(y).max(),.941)
        self.assertEqual(abs(y).argmax(),3500)
    def test_only_known_visual_options(self):
        pool={k:dict(track=[],lines=[dict(start=0,end=2)],path=str(k)) for k in (3,7)}
        opts=[(.8,3,0,0,'a'),(.7,7,0,0,'b')]
        with patch('watchback.view',return_value=[np.zeros((240,240,3),dtype='uint8')]),patch('watchback.ask') as ask:
            for row in ('1',-1,0,3,99,True):
                ask.return_value={'row':row}
                self.assertEqual(watchback.rank(pool,dict(speaker='a',text='b'),opts,{}),{})
            ask.return_value={'row':2}
            self.assertEqual(watchback.rank(pool,dict(speaker='a',text='b'),opts,{})['choice'],7)
