import unittest
import numpy as np
import neural325 as n
from unittest.mock import patch

class Test325(unittest.TestCase):
    def test_memory(self):
        x,y=np.eye(192)[:2]
        def enroll(rows):return n.voice_memory({'A':rows},{})
        self.assertFalse(enroll([('1','p',x),('1','q',x)]))
        self.assertFalse(enroll([('1','p',x),('2','q',y)]))
        data=enroll([('1','p',x),('2','q',x)])
        prior={'voice325':data}
        self.assertIn('A',data)
        self.assertEqual(data,n.voice_memory({'A':[('1','p',y),('2','q',y)]},prior))
        self.assertEqual({},n.inherited(dict(previousCast=prior,scenes=[])))
        self.assertIn('A',n.inherited(dict(previousCast=prior,scenes=[dict(turns=[dict(speaker='A')])])))

    def test_word(self):
        rng=np.random.default_rng(12)
        m=rng.random(30)
        rows=[[0,0,.2,0,v] for v in m]
        audio=(m[:,None]*rng.normal(size=(30,640))).ravel()
        a=[(4,12,'你'),(15,23,'好')]
        self.assertEqual(n.syllables(rows,audio,a)['support'],2)
        self.assertEqual(n.syllables([None]*30,audio,a)['checked'],[])

    def test_order(self):
        p=dict(scenes=[dict(id=i) for i in '123'])
        d=n.sequence(p,[dict(role=s+' · 动作') for s in '221'])
        self.assertEqual(d['backward'],[3])
        self.assertEqual(d['missing'],['3'])

    def test_guard(self):
        x=np.ones(50000,'f')
        self.assertIsNone(n.train([x],[]))
        with patch.object(n,'train',return_value=(None,[1,2,-.1,1])):
            self.assertIs(n.separate(x,[x,x],[x,x],'')[0],x)

    def test_consensus(self):
        x,y=np.eye(2)
        self.assertAlmostEqual(n.consensus([('A','1',x)]*7+[('B','2',y)],x),.5)
