import unittest
from unittest.mock import patch
import numpy as np
import review317 as r

class Review317(unittest.TestCase):
    def test_invisible(self):
        self.assertFalse(r.motion([None]*10,[(2,8,'我')])['words'])
    def test_stationary(self):
        row=[.2,.2,.35,.3,.13]
        self.assertFalse(r.motion([row]*10,[(2,8,'我')])['words'][0]['active'])
    def test_visible(self):
        rows=[[.2,.2,.35,.3,i*.012] for i in range(10)]
        self.assertTrue(r.motion(rows,[(2,8,'我')])['words'][0]['active'])
        rows[4][0]=.55
        self.assertFalse(r.motion(rows,[(2,8,'我')])['words'])
    def test_empty_profile(self):
        self.assertEqual(r.profile(dict(scenes=[])),{})
    def test_audio_identity(self):
        x=np.ones(32000)
        y,meta=r.target_mask(x,[x],[x])
        self.assertFalse(meta['applied'])
        self.assertIs(x,y)
    def test_word_bounds(self):
        items=[dict(word=c,start=4+i*.2,end=4.2+i*.2,probability=.98) for i,c in enumerate('你说过命是我的')]
        with patch.object(r,'transcribe',return_value=[dict(words=items)]):
            self.assertEqual(r.words('file',4.2,10,'你说过命是我的'),[(0,5,'说'),(5,10,'过')])
            items[1]['probability']=.05
            self.assertFalse(r.words('file',4.2,10,'你说过命是我的'))
