import sys,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
from types import SimpleNamespace
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import numpy as np
import dialogue,location_sound as loc

class SoundTests(unittest.TestCase):
    def test_lag(self):
        rng=np.random.default_rng(25)
        x=rng.normal(0,.09,16000*9).astype('f')
        y=np.r_[np.zeros(7641),x+rng.normal(0,.025,len(x))]
        self.assertEqual(loc.align(x,y)['offset'],7641)
        self.assertEqual(loc.align(y,x)['offset'],-7641)
        self.assertIsNone(loc.align(x,rng.normal(size=len(x))))
        self.assertIsNone(loc.align(x,np.zeros_like(x)))
        self.assertIsNone(loc.align(x,x[:30000]))
    def test_exclude(self):
        self.assertTrue(loc.excluded('/项目/3配音/女.wav'))
        self.assertFalse(loc.excluded('/项目/同期/现场.wav'))
    def test_reuse(self):
        class Bank(dict):
            peers={0:{1},1:{0}}
        with tempfile.TemporaryDirectory() as tmp,patch.object(dialogue,'engine',return_value=(None,None,SimpleNamespace(dim=2))):
            root=Path(tmp)
            records={i:dict(path=str(root/str(i))) for i in range(3)}
            for r in records.values():Path(r['path']).touch()
            b=Bank(甲=[(0,np.array([1.,0.])),(1,np.array([1.,0.]))])
            req=dict(voiceProject='剧一')
            self.assertEqual(dialogue.library(b,records,req,root)['counts'],{'甲':1})
            self.assertEqual(dialogue.library(b,records,req,root)['reused'],0)
            other=Bank()
            self.assertEqual(dialogue.library(other,{0:records[2]},req,root)['reused'],1)
            self.assertEqual(dialogue.library(Bank(),records,dict(voiceProject='剧二'),root)['counts'],{})
