import unittest
from unittest.mock import patch,Mock
import numpy as np
from scipy import signal
import dialogue,independent_voice as iv,scene_voice as sv

class Independent(unittest.TestCase):
    def test_no_disk_references(self):
        class Bank(dict):pass
        bank=Bank(actor=[(0,np.ones(2)),(1,np.ones(2))])
        bank.spans={('actor',i):(0.,4.) for i in range(2)}
        bank.peers={0:{1},1:{0}}
        with patch.object(dialogue,'read',side_effect=AssertionError),patch.object(dialogue,'key',side_effect=lambda p:p):
            lib=dialogue.library(bank,{0:{'path':'a'},1:{'path':'b'}},{'independent':True})
        self.assertEqual(lib['counts'],dict(actor=1))
        self.assertEqual(lib['reused'],0)
        self.assertIsNone(lib['file'])

    def test_no_profile(self):
        p=dict(inventory=[],scenes=[],shots=[],voiceLibrary={'independent':True})
        with patch.object(sv,'profile_file',side_effect=AssertionError):
            self.assertIs(sv.resolve(p),p)

    def test_reject_unchanged_or_shifted(self):
        x=np.random.default_rng(6).normal(0,.04,48000).astype('f')
        den=Mock()
        den.run.return_value.samples=np.zeros_like(x)
        with patch.object(dialogue,'engine',return_value=[den]):
            for lag,sim in [(0,.9998),(10,.84),(0,.3)]:
                with patch('target_voice.extract',return_value=(x,lag,sim)):
                    y,info=iv.guided(x,[x,x])
                    self.assertFalse(info['used'])
                    self.assertEqual(len(x),len(y))
                    self.assertEqual(signal.correlate(x,y).argmax(),len(x)-1)

    def test_reader(self):
        anchors=[dict(path=str(i),token='k',start=0,end=4,take=i,group='speech' if i<2 else 'reader') for i in range(3)]
        with patch.object(sv,'key',return_value='k'),patch.object(sv,'samples',return_value=np.ones(64000)),patch.object(sv,'residual_identity',side_effect=np.array([[1.,0],[0,1],[0,1],[1,0]])):
            res=sv.verify_candidate(None,'x',dict(provisional={'x':anchors}),{'0','1','2'},set())
            self.assertEqual(res['state'],'reader')
