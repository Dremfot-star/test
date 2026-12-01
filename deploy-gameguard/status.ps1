# ============================================================
#  status.ps1 —— 查看 GameGuard 状态（守卫 + 看门狗 + 今日时长）
# ============================================================
$ErrorActionPreference = 'SilentlyContinue'
$cfgPath = Join-Path $PSScriptRoot 'config.json'
$cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json

function Convert-ToMinutes([string]$HHmm) {
    $p = $HHmm.Split(':'); return ([int]$p[0] * 60 + [int]$p[1])
}
$s = Convert-ToMinutes $cfg.startTime
$e = Convert-ToMinutes $cfg.endTime

$now = Get-Date
$cur = $now.Hour * 60 + $now.Minute
$inWin = if ($s -le $e) { $cur -ge $s -and $cur -lt $e } else { $cur -ge $s -or $cur -lt $e }
$allowedNow = $true
if ($cfg.allowedWindow) {
    $as = Convert-ToMinutes $cfg.allowedWindow.startTime
    $ae = Convert-ToMinutes $cfg.allowedWindow.endTime
    if ($as -le $ae) { $allowedNow = ($cur -ge $as -and $cur -lt $ae) } else { $allowedNow = ($cur -ge $as -or $cur -lt $ae) }
} else { $allowedNow = -not $inWin }

$limitMin = 180.0; if ($null -ne $cfg.dailyLimitMinutes) { $limitMin = [double]$cfg.dailyLimitMinutes }
$graceMin = 10.0;  if ($null -ne $cfg.offlineGraceMinutes) { $graceMin = [double]$cfg.offlineGraceMinutes }

function Format-Duration([double]$Seconds) {
    $ts = [TimeSpan]::FromSeconds($Seconds)
    if ($ts.TotalHours -ge 1) { return ('{0} 小时 {1} 分' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes) }
    return ('{0} 分 {1} 秒' -f $ts.Minutes, $ts.Seconds)
}

$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
$stateFile = Join-Path $logDir 'playtime.json'
$beatFile = Join-Path $logDir 'watchdog.beat'
$pauseFile = Join-Path $logDir 'paused.flag'

function Test-FreeTime {
    param([datetime]$t)
    $u = $cfg.unrestrictedWeeklyWindow
    if (-not $u) { return $false }
    $dowMap = @{ Sunday = 0; Monday = 1; Tuesday = 2; Wednesday = 3; Thursday = 4; Friday = 5; Saturday = 6 }
    $sd = $dowMap[[string]$u.startDay]
    $ed = $dowMap[[string]$u.endDay]
    if ($null -eq $sd -or $null -eq $ed) { return $false }
    $sMin = Convert-ToMinutes $u.startTime
    $eMin = Convert-ToMinutes $u.endTime
    $nowPos = [int]$t.DayOfWeek * 1440 + $t.Hour * 60 + $t.Minute
    $startPos = $sd * 1440 + $sMin
    $endPos = $ed * 1440 + $eMin
    if ($startPos -le $endPos) { return ($nowPos -ge $startPos -and $nowPos -lt $endPos) }
    return ($nowPos -ge $startPos -or $nowPos -lt $endPos)
}

Write-Host ''
Write-Host '===== GameGuard 状态 =====' -ForegroundColor Cyan
Write-Host ('当前时间 : ' + $now.ToString('yyyy-MM-dd HH:mm:ss'))

# 今日时长
$sec = 0.0; $limitHit = $false; $offline = $false; $forceAt = $null
if (Test-Path $stateFile) {
    $st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$st.date -eq $now.ToString('yyyy-MM-dd')) {
        $sec = [double]$st.seconds; $limitHit = [bool]$st.limitHit
        $offline = [bool]$st.offline; $forceAt = $st.forceAt
    }
}
$leftMin = [math]::Max(0, [math]::Round(($limitMin * 60 - $sec) / 60, 1))
Write-Host ''
Write-Host '【今日游戏时长】' -ForegroundColor Cyan
Write-Host ('  已累计 : ' + (Format-Duration $sec))
if ($limitMin -le 0) {
    Write-Host '  上限   : 已关闭（不限制每日时长）'
} else {
    Write-Host ('  上限   : ' + [int]$limitMin + ' 分钟，剩余 ' + $leftMin + ' 分钟')
}
if ($offline)        { Write-Host '  状态   : 已强制下线，今天不能再玩（明天 0:00 重置）' -ForegroundColor Red }
elseif ($limitHit -and $limitMin -gt 0) { Write-Host ('  状态   : 已满上限，等待强制下线（' + ([datetime]$forceAt).ToString('HH:mm') + '）') -ForegroundColor Yellow }
else                 { Write-Host '  状态   : 正常' -ForegroundColor Green }

Write-Host ''
$freeDay = Test-FreeTime -t $now
if ($freeDay) { $allowedNow = $true }
Write-Host '【可玩时段】' -ForegroundColor Cyan
if ($freeDay) {
    $u = $cfg.unrestrictedWeeklyWindow
    Write-Host ('  无限制时段：' + $u.startDay + ' ' + $u.startTime + ' - ' + $u.endDay + ' ' + $u.endTime + '（禁玩时段与时长上限均不生效）') -ForegroundColor Green
} elseif ($cfg.allowedWindow) {
    $warnMin = 10
    if ($null -ne $cfg.warnBeforeEndMinutes) { $warnMin = [int]$cfg.warnBeforeEndMinutes }
    Write-Host ('  每天 ' + $cfg.allowedWindow.startTime + ' - ' + $cfg.allowedWindow.endTime + '；结束前 ' + $warnMin + ' 分钟提醒，到点准时结束')
} else {
    Write-Host ('  禁玩 ' + $cfg.startTime + ' - ' + $cfg.endTime + '，宽限 ' + $cfg.graceMinutes + ' 分钟')
}
if ($allowedNow) { Write-Host '  当前 : 可以玩' -ForegroundColor Green } else { Write-Host '  当前 : 禁玩中' -ForegroundColor Red }


Write-Host ''
Write-Host '【运行状态】' -ForegroundColor Cyan
if (Test-Path $pauseFile) {
    Write-Host '  暂停标记 : 存在（GameGuard 已被 stop.ps1 暂停）' -ForegroundColor Yellow
} else {
    Write-Host '  暂停标记 : 无'
}
$wd = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('watchdog.ps1') })
$gd = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('game_guard.ps1') })
Write-Host ('  看门狗   : ' + $wd.Count + ' 个' + $(if (Test-Path $beatFile) { '，心跳 ' + (Get-Item $beatFile).LastWriteTime.ToString('HH:mm:ss') } else { '' }))
$ch = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('hourly_chime.ps1') })
$hcCfg = $cfg.hourlyChime
$chimeText = '未配置'
if ($hcCfg) {
    $chimeText = $(if ($hcCfg.enabled) { '已启用' } else { '已禁用' })
    if ($hcCfg.quietHours) { $chimeText += '，安静时段 ' + (@($hcCfg.quietHours) -join '/') }
}
$nextHour = (Get-Date).Date.AddHours((Get-Date).Hour).AddHours(1)
Write-Host ('  整点报时 : ' + $ch.Count + ' 个，' + $chimeText + '，下次 ' + $nextHour.ToString('HH:mm'))
Write-Host ('  守卫     : ' + $gd.Count + ' 个' + $(if (Test-Path $stateFile) { '，心跳 ' + (Get-Item $stateFile).LastWriteTime.ToString('HH:mm:ss') } else { '' }))
if (Test-Path $beatFile) {
    $age = ($now - (Get-Item $beatFile).LastWriteTime).TotalSeconds
    if ($age -gt 90) { Write-Host ('  ⚠ 看门狗心跳已过期 ' + [int]$age + ' 秒') -ForegroundColor Yellow }
}
if (Test-Path $stateFile) {
    $age2 = ($now - (Get-Item $stateFile).LastWriteTime).TotalSeconds
    if ($age2 -gt 90) { Write-Host ('  ⚠ 守卫心跳已过期 ' + [int]$age2 + ' 秒（看门狗应会拉起）') -ForegroundColor Yellow }
}

Write-Host ''
Write-Host '【当前命中的游戏进程】' -ForegroundColor Cyan
$found = 0
foreach ($p in (Get-CimInstance Win32_Process | Select-Object ProcessId, Name, ExecutablePath)) {
    $hit = $false
    if ($p.ExecutablePath) {
        foreach ($r in $cfg.roots) {
            if ($p.ExecutablePath.StartsWith($r, [System.StringComparison]::OrdinalIgnoreCase)) { $hit = $true; break }
        }
    }
    if (-not $hit) { foreach ($n in $cfg.names) { if ($p.Name -ieq $n) { $hit = $true; break } } }
    if ($hit) {
        $found++
        $tag = ''
        if (@($cfg.excludeFromPlaytime) -contains $p.Name) { $tag = '（不计时长）' }
        Write-Host ('    ' + $p.Name + '  (PID ' + $p.ProcessId + ') ' + $tag)
    }
}
if ($found -eq 0) { Write-Host '    （无）' -ForegroundColor DarkGray }

Write-Host ''
foreach ($lf in @(@('guard.log','守卫'), @('watchdog.log','看门狗'))) {
    $path = Join-Path $logDir $lf[0]
    if (Test-Path $path) {
        Write-Host ('【' + $lf[1] + '日志 最近 5 条】') -ForegroundColor Cyan
        Get-Content $path -Encoding UTF8 -Tail 5 | ForEach-Object { Write-Host ('    ' + $_) -ForegroundColor DarkGray }
    }
}
Write-Host ''
