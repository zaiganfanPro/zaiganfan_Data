import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import drama
import numpy as np

class DramaTests(unittest.TestCase):
    def test_sync(self):
        rng=np.random.default_rng(21)
        a=rng.normal(size=16*16000)
        b=a[12000:]+rng.normal(size=len(a)-12000)*.4
        self.assertAlmostEqual(drama.match(a,b)['offset'],-.75,places=3)
        self.assertAlmostEqual(drama.match(b,a)['offset'],.75,places=3)
        self.assertIsNone(drama.match(a,rng.normal(size=len(a))))
        self.assertIsNone(drama.match(a,np.zeros_like(a)))
    def test_handles(self):
        lines=[dict(start=1,end=2),dict(start=2,end=4),dict(start=4,end=5)]
        wave=np.zeros(16000*6)
        wave[64000:65920]=.2
        frame=drama.finish_boundary(wave,lines,1,100,150)
        self.assertTrue(104<frame<=111)
    def test_commands(self):
        lines=[dict(start=1,end=2,text=t,silence=.04,confidence=-.38) for t in ['开机','預備','开始','那便满门抄斩','字幕志愿者']]
        self.assertEqual([s['text'] for s in drama.usable(lines)],['那便满门抄斩'])
if __name__=='__main__':unittest.main()
