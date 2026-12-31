import unittest,sys
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import performance as p
import numpy as np

def faces(active):
    return [[[.2,.2,.3,.2,.02+(.24 if active and i%2 else 0),.4,.1,0,0,list(range(224))]] for i in range(30)]

class PerformanceTests(unittest.TestCase):
    def test_unknown_not_reader(self):
        self.assertEqual(p.lip_metrics([[]]*30,0,6)['state'],'不可见')
        self.assertEqual(p.lip_metrics(faces(False),0,6)['state'],'口型弱')
        self.assertEqual(p.lip_metrics(faces(True),0,6)['state'],'疑似在说话')
    def test_rerank(self):
        v=lambda a:dict(track=faces(a),visualRole='甲' if a else '乙',lines=[dict(start=0,end=6)],envelope=np.ones(96000))
        options=[(.8,0,0,0,'台词'),(.72,1,0,0,'台词')]
        hits=options[:1]
        with patch.object(p,'interference',return_value=0):
            audit=p.compare([dict(speaker='甲',text='台词')],hits,{0:v(False),1:v(True)},lambda *_:options)
        self.assertEqual(hits[0][1],1)
        self.assertTrue(audit[0]['candidates'][0]['possibleReader'])
    def test_silent_gap(self):
        self.assertFalse(p.recover_pair([dict(speaker='甲',text='问'),dict(speaker='乙',text='答')],[None,None],{},lambda *_:[]))
    def test_reaction(self):
        pool={0:dict(visualRole='乙',links=[(.95,1)],track=faces(False),lines=[],desc='近景',n=150)}
        self.assertIsNotNone(p.reaction(pool,'乙',set(),40))
        self.assertIsNone(p.reaction(pool,'甲',set(),40))
        pool[0]['track']=faces(True)
        self.assertIsNone(p.reaction(pool,'乙',set(),40))
    def test_same_face_link(self):
        self.assertAlmostEqual(float(p.signature(faces(True))@p.signature(faces(False))),1,places=4)
        self.assertIsNone(p.signature([[]]*30))
if __name__=='__main__':unittest.main()
