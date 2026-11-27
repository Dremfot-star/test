# ============================================================
#  decrypt-key.ps1 —— 解密 GameGuard-key.enc.json
#  用法：powershell -ExecutionPolicy Bypass -File decrypt-key.ps1
#  密码不在仓库中，需要自己保存。
# ============================================================
param(
    [string]$Path = (Join-Path $PSScriptRoot 'GameGuard-key.enc.json'),
    [string]$Password = ''
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path $Path)) { throw "找不到文件: $Path" }

$doc = Get-Content $Path -Raw -Encoding UTF8 | ConvertFrom-Json
$salt = [Convert]::FromBase64String($doc.salt)
$iv = [Convert]::FromBase64String($doc.iv)
$cipher = [Convert]::FromBase64String($doc.ciphertext)

if ($Password) {
    $pass = $Password
} else {
    $secure = Read-Host '请输入解密密码' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $pass = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}

$kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pass, $salt, [int]$doc.iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
$aes = [System.Security.Cryptography.Aes]::Create()
$aes.KeySize = 256
$aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
$aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
$aes.Key = $kdf.GetBytes(32)
$aes.IV = $iv

try {
    $dec = $aes.CreateDecryptor()
    $plain = $dec.TransformFinalBlock($cipher, 0, $cipher.Length)
    $key = [System.Text.Encoding]::UTF8.GetString($plain)
    Write-Host ''
    Write-Host ('GameGuard 密钥：' + $key) -ForegroundColor Green
} catch {
    Write-Host '密码错误或文件损坏。' -ForegroundColor Red
    exit 2
}

