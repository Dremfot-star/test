# ============================================================
#  display_off.ps1 —— 空闲到点强制关闭显示器（不睡眠）
#  背景：米哈游启动器 / Steam 页面等会占用“显示请求”，
#        导致 Windows 自带的“关闭显示器”超时失效。
#        本脚本按“无键鼠输入”判断，到点直接发 SC_MONITORPOWER。
#  用法：
#    powershell -ExecutionPolicy Bypass -File display_off.ps1            # 常驻，默认 5 分钟
#    powershell -ExecutionPolicy Bypass -File display_off.ps1 -IdleMinutes 10
#    powershell -ExecutionPolicy Bypass -File display_off.ps1 -Test      # 立即熄屏测试
# ============================================================
param(
    [int]$IdleMinutes = 5,
    [switch]$Test,
    [switch]$Once
)

$ErrorActionPreference = 'SilentlyContinue'
$logDir = Join-Path $env:LOCALAPPDATA 'GameGuard'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logFile = Join-Path $logDir 'display.log'

function Write-Log([string]$m) {
    Add-Content -Path $logFile -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $m) -Encoding UTF8
}

if (-not ('DisplayCtl' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class DisplayCtl {
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

    [DllImport("user32.dll")]
    public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

    public static uint IdleMs() {
        LASTINPUTINFO info = new LASTINPUTINFO();
        info.cbSize = (uint)Marshal.SizeOf(info);
        GetLastInputInfo(ref info);
        return ((uint)Environment.TickCount - info.dwTime);
    }

    public static void MonitorOff() {
        SendMessage(new IntPtr(0xFFFF), 0x0112, new IntPtr(0xF170), new IntPtr(2));
    }
}
'@
}

if ($Test) {
    Write-Log '测试：立即关闭显示器'
    [DisplayCtl]::MonitorOff()
    return
}

# 单实例
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\GameGuard-displayoff', [ref]$created)
if (-not $created) { exit 0 }

$thresholdMs = $IdleMinutes * 60 * 1000
Write-Log ("熄屏守护启动：空闲 {0} 分钟关闭显示器（不睡眠）" -f $IdleMinutes)
$alreadyOff = $false

while ($true) {
    $idle = [DisplayCtl]::IdleMs()
    if ($idle -ge $thresholdMs) {
        if (-not $alreadyOff) {
            [DisplayCtl]::MonitorOff()
            Write-Log ("空闲 {0:N1} 分钟，已关闭显示器" -f ($idle / 60000.0))
            $alreadyOff = $true
        }
    } else {
        if ($alreadyOff) { Write-Log '检测到键鼠输入，停止计时' }
        $alreadyOff = $false
    }
    if ($Once) { break }
    Start-Sleep -Seconds 10
}
