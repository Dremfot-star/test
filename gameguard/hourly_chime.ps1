# ============================================================
#  hourly_chime.ps1 —— GameGuard 整点报时
#  每到整点：播放钟声 + 弹一条系统通知（"现在是 20:00"）
#  配置来自 config.json 的 hourlyChime 段；支持安静时段。
#  用法：
#    powershell -ExecutionPolicy Bypass -File hourly_chime.ps1        # 常驻
#    powershell -ExecutionPolicy Bypass -File hourly_chime.ps1 -Test  # 立刻响一次
#    powershell -ExecutionPolicy Bypass -File hourly_chime.ps1 -DryRun# 只打印计划不等待
# ============================================================
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'),
    [switch]$Test,
    [switch]$DryRun
)

$ErrorActionPreference = 'SilentlyContinue'
$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logFile = Join-Path $logDir 'chime.log'

function Write-Log([string]$m) {
    Add-Content -Path $logFile -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $m) -Encoding UTF8
}

# ---------- 配置 ----------
$cfg = Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$hc = $cfg.hourlyChime
$enabled = $true
$soundFile = Join-Path $env:WINDIR 'Media\chimes.wav'
$showToast = $true
$quietHours = @()
if ($hc) {
    if ($null -ne $hc.enabled)   { $enabled = [bool]$hc.enabled }
    if ($hc.sound)               { $soundFile = [string]$hc.sound }
    if ($null -ne $hc.toast)     { $showToast = [bool]$hc.toast }
    if ($hc.quietHours)          { $quietHours = @($hc.quietHours) }
}

function Convert-ToMinutes([string]$hhmm) {
    $p = $hhmm.Split(':')
    return ([int]$p[0] * 60 + [int]$p[1])
}

function Test-Quiet([datetime]$t) {
    $cur = $t.Hour * 60 + $t.Minute
    foreach ($r in $quietHours) {
        $parts = $r.Split('-')
        if ($parts.Count -ne 2) { continue }
        $s = Convert-ToMinutes $parts[0].Trim()
        $e = Convert-ToMinutes $parts[1].Trim()
        if ($s -le $e) { if ($cur -ge $s -and $cur -lt $e) { return $true } }
        else { if ($cur -ge $s -or $cur -lt $e) { return $true } }
    }
    return $false
}

function Get-NextHour([datetime]$t) {
    return $t.Date.AddHours($t.Hour).AddHours(1)
}

# ---------- 通知（静音 Toast，声音由 SoundPlayer 单独播） ----------
function Show-ChimeToast([string]$text) {
    if (-not $showToast) { return }
    $xmlString = '<toast><visual><binding template="ToastGeneric"><text>整点报时</text><text>' +
                 [System.Security.SecurityElement]::Escape($text) +
                 '</text></binding></visual><audio silent="true"/></toast>'
    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml($xmlString)
        $toast = New-Object Windows.UI.Notifications.ToastNotification $xml
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('GameGuard').Show($toast)
    } catch { }
}

function Invoke-Chime([datetime]$t) {
    $text = '现在是 {0:HH:mm}' -f $t
    try {
        if (Test-Path $soundFile) {
            $player = New-Object System.Media.SoundPlayer $soundFile
            $player.PlaySync()
        } else {
            [System.Media.SystemSounds]::Asterisk.Play()
        }
    } catch { }
    Show-ChimeToast $text
    Write-Log ('整点报时：' + $text)
}

# ---------- 测试 / 计划打印 ----------
if ($Test) {
    Invoke-Chime (Get-Date)
    Write-Host '已播放一次整点报时（钟声 + 通知）'
    return
}

if ($DryRun) {
    $next = Get-NextHour (Get-Date)
    Write-Host ('配置：enabled=' + $enabled + '  sound=' + $soundFile + '  toast=' + $showToast)
    Write-Host ('安静时段：' + $(if ($quietHours.Count) { $quietHours -join ', ' } else { '无' }))
    Write-Host ('下次报时：' + $next.ToString('yyyy-MM-dd HH:mm:ss') + '（' + [int](($next - (Get-Date)).TotalMinutes) + ' 分钟后）')
    Write-Host ('该时刻是否安静：' + (Test-Quiet $next))
    return
}

if (-not $enabled) {
    Write-Log '整点报时已禁用（config.hourlyChime.enabled = false），退出'
    return
}

# ---------- 单实例（文件独占锁，比互斥量可靠） ----------
$lockFile = Join-Path $logDir 'chime.lock'
try {
    $lockStream = [System.IO.File]::Open($lockFile,
        [System.IO.FileMode]::OpenOrCreate,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::None)
} catch {
    Write-Log '已有报时实例在运行，本次退出'
    return
}

Write-Log ('整点报时启动：声音=' + $soundFile + '，通知=' + $showToast + '，安静时段=' + $(if ($quietHours.Count) { $quietHours -join ',' } else { '无' }))

while ($true) {
    $now = Get-Date
    $next = Get-NextHour $now
    $wait = ($next - $now).TotalSeconds
    if ($wait -lt 1) { $wait = 1 }

    # 分片睡眠（应对休眠/改时间），最后 2 秒精确等待
    while ($true) {
        $now = Get-Date
        $remain = ($next - $now).TotalSeconds
        if ($remain -le 0) { break }
        if ($remain -lt 2) { Start-Sleep -Milliseconds ([int]($remain * 1000)); continue }
        Start-Sleep -Seconds ([int][math]::Min(30, $remain - 1))
    }

    $now = Get-Date
    # 若因休眠错过本整点超过 2 分钟，则跳过（不补报）
    if (($now - $next).TotalMinutes -gt 2) {
        Write-Log ('错过整点 ' + $next.ToString('HH:mm') + '（当前 ' + $now.ToString('HH:mm') + '），跳过')
        continue
    }
    if (Test-Quiet $now) {
        Write-Log ('整点 ' + $now.ToString('HH:mm') + ' 处于安静时段，跳过')
        continue
    }
    Invoke-Chime $now
}
