Deep-Live-Cam - Windows Easy Installer
======================================

Cara pakai (paling mudah):
1. Ekstrak ZIP ini ke folder mana saja (contoh: Desktop).
2. Klik kanan "Install-DeepLiveCam.bat" -> Run as administrator (opsional, tapi aman).
   Atau double-click saja.
3. Tunggu proses instalasi selesai (download source + dependencies + model).
4. Setelah selesai, jalankan "Deep-Live-Cam (CPU)" dari Desktop.

Yang dibutuhkan sebelum install:
- Windows 10/11 64-bit
- Git for Windows: https://git-scm.com/download/win
- Python 3.11 - 3.14 (disarankan 3.12): https://www.python.org/downloads/windows/
  Saat install Python, centang "Add Python to PATH".
- FFmpeg (disarankan): https://www.gyan.dev/ffmpeg/builds/ atau jalankan: winget install Gyan.FFmpeg
- Microsoft Visual C++ Redistributable (umumnya sudah ada): https://aka.ms/vs/17/release/vc_redist.x64.exe

Lokasi instalasi:
- %LOCALAPPDATA%\Deep-Live-Cam\app

Launcher yang dibuat:
- Run-DeepLiveCam-CPU.bat (default, paling kompatibel)
- Run-DeepLiveCam-NVIDIA-CUDA.bat (untuk GPU NVIDIA, install paket CUDA tambahan)
- Run-DeepLiveCam-DirectML.bat (untuk GPU AMD/Intel via DirectML, tergantung dukungan)

Catatan:
- Instalasi butuh internet (clone repo + download model ~600MB).
- Mode CPU berjalan tapi lebih lambat.
- Untuk webcam/live cam, pastikan kamera tidak dipakai aplikasi lain dan pilih kamera yang benar di UI.
