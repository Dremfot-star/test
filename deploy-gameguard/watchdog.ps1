# ============================================================
#  watchdog.ps1 —— GameGuard 看门狗
#  职责：发现守卫停止（心跳过期）就重新拉起；自己也提供心跳，
#        由守卫反向看护。人为停用需走 stop.ps1（密钥 + paused.flag）。
#  用法：powershell -ExecutionPolicy Bypass -File watchdog.ps1
# ============================================================
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'),
    [switch]$Once
)

$ErrorActionPreference = 'SilentlyContinue'
$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logFile = Join-Path $logDir 'watchdog.log'
$beatFile = Join-Path $logDir 'watchdog.beat'
$stateFile = Join-Path $logDir 'playtime.json'
$pauseFile = Join-Path $logDir 'paused.flag'
$guardScript = Join-Path $PSScriptRoot 'game_guard.ps1'

function Write-Log([string]$m) {
    Add-Content -Path $logFile -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $m) -Encoding UTF8
}

# 单实例
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\GameGuard-watchdog-instance', [ref]$created)
if (-not $created) { exit 0 }

Write-Log '看门狗启动'

while ($true) {
    $now = Get-Date

    if (Test-Path $pauseFile) {
        Write-Log '检测到 paused.flag，暂停看护'
        Start-Sleep -Seconds 20
        continue
    }

    [System.IO.File]::WriteAllText($beatFile, $now.ToString('o'), (New-Object System.Text.UTF8Encoding($false)))

    # 守卫心跳超过 90 秒未更新 → 认为它停了
    $stale = $true
    if (Test-Path $stateFile) {
        $age = ($now - (Get-Item $stateFile).LastWriteTime).TotalSeconds
        $stale = ($age -gt 90)
    }
    if ($stale) {
        Write-Log '守卫心跳过期，重新拉起 game_guard.ps1'
        Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
            '-File', ('"{0}"' -f $guardScript), '-ConfigPath', ('"{0}"' -f $ConfigPath)
        ) | Out-Null
        Start-Sleep -Seconds 12
    }

    if ($Once) { break }
    Start-Sleep -Seconds 20
}
