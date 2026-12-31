import unittest
from dialogue import refine
from versions import action_handles

class EditSoundTests(unittest.TestCase):
    def test_linked(self):
        x=[dict(role='1 · 动作',sourceStart=i*2,duration=2,audioPath='s') for i in range(3)]
        self.assertEqual([action_handles(x,i) for i in range(3)],[(5,50),(0,50),(0,45)])
        x[0]['locked']=True
        x[2]['role']='1 · 对白'
        self.assertEqual(action_handles(x,0),(0,50))
        self.assertEqual(action_handles(x,2),(0,50))
    def test_conflict(self):
        r=refine(dict(weight=.12,referenceCount=2),['现场口令']*3+['甲']*2,'甲',{})
        self.assertEqual(r['weight'],0)
    def test_independent_references(self):
        import numpy as np
        from dialogue import supported_window
        a=np.array([1.,0.]);b=np.array([0.,1.])
        self.assertFalse(supported_window(a,[(2,a),(2,a)],set()))
        self.assertFalse(supported_window(a,[(2,a),(4,b)],set()))
        self.assertFalse(supported_window(a,[(2,a),(3,a)],{3}))
        self.assertTrue(supported_window(a,[(2,a),(3,a)],set()))
