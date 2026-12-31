import unittest
from drama import legal_angles

class Multicam328(unittest.TestCase):
    def test_partial(self):
        cameras=[('master',0,{},200),('late',-50,{},120),('early',20,{},100)]
        self.assertEqual(legal_angles(cameras,0,50),[0,2])
        self.assertEqual(legal_angles(cameras,50,80),[0,1,2])
        self.assertEqual(legal_angles(cameras,80,170),[0,1])
        self.assertEqual(legal_angles(cameras,170,200),[0])
