# GameGuard 监管密钥校验文件

本仓库只存放 **GameGuard 监管程序的密钥校验文件** `p`。

- `p` 的内容：PBKDF2-HMAC-SHA256 单向散列（20 万次迭代）+ 随机盐 + 元数据
- **不含明文密钥**，无法通过该文件反推出密钥
- 程序在以下操作时要求输入密钥并与 `p` 比对：停止守卫（stop.ps1）、卸载（uninstall.ps1）

## 用途

用于自我约束：把停用监管程序的门槛从“随手关掉”提高为“必须输入密钥”。
忘记密钥不影响电脑使用，但无法通过正常流程停用监管程序。

## 文件格式

```json
{
  "format": "gameguard-key-v1",
  "algorithm": "PBKDF2-HMAC-SHA256",
  "iterations": 200000,
  "salt": "<base64>",
  "hash": "<base64>",
  "created": "<ISO8601>",
  "purpose": "..."
}
```

## 加密备份的密钥

- `GameGuard-key.enc.json`：GameGuard 密钥的 **AES-256-CBC 加密备份**（PBKDF2-HMAC-SHA256 派生密钥，20 万次迭代，随机盐/IV）
- 解密：`powershell -ExecutionPolicy Bypass -File decrypt-key.ps1`，按提示输入密码（也可用 -Password 参数）
- **密码不在本仓库中**，需由密钥持有人单独保存；没有密码无法还原明文
- 仓库即使公开，这里也只有密文，不等于把钥匙公开

## 部署包

- `deploy-gameguard/`：完整部署包（脚本 + config.json + p + 加密密钥备份 + 部署说明）
- 新设备直接 `git clone` 本仓库，进入 `deploy-gameguard` 运行 `install.ps1` 即可。
