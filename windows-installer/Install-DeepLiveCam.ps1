$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$AppName = "Deep-Live-Cam"
$RepoUrl = "https://github.com/hacksider/Deep-Live-Cam.git"
$InstallRoot = Join-Path $env:LOCALAPPDATA $AppName
$RepoDir = Join-Path $InstallRoot "app"
$ModelsDir = Join-Path $RepoDir "models"
$VenvDir = Join-Path $RepoDir "venv"
$LogDir = Join-Path $InstallRoot "logs"
$LogFile = Join-Path $LogDir ("install-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

New-Item -ItemType Directory -Force -Path $InstallRoot, $LogDir | Out-Null
Start-Transcript -Path $LogFile -Append | Out-Null

function Write-Step($msg) { Write-Host "`n=== $msg ===" -ForegroundColor Cyan }
function Test-Cmd($name) { return [bool](Get-Command $name -ErrorAction SilentlyContinue) }

try {
    Write-Step "Cek prasyarat"
    if (-not (Test-Cmd "git")) { throw "Git tidak ditemukan. Install Git for Windows dulu: https://git-scm.com/download/win" }

    $pythonCmd = $null
    foreach ($cand in @("python", "py")) {
        if (Test-Cmd $cand) { $pythonCmd = $cand; break }
    }
    if (-not $pythonCmd) { throw "Python tidak ditemukan. Install Python 3.11-3.14 (disarankan 3.12/3.14) lalu centang 'Add to PATH'." }

    $pyVersionText = & $pythonCmd --version 2>&1
    Write-Host "Python: $pyVersionText"
    $pythonExe = $null
    if ($pythonCmd -eq "py") {
        foreach ($args in @("-3.12","-3.11","-3.14","-3")) {
            & py $args --version *> $null
            if ($LASTEXITCODE -eq 0) { $pythonExe = @("py", $args); break }
        }
        if (-not $pythonExe) { throw "Python 3.x tidak ditemukan via launcher py." }
    } else {
        $pythonExe = @("python")
    }

    Write-Step "Ambil source code"
    New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
    if (Test-Path (Join-Path $RepoDir ".git")) {
        Write-Host "Repo sudah ada, update..."
        Push-Location $RepoDir
        git pull --ff-only
        Pop-Location
    } else {
        if (Test-Path $RepoDir) { Remove-Item -Recurse -Force $RepoDir }
        git clone --depth 1 $RepoUrl $RepoDir
    }

    Write-Step "Terapkan patch lokal (kompatibilitas)"
    foreach ($name in @("core.py", "platform_info.py", "ui.py")) {
        $patchFile = Join-Path $PSScriptRoot ("patches\modules\" + $name)
        if (Test-Path $patchFile) {
            Copy-Item -Force $patchFile (Join-Path $RepoDir ("modules\" + $name))
            Write-Host "Patch $name diterapkan."
        }
    }

    Write-Step "Buat virtual environment"
    if (-not (Test-Path (Join-Path $VenvDir "Scripts\python.exe"))) {
        if ($pythonExe.Count -gt 1) {
            & $pythonExe[0] $pythonExe[1] -m venv $VenvDir
        } else {
            & $pythonExe[0] -m venv $VenvDir
        }
    }
    $venvPy = Join-Path $VenvDir "Scripts\python.exe"
    & $venvPy -m pip install --upgrade pip setuptools wheel

    Write-Step "Install dependencies (CPU default)"
    Push-Location $RepoDir
    & $venvPy -m pip install -r requirements.txt
    Pop-Location

    Write-Step "Download model"
    New-Item -ItemType Directory -Force -Path $ModelsDir | Out-Null
    $models = @(
        @{ Name = "inswapper_128_fp16.onnx"; Url = "https://huggingface.co/hacksider/deep-live-cam/resolve/main/inswapper_128_fp16.onnx?download=true" },
        @{ Name = "gfpgan-1024.onnx"; Url = "https://huggingface.co/hacksider/deep-live-cam/resolve/main/gfpgan-1024.onnx?download=true" }
    )
    foreach ($m in $models) {
        $dest = Join-Path $ModelsDir $m.Name
        if ((Test-Path $dest) -and ((Get-Item $dest).Length -gt 1MB)) {
            Write-Host "Model sudah ada: $($m.Name)"
            continue
        }
        Write-Host "Mengunduh $($m.Name) ..."
        Invoke-WebRequest -Uri $m.Url -OutFile $dest -UseBasicParsing
    }

    Write-Step "Buat launcher"
    $runCpu = Join-Path $RepoDir "Run-DeepLiveCam-CPU.bat"
    @"
@echo off
setlocal
cd /d "%~dp0"
set "PYTHON_EXE=%~dp0venv\Scripts\python.exe"
if not exist "%PYTHON_EXE%" (
  echo Virtual env tidak ditemukan. Jalankan Install-DeepLiveCam.bat lagi.
  pause
  exit /b 1
)
"%PYTHON_EXE%" run.py --execution-provider cpu %*
pause
"@ | Set-Content -Path $runCpu -Encoding ASCII

    $runCuda = Join-Path $RepoDir "Run-DeepLiveCam-NVIDIA-CUDA.bat"
    @"
@echo off
setlocal
cd /d "%~dp0"
set "PYTHON_EXE=%~dp0venv\Scripts\python.exe"
if not exist "%PYTHON_EXE%" (
  echo Virtual env tidak ditemukan. Jalankan Install-DeepLiveCam.bat lagi.
  pause
  exit /b 1
)
"%PYTHON_EXE%" -m pip install -r requirements-cuda.txt
"%PYTHON_EXE%" run.py --execution-provider cuda %*
pause
"@ | Set-Content -Path $runCuda -Encoding ASCII

    $runDml = Join-Path $RepoDir "Run-DeepLiveCam-DirectML.bat"
    @"
@echo off
setlocal
cd /d "%~dp0"
set "PYTHON_EXE=%~dp0venv\Scripts\python.exe"
if not exist "%PYTHON_EXE%" (
  echo Virtual env tidak ditemukan. Jalankan Install-DeepLiveCam.bat lagi.
  pause
  exit /b 1
)
"%PYTHON_EXE%" run.py --execution-provider dml %*
pause
"@ | Set-Content -Path $runDml -Encoding ASCII

    # Desktop shortcut (CPU default)
    $desktop = [Environment]::GetFolderPath("Desktop")
    $shortcutPath = Join-Path $desktop "Deep-Live-Cam (CPU).lnk"
    $wsh = New-Object -ComObject WScript.Shell
    $sc = $wsh.CreateShortcut($shortcutPath)
    $sc.TargetPath = $runCpu
    $sc.WorkingDirectory = $RepoDir
    $sc.IconLocation = "$env:SystemRoot\System32\shell32.dll,220"
    $sc.Save()

    Write-Step "Selesai"
    Write-Host "Install berhasil." -ForegroundColor Green
    Write-Host "Lokasi app : $RepoDir"
    Write-Host "Launcher   : $runCpu"
    Write-Host "Launcher   : $runCuda"
    Write-Host "Launcher   : $runDml"
    Write-Host "Shortcut desktop: $shortcutPath"
    Write-Host "Log: $LogFile"
    Write-Host ""
    Write-Host "Catatan: untuk NVIDIA, jalankan Run-DeepLiveCam-NVIDIA-CUDA.bat (butuh driver NVIDIA yang sesuai)."
}
catch {
    Write-Host "`n[INSTALL ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log: $LogFile"
    Stop-Transcript | Out-Null
    exit 1
}

Stop-Transcript | Out-Null
exit 0
