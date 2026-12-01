# ============================================================
#  install.ps1 —— 安装/恢复 GameGuard 自启（守卫 + 看门狗）
#  优先注册计划任务；被系统拒绝时降级为启动文件夹快捷方式。
#  用法：powershell -ExecutionPolicy Bypass -File install.ps1
# ============================================================
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot

# 若存在通知身份脚本，先注册（系统通知需要）
$toastSetup = Join-Path $root 'setup-toast.ps1'
if (Test-Path $toastSetup) {
    try { & powershell -NoProfile -ExecutionPolicy Bypass -File $toastSetup | Out-Null } catch { }
}

$guard = Join-Path $root 'game_guard.ps1'
$watchdog = Join-Path $root 'watchdog.ps1'
$taskName = 'GameGuard'
$psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

if (-not (Test-Path $watchdog)) { throw "找不到 watchdog.ps1：$watchdog" }
if (-not (Test-Path $guard)) { throw "找不到 game_guard.ps1：$guard" }
if (-not (Test-Path $psExe)) { $psExe = 'powershell.exe' }

$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$pauseFile = Join-Path $logDir 'paused.flag'
if (Test-Path $pauseFile) {
    Remove-Item $pauseFile -Force
    Write-Host '已清除暂停标记。' -ForegroundColor Green
}

$arguments = ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $watchdog)
$method = ''

Write-Host '== 方式 1：注册计划任务 ==' -ForegroundColor Cyan
try {
    $action = New-ScheduledTaskAction -Execute $psExe -Argument $arguments
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $trigger.Delay = 'PT20S'
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" `
        -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal -Force `
        -Description 'GameGuard：禁玩时段 + 每日时长上限（守卫 + 看门狗）' | Out-Null
    $method = '计划任务'
    Write-Host '  计划任务注册成功。' -ForegroundColor Green
} catch {
    Write-Host ('  计划任务被拒绝：' + $_.Exception.Message) -ForegroundColor Yellow
}

if (-not $method) {
    Write-Host '== 方式 2：启动文件夹快捷方式（降级） ==' -ForegroundColor Cyan
    $startup = [Environment]::GetFolderPath('Startup')
    $lnkPath = Join-Path $startup 'GameGuard.lnk'
    if (Test-Path $lnkPath) { Remove-Item $lnkPath -Force }
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = $psExe
    $lnk.Arguments = $arguments
    $lnk.WorkingDirectory = $root
    $lnk.WindowStyle = 7
    $lnk.Description = 'GameGuard：禁玩时段 + 每日时长上限（守卫 + 看门狗）'
    $lnk.Save()
    $method = '启动文件夹'
    Write-Host ('  已创建快捷方式：' + $lnkPath) -ForegroundColor Green
}

# 立即启动看门狗（它会拉起守卫）
$running = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('watchdog.ps1') })
if ($running.Count -eq 0) {
    Start-Process -FilePath $psExe -ArgumentList $arguments -WindowStyle Hidden | Out-Null
}
Start-Sleep -Seconds 8

$wd = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('watchdog.ps1') })
$gd = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('game_guard.ps1') })

# ---- 整点报时 ----
$chime = Join-Path $root 'hourly_chime.ps1'
$chimeLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'GameGuard-Chime.lnk'
if (Test-Path $chime) {
    $ws2 = New-Object -ComObject WScript.Shell
    $l2 = $ws2.CreateShortcut($chimeLnk)
    $l2.TargetPath = $psExe
    $l2.Arguments = ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $chime)
    $l2.WorkingDirectory = $root
    $l2.WindowStyle = 7
    $l2.Description = 'GameGuard：整点报时'
    $l2.Save()
    $ch0 = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains('hourly_chime.ps1') })
    if ($ch0.Count -eq 0) {
        Start-Process -FilePath $psExe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $chime) -WindowStyle Hidden | Out-Null
        Start-Sleep -Seconds 2
    }
}
$ch = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains('hourly_chime.ps1') })

Write-Host ''
Write-Host ('自启方式：' + $method)
Write-Host ('看门狗  ：' + $wd.Count + ' 个')
Write-Host ('守卫    ：' + $gd.Count + ' 个')
Write-Host ('整点报时：' + $ch.Count + ' 个' + $(if (Test-Path $chimeLnk) { '（已加入自启）' } else { '' }))

$beat = Join-Path $logDir 'watchdog.beat'
$state = Join-Path $logDir 'playtime.json'
if (Test-Path $beat)   { Write-Host ('看门狗心跳：' + (Get-Item $beat).LastWriteTime.ToString('HH:mm:ss')) }
if (Test-Path $state)  { Write-Host ('守卫心跳  ：' + (Get-Item $state).LastWriteTime.ToString('HH:mm:ss')) }

Write-Host ''
Write-Host '完成。状态：status.ps1   暂停：stop.ps1（需密钥）   卸载：uninstall.ps1（需密钥）' -ForegroundColor Yellow

