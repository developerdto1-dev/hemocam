# HeimaoCam — Flutter desktop UI

UI Flutter (desktop) untuk HeimaoCam. Mesin face-swap tetap Python; aplikasi
Flutter ini hanya berbicara ke backend lokal (`backend_server.py`) melalui
WebSocket `ws://127.0.0.1:8765`.

## Prasyarat

1. Backend Python berjalan: dari root repo jalankan `./run_backend.sh`.
2. Flutter SDK terpasang (Linux desktop toolchain: `clang`, `cmake`, `ninja`,
   `pkg-config`, `libgtk-3-dev`).

## Jalankan

```bash
cd flutter_app
flutter pub get
flutter run -d linux
```

Aplikasi otomatis mencoba tersambung ke `ws://127.0.0.1:8765`. Jika backend
belum jalan, klik tombol **Start backend** (menjalankan `backend_server.py`
dari root repo).

## Fitur UI

- Pilih gambar sumber (hot-swap: bisa diganti saat live berjalan, wajah langsung ikut).
- Pilih kamera, Start/Stop live, mirror, many-faces, mouth-mask, face-enhancer.
- Virtual camera (video call) — memakai `pyvirtualcam` + `v4l2loopback`.
- Preview live ter-stream sebagai JPEG.

## Branding

Logo di `assets/logo.png` (dan `assets/logo_256.png`). Sumber asli:
`Cool Cat Camera Mascot Logo.png` di root repo.
