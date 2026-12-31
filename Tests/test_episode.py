import sys,unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import episode as e

class EpisodeTests(unittest.TestCase):
    def test_wrapped_pdf(self):
        scenes=e.screenplay('第一集\n2-1 院中\n△脚步声。\n甲（转身）：你好，\n请进。\n2\n2-2【闪回】山中\n乙：嗯。')
        self.assertEqual(scenes[0]['beats'][1],dict(text='你好，请进。',speaker='甲',delivery='转身'))
        self.assertEqual(e.relevant('/片/2-2闪/原片.mp4',scenes),scenes[1:])
        self.assertEqual(e.relevant('/片/机位/原片.mp4',scenes),scenes)
        with self.assertRaises(ValueError):e.screenplay('没有场号')
    def test_phonetic_and_missing(self):
        turns=[dict(speaker='甲',text='我们去见张老师吧'),dict(speaker='乙',text='天黑了快回家')]
        hits=e.align(turns,{0:dict(lines=[dict(start=1,end=3,text='我们去见章老师吧')])})
        self.assertEqual(hits[0][0],1)
        self.assertIsNone(hits[1])
    def test_separate_action_stages(self):
        self.assertEqual(len(list(e.actions('拔剑，挥剑，血溅。'))),3)
    def test_no_sync_same_camera(self):
        pool={i:dict(path=f'A001C00{i}.mov',has=True,n=480,lines=[{}],desc='夜景') for i in (1,2)}
        with patch.object(e,'samples',return_value=[]),patch.object(e,'match') as match:
            self.assertIsNone(e.find_angles(pool,1))
            match.assert_not_called()
    def test_boundaries(self):
        v=dict(n=250,lines=[dict(start=2,end=3),dict(start=4,end=6),dict(start=7,end=9)])
        a,b=e.take_bounds(v,1,1)
        self.assertTrue(75<a<100 and 150<b<175)

if __name__=='__main__':unittest.main()
