GameGuard 使用说明
==================
当前规则（2026-11-27 更新）：
  · 每天 19:00–24:00 允许游玩
  · 其余时间（0:00–19:00）检测到游戏 → 弹窗提醒，10 分钟后强制结束
  · 取消每日 3 小时上限（次数不限，但只能在 19:00 后玩）
  · 取消周五/周六/周日豁免，每天一视同仁
  · 只拦“游戏本体”，不拦 Steam 客户端、米哈游启动器、胡桃工具箱
    （挂着它们不算玩，也不会被结束）

一、规则细节
------------
可玩时段：每天 19:00 – 24:00（"24:00" = 次日 0 点），其余时间禁玩。
  · 在可玩时段内：结束前 10 分钟弹窗提醒一次（"还有 X 分钟"），
    到点（24:00）准时结束游戏进程（精确到秒，误差 < 1 秒）。
  · 不在可玩时段：检测到游戏立即结束，并弹一次提示（"现在不是可玩时间"）。
  · 启动器（Steam、米哈游启动器、胡桃工具箱）永不拦截，方便更新游戏。
  · 无每日总时长上限；周一到周日完全一样，没有周末豁免。
判定依据：进程可执行文件路径 + 进程名，与窗口标题无关。

二、文件与位置
--------------
程序目录：C:\Users\tele1\GameGuard\
  config.json       全部参数（可玩时段、宽限、名单、是否拦客户端）
  game_guard.ps1    守卫主程序（单实例，每 20 秒检查一次）
  watchdog.ps1      看门狗（心跳互检，被杀 90 秒内自动拉起）
  reminder.ps1      右下角提醒弹窗（20 秒自动关闭）
  keygen.ps1        生成/重置监管密钥，写入 p
  p                 监管密钥校验文件（PBKDF2 散列，无法反推）
  stop.ps1          凭密钥暂停（守卫+看门狗）
  uninstall.ps1     凭密钥卸载
  install.ps1       安装自启并启动（也会清除暂停标记）
  status.ps1        查看状态
  README.txt / 密钥说明.txt

自启：启动文件夹快捷方式（系统拒绝创建计划任务，自动降级）
  C:\Users\tele1\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\GameGuard.lnk

状态与日志（%LOCALAPPDATA%\GameGuard\）：
  playtime.json   今日累计时长 + 上限/下线状态（同时是守卫心跳）
  watchdog.beat   看门狗心跳
  paused.flag     暂停标记（stop.ps1 写入）
  guard.log / watchdog.log

三、常用操作
------------
看状态：
  powershell -ExecutionPolicy Bypass -File "C:\Users\tele1\GameGuard\status.ps1"

暂停（需密钥）：
  powershell -ExecutionPolicy Bypass -File "C:\Users\tele1\GameGuard\stop.ps1"

恢复 / 应用新配置：
  powershell -ExecutionPolicy Bypass -File "C:\Users\tele1\GameGuard\install.ps1"

卸载（需密钥）：
  powershell -ExecutionPolicy Bypass -File "C:\Users\tele1\GameGuard\uninstall.ps1"

重置密钥：
  powershell -ExecutionPolicy Bypass -File "C:\Users\tele1\GameGuard\keygen.ps1"

四、可调参数（config.json）
---------------------------
  allowedWindow          允许游玩的时间段
    startTime / endTime  默认 "19:00" / "24:00"（"24:00" = 次日 0 点）
    · 想改成 20:00-23:00：直接改这两个值
    · 想恢复“禁玩时段”模式：把 allowedWindow 设为 null，
      并设置 startTime / endTime（禁玩时段）
  dailyLimitMinutes      每日时长上限；0 = 关闭（当前为 0）
  graceMinutes           禁玩时段内的收尾宽限（默认 10 分钟）
  offlineGraceMinutes    仅在上限启用时使用
  blockClients           false = 只拦游戏本体；true = 连 Steam/启动器一起拦
  roots                  游戏安装目录前缀（已含 F:\Steam、D:\SteamLibrary、F:\miHoYo Launcher）
  names                  额外按进程名匹配（原神/星铁/绝区零等）
  excludeFromPlaytime    只拦不计时的进程（Steam 客户端、启动器、胡桃工具箱）

五、已知限制
------------
1. 自启是启动文件夹快捷方式：删掉它或结束 powershell 进程即可绕过；
   密钥只保护正规停用流程（stop.ps1 / uninstall.ps1）。
2. 判定用本机系统时间，改系统时间可绕过。
3. 强制结束不保证游戏已存档——19:00 前有 10 分钟提醒。
4. 若游戏装在 roots 之外且进程名不在 names 中，则检测不到。

六、监管密钥
------------
16 位随机密钥，PBKDF2-HMAC-SHA256（20 万次迭代）加盐后存入 p；
p 已同步到 https://github.com/Dremfot-star/test （仓库为 public，只含散列）。
输入错误直接退出（退出码 2），不做任何改动。
详见 密钥说明.txt。

七、看门狗
----------
watchdog.ps1 每 20 秒写一次心跳，并检查守卫心跳（playtime.json）：
  守卫心跳停止超过 90 秒 → 重新拉起守卫。
守卫反过来也检查看门狗心跳，超过 90 秒没更新 → 拉起看门狗。
两者都用单实例互斥量，不会重复启动。
用 stop.ps1 暂停时写入 paused.flag，两者都会停止且不再互相拉起；
install.ps1 会删除该标记并恢复。

八、整点报时（2026-11-30 新增）
-------------------------------
hourly_chime.ps1：每到整点（如 15:00:00）播放钟声 + 一条系统通知"现在是 15:00"。
  · 声音：默认 C:\Windows\Media\chimes.wav（可换任意 wav）
  · 通知：走 GameGuard 的通知身份（AUMID），与守卫提醒同一套
  · 安静时段：默认 23:00-08:00 不响
  · 休眠错过整点超过 2 分钟则不补报，避免醒来一次连着响
  · 单实例：用 %LOCALAPPDATA%\GameGuard\chime.lock 文件独占锁，
    重复启动会直接退出（日志写"已有报时实例在运行"）

配置（config.json）：
  "hourlyChime": {
    "enabled": true,
    "sound": "C:\\Windows\\Media\\chimes.wav",
    "toast": true,
    "quietHours": ["23:00-08:00"]
  }
  · 只响不弹通知：toast 改 false
  · 全天都响：quietHours 改成 []
  · 换铃声：sound 指向别的 .wav（C:\Windows\Media\ 里很多）
  · 彻底关闭：enabled 改 false

自启：Startup\GameGuard-Chime.lnk（install.ps1 会自动重建）
手动测试：powershell -ExecutionPolicy Bypass -File hourly_chime.ps1 -Test
查看计划：powershell -ExecutionPolicy Bypass -File hourly_chime.ps1 -DryRun
日志：%LOCALAPPDATA%\GameGuard\chime.log

九、监控名单更新记录
--------------------
2026-12-02：加入《蓝色星原：旅谣》
  · 安装目录：D:\AzurPromilia\（整目录纳入 roots，目录下任何 exe 都算游戏）
  · 游戏本体：AzurPromilia.exe（同时按进程名兜底，防止路径变动）
  · 不拦不算（只识别、不结束、不计时长）：
      launcher.exe（启动器，方便更新游戏）
      ACE-Service64.exe / ACE-Setup64.exe（反作弊，杀了游戏会报错）
      manjuu_sdk_browser.exe（蛮啾 SDK 内嵌浏览器）
      UnityCrashHandler64.exe（崩溃处理）
      uninstall.exe（卸载程序）
  · 规则与其它游戏完全一致：19:00-24:00 可玩；禁玩时段检测到即结束；
    时长照常累计；启动器不拦截。
