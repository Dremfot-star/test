GameGuard 部署包 说明
======================================================================

适用：Windows 10 / 11，Windows PowerShell 5.1（系统自带即可，无需安装其它组件）
内容：游戏时段守卫 + 每日时长统计 + 系统通知提醒 + 看门狗 + 密钥保护

一、快速部署（新设备或重装后）
----------------------------------------------------------------------
1. 把整个文件夹解压到任意目录，建议：
      %LOCALAPPDATA%\GameGuard
   或 C:\GameGuard
   （路径不要含中文以外的特殊字符；解压后不要只挑单个文件）
2. 打开 PowerShell，执行：
      powershell -ExecutionPolicy Bypass -File "<解压目录>\install.ps1"
   它会：
      - 注册系统通知身份（setup-toast.ps1）
      - 尝试注册计划任务（失败则降级为启动文件夹快捷方式）
      - 启动看门狗与守卫
3. 确认系统通知已开启：设置 → 系统 → 通知 → “通知”打开
4. 查看状态：
      powershell -ExecutionPolicy Bypass -File "<解压目录>\status.ps1"

二、本包包含的文件
----------------------------------------------------------------------
  game_guard.ps1        守卫主程序（每 20 秒检查一次进程与时段）
  watchdog.ps1          看门狗（互检心跳，守卫挂了自动拉起）
  reminder.ps1          系统通知（Toast）提醒
  install.ps1           安装/恢复自启（会先注册通知身份）
  setup-toast.ps1       注册 AUMID + 开始菜单“GameGuard Reminder”快捷方式
  stop.ps1              凭密钥暂停（写 paused.flag 并结束进程）
  uninstall.ps1         凭密钥卸载（删自启、结束进程，可选删目录）
  status.ps1            查看运行状态、今日时长、规则
  keygen.ps1            生成/重置密钥（会覆盖 p）
  config.json           规则配置（时段、每日上限、监控的进程名/目录）
  p                     监管密钥的 PBKDF2 校验文件（不含明文）
  decrypt-key.ps1       解密下面那个加密密钥备份
  GameGuard-key.enc.json  密钥的 AES-256 加密备份

三、密钥
----------------------------------------------------------------------
- 正常停止/卸载需要输入监管密钥。
- 本包里的 p 与下列密钥配套（请自行离线保存）：
      见你本地保存的密钥文件；仓库里的加密备份需用解密密码还原。
- 加密备份解密：
      powershell -ExecutionPolicy Bypass -File decrypt-key.ps1
  按提示输入密码（密码不在任何仓库/文件里，只有你手上）。
- 忘记密钥：可运行 keygen.ps1 重置（旧密钥立即失效），或直接删除目录绕过。

四、换设备时必须改的地方
----------------------------------------------------------------------
config.json 里的 roots / names 是“按本机盘符写死”的，换机器要改：
  "roots": [ "F:\\Steam\\", "D:\\SteamLibrary\\", ... ]
  "names": [ "steam.exe", "YuanShen.exe", ... ]
其余项：
  startTime / endTime        禁止游戏的时段（本包为 00:00-07:00）
  allowedWindow              允许游戏的时段（19:00-24:00）
  unrestrictedWeeklyWindow   无限制时段（本包为周六 00:00 - 周一 00:00，即周末全天开放；
                             设为 null 即关闭；其他整段假期也可按此格式配置）
  dailyLimitMinutes          每日上限（0 = 不限）
  warnBeforeEndMinutes       结束前几分钟提醒（10）
  pollSeconds                检查间隔（20 秒）

运行数据在 %LOCALAPPDATA%\GameGuard（playtime.json、日志、paused.flag），
不随包迁移；新设备从 0 开始计时。

五、常用命令
----------------------------------------------------------------------
  查看状态： powershell -ExecutionPolicy Bypass -File status.ps1
  暂停：     powershell -ExecutionPolicy Bypass -File stop.ps1      （需密钥）
  恢复：     powershell -ExecutionPolicy Bypass -File install.ps1
  卸载：     powershell -ExecutionPolicy Bypass -File uninstall.ps1 （需密钥）
  测试通知： powershell -ExecutionPolicy Bypass -File reminder.ps1 -Title "测试" -Message "内容" -Accent warn

六、周末规则
----------------------------------------------------------------------
当前配置为“周末全天开放”：unrestrictedWeeklyWindow = 周六 00:00 → 周一 00:00。
在这段时间内，禁玩时段（00:00-07:00）和每日时长上限都不生效，
周一 00:00 起自动恢复 19:00-24:00 的可玩时段。
若想改为“周五晚开放”，把 startDay 改为 Friday、startTime 改为 18:00 即可。

七、已知限制（重要）
----------------------------------------------------------------------
- 这是“自我约束”工具，不是安全产品：本机用户直接结束 powershell 进程、
  删除启动项或整个目录即可绕过；密钥只提高“正规停用”的门槛。
- 系统通知需要“通知”总开关打开，且未被专注助手/安全软件拦截。
- 计划任务注册可能被本机策略拒绝，此时自动降级为启动文件夹快捷方式。
