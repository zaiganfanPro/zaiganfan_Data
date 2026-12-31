import unittest
from multi329 import groups,pick,similarity,candidates
class Multi329(unittest.TestCase):
    def test_retake(self):
        def src(i,text):
            return dict(id=i,cam=str(i),limit=400,visual='',lines=[dict(start=1,end=4,text=text)])
        rows=[src(0,'今天你能来吗'),src(1,'今天你能来嗎'),src(2,'明天我去找你')]
        self.assertEqual(len(groups(rows)),2)
        cut=pick(candidates(rows),[1,0,2],200)
        self.assertEqual([c['id'] for c in cut],[1,2])
    def test_model_order(self):
        pool=[dict(id=i,src=i,a=0,b=50,text='') for i in range(9)]
        self.assertEqual([s['id'] for s in pick(pool,[3,7,1,6],150)],[3,7,1])
    def test_no_overlap(self):
        pool=[dict(id=i,src=0,a=i*10,b=100,text='') for i in range(3)]
        self.assertEqual(len(pick(pool,[0,1,2],300)),1)
