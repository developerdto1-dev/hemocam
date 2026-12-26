from __future__ import annotations

import os
import queue
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import backend_server as bs
import modules.globals


class LiveOptionsTest(unittest.TestCase):
    def test_coerces_types_and_clamps(self):
        opts = bs.LiveOptions.from_dict({
            "many_faces": "false",
            "virtual_cam": "true",
            "live_mirror": 0,
            "show_fps": "off",
            "opacity": "2.5",
            "sharpness": "-1",
            "video_quality": "999",
            "preview_fps": "1",
            "det_size": "999",
            "capture_resolution": "1280x720",
            "unknown_key": "ignored",
        })
        self.assertFalse(opts.many_faces)
        self.assertTrue(opts.virtual_cam)
        self.assertFalse(opts.live_mirror)
        self.assertFalse(opts.show_fps)
        self.assertEqual(opts.opacity, 1.0)
        self.assertEqual(opts.sharpness, 0.0)
        self.assertEqual(opts.video_quality, 95)
        self.assertEqual(opts.preview_fps, 5)
        self.assertEqual(opts.det_size, 640)
        self.assertEqual(opts.capture_resolution, "1280x720")
        self.assertEqual(opts.resolution_tuple, (1280, 720))
        self.assertFalse(hasattr(opts, "unknown_key"))

    def test_bad_resolution_falls_back(self):
        opts = bs.LiveOptions.from_dict({"capture_resolution": "/etc/passwd"})
        self.assertEqual(opts.capture_resolution, "640x480")

    def test_preserves_existing_values(self):
        base = bs.LiveOptions(opacity=0.4, det_size=160, capture_resolution="960x540")
        opts = bs.LiveOptions.from_dict({"many_faces": True}, base)
        self.assertEqual(opts.opacity, 0.4)
        self.assertEqual(opts.det_size, 160)
        self.assertEqual(opts.capture_resolution, "960x540")
        self.assertTrue(opts.many_faces)
        self.assertEqual(base.many_faces, False)


class LiveEngineTest(unittest.TestCase):
    def setUp(self):
        self.engine = bs.LiveEngine()
        self.addCleanup(self._restore_clients)
        self._old_clients = set(bs.CLIENTS)
        bs.CLIENTS.clear()

    def _restore_clients(self):
        bs.CLIENTS.clear()
        bs.CLIENTS.update(self._old_clients)

    def test_set_options_resets_analyser_on_det_size_change(self):
        # The engine may already default to 160 on CPU; change to a value we
        # know differs so the reset path is actually exercised.
        self.engine.set_options({"det_size": 640})
        with mock.patch.object(modules.face_analyser, "reset_face_analyser") as reset:
            self.engine.set_options({"det_size": "320", "opacity": "0.15"})
        reset.assert_called_once()
        self.assertEqual(modules.globals.det_size, 320)
        self.assertAlmostEqual(self.engine.options.opacity, 0.15)
        self.assertEqual(self.engine.options.det_size, 320)
        with mock.patch.object(modules.face_analyser, "reset_face_analyser") as reset:
            self.engine.set_options({"det_size": 320})
        reset.assert_not_called()

    def test_stop_joins_capture_before_releasing_camera(self):
        order = []
        reading = threading.Event()

        class FakeCap:
            def read(self):
                reading.set()
                time.sleep(0.2)
                return True, np.zeros((16, 16, 3), dtype=np.uint8)

            def release(self):
                order.append("release")
                self.engine._stop_event.set()

        self.engine._cap = FakeCap()
        self.engine._stop_event = threading.Event()
        self.engine._capture_thread = threading.Thread(
            target=self.engine._capture_loop, name="fake-cap", daemon=True
        )
        thread = self.engine._capture_thread
        thread.start()
        reading.wait(timeout=2)
        self.engine.stop()
        self.assertEqual(order, ["release"])
        self.assertFalse(thread.is_alive())
        self.assertFalse(self.engine.running)

    def test_preview_is_not_encoded_without_clients(self):
        self.engine._stop_event = threading.Event()
        self.engine._capture_queue = queue.Queue()
        self.engine._cap = mock.Mock(actual_fps=30.0)
        self.engine._source_face = object()
        self.engine._source_face_path = "/tmp/fake.png"
        self.engine._source_face_mtime = os.path.getmtime(__file__)
        self.engine.source_path = "/tmp/fake.png"
        self.engine._capture_queue.put(np.zeros((16, 16, 3), dtype=np.uint8))
        self.engine._stop_event.set()

        with mock.patch.object(bs, "_bgr_to_jpeg_b64", return_value="AAAA") as encode, \
             mock.patch.object(bs, "get_frame_processors_modules", return_value=[]), \
             mock.patch.object(bs, "detect_one_face_fast", return_value=None):
            self.engine._process_loop()
        encode.assert_not_called()

    def test_save_frame_writes_image(self):
        frame = np.full((32, 32, 3), 128, dtype=np.uint8)
        self.engine._last_frame_bgr = frame
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "shot.png")
            self.assertEqual(self.engine.save_frame(path), path)
            self.assertTrue(os.path.isfile(path))
            with self.assertRaises(ValueError):
                self.engine.save_frame(os.path.join(tmp, "shot.exe"))


class VirtualCamTest(unittest.TestCase):
    def test_put_latest_keeps_newest(self):
        q = queue.Queue(maxsize=1)
        bs._put_latest(q, "a")
        bs._put_latest(q, "b")
        bs._put_latest(q, "c")
        self.assertEqual(q.get_nowait(), "c")

    def test_list_virtual_cameras_filters_loopback(self):
        with mock.patch.object(bs, "_linux_video_devices", return_value=[(0, "Integrated Camera"), (5, "HeimaoCam"), (6, "v4l2loopback")]):
            devices = bs._list_virtual_cameras()
        self.assertEqual([d["index"] for d in devices], [5, 6])
        self.assertTrue(all(d["is_loopback"] for d in devices))

    def test_support_reports_missing_pyvirtualcam(self):
        with mock.patch.object(bs, "pyvirtualcam", None):
            support = bs.virtual_cam_support()
        self.assertFalse(support["available"])
        self.assertIn("pyvirtualcam", support["hint"])

    def test_support_detects_existing_device(self):
        with mock.patch.object(bs, "_list_virtual_cameras", return_value=[{"index": 9, "name": "HeimaoCam", "is_loopback": True}]):
            support = bs.virtual_cam_support()
        self.assertTrue(support["available"])
        self.assertEqual(support["devices"][0]["index"], 9)

    def test_virtual_cam_loop_feeds_and_stops(self):
        sent = []
        opened = []

        class FakePixelFormat:
            RGB = "RGB"

        class FakeCam:
            def __init__(self, width, height, fps, fmt):
                self.device = "/dev/video99"
                self.fmt = fmt
                opened.append((width, height, fps))
            def send(self, frame):
                sent.append(frame)
            def sleep_until_next_frame(self):
                pass
            def close(self):
                pass

        fake_module = mock.Mock()
        fake_module.Camera = FakeCam
        fake_module.PixelFormat = FakePixelFormat

        self.engine = bs.LiveEngine()
        self.engine.options.virtual_cam = True
        self.engine.fps = 30.0
        self.engine._stop_event = threading.Event()
        self.engine._vcam_queue = queue.Queue(maxsize=1)
        frame = np.zeros((16, 20, 3), dtype=np.uint8)
        with mock.patch.object(bs, "pyvirtualcam", fake_module):
            bs._put_latest(self.engine._vcam_queue, frame)
            thread = threading.Thread(target=self.engine._virtual_cam_loop, daemon=True)
            thread.start()
            deadline = time.time() + 3
            while not opened and time.time() < deadline:
                time.sleep(0.01)
            self.engine._stop_event.set()
            thread.join(timeout=3)

        self.assertEqual(opened, [(20, 16, 30)])
        self.assertGreaterEqual(len(sent), 1)
        # stop() (via loop exit) closes the device and clears the device name.
        self.assertIsNone(self.engine._virtual_cam)


if __name__ == "__main__":
    unittest.main()
