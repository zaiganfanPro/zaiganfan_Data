import unittest
import numpy as np
import rhythm as r

class RhythmTests(unittest.TestCase):
    def test_direction(self):
        track=[[[0,0,.2,.1,0,0,0,0,0,.05,0,1,[]]]] * 12
        self.assertEqual(r.gaze(track,0,55),'右')
        self.assertEqual(r.gaze(track[:2],0,55),'未知')
        self.assertEqual(r.preference('未知','左'),0)
        self.assertLess(r.preference('左','左'),0)
        self.assertGreater(r.preference('右','左'),0)

    def test_margins(self):
        v=dict(lines=[dict(start=1,end=2)])
        fast=dict(pace='紧凑',weight=1)
        slow=dict(pace='留白',weight=3)
        self.assertLess(r.reaction_size(fast),r.reaction_size(slow))
        self.assertEqual(r.edges(v,0,0,0,75,fast,.9),(17,61))
        self.assertEqual(r.edges(v,0,0,0,75,fast,.3),(0,75))
        v['envelope']=np.tile([-1.,1.],24000)
        self.assertEqual(r.edges(v,0,0,0,75,fast,.9),(0,75))

    def test_motion_peak(self):
        frames=np.zeros((24,240,240,3),dtype=np.uint8)
        frames[11:]=255
        a,b,meta=r.action_window(frames,34,75,120)
        self.assertEqual(meta['peak'],2.2)
        self.assertLess(a,55)
        self.assertGreater(b,55)
