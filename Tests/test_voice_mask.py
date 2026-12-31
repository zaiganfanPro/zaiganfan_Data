import unittest
import numpy as np
import voice_mask as vm

class MaskTests(unittest.TestCase):
    def test_insufficient(self):
        self.assertIsNone(vm.train([np.ones(5000)], []))

    def test_separation(self):
        t = np.arange(32001) / 16000
        a, b = [np.sin(2*np.pi*f*t).astype('f') for f in (330, 1600)]
        weights, gain = vm.train([a], [b])
        self.assertGreater(gain, 0)
        result = vm.apply(a+b, a+b, weights)
        self.assertEqual(result.shape, t.shape)
        self.assertTrue(np.isfinite(result).all())
        self.assertGreater(np.dot(a,result), np.dot(b,result))
        self.assertFalse(vm.apply(a*0,a*0,weights).any())
