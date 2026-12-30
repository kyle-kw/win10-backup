# Windows 备份方案手册（Restic + Rclone → Google Drive + 本地 E 盘系统镜像）

- **主机名**：`DESKTOP-OL8INEO`（Windows 10 Pro 22H2）
- **配置目录**：`C:\Users\kw\data\projects\py-lab\windows_maintenance\backup\`
- **已安装工具**（Scoop 管理）：`restic 0.20.0`、`rclone v1.76.1`（后续升级只需 `scoop update restic rclone`）
- **云端仓库 ID**：`79da5432da`（`rclone:gdrive:Backups/DESKTOP-OL8INEO-restic`，5 TiB Google Drive，使用专属 `client_id`/`client_secret`）

---

## 当前部署状态（2026-12-30）

- [x] **Google Drive 授权**：`[gdrive]` 已配置于 `C:\Users\kw\scoop\persist\rclone\rclone.conf`（复用 OpenWrt 专属 OAuth 凭据，实测满速 ~11~13 MiB/s 无公用限流）
- [x] **Restic 加密密钥**：已保存于 `C:\Users\kw\.config\restic-backup\restic_password.txt`（独立于 git 仓库，NTFS 权限仅限当前用户/管理员）
- [x] **1Password 异地凭据备份**：`rclone.conf` 与 `restic_password.txt` **均已备份至 1Password**
- [x] **首次云端完整热备 & 校验**：VSS 快照 `b266df0b`（C+D 核心数据，原始 `96.80 GiB` → 去重压缩后 **`54.53 GiB`**，`restic check` 0 错误；旧快照与碎片已 `prune` 清理完毕）
- [x] **首次本地 E 盘裸机镜像**：已完成（耗时 54 分钟，覆盖 `EFI 100 MB` + `C:` + `WinRE 795 MB`，版本 `12/30/2026-08:44`，快照 `{fd7d4851-1818-4072-b9c4-cdbb99654fbf}`，支持裸机恢复/系统状态/单卷/单文件）
- [x] **定时任务**：已注册 `Backup_Cloud_Restic_Daily`（每日 `21:00` 自动云端增量）与 `Backup_SystemImage_C_to_E_Monthly`（每 4 周周日 `21:30` 自动本地 E 盘增量），均已启用最高权限（VSS）与关机错过自动补跑

---

## 一、整体架构（3-2-1 策略）

| 层级 | 备份内容 | 目标位置 | 工具与特性 | 调度计划 |
|---|---|---|---|---|
| **云端核心数据** | `C:\Users\kw`、`hosts`、`D:\`（覆盖桌面/文档/项目源码/工具配置/微信 `wx-data`/QQ `qq-data`/`D:\data`/`D:\notes`；已排除 189 GB 游戏、`D:\wsl`、`D:\影视` 及开发/浏览器缓存） | Google Drive（5 TiB）<br>`Backups/DESKTOP-OL8INEO-restic` | **Restic + Rclone**<br>AES-256 端到端加密、Zstd 压缩、动态分块去重、Windows VSS 热备份、按 `host,tags` 保留 7天/4周/6月历史版本 | 每日 **21:00** 自动增量（周日自动 `prune` 清理旧块；关机错过开机自动补跑） |
| **本地裸机镜像** | `C:` 完整系统盘 + 引导分区（含系统、驱动、所有已安装软件） | 本地 `E:\WindowsImageBackup\DESKTOP-OL8INEO\`（4 TB HDD） | **Windows 原生 `wbadmin`**<br>零第三方常驻服务、首次全量后续块级增量、WinRE/安装盘原生直接还原 | 每 4 周周日 **21:30** 自动增量更新（或大改动前手动双击） |

> **空间与路径说明**：
> - 原生 `wbadmin` 强制存放在 `E:\WindowsImageBackup\DESKTOP-OL8INEO\`（不影响 E 盘其他目录，**切勿手动改名或移入子目录**，否则 WinRE 无法自动识别）。
> - 当前 C 盘已用约 `401 GB`，首次整盘镜像后 E 盘仍余约 **`~963 GB`** 空闲，后续为块级增量更新。如将来想在本地镜像中也排除 C 盘游戏并压缩体积，可改用 **Hasleo Backup Suite Free** 或 **Veeam Agent Free** 替换第 4 个脚本。

---

## 二、运维脚本速查

1. **[1_setup_gdrive_and_init.bat](./1_setup_gdrive_and_init.bat)**：首次授权（支持自定义 Google Client ID/Secret）、生成加密密码并初始化云端仓库（已完成，换机或重建时才需再用）。
2. **[2_run_cloud_backup.bat](./2_run_cloud_backup.bat)**（调用 [2_run_cloud_backup.ps1](./2_run_cloud_backup.ps1)）：手动立即运行一次带 Windows VSS 热快照的增量云备份（支持终端加 `--dry-run` 仅演练、`--prune` 强制回收）。
   - 已内置优化：`--pack-size 64`、`--drive-chunk-size 64M`、`--tpslimit 8`、`--drive-use-trash=false`、`--group-by host,tags`、`RESTIC_PROGRESS_FPS=0.0166`（每分钟输出一次进度）。
3. **[3_restore_and_manage.bat](./3_restore_and_manage.bat)**：交互式管理菜单（查快照、搜索文件、安全还原到 `D:\Restores\`、看容量统计、5% 抽检云端数据块完整性、手动 `prune`、解锁残留锁）。
4. **[4_backup_c_system_image_to_e.bat](./4_backup_c_system_image_to_e.bat)**：手动立即执行一次 C 盘整盘系统镜像到 `E:\WindowsImageBackup`。
5. **[5_register_scheduled_tasks.bat](./5_register_scheduled_tasks.bat)**：一键注册 / 查看 / 卸载定时计划任务：
   - `Backup_Cloud_Restic_Daily`：每日 **`21:00`** 自动云备份；
   - `Backup_SystemImage_C_to_E_Monthly`：每 4 周周日 **`21:30`** 自动本地 E 盘系统镜像；
   - 均开启 `StartWhenAvailable`（到点若关机，下次开机登录桌面后自动后台静默补跑）与 `MultipleInstances IgnoreNew`（防重叠撞锁）。

---

## 三、日常定制方法

- **增减备份目录**：编辑 [include_paths.txt](./include_paths.txt)（例如将来想把 `E:\books` 或 `E:\软考-系统架构师` 也顺手备到 5 TB Google Drive，直接追加一行路径即可）。
- **增减排除规则**：编辑 [exclude_patterns.txt](./exclude_patterns.txt)（UTF-8 无 BOM；注意路径含 `$` 时须写成 `$$`，如 `$$RECYCLE.BIN`；想备份 `D:\wsl` 或 `D:\影视` 时删掉对应行即可）。
- **限速 / 备份前自动关 WSL**：编辑 [backup_config.ps1](./backup_config.ps1)：
  - `$Script:UploadLimitKiBs = 8192` → 限速 `8 MiB/s`（`0` 为不限速）；
  - `$Script:ShutdownWslFirst = $true` → 若以后恢复备份 `D:\wsl`，可开启备份前先 `wsl --shutdown`。
- **代理说明**：默认直连（适配路由器透明网关）；若开启 Windows 系统代理（如 Clash Verge 系统代理），脚本会自动读取并注入 `HTTP_PROXY`/`HTTPS_PROXY`。
- **运行日志**：保存在 `./logs/` 目录（云备份保留最近 30 份，本地镜像保留最近 12 份，已由 `.gitignore` 排除）。

---

## 四、灾难恢复手册（万一真的出事怎么救）

### 场景 1：误删了某个文件 / 项目 / 聊天记录（恢复单文件或历史版本）
1. 双击 [3_restore_and_manage.bat](./3_restore_and_manage.bat)。
2. 选 `[2]` 输入文件名或通配符搜索，或选 `[1]` 查看某天的快照 ID。
3. 选 `[3]`，输入快照 ID（回车默认 `latest`）和要恢复的路径（如 `/D/notes` 或 `/C/Users/kw/Desktop`），会安全还原到 `D:\Restores\restore_时间戳\`，绝不覆盖现有文件。

### 场景 2：系统崩溃无法开机（从本地 E 盘秒还原整个 C 盘）
1. 开机进 Windows 恢复环境（WinRE）或插任意 Win10/11 安装 U 盘 → 点击「修复计算机」→「疑难解答」→「高级选项」→「**系统映像恢复**」。
2. 系统会自动识别 `E:\WindowsImageBackup`，选择最新时间点一路下一步，约 15~30 分钟完整还原整个 C 盘（含系统、驱动与所有软件）。
3. *(也可以在正常系统下，右键 `E:\WindowsImageBackup\...\*.vhdx` 选择「装载」，像普通硬盘一样拷出单个文件。)*

### 场景 3：整台电脑损坏或换新电脑（从 Google Drive + 1Password 全量救回个人数据）
1. 新电脑安装 `restic` 和 `rclone`（例如 `scoop install restic rclone`）。
2. 从 **1Password** 取出两份已备份的凭据文件放到本地：
   - `rclone.conf` → 放到 `C:\Users\<新用户名>\scoop\persist\rclone\rclone.conf`（或任意路径并用 `$env:RCLONE_CONFIG` 指定）；
   - `restic_password.txt` → 放到 `C:\Users\<新用户名>\.config\restic-backup\restic_password.txt`。
3. 在 PowerShell 中执行恢复：
   ```powershell
   $env:RCLONE_CONFIG        = "C:\Users\$env:USERNAME\scoop\persist\rclone\rclone.conf"
   $env:RESTIC_PASSWORD_FILE = "C:\Users\$env:USERNAME\.config\restic-backup\restic_password.txt"
   $env:RESTIC_REPOSITORY    = "rclone:gdrive:Backups/DESKTOP-OL8INEO-restic"

   # 查看可用快照
   restic snapshots

   # 恢复最新快照到 D:\RestoredFromCloud（也可加 --include 仅恢复指定目录）
   restic restore latest --target D:\RestoredFromCloud
   ```
