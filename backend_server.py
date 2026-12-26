#!/usr/bin/env python3
"""Local backend engine for the HeimaoCam desktop application.

Keeps the Python/ONNX swap engine and exposes a WebSocket API so the native
Flutter app can control live swapping, hot-swap the source image while the
camera is running, and feed a virtual camera for video calls.

Protocol (JSON over ws://127.0.0.1:8765):
  -> {"cmd":"get_state"}
  -> {"cmd":"list_cameras"}
  -> {"cmd":"list_virtual_cameras"}
  -> {"cmd":"virtual_cam_status"}
  -> {"cmd":"set_source", "path":"/abs/or/relative.png"}
  -> {"cmd":"set_source_data", "name":"face.jpg", "data_url":"data:image/...;base64,..."}
  -> {"cmd":"start", "camera_index":0, "options":{...}}
  -> {"cmd":"stop"}
  -> {"cmd":"set_options", "options":{...}}
  -> {"cmd":"set_virtual_cam", "enabled":true}
  -> {"cmd":"save_frame", "path":"/abs/snapshot.png"}
  -> {"cmd":"ping"}
  <- {"type":"state", ...}
  <- {"type":"cameras", "items":[...]}
  <- {"type":"virtual_cam_status", "available":bool, "devices":[...], "hint":"..."}
  <- {"type":"saved", "path":"..."}
  <- {"type":"error", "message":"..."}
  <- {"type":"frame", "seq":1, "jpeg":"<base64>"}  (preview frames, throttled)
"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import queue
import sys
import threading
import time
import traceback
from dataclasses import dataclass, field
from typing import Any, Optional

# Make project root importable when launched from elsewhere.
PROJECT_ROOT = os.path.dirname(os.path.abspath(__file__))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)
os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")

import cv2
import numpy as np

import modules.globals
import modules.metadata
from modules import imread_unicode
from modules.face_analyser import (
    detect_many_faces_fast,
    detect_one_face_fast,
    ensure_landmarks,
    get_face_analyser,
    get_one_face,
    has_valid_map,
    masking_needs_landmarks,
    simplify_maps,
)
from modules.processors.frame.core import get_frame_processors_modules
from modules.processors.frame.face_swapper import get_face_swapper
from modules.video_capture import VideoCapturer

try:
    import websockets
except Exception as e:  # pragma: no cover
    raise SystemExit("websockets package is required: pip install websockets") from e

try:
    import pyvirtualcam
except Exception:
    pyvirtualcam = None


HOST = os.environ.get("DLC_BACKEND_HOST", "127.0.0.1")
PORT = int(os.environ.get("DLC_BACKEND_PORT", "8765"))


def _now() -> float:
    return time.monotonic()


def _as_bool(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return bool(value)
    if isinstance(value, str):
        return value.strip().lower() in ("1", "true", "yes", "on", "enabled")
    return bool(value)


def _as_float(value: Any, low: float, high: float, default: float) -> float:
    try:
        num = float(value)
    except (TypeError, ValueError):
        return default
    if not np.isfinite(num):
        return default
    return float(max(low, min(high, num)))


def _as_int(value: Any, low: int, high: int, default: int) -> int:
    try:
        num = int(value)
    except (TypeError, ValueError):
        return default
    return max(low, min(high, num))


RESOLUTION_PRESETS: tuple[str, ...] = ("640x480", "960x540", "1280x720", "1920x1080")

# How long to keep pasting the last detected face after a detection miss, before
# reverting to the unswapped frame. Prevents swapped<->original flicker when the
# detector drops a single frame on a busy CPU.
FACE_LOSS_GRACE_S = 0.5


def _as_resolution(value: Any) -> str:
    if isinstance(value, (tuple, list)) and len(value) == 2:
        value = f"{value[0]}x{value[1]}"
    text = str(value or "").strip().lower().replace("*", "x")
    return text if text in RESOLUTION_PRESETS else "640x480"


def _bgr_to_jpeg_b64(frame: np.ndarray, quality: int = 80) -> str:
    ok, buf = cv2.imencode(".jpg", frame, [int(cv2.IMWRITE_JPEG_QUALITY), int(quality)])
    if not ok:
        return ""
    return base64.b64encode(buf.tobytes()).decode("ascii")


def _list_cameras(max_index: int = 10) -> list[dict[str, Any]]:
    # Prefer the existing UI helper logic but avoid importing PySide6.
    cams: list[dict[str, Any]] = []
    if sys.platform == "win32":
        try:
            from pygrabber.dshow_graph import FilterGraph

            graph = FilterGraph()
            devices = graph.get_input_devices()
            for i, name in enumerate(devices):
                cams.append({"index": i, "name": name})
            return cams
        except Exception:
            pass
    if sys.platform.startswith("linux"):
        # Read V4L2 devices from sysfs. Skip v4l2loopback OUTPUT devices (the
        # virtual camera) and probe each candidate so phantom devices that fail
        # VIDIOC_G_INPUT ("Streaming Webcams" ghosts, second UVC interfaces)
        # are never offered. Only genuinely openable capture devices are listed.
        for idx, name in _linux_video_devices():
            low = name.lower()
            if any(tag in low for tag in ("v4l2loopback", "heimao", "virtual", "loopback", "dummy")):
                continue
            if not _camera_opens(idx):
                continue
            cams.append({"index": idx, "name": name})
        if cams:
            return cams
    # macOS / Linux fallback: probe indices.
    for i in range(max_index):
        cap = cv2.VideoCapture(i)
        if cap is not None and cap.isOpened():
            cams.append({"index": i, "name": f"Camera {i}"})
            cap.release()
        else:
            try:
                cap.release()
            except Exception:
                pass
    if not cams:
        cams.append({"index": 0, "name": "Camera 0"})
    return cams


def _camera_opens(idx: int) -> bool:
    """True if /dev/video{idx} is a usable capture device.

    Uses the V4L2 backend directly (no ffmpeg probing) so phantom devices fail
    fast with isOpened()==False instead of hanging.
    """
    try:
        cap = cv2.VideoCapture(f"/dev/video{idx}", cv2.CAP_V4L2)
        ok = cap.isOpened()
        cap.release()
        return ok
    except Exception:
        return False


def _linux_video_devices() -> list[tuple[int, str]]:
    """Return [(index, sysfs name), ...] without opening any device."""
    import glob, re
    out: list[tuple[int, str]] = []
    for dev in sorted(
        glob.glob("/dev/video*"),
        key=lambda p: int(re.search(r"(\d+)$", p).group(1)) if re.search(r"(\d+)$", p) else -1,
    ):
        m = re.search(r"(\d+)$", dev)
        if not m:
            continue
        idx = int(m.group(1))
        name_path = f"/sys/class/video4linux/video{idx}/name"
        try:
            name = open(name_path, encoding="utf-8", errors="replace").read().strip()
        except Exception:
            name = f"Camera {idx}"
        out.append((idx, name))
    return out


def _list_virtual_cameras() -> list[dict[str, Any]]:
    """Detect existing v4l2loopback output devices (e.g. HeimaoCam)."""
    if not sys.platform.startswith("linux"):
        return []
    cams: list[dict[str, Any]] = []
    for idx, name in _linux_video_devices():
        low = name.lower()
        if "v4l2loopback" in low or "heimao" in low or "virtual" in low or "loopback" in low:
            cams.append({"index": idx, "name": name, "is_loopback": True})
    return cams


def virtual_cam_support() -> dict[str, Any]:
    """Report virtual-camera readiness and, when missing, exactly how to fix it."""
    if pyvirtualcam is None:
        return {
            "available": False,
            "devices": [],
            "hint": "pyvirtualcam not installed. Run: pip install pyvirtualcam",
        }
    if not sys.platform.startswith("linux"):
        return {"available": True, "devices": [], "hint": ""}
    devices = _list_virtual_cameras()
    if devices:
        return {"available": True, "devices": devices, "hint": ""}
    kernel = os.uname().release if hasattr(os, "uname") else "?"
    return {
        "available": False,
        "devices": [],
        "hint": (
            "No v4l2loopback device found. Run the setup script to install and "
            f"load it (needs sudo and matching kernel headers for {kernel}):\n"
            "  ./setup_virtual_cam.sh"
        ),
    }


def _put_latest(q: queue.Queue, item: Any) -> None:
    """Keep only the newest item in a bounded queue (latest-frame-wins)."""
    try:
        q.put_nowait(item)
    except queue.Full:
        try:
            q.get_nowait()
        except queue.Empty:
            pass
        try:
            q.put_nowait(item)
        except queue.Full:
            pass


@dataclass
class LiveOptions:
    many_faces: bool = False
    mouth_mask: bool = False
    live_mirror: bool = False
    show_fps: bool = True
    face_enhancer: bool = False
    poisson_blend: bool = False  # seamless color/edge blending (slower on CPU)
    opacity: float = 1.0
    sharpness: float = 0.0
    video_quality: int = 80  # jpeg quality for preview
    virtual_cam: bool = False
    det_size: int = 320
    preview_fps: int = 24  # cap preview encoding/push rate to save CPU
    capture_resolution: str = "640x480"

    @property
    def resolution_tuple(self) -> tuple[int, int]:
        w, h = self.capture_resolution.split("x")
        return int(w), int(h)

    @classmethod
    def from_dict(cls, data: dict[str, Any] | None, base: "LiveOptions | None" = None) -> "LiveOptions":
        result = cls(**vars(base)) if base is not None else cls()
        if not data or not isinstance(data, dict):
            return result
        for key in ("many_faces", "mouth_mask", "live_mirror", "show_fps", "face_enhancer", "virtual_cam", "poisson_blend"):
            if key in data:
                setattr(result, key, _as_bool(data[key]))
        result.opacity = _as_float(data.get("opacity", result.opacity), 0.0, 1.0, result.opacity)
        result.sharpness = _as_float(data.get("sharpness", result.sharpness), 0.0, 1.0, result.sharpness)
        result.video_quality = _as_int(data.get("video_quality", result.video_quality), 30, 95, result.video_quality)
        result.preview_fps = _as_int(data.get("preview_fps", result.preview_fps), 5, 30, result.preview_fps)
        ds = _as_int(data.get("det_size", result.det_size), 160, 640, result.det_size)
        result.det_size = ds if ds in (160, 320, 640) else 320
        if "capture_resolution" in data:
            result.capture_resolution = _as_resolution(data["capture_resolution"])
        return result


class LiveEngine:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self._lifecycle_lock = threading.RLock()
        self.options = LiveOptions()
        self.source_path: Optional[str] = None
        self._source_face = None
        self._source_face_path: Optional[str] = None
        self._source_face_mtime: Optional[float] = None
        self._source_error: Optional[str] = None

        self.running = False
        self.camera_index: Optional[int] = None
        self.status: str = "Idle"
        self.fps: float = 0.0
        self.last_error: Optional[str] = None
        self._last_frame_jpeg: Optional[str] = None
        self._last_frame_bgr: Optional[np.ndarray] = None
        self._frame_seq: int = 0
        self._frames_processed: int = 0
        self._frames_dropped: int = 0
        self._preview_fps: float = 0.0
        self._detect_ms: float = 0.0
        self._swap_ms: float = 0.0
        self._started_at: Optional[float] = None
        self._detection_version: int = 0
        self._vcam_device: Optional[str] = None
        self._frame_size: Optional[tuple[int, int]] = None

        self._stop_event = threading.Event()
        self._capture_thread: Optional[threading.Thread] = None
        self._process_thread: Optional[threading.Thread] = None
        self._virtual_cam_thread: Optional[threading.Thread] = None
        self._cap: Optional[VideoCapturer] = None
        self._capture_queue: queue.Queue = queue.Queue(maxsize=2)
        self._vcam_queue: queue.Queue = queue.Queue(maxsize=1)
        self._virtual_cam = None
        self._virtual_cam_size: Optional[tuple[int, int]] = None

        # ensure modules know defaults
        modules.globals.frame_processors = ["face_swapper"]
        modules.globals.fp_ui = {"face_enhancer": False}
        modules.globals.execution_providers = modules.globals.execution_providers or ["CPUExecutionProvider"]
        modules.globals.live_async_swap = True
        modules.globals.poisson_blend = False
        # CPU-only machines default to the fast detector so live stays smooth;
        # the swapper itself is the bottleneck there, not detection accuracy.
        try:
            from modules import platform_info
            if platform_info.accelerator_label() != "CUDA (NVIDIA)":
                self.options.det_size = 160
        except Exception:
            pass
        modules.globals.det_size = self.options.det_size
        modules.globals.capture_resolution = self.options.resolution_tuple

    def snapshot(self) -> dict[str, Any]:
        with self.lock:
            uptime = max(0.0, _now() - self._started_at) if self._started_at else 0.0
            return {
                "type": "state",
                "running": self.running,
                "camera_index": self.camera_index,
                "source_path": self.source_path,
                "source_ready": self._source_face is not None and self._source_error is None,
                "status": self.status,
                "fps": round(self.fps, 1),
                "preview_fps": round(self._preview_fps, 1),
                "frames_processed": self._frames_processed,
                "frames_dropped": self._frames_dropped,
                "detect_ms": round(self._detect_ms, 1),
                "swap_ms": round(self._swap_ms, 1),
                "uptime": round(uptime, 1),
                "resolution": f"{self._frame_size[0]}x{self._frame_size[1]}" if self._frame_size else None,
                "capture_fps": round(float(getattr(self._cap, "actual_fps", 0.0) or 0.0), 1),
                "provider": (modules.globals.execution_providers or ["CPUExecutionProvider"])[0],
                "vcam_device": self._vcam_device,
                "last_error": self.last_error,
                "frame_seq": self._frame_seq,
                "virtual_cam": bool(self.options.virtual_cam),
                "options": self.options.__dict__.copy(),
            }

    def _set_status(self, msg: str, error: Optional[str] = None) -> None:
        with self.lock:
            self.status = msg
            if error is not None:
                self.last_error = error
        print(f"[backend] {msg}", flush=True)

    def set_options(self, data: dict[str, Any]) -> dict[str, Any]:
        with self.lock:
            old = self.options
            self.options = LiveOptions.from_dict(data, old)
            # apply to globals used by processors
            modules.globals.many_faces = bool(self.options.many_faces)
            modules.globals.mouth_mask = bool(self.options.mouth_mask)
            modules.globals.live_mirror = bool(self.options.live_mirror)
            modules.globals.show_fps = bool(self.options.show_fps)
            modules.globals.opacity = float(self.options.opacity)
            modules.globals.sharpness = float(self.options.sharpness)
            modules.globals.fp_ui["face_enhancer"] = bool(self.options.face_enhancer)
            modules.globals.poisson_blend = bool(self.options.poisson_blend)
            modules.globals.capture_resolution = self.options.resolution_tuple
            if old.det_size != self.options.det_size:
                modules.globals.det_size = int(self.options.det_size)
                self._detection_version += 1
                modules.face_analyser.reset_face_analyser()
            if old.many_faces != self.options.many_faces or old.virtual_cam != self.options.virtual_cam:
                self._detection_version += 1
            if not self.options.virtual_cam:
                self._vcam_device = None
        return self.snapshot()

    def set_source(self, path: str) -> dict[str, Any]:
        path = os.path.abspath(os.path.expanduser(path))
        if not os.path.isfile(path):
            raise FileNotFoundError(f"Source image not found: {path}")
        if os.path.getsize(path) > 20 * 1024 * 1024:
            raise ValueError("Source image is too large (max 20 MB)")
        img = imread_unicode(path)
        if img is None:
            raise ValueError("Could not read source image")
        face = get_one_face(img)
        if face is None:
            raise ValueError("No face detected in source image. Use a clear frontal photo.")
        mtime = os.path.getmtime(path)
        with self.lock:
            self.source_path = path
            modules.globals.source_path = path
            self._source_face = face
            self._source_face_path = path
            self._source_face_mtime = mtime
            self._source_error = None
            self.last_error = None
            self.status = "Source image loaded" if not self.running else "Source image updated (live)"
        print(f"[backend] source set: {path}", flush=True)
        return self.snapshot()

    def _get_source_face(self):
        with self.lock:
            path = self.source_path
            face = self._source_face
            mtime = self._source_face_mtime
        if not path:
            return None
        try:
            cur_mtime = os.path.getmtime(path)
        except Exception:
            cur_mtime = mtime
        if face is not None and path == self._source_face_path and cur_mtime == mtime:
            return face
        # reload (hot-swap by replacing file or path changed)
        img = imread_unicode(path)
        if img is None:
            with self.lock:
                self._source_error = "Source image could not be read"
            return face
        try:
            new_face = get_one_face(img)
        except Exception as e:
            with self.lock:
                self._source_error = f"Source detection failed: {e}"
            return face
        if new_face is None:
            with self.lock:
                self._source_error = "No face detected in source image"
            return face
        with self.lock:
            self._source_face = new_face
            self._source_face_path = path
            self._source_face_mtime = cur_mtime
            self._source_error = None
        return new_face

    def start(self, camera_index: int = 0) -> dict[str, Any]:
        with self._lifecycle_lock:
            with self.lock:
                if self.running:
                    return self.snapshot()
                if not self.source_path:
                    raise ValueError("Select a source image first")
                opts = LiveOptions(**vars(self.options))
            # If virtual camera output is requested, verify it BEFORE taking the
            # physical camera. Otherwise a failed virtual cam would leave the real
            # camera locked and block WhatsApp/Zoom/Meet with "camera in use".
            if opts.virtual_cam and not self._check_virtual_cam_available():
                raise RuntimeError(
                    "Virtual camera tidak tersedia: modul v4l2loopback belum aktif. "
                    "Jalankan setup_virtual_cam.sh (butuh sudo), lalu Start Live lagi. "
                    "Untuk sementara, matikan Virtual camera agar WA Web bisa memakai kamera asli."
                )

            # preload models before starting threads (avoids first-frame stall)
            self._set_status("Loading models...")
            get_face_analyser()
            get_face_swapper()
            # ensure source face loaded
            if self._get_source_face() is None:
                raise ValueError("No face detected in source image")

            self._stop_event = threading.Event()
            cap = VideoCapturer(int(camera_index))
            req_w, req_h = opts.resolution_tuple
            if not cap.start(req_w, req_h, 60):
                try:
                    cap.release()
                except Exception:
                    pass
                self._set_status("Camera unavailable", "Failed to start camera")
                raise RuntimeError("Failed to start camera")

            self._cap = cap
            self._capture_queue = queue.Queue(maxsize=2)
            self._vcam_queue = queue.Queue(maxsize=1)
            self._capture_thread = threading.Thread(target=self._capture_loop, name="DLC.CAP", daemon=True)
            self._process_thread = threading.Thread(target=self._process_loop, name="DLC.PROC", daemon=True)
            if opts.virtual_cam:
                self._virtual_cam_thread = threading.Thread(target=self._virtual_cam_loop, name="DLC.VCAM", daemon=True)
            with self.lock:
                self.running = True
                self.camera_index = int(camera_index)
                self.fps = 0.0
                self._preview_fps = 0.0
                self._frames_processed = 0
                self._frames_dropped = 0
                self._detect_ms = 0.0
                self._swap_ms = 0.0
                self._frame_size = None
                self._last_frame_jpeg = None
                self._last_frame_bgr = None
                self._frame_seq += 1
                self._started_at = _now()
                self.last_error = None
                self.status = "Live"
            self._capture_thread.start()
            self._process_thread.start()
            if self._virtual_cam_thread is not None:
                self._virtual_cam_thread.start()
            return self.snapshot()

    def stop(self) -> dict[str, Any]:
        with self._lifecycle_lock:
            self._stop_event.set()
            capture_thread, process_thread, vcam_thread = (
                self._capture_thread,
                self._process_thread,
                self._virtual_cam_thread,
            )
            # Join capture BEFORE releasing cv2.VideoCapture: calling cap.release()
            # while another thread is inside cap.read() can crash the driver.
            if capture_thread is not None and capture_thread.is_alive():
                capture_thread.join(timeout=3.0)
            if process_thread is not None and process_thread.is_alive():
                process_thread.join(timeout=3.0)
            if vcam_thread is not None and vcam_thread.is_alive():
                vcam_thread.join(timeout=3.0)
            cap = self._cap
            self._cap = None
            self._capture_thread = None
            self._process_thread = None
            self._virtual_cam_thread = None
            if cap is not None:
                try:
                    cap.release()
                except Exception:
                    pass
            self._close_virtual_cam()
            with self.lock:
                self.running = False
                self.camera_index = None
                self.fps = 0.0
                self._preview_fps = 0.0
                self._frame_size = None
                self._last_frame_jpeg = None
                self._last_frame_bgr = None
                self._frame_seq += 1
                self._started_at = None
                self.status = "Stopped"
            # drain
            try:
                while True:
                    self._capture_queue.get_nowait()
            except queue.Empty:
                pass
            return self.snapshot()

    def _check_virtual_cam_available(self) -> bool:
        support = virtual_cam_support()
        if not support["available"]:
            with self.lock:
                self.last_error = support["hint"]
            print(f"[backend] {self.last_error}", flush=True)
            return False
        # Probe for real: open a throwaway v4l2loopback output to confirm the
        # driver will accept a stream (some setups have a device but no module).
        try:
            cam = pyvirtualcam.Camera(width=640, height=480, fps=30, fmt=pyvirtualcam.PixelFormat.RGB)
            device = cam.device
            cam.close()
            with self.lock:
                self.last_error = None
                self._vcam_device = str(device)
            print(f"[backend] virtual camera ready: {device}", flush=True)
            return True
        except Exception as e:
            with self.lock:
                self.last_error = f"Virtual camera unavailable: {e}"
            print(f"[backend] {self.last_error}", flush=True)
            return False

    def _close_virtual_cam(self) -> None:
        cam = self._virtual_cam
        self._virtual_cam = None
        self._virtual_cam_size = None
        with self.lock:
            self._vcam_device = None
        if cam is not None:
            try:
                cam.close()
            except Exception:
                pass
        # Drop any queued frames so a stale frame is never pushed on restart.
        try:
            while True:
                self._vcam_queue.get_nowait()
        except queue.Empty:
            pass

    def _virtual_cam_loop(self) -> None:
        """Feed the v4l2loopback device on its own thread, latest-frame-wins.

        Keeps the swap pipeline running at full speed: only the newest swapped
        frame is pushed to the virtual camera at the device's own pace, so a
        slow meeting client never stalls face-swapping.
        """
        vcam = None
        vcam_size: Optional[tuple[int, int]] = None
        while not self._stop_event.is_set():
            try:
                frame = self._vcam_queue.get(timeout=0.1)
            except queue.Empty:
                continue
            if not self.options.virtual_cam:
                vcam = None
                vcam_size = None
                self._close_virtual_cam()
                continue
            size = (int(frame.shape[1]), int(frame.shape[0]))
            if vcam is None or vcam_size != size:
                self._close_virtual_cam()
                with self.lock:
                    fps = self.fps or 30.0
                try:
                    vcam = pyvirtualcam.Camera(
                        width=size[0],
                        height=size[1],
                        fps=max(1, int(fps)),
                        fmt=pyvirtualcam.PixelFormat.RGB,
                    )
                    vcam_size = size
                    with self.lock:
                        self._vcam_device = str(vcam.device)
                    self._set_status(f"Live (virtual cam: {vcam.device})")
                except Exception as e:
                    vcam = None
                    vcam_size = None
                    with self.lock:
                        self.last_error = f"Virtual camera unavailable: {e}"
                    time.sleep(1.0)
                    continue
            try:
                vcam.send(cv2.cvtColor(frame, cv2.COLOR_BGR2RGB))
                vcam.sleep_until_next_frame()
            except Exception as e:
                with self.lock:
                    self.last_error = f"Virtual camera error: {e}"
                vcam = None
                vcam_size = None
                self._close_virtual_cam()
                time.sleep(1.0)
        self._close_virtual_cam()

    def _capture_loop(self) -> None:
        cap = self._cap
        if cap is None:
            return
        while not self._stop_event.is_set():
            try:
                ret, frame = cap.read()
            except Exception as e:
                self._stop_event.set()
                self._set_status("Camera read failed", f"Camera read failed: {e}")
                break
            if not ret or frame is None:
                self._stop_event.set()
                self._set_status("Camera read failed", "Camera read failed")
                break
            # keep only latest frame
            try:
                self._capture_queue.put_nowait(frame)
            except queue.Full:
                with self.lock:
                    self._frames_dropped += 1
                try:
                    self._capture_queue.get_nowait()
                except queue.Empty:
                    pass
                try:
                    self._capture_queue.put_nowait(frame)
                except queue.Full:
                    pass

    def _process_loop(self) -> None:
        frame_processors = get_frame_processors_modules(modules.globals.frame_processors)
        async_swapper = None
        cached_target_face = None
        cached_many_faces = None
        detect_tick = 0
        last_detection_version = -1
        prev_time = time.perf_counter()
        fps = 0.0
        preview_fps = 0.0
        frame_count = 0
        preview_count = 0
        last_preview_at = 0.0
        detect_ms = 0.0
        swap_ms = 0.0
        last_face_at = 0.0

        try:
            while not self._stop_event.is_set():
                try:
                    frame = self._capture_queue.get(timeout=0.05)
                except queue.Empty:
                    continue

                with self.lock:
                    opts = LiveOptions(**vars(self.options))
                    det_version = self._detection_version
                    has_clients = bool(CLIENTS)
                if det_version != last_detection_version:
                    last_detection_version = det_version
                    detect_tick = 0
                    cached_target_face = None
                    cached_many_faces = None
                    last_face_at = 0.0
                    if async_swapper is not None:
                        try:
                            async_swapper.clear()
                        except Exception:
                            pass
                # On CPU the detector is a big chunk of frame time; refresh
                # landmarks less often than frames (the async swapper re-aligns
                # every frame from the cached landmarks, so motion stays smooth).
                detect_every = {160: 3, 320: 2}.get(opts.det_size, 1)

                try:
                    source_face = self._get_source_face()
                    if source_face is None:
                        # no valid source, just passthrough
                        out = frame
                    else:
                        temp_frame = frame.copy()
                        if opts.live_mirror:
                            temp_frame = cv2.flip(temp_frame, 1)

                        # adaptive detection cadence; options changes force a fresh detect
                        detect_tick = (detect_tick + 1) % detect_every
                        if detect_tick == 0:
                            t0 = time.perf_counter()
                            if opts.many_faces:
                                cached_many_faces = detect_many_faces_fast(temp_frame)
                                cached_target_face = None
                            else:
                                detected = detect_one_face_fast(temp_frame)
                                cached_many_faces = None
                                if detected is not None:
                                    cached_target_face = detected
                                    last_face_at = time.monotonic()
                                elif cached_target_face is not None and time.monotonic() - last_face_at > FACE_LOSS_GRACE_S:
                                    # Face genuinely gone: stop pasting a stale swap.
                                    cached_target_face = None
                                # else: hold the last face through a brief miss so the
                                # output doesn't flash back to the unswapped frame.
                            if (cached_target_face is not None or cached_many_faces) and masking_needs_landmarks():
                                ensure_landmarks(temp_frame, cached_many_faces or cached_target_face)
                            detect_ms = detect_ms * 0.7 + (time.perf_counter() - t0) * 1000 * 0.3

                        t_swap = time.perf_counter()
                        for fp in frame_processors:
                            if fp.NAME == "DLC.FACE-SWAPPER":
                                swapped_bboxes = []
                                if opts.many_faces and cached_many_faces:
                                    result = temp_frame.copy()
                                    for t_face in cached_many_faces:
                                        result = fp.swap_face(source_face, t_face, result)
                                        if hasattr(t_face, "bbox") and t_face.bbox is not None:
                                            swapped_bboxes.append(t_face.bbox.astype(int))
                                    temp_frame = result
                                elif cached_target_face is not None:
                                    if modules.globals.live_async_swap:
                                        if async_swapper is None:
                                            async_swapper = fp.AsyncLiveSwapper()
                                        temp_frame = async_swapper.swap(source_face, cached_target_face, temp_frame)
                                    else:
                                        temp_frame = fp.swap_face(source_face, cached_target_face, temp_frame)
                                    if hasattr(cached_target_face, "bbox") and cached_target_face.bbox is not None:
                                        swapped_bboxes.append(cached_target_face.bbox.astype(int))
                                temp_frame = fp.apply_post_processing(temp_frame, swapped_bboxes)
                            elif fp.NAME == "DLC.FACE-ENHANCER":
                                if opts.face_enhancer:
                                    temp_frame = fp.process_frame(None, temp_frame)
                            else:
                                try:
                                    temp_frame = fp.process_frame(source_face, temp_frame)
                                except Exception:
                                    pass
                        swap_ms = swap_ms * 0.7 + (time.perf_counter() - t_swap) * 1000 * 0.3
                        out = temp_frame

                    frame_count += 1
                    now = time.perf_counter()
                    if now - prev_time >= 0.5:
                        elapsed = now - prev_time
                        fps = frame_count / elapsed
                        preview_fps = preview_count / elapsed
                        frame_count = 0
                        preview_count = 0
                        prev_time = now
                        with self.lock:
                            self.fps = fps
                            self._preview_fps = preview_fps
                            self._detect_ms = detect_ms
                            self._swap_ms = swap_ms

                    # FPS/telemetry is rendered by the Flutter UI; avoid baking text
                    # into the frame (double overlay + extra per-frame pixel churn).

                    # Hand the newest swapped frame to the virtual-camera sender
                    # thread (non-blocking; latest-frame-wins).
                    if opts.virtual_cam:
                        _put_latest(self._vcam_queue, out)

                    with self.lock:
                        self._frames_processed += 1
                        self._frame_size = (out.shape[1], out.shape[0])

                    # Only encode preview JPEG when a UI is listening, and cap
                    # its rate: imencode + base64 on every frame is pure waste.
                    if has_clients:
                        now = time.perf_counter()
                        if now - last_preview_at >= 1.0 / max(1, opts.preview_fps):
                            jpg = _bgr_to_jpeg_b64(out, quality=opts.video_quality)
                            if jpg:
                                with self.lock:
                                    self._last_frame_jpeg = jpg
                                    self._last_frame_bgr = out.copy()
                                    self._frame_seq += 1
                                last_preview_at = now
                                preview_count += 1
                    elif self._frames_processed % 15 == 0:
                        # keep a recent frame for the "Save frame" action
                        with self.lock:
                            self._last_frame_bgr = out.copy()
                except Exception as e:
                    traceback.print_exc()
                    with self.lock:
                        self.last_error = str(e)
                        self.status = "Processing error"
        finally:
            if async_swapper is not None:
                try:
                    async_swapper.close()
                except Exception:
                    pass

    def get_frame(self) -> tuple[Optional[str], int]:
        with self.lock:
            return self._last_frame_jpeg, self._frame_seq

    def save_frame(self, path: str) -> str:
        with self.lock:
            frame = None if self._last_frame_bgr is None else self._last_frame_bgr.copy()
        if frame is None:
            raise ValueError("No frame available yet")
        path = os.path.abspath(os.path.expanduser(path))
        ext = os.path.splitext(path)[1].lower() or ".png"
        if ext not in (".png", ".jpg", ".jpeg", ".webp", ".bmp"):
            raise ValueError("Unsupported image format")
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        if not cv2.imwrite(path, frame):
            raise RuntimeError(f"Could not save frame to {path}")
        return path


engine = LiveEngine()
CLIENTS: set[Any] = set()


async def _safe_send(ws, msg: str, timeout: float = 0.25) -> bool:
    try:
        await asyncio.wait_for(ws.send(msg), timeout=timeout)
        return True
    except Exception:
        return False


async def broadcast_state() -> None:
    if not CLIENTS:
        return
    msg = json.dumps(engine.snapshot())
    dead = []
    for ws in list(CLIENTS):
        if not await _safe_send(ws, msg):
            dead.append(ws)
    for ws in dead:
        CLIENTS.discard(ws)


async def frame_pusher() -> None:
    last_seq = -1
    last_state_push = 0.0
    while True:
        await asyncio.sleep(0.033)  # ~30fps max push
        jpg, seq = engine.get_frame()
        if not jpg or seq == last_seq:
            # still push periodic state so telemetry stays fresh
            now = time.monotonic()
            if CLIENTS and now - last_state_push >= 1.0:
                await broadcast_state()
                last_state_push = now
            continue
        last_seq = seq
        if not CLIENTS:
            continue
        msg = json.dumps({"type": "frame", "seq": seq, "jpeg": jpg})
        dead = []
        for ws in list(CLIENTS):
            if not await _safe_send(ws, msg, timeout=0.15):
                dead.append(ws)
        for ws in dead:
            CLIENTS.discard(ws)
        now = time.monotonic()
        if CLIENTS and now - last_state_push >= 1.0:
            await broadcast_state()
            last_state_push = now


async def handle_cmd(ws, data: dict[str, Any]) -> None:
    cmd = data.get("cmd")
    try:
        if cmd == "get_state":
            await _safe_send(ws, json.dumps(engine.snapshot()))
        elif cmd == "list_cameras":
            cams = await asyncio.to_thread(_list_cameras)
            await _safe_send(ws, json.dumps({"type": "cameras", "items": cams}))
        elif cmd == "list_virtual_cameras":
            cams = await asyncio.to_thread(_list_virtual_cameras)
            await _safe_send(ws, json.dumps({"type": "virtual_cameras", "items": cams}))
        elif cmd == "virtual_cam_status":
            support = await asyncio.to_thread(virtual_cam_support)
            await _safe_send(ws, json.dumps({"type": "virtual_cam_status", **support}))
        elif cmd == "set_source":
            await asyncio.to_thread(engine.set_source, str(data.get("path", "")))
            await broadcast_state()
        elif cmd == "set_source_data":
            # Accept a base64 data URL from the native file picker.
            import hashlib, tempfile
            name = os.path.basename(str(data.get("name", "source.jpg"))) or "source.jpg"
            safe_name = "".join(c for c in name if c.isalnum() or c in "._-")[:80] or "source.jpg"
            data_url = str(data.get("data_url", ""))
            if "," not in data_url:
                raise ValueError("Invalid image data")
            _, b64 = data_url.split(",", 1)
            raw = base64.b64decode(b64, validate=False)
            if not raw or len(raw) > 20 * 1024 * 1024:
                raise ValueError("Image data is empty or larger than 20 MB")
            tmp_dir = os.path.join(tempfile.gettempdir(), "heimacam")
            os.makedirs(tmp_dir, exist_ok=True)
            digest = hashlib.sha256(raw).hexdigest()[:12]
            path = os.path.join(tmp_dir, f"{digest}_{safe_name}")
            with open(path, "wb") as f:
                f.write(raw)
            await asyncio.to_thread(engine.set_source, path)
            await broadcast_state()
        elif cmd == "set_options":
            engine.set_options(data.get("options") or {})
            await broadcast_state()
        elif cmd == "start":
            cam = _as_int(data.get("camera_index", 0), 0, 64, 0)
            if data.get("options"):
                engine.set_options(data.get("options") or {})
            await asyncio.to_thread(engine.start, cam)
            await broadcast_state()
        elif cmd == "stop":
            await asyncio.to_thread(engine.stop)
            await broadcast_state()
        elif cmd == "set_virtual_cam":
            engine.set_options({"virtual_cam": _as_bool(data.get("enabled", False))})
            await broadcast_state()
        elif cmd == "save_frame":
            path = await asyncio.to_thread(engine.save_frame, str(data.get("path", "")))
            await _safe_send(ws, json.dumps({"type": "saved", "path": path}))
        elif cmd == "ping":
            await _safe_send(ws, json.dumps({"type": "pong"}))
        else:
            await _safe_send(ws, json.dumps({"type": "error", "message": f"Unknown cmd: {cmd}"}))
    except Exception as e:
        traceback.print_exc()
        with engine.lock:
            engine.last_error = str(e)
        await _safe_send(ws, json.dumps({"type": "error", "message": str(e)}))
        await broadcast_state()


async def ws_handler(ws):
    CLIENTS.add(ws)
    try:
        await _safe_send(ws, json.dumps(engine.snapshot()))
        async for raw in ws:
            try:
                data = json.loads(raw)
            except Exception:
                await _safe_send(ws, json.dumps({"type": "error", "message": "Invalid JSON"}))
                continue
            if not isinstance(data, dict):
                await _safe_send(ws, json.dumps({"type": "error", "message": "Expected a JSON object"}))
                continue
            await handle_cmd(ws, data)
    except websockets.exceptions.ConnectionClosed:
        # Client disappeared without a close frame (app killed, network drop).
        # Normal — no need to spam the log with a traceback.
        pass
    finally:
        CLIENTS.discard(ws)


def _http_response(status: int, reason: str, body: bytes, content_type: str):
    from websockets.http11 import Response
    from websockets.datastructures import Headers
    hdrs = Headers([
        ("Content-Type", content_type),
        ("Content-Length", str(len(body))),
        ("Cache-Control", "no-store"),
        ("Connection", "close"),
    ])
    return Response(status, reason, hdrs, body)


def http_handler(connection, request):
    """Health-check endpoint only. HeimaoCam is a desktop app, not a website."""
    try:
        path = getattr(request, "path", "")
        headers = getattr(request, "headers", {})
        upgrade = str(headers.get("Upgrade", "")).lower()
    except Exception:
        path, upgrade = "", ""
    if upgrade == "websocket":
        return None
    if path == "/health":
        return _http_response(200, "OK", b"ok", "text/plain; charset=utf-8")
    return _http_response(404, "Not Found", b"not found", "text/plain; charset=utf-8")


async def main_async() -> None:
    print(f"[backend] HeimaoCam backend {modules.metadata.version}", flush=True)
    print(f"[backend] ws://{HOST}:{PORT}", flush=True)
    # default providers
    modules.globals.execution_providers = modules.globals.execution_providers or ["CPUExecutionProvider"]
    async with websockets.serve(ws_handler, HOST, PORT, max_size=24 * 1024 * 1024, process_request=http_handler):
        await frame_pusher()


def _configure_cpu_threads() -> None:
    """Cap ONNX Runtime's OpenMP thread pool to physical cores.

    inswapper's conv matmuls get *slower* past the physical-core count on
    hyperthreaded, low-power CPUs (measured on an i5-8250U: 4 threads ≈ 1.4s
    vs 8 threads ≈ 1.55s per swap). Only applied when the user has not already
    set OMP_NUM_THREADS / ORT_NUM_THREADS themselves.
    """
    if "OMP_NUM_THREADS" in os.environ or "ORT_NUM_THREADS" in os.environ:
        return
    try:
        import psutil
        physical = psutil.cpu_count(logical=False)
    except Exception:
        physical = None
    if not physical:
        physical = max(1, (os.cpu_count() or 2) // 2)
    threads = str(max(1, int(physical)))
    os.environ["OMP_NUM_THREADS"] = threads
    os.environ["ORT_NUM_THREADS"] = threads
    print(f"[backend] CPU threads capped to {threads} physical cores", flush=True)


def _default_execution_providers() -> list[str]:
    """Auto-select the accelerator: CUDA when a real NVIDIA GPU exists, else CPU.

    Honors DLC_EXECUTION_PROVIDER (comma-separated) when set, so users can
    force a provider without editing code.
    """
    prov = os.environ.get("DLC_EXECUTION_PROVIDER")
    if prov:
        return [p.strip() for p in prov.split(",") if p.strip()]
    try:
        from modules import platform_info
        if platform_info.accelerator_label() == "CUDA (NVIDIA)":
            return ["CUDAExecutionProvider", "CPUExecutionProvider"]
    except Exception:
        pass
    return ["CPUExecutionProvider"]


def main() -> None:
    _configure_cpu_threads()
    # minimal globals init (no UI, no argparse)
    modules.globals.frame_processors = ["face_swapper"]
    modules.globals.execution_providers = _default_execution_providers()
    print(f"[backend] execution providers: {modules.globals.execution_providers}", flush=True)
    try:
        asyncio.run(main_async())
    except KeyboardInterrupt:
        pass
    finally:
        try:
            engine.stop()
        except Exception:
            pass


if __name__ == "__main__":
    main()
