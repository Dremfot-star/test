# ============================================================
#  GameGuard —— 游戏时段守卫 + 每日游戏时长统计
#  规则一：每天 00:00-07:00 禁止游戏（先提醒，宽限后强制结束）
#  规则二：当天累计游戏满 dailyLimitMinutes（默认 180 分钟）后提醒，
#          再过 offlineGraceMinutes（默认 10 分钟）强制下线，
#          当天剩余时间不允许再启动；次日 0:00 清零重来。
#  可用 -Once 单次检查、-TestNotify 测试提醒、-DryRun 只记录不杀
# ============================================================
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'),
    [switch]$Once,
    [switch]$TestNotify,
    [switch]$DryRun,
    [string]$InstanceName = 'GameGuard'
)

$ErrorActionPreference = 'SilentlyContinue'

# ---------- 单实例锁（避免重复计时/重复提醒） ----------
if (-not $Once) {
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($true, ('Local\{0}-instance' -f $InstanceName), [ref]$createdNew)
    if (-not $createdNew) {
        Write-Host '已有 GameGuard 实例在运行，本次退出。'
        exit 0
    }
}

# ---------- 初始化 ----------
$cfg = Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logFile = Join-Path $logDir 'guard.log'
$stateFile = Join-Path $logDir 'playtime.json'
$reminderScript = Join-Path $PSScriptRoot 'reminder.ps1'
$pauseFile = Join-Path $logDir 'paused.flag'
$watchBeat = Join-Path $logDir 'watchdog.beat'
$watchdogScript = Join-Path $PSScriptRoot 'watchdog.ps1'

# 被 stop.ps1 暂停时直接退出
if (Test-Path $pauseFile) { exit 0 }

function Write-Log {
    param([string]$Message)
    $line = ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message)
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

function Trim-Log {
    if (Test-Path $logFile) {
        $all = @(Get-Content -Path $logFile -Encoding UTF8)
        if ($all.Count -gt 1200) {
            $all | Select-Object -Last 900 | Set-Content -Path $logFile -Encoding UTF8
        }
    }
}

# ---------- 配置默认值 ----------
$dailyLimitMin = 180.0
if ($null -ne $cfg.dailyLimitMinutes) { $dailyLimitMin = [double]$cfg.dailyLimitMinutes }
$offlineGraceMin = 10.0
if ($null -ne $cfg.offlineGraceMinutes) { $offlineGraceMin = [double]$cfg.offlineGraceMinutes }
$limitSeconds = $dailyLimitMin * 60
$warnAtMin = 120.0
if ($null -ne $cfg.warnAtMinutes) { $warnAtMin = [double]$cfg.warnAtMinutes }
$excludePlay = @()
if ($cfg.excludeFromPlaytime) { $excludePlay = @($cfg.excludeFromPlaytime) }

# ---------- 时长状态 ----------
function New-State {
    return [pscustomobject]@{
        date         = (Get-Date).ToString('yyyy-MM-dd')
        seconds      = 0.0
        warned       = $false     # 是否已提醒"快满 3 小时"
        limitHit     = $false     # 是否已满 3 小时并进入 10 分钟倒计时
        forceAt      = $null      # 强制下线时间点
        offline      = $false     # 是否已强制下线（当天封禁）
    }
}

function Load-State {
    if (Test-Path $stateFile) {
        try {
            $raw = Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            return [pscustomobject]@{
                date     = [string]$raw.date
                seconds  = [double]$raw.seconds
                warned   = [bool]$raw.warned
                limitHit = [bool]$raw.limitHit
                forceAt  = $raw.forceAt
                offline  = [bool]$raw.offline
            }
        } catch { }
    }
    return (New-State)
}

function Save-State {
    param($s)
    $s | ConvertTo-Json -Depth 4 | Set-Content -Path $stateFile -Encoding UTF8
}

function Format-Duration {
    param([double]$Seconds)
    $ts = [TimeSpan]::FromSeconds($Seconds)
    if ($ts.TotalHours -ge 1) {
        return ('{0} 小时 {1} 分' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes)
    }
    return ('{0} 分 {1} 秒' -f $ts.Minutes, $ts.Seconds)
}

# ---------- 时间窗判断 ----------
function Convert-ToMinutes {
    param([string]$HHmm)
    $parts = $HHmm.Split(':')
    return ([int]$parts[0] * 60 + [int]$parts[1])
}

$startMin = Convert-ToMinutes $cfg.startTime
$endMin = Convert-ToMinutes $cfg.endTime

function Test-InWindow {
    param([datetime]$Now)
    $cur = $Now.Hour * 60 + $Now.Minute
    if ($startMin -le $endMin) { return ($cur -ge $startMin -and $cur -lt $endMin) }
    return ($cur -ge $startMin -or $cur -lt $endMin)
}

# ---------- 进程枚举 ----------
function Test-AllowedTime {
    param([datetime]$t)
    $w = $cfg.allowedWindow
    if (-not $w) { return $true }
    $sMin = Convert-ToMinutes $w.startTime
    $eMin = Convert-ToMinutes $w.endTime
    $cur = $t.Hour * 60 + $t.Minute
    if ($sMin -le $eMin) { return ($cur -ge $sMin -and $cur -lt $eMin) }
    return ($cur -ge $sMin -or $cur -lt $eMin)
}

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

function Get-AllowedEndTime {
    param([datetime]$t)
    $w = $cfg.allowedWindow
    if (-not $w) { return $t.Date.AddDays(1) }
    $eMin = Convert-ToMinutes $w.endTime
    $end = $t.Date.AddMinutes($eMin)
    while ($end -le $t) { $end = $end.AddDays(1) }
    return $end
}

function Get-GameProcesses {
    $list = @()
    $procs = Get-CimInstance Win32_Process -Filter "Name <> 'System' AND Name <> 'Idle'" |
        Select-Object ProcessId, Name, ExecutablePath
    foreach ($p in $procs) {
        $path = $p.ExecutablePath
        $name = $p.Name
        $hit = $false
        if ($path) {
            foreach ($root in $cfg.roots) {
                if ($path.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { $hit = $true; break }
            }
        }
        if (-not $hit) {
            foreach ($n in $cfg.names) { if ($name -ieq $n) { $hit = $true; break } }
        }
        if ($hit) {
            $label = $name
            $prop = $cfg.labels.PSObject.Properties[$name]
            if ($prop) { $label = $prop.Value }
            $list += [pscustomobject]@{
                ProcessId = $p.ProcessId
                Name      = $name
                Path      = $path
                Label     = $label
            }
        }
    }
    return $list
}

# ---------- 提醒弹窗 ----------
function Show-Reminder {
    param([string]$Title, [string]$Message, [string]$Note, [string]$Hint, [string]$Accent = 'normal')
    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass',
        '-File', ('"{0}"' -f $reminderScript),
        '-Title', ('"{0}"' -f $Title),
        '-Message', ('"{0}"' -f $Message),
        '-Note', ('"{0}"' -f $Note),
        '-Hint', ('"{0}"' -f $Hint),
        '-Accent', $Accent
    ) | Out-Null
}

# ---------- 结束进程 ----------
function Stop-GameProcess {
    param($Proc)
    if ($DryRun) {
        Write-Log ("[DryRun] 本应结束: {0} ({1}, PID {2})" -f $Proc.Label, $Proc.Name, $Proc.ProcessId)
        return $true
    }
    $pidToKill = [int]$Proc.ProcessId
    Write-Log ("尝试结束: {0} ({1}, PID {2})" -f $Proc.Label, $Proc.Name, $pidToKill)

    # 1) 首选 Process.Kill()
    try {
        $p = Get-Process -Id $pidToKill -ErrorAction Stop
        $p.Kill()
    } catch {
        Write-Log ("  Kill() 失败: " + $_.Exception.Message)
    }
    Start-Sleep -Milliseconds 800
    if (-not (Get-Process -Id $pidToKill -ErrorAction SilentlyContinue)) {
        Write-Log ("  已结束（Kill）")
        return $true
    }

    # 2) taskkill 兜底
    $out = & taskkill.exe /F /PID $pidToKill 2>&1
    Write-Log ("  taskkill: " + (($out | Out-String).Trim() -replace "`r?`n", " | "))
    Start-Sleep -Milliseconds 800
    if (-not (Get-Process -Id $pidToKill -ErrorAction SilentlyContinue)) {
        Write-Log ("  已结束（taskkill）")
        return $true
    }

    # 3) Stop-Process 兜底
    try {
        Stop-Process -Id $pidToKill -Force -ErrorAction Stop
    } catch {
        Write-Log ("  Stop-Process 失败: " + $_.Exception.Message)
    }
    Start-Sleep -Milliseconds 800
    if (-not (Get-Process -Id $pidToKill -ErrorAction SilentlyContinue)) {
        Write-Log ("  已结束（Stop-Process）")
        return $true
    }

    Write-Log ("  !! 结束失败：进程仍在运行（可能需要管理员权限）")
    return $false
}

# ---------- 主逻辑 ----------
$state = New-State
$pt = Load-State
$today = (Get-Date).ToString('yyyy-MM-dd')
if ($pt.date -ne $today) { $pt = New-State; Save-State $pt }

$winState = @{}          # 禁玩时段内：游戏名 -> @{ First; Reminded }
$hardMode = $false
$lastWindow = $false
$lastTrim = Get-Date
$lastTick = Get-Date
$lastKillLog = Get-Date

if ($cfg.allowedWindow) {
    $rule1 = ("可玩 {0}-{1}" -f $cfg.allowedWindow.startTime, $cfg.allowedWindow.endTime)
} else {
    $rule1 = ("禁玩 {0}-{1}" -f $cfg.startTime, $cfg.endTime)
}
if ($dailyLimitMin -le 0) { $rule2 = "每日上限关闭" } else { $rule2 = ("每日上限 {0} 分钟" -f $dailyLimitMin) }
Write-Log ("守卫启动：{0}（宽限 {1} 分）；{2}；今日已累计 {3}" -f $rule1, $cfg.graceMinutes, $rule2, (Format-Duration $pt.seconds))

if ($TestNotify) {
    Show-Reminder -Title '测试提醒' -Message '这是一条测试弹窗。' -Note '6 秒后自动关闭。' `
        -Hint '（测试模式）' -Accent 'warn'
    Start-Sleep -Seconds 6
    return
}

$lastWatchCheck = Get-Date
$script:endWarned = $false
$script:offWarned = $false
$script:lastFree = $null

while ($true) {
    $now = Get-Date
    $today = $now.ToString('yyyy-MM-dd')

    # 被 stop.ps1 暂停 → 退出
    if (Test-Path $pauseFile) {
        Write-Log '检测到 paused.flag，守卫退出'
        break
    }

    # 反向看护：看门狗心跳过期则拉起它
    if (($now - $lastWatchCheck).TotalSeconds -ge 60) {
        $watchStale = $true
        if (Test-Path $watchBeat) {
            $watchStale = (($now - (Get-Item $watchBeat).LastWriteTime).TotalSeconds -gt 90)
        }
        if ($watchStale -and (Test-Path $watchdogScript)) {
            Write-Log '看门狗心跳过期，重新拉起 watchdog.ps1'
            Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
                '-File', ('"{0}"' -f $watchdogScript)) | Out-Null
        }
        $lastWatchCheck = $now
    }

    # 跨天：时长清零
    if ($pt.date -ne $today) {
        Write-Log ("新的一天（{0}），游戏时长清零" -f $today)
        $pt = New-State
        Save-State $pt
        $winState = @{}
        $hardMode = $false
    }

    $inWindow = Test-InWindow -Now $now
    if ($cfg.allowedWindow) { $allowedNow = (Test-AllowedTime -t $now) } else { $allowedNow = (-not $inWindow) }

    # 无限制时段（config.json 的 unrestrictedWeeklyWindow，可用来放周末）
    $free = Test-FreeTime -t $now
    if ($free) { $allowedNow = $true }
    $blockedNow = -not $allowedNow
    if ($free -ne $script:lastFree) {
        if ($null -ne $script:lastFree) {
            if ($free) { Write-Log ('进入无限制时段（{0} {1:HH:mm}），禁玩时段与时长上限均不生效' -f $now.DayOfWeek, $now) }
            else { Write-Log ('无限制时段结束（{0} {1:HH:mm}），规则恢复' -f $now.DayOfWeek, $now) }
        }
        $script:lastFree = $free
    }
    if ($blockedNow -ne $lastWindow) {
        if ($blockedNow) { Write-Log '进入禁玩时段' }
        else { Write-Log '离开禁玩时段，时段状态复位'; $winState = @{}; $hardMode = $false }
        $lastWindow = $blockedNow
    }

    $games = @(Get-GameProcesses)
    $playing = @($games | Where-Object { $excludePlay -notcontains $_.Name })

    # ---------- 累计游戏时长 ----------
    $delta = ($now - $lastTick).TotalSeconds
    if ($delta -lt 0) { $delta = 0 }
    if ($delta -gt ($cfg.pollSeconds * 3)) { $delta = $cfg.pollSeconds * 3 }   # 防休眠跳变
    if ($playing.Count -gt 0) {
        $pt.seconds += $delta
    }
    $lastTick = $now

    # ---------- 规则二：每日 3 小时上限 ----------
    if ($limitSeconds -le 0) { } elseif ($free) { } elseif ($pt.offline) {
        if ($games.Count -gt 0) {
            foreach ($g in $games) { Stop-GameProcess -Proc $g }
            if (($now - $lastKillLog).TotalMinutes -ge 1) {
                Write-Log '今日已达上限并强制下线，继续阻断新启动的游戏'
                $lastKillLog = $now
            }
        }
    } elseif ($pt.limitHit -and $pt.forceAt -and $now -ge [datetime]$pt.forceAt) {
        $pt.offline = $true
        Write-Log '到达强制下线时间，结束全部游戏并封禁当天剩余时间'
        foreach ($g in $games) { Stop-GameProcess -Proc $g }
        Show-Reminder -Title '时间到，已强制下线' `
            -Message ('今天累计游戏已达 {0}，现在强制下线。' -f (Format-Duration $pt.seconds)) `
            -Note '今天剩余时间不能再启动游戏，明天 0:00 自动重置。' `
            -Hint '（窗口 20 秒后自动关闭）' -Accent 'danger'
    } elseif (-not $pt.limitHit -and $pt.seconds -ge $limitSeconds) {
        $pt.limitHit = $true
        $pt.forceAt = $now.AddMinutes($offlineGraceMin).ToString('o')
        Write-Log ("累计游戏 {0}，已达上限，{1} 分钟后强制下线（{2:HH:mm}）" -f `
            (Format-Duration $pt.seconds), $offlineGraceMin, [datetime]$pt.forceAt)
        Show-Reminder -Title '今天已经玩满 3 小时' `
            -Message ('今日累计游戏 {0}（上限 {1} 分钟）。' -f (Format-Duration $pt.seconds), [int]$dailyLimitMin) `
            -Note ('还有 {0} 分钟，到点将强制下线，今天不能再玩。' -f [int]$offlineGraceMin) `
            -Hint '（窗口 20 秒后自动关闭；可以现在主动存档退出）' -Accent 'warn'
    } elseif (-not $pt.warned -and -not $pt.limitHit -and $pt.seconds -ge ($warnAtMin * 60)) {
        $pt.warned = $true
        $left = [math]::Max(0, [int](($limitSeconds - $pt.seconds) / 60))
        Write-Log ("累计游戏 {0}，已提醒（剩余约 {1} 分钟）" -f (Format-Duration $pt.seconds), $left)
        Show-Reminder -Title ('已经玩了 {0}' -f (Format-Duration $pt.seconds)) `
            -Message ('今日上限 {0} 分钟，还剩约 {1} 分钟。' -f [int]$dailyLimitMin, $left) `
            -Note '到 3 小时后还有 10 分钟收尾，然后强制下线。' `
            -Hint '（窗口 20 秒后自动关闭）' -Accent 'normal'
    }

    # ---------- 规则一：可玩时段（默认 19:00-24:00） ----------
    $blockTargets = @()
    if ($games.Count -gt 0) {
        $blockTargets = @($games)
        if (-not $cfg.blockClients) { $blockTargets = @($playing) }
    }
    $warnBefore = 600
    if ($null -ne $cfg.warnBeforeEndMinutes) { $warnBefore = [double]$cfg.warnBeforeEndMinutes * 60 }

    if ($blockTargets.Count -gt 0 -and -not $free) {
        if ($allowedNow) {
            $endAt = Get-AllowedEndTime -t $now
            $remain = ($endAt - $now).TotalSeconds
            if ($remain -gt $warnBefore) { $script:endWarned = $false }
            if ($remain -le 0) {
                foreach ($g in $blockTargets) { Stop-GameProcess -Proc $g }
                Write-Log '到达可玩时段终点，结束游戏'
                $script:endWarned = $false
            } else {
                if ($remain -le $warnBefore -and -not $script:endWarned) {
                    $mins = [int][math]::Ceiling($remain / 60)
                    $winText = if ($cfg.allowedWindow) { $cfg.allowedWindow.startTime + '-' + $cfg.allowedWindow.endTime } else { $cfg.startTime + '-' + $cfg.endTime }
                    Show-Reminder -Title ('还有 {0} 分钟' -f $mins) `
                        -Message ('可玩时间 {0} 到 {1} 结束。' -f $winText, $endAt.ToString('HH:mm')) `
                        -Note '到点会自动结束游戏，请提前存档。' `
                        -Hint '（窗口 20 秒后自动关闭）' -Accent 'warn'
                    $script:endWarned = $true
                    Write-Log ('结束前提醒：还有约 {0} 分钟（{1} 结束）' -f $mins, $endAt.ToString('HH:mm'))
                }
                if ($remain -le 5) {
                    # 精确等到边界再结束（误差 < 0.2 秒）
                    if ($remain -gt 0) { Start-Sleep -Milliseconds ([int]([math]::Ceiling($remain * 1000))) }
                    foreach ($g in $blockTargets) { Stop-GameProcess -Proc $g }
                    Write-Log ('可玩时段到点（{0}），准时结束游戏（实际 {1:HH:mm:ss}）' -f $endAt.ToString('HH:mm:ss'), (Get-Date))
                    $script:endWarned = $false
                }
            }
        } else {
            if (-not $script:offWarned) {
                $winText = if ($cfg.allowedWindow) { $cfg.allowedWindow.startTime + '-' + $cfg.allowedWindow.endTime } else { $cfg.startTime + '-' + $cfg.endTime }
                Show-Reminder -Title '现在不是可玩时间' `
                    -Message ('可玩时间：' + $winText + '。') `
                    -Note '游戏会立即结束（启动器不受影响）。' `
                    -Hint '（窗口 20 秒后自动关闭）' -Accent 'danger'
                $script:offWarned = $true
            }
            foreach ($g in $blockTargets) { Stop-GameProcess -Proc $g }
            Write-Log ('非可玩时段：结束 {0} 个游戏进程' -f $blockTargets.Count)
        }
    } else {
        $script:endWarned = $false
        $script:offWarned = $false
    }

    # ---------- 落盘与收尾 ----------
    Save-State $pt

    if (($now - $lastTrim).TotalMinutes -ge 30) { Trim-Log; $lastTrim = $now }

    if ($Once) { break }
    $sleepSec = $cfg.pollSeconds
    if ($allowedNow -and $blockTargets.Count -gt 0) {
        $remainSleep = ((Get-AllowedEndTime -t $now) - $now).TotalSeconds
        if ($remainSleep -le 90) { $sleepSec = 2 }
    }
    Start-Sleep -Seconds $sleepSec
}
