# ============================================================
#  uninstall.ps1 —— 卸载 GameGuard（需输入监管密钥）
#  顺序：密钥校验 → 写暂停标记 → 停看门狗/守卫 → 删自启 → 可选删目录
#  用法：powershell -ExecutionPolicy Bypass -File uninstall.ps1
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

Write-Host '===== 卸载 GameGuard（需密钥） =====' -ForegroundColor Cyan
$secure = Read-Host '请输入监管密钥' -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
$plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

if (-not (Test-Key -InputKey $plain)) {
    Write-Host ''
    Write-Host '密钥错误，拒绝卸载。' -ForegroundColor Red
    exit 2
}

Write-Host '密钥正确，继续。' -ForegroundColor Green

$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $logDir 'paused.flag'),
    ('uninstall at {0:o}' -f (Get-Date)), (New-Object System.Text.UTF8Encoding($false)))

$taskName = 'GameGuard'
Write-Host '== 删除计划任务（若存在） ==' -ForegroundColor Cyan
if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $taskName
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    Write-Host '  已删除计划任务。'
} else { Write-Host '  无计划任务。' }

Write-Host '== 删除启动文件夹快捷方式 ==' -ForegroundColor Cyan
$startup = [Environment]::GetFolderPath('Startup')
$lnk = Join-Path $startup 'GameGuard.lnk'
if (Test-Path $lnk) { Remove-Item $lnk -Force; Write-Host ('  已删除：' + $lnk) }
foreach ($extra in @('GameGuard-Chime.lnk', 'GameGuard-DisplayOff.lnk')) {
    $x = Join-Path $startup $extra
    if (Test-Path $x) { Remove-Item $x -Force; Write-Host ('  已删除：' + $x) }
}
else { Write-Host '  无启动快捷方式。' }

Write-Host '== 结束看门狗与守卫 ==' -ForegroundColor Cyan
foreach ($name in @('watchdog.ps1', 'game_guard.ps1', 'hourly_chime.ps1', 'display_off.ps1')) {
    $n = 0
    foreach ($proc in (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'")) {
        if ($proc.CommandLine -and $proc.CommandLine.Contains($name)) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
            $n++
        }
    }
    Write-Host ('  ' + $name + '：' + $n + ' 个进程已结束')
}

Write-Host '== 删除程序目录（可选） ==' -ForegroundColor Cyan
$answer = Read-Host ("是否删除整个目录 {0} ？(y/N)" -f $PSScriptRoot)
if ($answer -eq 'y' -or $answer -eq 'Y') {
    Set-Location $env:TEMP
    Remove-Item $PSScriptRoot -Recurse -Force
    Write-Host '  已删除目录。' -ForegroundColor Green
} else {
    Write-Host '  保留目录（含密钥文件 p）。日志：%LOCALAPPDATA%\GameGuard' -ForegroundColor Yellow
}

Write-Host '卸载完成。' -ForegroundColor Green
