param(
    [switch]$AllAbis
)

$ErrorActionPreference = "Stop"

# Pastikan cargo/rustup berada di PATH untuk sesi PowerShell ini.
$cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
if (Test-Path $cargoBin) {
    $env:Path = "$cargoBin;$env:Path"
}

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    throw "cargo tidak ditemukan. Instal Rust terlebih dahulu (rustup)."
}

# Deteksi ANDROID_NDK_HOME otomatis jika belum disetel.
if (-not $env:ANDROID_NDK_HOME -or -not (Test-Path $env:ANDROID_NDK_HOME)) {
    $ndkRoots = @(
        "C:\Android\sdk\ndk",
        (Join-Path $env:LOCALAPPDATA "Android\Sdk\ndk")
    )
    $latestNdk = $null
    foreach ($root in $ndkRoots) {
        if (Test-Path $root) {
            $candidate = Get-ChildItem $root -Directory |
                Sort-Object Name -Descending |
                Select-Object -First 1
            if ($candidate) {
                $latestNdk = $candidate.FullName
                break
            }
        }
    }
    if (-not $latestNdk) {
        throw "Android NDK tidak ditemukan. Setel ANDROID_NDK_HOME terlebih dahulu."
    }
    $env:ANDROID_NDK_HOME = $latestNdk
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$crateDir = Join-Path $repoRoot "rust\galliera_core"
$outDir = Join-Path $repoRoot "android\app\src\main\jniLibs"

$abiArgs = @("-t", "arm64-v8a")
if ($AllAbis) {
    $abiArgs += @("-t", "armeabi-v7a")
}

Write-Host "Menggunakan ANDROID_NDK_HOME=$env:ANDROID_NDK_HOME"
Write-Host "Membangun galliera_core untuk Android (platform 24)..."

Push-Location $crateDir
try {
    & cargo ndk @abiArgs --platform 24 -o $outDir build --release
    if ($LASTEXITCODE -ne 0) {
        throw "cargo ndk build gagal dengan exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

Write-Host "Selesai! Output di $outDir"
Get-ChildItem $outDir -Recurse -Filter "libgalliera_core.so" |
    Select-Object FullName, @{Name = "SizeKB"; Expression = { [math]::Round($_.Length / 1KB, 1) } }
