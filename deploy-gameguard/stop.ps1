# ============================================================
#  stop.ps1 —— 凭密钥暂停 GameGuard（守卫 + 看门狗）
#  用法：powershell -ExecutionPolicy Bypass -File stop.ps1
#  恢复：install.ps1（会清除暂停标记并重新拉起）
# ============================================================
$ErrorActionPreference = 'SilentlyContinue'

$keyFile = Join-Path $PSScriptRoot 'p'
if (-not (Test-Path $keyFile)) {
    Write-Host ('找不到密钥文件：' + $keyFile) -ForegroundColor Red
    Write-Host '请先运行 keygen.ps1 生成密钥。' -ForegroundColor Yellow
    exit 1
}

function Test-Key {
    param([string]$InputKey)
    $p = Get-Content $keyFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $salt = [Convert]::FromBase64String($p.salt)
    $expect = [Convert]::FromBase64String($p.hash)
    try {
        $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes(
            $InputKey, $salt, [int]$p.iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    } catch {
        $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($InputKey, $salt, [int]$p.iterations)
    }
    $actual = $kdf.GetBytes(32)
    if ($actual.Length -ne $expect.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $actual.Length; $i++) { $diff = $diff -bor ($actual[$i] -bxor $expect[$i]) }
    return ($diff -eq 0)
}

Write-Host '===== 暂停 GameGuard =====' -ForegroundColor Cyan
$secure = Read-Host '请输入监管密钥' -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
$plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

if (-not (Test-Key -InputKey $plain)) {
    Write-Host ''
    Write-Host '密钥错误，操作被拒绝。' -ForegroundColor Red
    exit 2
}

$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$pauseFile = Join-Path $logDir 'paused.flag'
[System.IO.File]::WriteAllText($pauseFile,
    ('paused at {0:o}' -f (Get-Date)), (New-Object System.Text.UTF8Encoding($false)))
Write-Host '已写入暂停标记（paused.flag），看门狗不会再拉起守卫。' -ForegroundColor Green

# 先停看门狗，再停守卫，避免互相拉起
foreach ($name in @('watchdog.ps1', 'game_guard.ps1', 'hourly_chime.ps1', 'display_off.ps1')) {
    $n = 0
    foreach ($proc in (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'")) {
        if ($proc.CommandLine -and $proc.CommandLine.Contains($name)) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
            $n++
        }
    }
    Write-Host ('  已停止 ' + $name + '：' + $n + ' 个进程')
}

Write-Host ''
Write-Host 'GameGuard 已暂停。恢复运行：' -ForegroundColor Yellow
Write-Host ('  powershell -ExecutionPolicy Bypass -File "' + $PSScriptRoot + '\install.ps1"')
Write-Host '（install.ps1 会删除 paused.flag 并重新拉起守卫与看门狗）' -ForegroundColor Yellow

