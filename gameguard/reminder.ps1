# ============================================================
#  reminder.ps1 —— 通用提醒（Windows 系统通知 / Toast）
#  参数与旧版兼容：-Title -Message -Note -Hint -Accent
#  使用 WinRT Toast，无需第三方模块；失败时退回系统消息框。
# ============================================================
param(
    [string]$Title = '别玩了，该休息了',
    [string]$Message = '检测到游戏正在运行。',
    [string]$Note = '',
    [string]$Hint = '',
    [string]$Accent = 'normal'   # normal / warn / danger
)

$ErrorActionPreference = 'SilentlyContinue'

$esc = { param($s) [System.Security.SecurityElement]::Escape([string]$s) }

$lines = @($Title)
if ($Message) { $lines += $Message }
if ($Note)    { $lines += $Note }

$textXml = ($lines | ForEach-Object { '<text>' + (& $esc $_) + '</text>' }) -join ''

$sound = 'ms-winsoundevent:Notification.Default'
if ($Accent -eq 'warn')   { $sound = 'ms-winsoundevent:Notification.Reminder' }
if ($Accent -eq 'danger') { $sound = 'ms-winsoundevent:Notification.Looping.Alarm2' }

$xmlString = '<toast><visual><binding template="ToastGeneric">' + $textXml +
             '</binding></visual><audio src="' + $sound + '"/></toast>'

$sent = $false
try {
    [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
    [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
    $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
    $xml.LoadXml($xmlString)
    $toast = New-Object Windows.UI.Notifications.ToastNotification $xml
    $notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('GameGuard')
    $notifier.Show($toast)
    $sent = $true
} catch { }

if (-not $sent) {
    Add-Type -AssemblyName System.Windows.Forms
    $icon = [System.Windows.Forms.MessageBoxIcon]::Information
    if ($Accent -eq 'warn')   { $icon = [System.Windows.Forms.MessageBoxIcon]::Warning }
    if ($Accent -eq 'danger') { $icon = [System.Windows.Forms.MessageBoxIcon]::Error }
    $body = ($lines -join "`n`n")
    if ($Hint) { $body += "`n`n" + $Hint }
    [void][System.Windows.Forms.MessageBox]::Show($body, 'GameGuard',
        [System.Windows.Forms.MessageBoxButtons]::OK, $icon)
}
