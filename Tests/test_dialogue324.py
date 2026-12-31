import unittest
from unittest.mock import patch
import numpy as np
import dialogue324 as d

class Dialogue324(unittest.TestCase):
    def setUp(self):
        t=np.arange(64000)/16000
        self.x=(.12*np.sin(2*np.pi*225*t)*np.cos(t*12)).astype('f')
        self.y=(.1*np.sin(2*np.pi*730*t)*np.sin(t*11)).astype('f')

    def test_silence(self):
        x=np.zeros(16000)
        self.assertIs(d.repair(x,[],[],'')[0],x)
        self.assertIsNone(d.fit([x,x],[x,x]))

    def test_holdout(self):
        self.assertIsNone(d.fit([self.x],[self.y,self.y]))
        a,b,db=d.fit([self.x]*2,[self.y]*2)
        self.assertGreater(min(db),0)
        m=d.mask(d.spectrum(self.x+self.y),a,b)
        self.assertTrue(np.all((m>=0)&(m<=1)))

    @patch('scene_voice.residual_identity',return_value=None)
    @patch('target_voice.retention',return_value=1)
    def test_rollback(self,*_):
        good=dict(span=4,ratio=.8)
        bad=dict(span=1,ratio=.2)
        with patch.object(d,'wordscore',side_effect=[good,bad,bad]):
            v,info=d.repair(self.x,[],[],'测试对白')
            self.assertIs(v,self.x)
            self.assertFalse(info['applied'])
        with patch.object(d,'wordscore',side_effect=[good,bad,good]),patch.object(d,'fit',return_value=(None,None,[-.1,.7])):
            v,info=d.repair(self.x,[],[],'测试对白')
            self.assertFalse(info['supervised'])
            self.assertEqual(info['strength'],.45)
            self.assertEqual(info['attempts'][-1]['lag'],0)
            self.assertEqual(len(v),len(self.x))
