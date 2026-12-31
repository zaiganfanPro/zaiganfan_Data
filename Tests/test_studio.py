import sys,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
import numpy as np
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import dialogue,location_sound

class StudioTests(unittest.TestCase):
    def test_levels(self):
        data=np.r_[np.zeros(640),np.ones(640)*.03,np.ones(500)*.4]
        bars=location_sound.waveform(data,3)
        self.assertEqual(len(bars),3)
        self.assertEqual(bars[0],0)
        self.assertTrue(0<bars[1]<bars[2]<=255)
    def test_role_rules(self):
        class Bank(dict):
            peers={0:{1},1:{0}}
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            records={i:dict(path=str(root/str(i))) for i in range(2)}
            for r in records.values():Path(r['path']).touch()
            def bank():return Bank(甲=[(0,np.array([1.,0.])),(1,np.array([1.,0.]))])
            req=dict(voiceProject='本地测试')
            file=root/dialogue.library(bank(),records,req,root)['file']
            prefs=file.with_suffix('.roles.json')
            for role in ['乙','']:
                dialogue.save(prefs,{dialogue.key(r['path']):role for r in records.values()})
                b=bank()
                dialogue.library(b,records,req,root)
                self.assertNotIn('甲',b)
                self.assertEqual(list(b),[role] if role else [])
