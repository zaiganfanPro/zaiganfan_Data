import unittest
from unittest.mock import patch
from pathlib import Path
import drama

class Rough327(unittest.TestCase):
    def test_group_and_gap(self):
        lines=[dict(start=0,end=1,text='甲'),dict(start=20,end=24,text='乙'),dict(start=24,end=29,text='丙')]
        q=drama.dialogue_fallback([(None,1000,lines)]*2,[1],3000)
        self.assertEqual((q['source'],q['first'],q['last']),(1,1,2))
    def test_invalid(self):
        import vision_caption
        with patch.object(vision_caption,'handle_request',return_value={'ok':True,'caption':'{"source":999}'}),patch.object(drama,'load_director',return_value=()),patch.object(drama,'inspect',return_value=(250,True)),patch.object(drama,'transcribe',return_value=[]),patch.object(drama,'usable',return_value=[dict(start=1,end=5,text='我们回家吧')]),patch.object(drama,'samples',return_value=drama.np.zeros(160000)),patch.object(drama,'finish_boundary',side_effect=lambda x,l,k,end,limit:end),patch.object(drama,'proxy',return_value=[]),patch.object(drama,'glimpse',return_value='人物'),patch.object(drama,'motion',return_value=drama.np.ones(50)),patch.object(vision_caption,'MODEL_PATH',str(Path(__file__).parent)),patch.object(Path,'is_file',return_value=True):
            p=str(Path(__file__).resolve())
            q=drama.scene(dict(paths=[p],seconds=120,brief='短剧节奏'))
            self.assertEqual(q['fallbackGroups'],1)
            self.assertEqual(q['shots'][0]['audioPath'],p)

    def test_only_complete_frames(self):
        from fractions import Fraction
        from types import SimpleNamespace
        with patch.object(drama.av,'open') as source:
            stream=SimpleNamespace(duration=93093,time_base=Fraction(1,2000))
            source.return_value.__enter__.return_value.streams=SimpleNamespace(video=[stream],audio=[1])
            self.assertEqual(drama.inspect('test.mp4'),(1163,True))
