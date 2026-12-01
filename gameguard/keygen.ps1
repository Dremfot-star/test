# ============================================================
#  keygen.ps1 —— 生成 / 重置 GameGuard 监管密钥
#  用法：powershell -ExecutionPolicy Bypass -File keygen.ps1
#        powershell -ExecutionPolicy Bypass -File keygen.ps1 -Key "自定义密钥"
#  密钥只以 PBKDF2 散列形式保存在 p 文件中，无法反推。
# ============================================================
param(
    [string]$Key = '',
    [string]$OutFile = (Join-Path $PSScriptRoot 'p')
)

$ErrorActionPreference = 'Stop'

function New-RandomKey {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'   # 去掉易混淆的 I/O/0/1
    $bytes = New-Object byte[] 16
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $sb = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) { [void]$sb.Append($chars[$b % $chars.Length]) }
    return ($sb.ToString() -replace '(.{4})(?=.)', '$1-')
}

if (-not $Key) {
    $Key = New-RandomKey
    $generated = $true
} else {
    $generated = $false
}

if ($Key.Length -lt 8) { throw '密钥至少 8 个字符。' }

# PBKDF2-HMAC-SHA256，20 万次迭代
$salt = New-Object byte[] 16
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($salt)
$iterations = 200000

try {
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes(
        $Key, $salt, $iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
} catch {
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Key, $salt, $iterations)
    $iterations = -$iterations   # 负数标记：实际使用 SHA1（旧框架回退）
}
$hash = $kdf.GetBytes(32)

$doc = [pscustomobject]@{
    format     = 'gameguard-key-v1'
    algorithm  = 'PBKDF2-HMAC-SHA256'
    iterations = [math]::Abs($iterations)
    salt       = [Convert]::ToBase64String($salt)
    hash       = [Convert]::ToBase64String($hash)
    created    = (Get-Date).ToString('o')
    purpose    = 'GameGuard 监管密钥校验文件：只保存单向散列，无法还原密钥'
}
$json = $doc | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText($OutFile, $json, (New-Object System.Text.UTF8Encoding($false)))

Write-Host ''
Write-Host '===== GameGuard 监管密钥 =====' -ForegroundColor Cyan
if ($generated) {
    Write-Host '新密钥（请立刻抄下来，只显示这一次）：' -ForegroundColor Yellow
} else {
    Write-Host '已按你提供的密钥生成校验文件。' -ForegroundColor Yellow
}
Write-Host ('    ' + $Key) -ForegroundColor White -BackgroundColor DarkRed
Write-Host ''
Write-Host ('校验文件: ' + $OutFile)
Write-Host ('迭代次数: ' + [math]::Abs($iterations) + '   算法: PBKDF2-HMAC-SHA256')
Write-Host ''
Write-Host '用途：停止守卫（stop.ps1）、卸载（uninstall.ps1）时需要输入该密钥。' -ForegroundColor Gray
Write-Host '注意：文件里只有散列，忘记密钥将无法通过正常流程停用；' -ForegroundColor DarkYellow
Write-Host '      仍可手动结束进程/删除文件来绕过（这是设计上的取舍）。' -ForegroundColor DarkYellow
