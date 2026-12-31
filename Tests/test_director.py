from pathlib import Path
import sys
import unittest
from unittest.mock import patch
from copy import deepcopy
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from story_director import review,performance
from line_rescue import scan

def pair():
    shot=dict(assetPath='/a',duration=2,sourceStart=0,role='1 · 男',audioPath='/raw',audioOffsetFrames=0)
    other=dict(shot,sourceStart=6,editSources=[dict(path='/b',video=True,frame=51)])
    return dict(shots=[shot,other],scenes=[dict(id='1',turns=[])],inventory=[],frames=100)

class Director(unittest.TestCase):
    @patch('performance.tracks',return_value=[])
    @patch('performance.lip_metrics',return_value=dict(coverage=.7,score=.4,width=.2))
    def test_fix_preserves_recording_and_is_idempotent(self,metrics,tracks):
        p=review(pair())
        self.assertEqual(p['shots'][1]['layers'][0]['frame'],51)
        self.assertEqual(p['shots'][1]['audioPath'],'/raw')
        self.assertEqual(p['shots'][1]['sourceStart'],6)
        copy=deepcopy(p)
        self.assertEqual(review(p),copy)
    def test_locked_shot(self):
        p=pair();p['shots'][1]['locked']=True
        self.assertNotIn('layers',review(p)['shots'][1])
    def test_uncertain_take(self):
        p=pair();p['shots'][1]['role']+=' · 待听'
        self.assertIn('待复听',review(p)['shots'][1]['reviewNote'])
        self.assertNotIn('layers',p['shots'][1])
    def test_no_face(self):
        self.assertEqual(performance(dict(lines=[dict(start=0,end=1)]),0,0,{},None),0)
    def test_no_source_for_missing_line(self):
        p=pair();p['scenes'][0]['turns']=[dict(status='未匹配',speaker='甲',text='快来')]
        self.assertEqual(scan(p)[0]['best'],[])
