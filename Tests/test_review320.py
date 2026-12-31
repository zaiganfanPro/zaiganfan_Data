import unittest
from unittest.mock import patch
from review32 import diagnose
from versions import refine,audio_signature
import numpy as np
from director318 import wind_guard
class Review320(unittest.TestCase):
    s=dict(role="1 · A",description="台词",duration=2,audioPath="sync")
    def test_duration(self):
        scores={n:dict(total=i,因果=5,情绪=6) for i,n in enumerate("AB")}
        self.assertEqual("A",diagnose([self.s],dict(A=[self.s],B=[]),{n:dict(issues=[]) for n in scores},scores))
    def test_split(self):
        self.assertEqual(audio_signature([self.s]),audio_signature([dict(self.s,duration=1),dict(self.s,duration=1,sourceStart=1)]))
    def test_reject(self):
        def broken(plan,s):
            s[0]['audioPath']='bad'
            return dict(repairs=[dict(shot=1)])
        with patch('review317.review',broken):
            out,r=refine({},[self.s])
            self.assertEqual(out,[self.s])
            self.assertFalse(r['repairs'])
    def test_gust(self):
        t=np.arange(32000)/16000
        x=np.sin(2*np.pi*80*t)
        y=np.random.default_rng(7).normal(0,.1,len(t))
        a,d=wind_guard(x,y)
        self.assertEqual(len(a),len(x))
        self.assertGreater(d['burstFraction'],.8)
