# ============================================================
#  setup-toast.ps1 —— 为 GameGuard 注册系统通知身份（AUMID）
#  作用：1) 写入 HKCU\Software\Classes\AppUserModelId\GameGuard
#        2) 在开始菜单创建带该 AUMID 的快捷方式
#  说明：reminder.ps1 发系统通知需要这个身份；可重复执行。
# ============================================================
$ErrorActionPreference = 'Stop'

$appId = 'GameGuard'

# 1) 注册 AUMID
$key = 'HKCU:\Software\Classes\AppUserModelId\' + $appId
New-Item -Path $key -Force | Out-Null
New-ItemProperty -Path $key -Name 'DisplayName' -Value 'GameGuard' -PropertyType String -Force | Out-Null
New-ItemProperty -Path $key -Name 'IconUri' -Value (Join-Path $env:WINDIR 'System32\imageres.dll') -PropertyType String -Force | Out-Null
Write-Host ('已注册 AUMID: ' + $appId) -ForegroundColor Green

# 2) 创建带 AUMID 的开始菜单快捷方式（C# IShellLink + IPropertyStore）
if (-not ('GGShortcut' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

[ComImport, Guid("00021401-0000-0000-C000-000000000046")]
public class CShellLink {}

[ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("000214F9-0000-0000-C000-000000000046")]
public interface IShellLinkW
{
    void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
    void GetIDList(out IntPtr ppidl);
    void SetIDList(IntPtr pidl);
    void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszName, int cch);
    void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
    void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszDir, int cch);
    void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
    void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszArgs, int cch);
    void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
    void GetHotkey(out short pwHotkey);
    void SetHotkey(short wHotkey);
    void GetShowCmd(out int piShowCmd);
    void SetShowCmd(int iShowCmd);
    void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszIconPath, int cch, out int piIcon);
    void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
    void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
    void Resolve(IntPtr hwnd, uint fFlags);
    void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
}

[StructLayout(LayoutKind.Sequential)]
public struct PROPERTYKEY { public Guid fmtid; public uint pid; }

[ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
public interface IPropertyStore
{
    uint GetCount();
    void GetAt(uint iProp, out PROPERTYKEY pkey);
    void GetValue(ref PROPERTYKEY key, out PropVariant pv);
    void SetValue(ref PROPERTYKEY key, ref PropVariant pv);
    void Commit();
}

[StructLayout(LayoutKind.Explicit)]
public struct PropVariant
{
    [FieldOffset(0)] public ushort vt;
    [FieldOffset(8)] public IntPtr pszVal;
    [FieldOffset(8)] public IntPtr pointerValue;
}

public static class GGShortcut
{
    public static void SetAppId(string lnkPath, string appId)
    {
        IShellLinkW link = (IShellLinkW)new CShellLink();
        ((IPersistFile)link).Load(lnkPath, 2);
        IPropertyStore store = (IPropertyStore)link;
        PROPERTYKEY key = new PROPERTYKEY();
        key.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        key.pid = 5;
        PropVariant pv = new PropVariant();
        pv.vt = 31;
        pv.pszVal = Marshal.StringToCoTaskMemUni(appId);
        store.SetValue(ref key, ref pv);
        store.Commit();
        Marshal.FreeCoTaskMem(pv.pszVal);
        Marshal.ReleaseComObject(store);
        Marshal.ReleaseComObject(link);
    }
}
'@
}

$psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$startMenu = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'
$tmp = Join-Path $env:TEMP ('GameGuard Reminder {0}.lnk' -f (Get-Random))
$dst = Join-Path $startMenu 'GameGuard Reminder.lnk'

$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($tmp)
$sc.TargetPath = $psExe
$sc.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "exit"'
$sc.WorkingDirectory = $PSScriptRoot
$sc.Description = 'GameGuard 通知身份（仅为系统通知注册，无需手动运行）'
$sc.Save()
[System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null
[System.Runtime.InteropServices.Marshal]::ReleaseComObject($ws) | Out-Null
[GC]::Collect(); [GC]::WaitForPendingFinalizers()

[GGShortcut]::SetAppId($tmp, $appId)
Copy-Item $tmp $dst -Force
Remove-Item $tmp -Force
Write-Host ('已创建通知身份快捷方式: ' + $dst) -ForegroundColor Green
Write-Host '完成：reminder.ps1 现在可以发送系统通知。'
