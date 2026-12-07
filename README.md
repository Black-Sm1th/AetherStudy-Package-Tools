# AetherStudy 打包工具

| 平台 | 打包入口 | 安装包 |
| --- | --- | --- |
| Windows x64 | 仓库根目录下的 AetherStudy `.cmd` 脚本 | `.exe` |
| Linux ARM64 | `linux-arm64/` 下的 Bash 脚本，见 [Linux ARM64 打包说明](linux-arm64/README.md) | `.deb` |
| macOS arm64 | `macos-arm64/` 下的三个版本入口与卸载脚本，见 [macOS arm64 打包说明](macos-arm64/README.md) | `.pkg` |

## Windows x64

双击对应的 `.cmd` 入口即可打包。入口会自动申请管理员权限。

仅支持以下三个版本：

- 主版本：`AetherStudy-OneClick-Package.cmd` 快速打包，`AetherStudy-Full-Release-Package.cmd` 完整打包。qmake 参数为 `CONFIG+=product_c CONFIG+=network_public`。
- C 端影像版：`AetherStudy-Imaging-C-OneClick-Package.cmd` 快速打包，`AetherStudy-Imaging-C-Full-Release-Package.cmd` 完整打包。手机号登录，固定公网。qmake 参数为 `CONFIG+=product_c CONFIG+=tenant_imaging CONFIG+=network_public`。
- B 端影像版：`AetherStudy-Imaging-B-OneClick-Package.cmd` 快速打包，`AetherStudy-Imaging-B-Full-Release-Package.cmd` 完整打包。账号密码登录时可选公网或内网。qmake 参数为 `CONFIG+=product_b CONFIG+=tenant_imaging CONFIG+=network_choose`。

快速打包会在有变更或缺少产物时重建，未变化时可复用。完整打包会强制重新构建后端和客户端，并使用最大压缩。同一版本的两种模式共用输出目录和打包计数。

构建目录和打包计数相互独立不代表安装后可以并存：目前各 Windows 安装包使用同一个 AppId 和安装目录，新安装的版本会覆盖或升级已有版本。

桌面和开始菜单快捷方式使用随包安装的独立图标：主版本用 `images/icon.ico`，两个影像版用 `images/icon-dark.ico`。两类图标的安装路径不同，切换版本时不会共用同一个图标缓存路径。

### 目录

- `package-all.ps1`：完整打包流程。
- `MedClaw.iss`：Inno Setup 安装器工程。
- `package/client`：客户端安装载荷。
- `package/tools`：安装、升级、启动和卸载脚本。
- `tools/Inno`：内置 Inno Setup 编译器。
- `node-runner`：打包后端生产包使用的 Node.js。
- `cache`：本地缓存和版本计数状态。便携 PowerShell 压缩包存在时用于离线复用；缺失时，完整后端打包会自动下载，快速复用已有载荷不需要它。该目录保持在 Git 忽略列表中。
- `output`：生成的安装包。
- `logs`：打包日志。

### 源项目

默认从以下位置构建：

- 后端：`E:\openclaw\MedClaw`
- 客户端：`E:\MedClaw`

可在 PowerShell 中传入其他位置：

```powershell
.\package-all.ps1 -BackendRoot "E:\openclaw\MedClaw" -ClientRoot "E:\MedClaw"
```

也可以在管理员 PowerShell 中直接指定版本：

```powershell
.\package-all.ps1 -Edition Main
.\package-all.ps1 -Edition ImagingC
.\package-all.ps1 -Edition ImagingChoose
```

主版本输出到 `output`，影像 C 端输出到 `output-imaging-c`，影像 B 端输出到 `output-imaging-b-choose`。各版本使用独立的客户端构建目录、客户端载荷和打包计数，后端沿用共享的生产构建目录。

完整打包会依次执行后端 `pnpm install`、`pnpm build`、生产包生成、客户端构建和安装器编译。

### 安装包命名

安装包版本取自客户端 `updatecontroller.cpp` 中的客户端版本号，末尾用横杠追加当前客户端版本的打包次数，不再使用日期。例如客户端版本为 `v1.2.3` 时：

- 主版本第一次打包：`AetherStudy-Setup-1.2.3-1-x64.exe`
- 主版本第二次打包：`AetherStudy-Setup-1.2.3-2-x64.exe`
- 影像 C 端第一次打包：`AetherStudy-Imaging-C-Setup-1.2.3-1-x64.exe`
- 影像 B 端（网络可选）第一次打包：`AetherStudy-Imaging-B-Choose-Setup-1.2.3-1-x64.exe`

客户端版本发生变化后，打包次数从 `-1` 重新开始；各版本分别计数。

### 自动更新安装

自动更新隐藏完整安装向导，但会显示真实的安装进度窗口，并在完成后启动新版客户端：

更新会根据相同 `AppId` 的安装记录沿用原安装目录，包括用户选择的其他磁盘或自定义路径。只有找不到已有安装记录时才使用默认目录；显式传入 `/DIR="完整安装目录"` 可覆盖此选择。手动移动安装文件夹不会更新安装记录。

自动启动在 `postinstall` 完成阶段执行，等待后端文件同步、部署脚本和 Gateway 监听检查成功后再打开客户端；部署失败或需要重启 Windows 时不会自动启动。文件复制进度结束后仍可能需要等待后端部署，安装窗口会继续显示当前部署状态。

```powershell
& '.\AetherStudy-Setup-版本号-x64.exe' /SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /AUTOSTART=1
```

`/SILENT` 会隐藏安装向导并保留进度窗口；`/AUTOSTART=1` 是本安装器约定的参数，不传时独立执行的静默安装不会自动启动客户端。新版客户端会以原登录用户身份启动，不会继承安装器的管理员权限。安装器需要管理员权限，因此 Windows 仍可能显示一次 UAC 确认。

### 卸载数据

交互卸载提供“保留用户数据”和“删除所有用户数据”两个选项，默认选择保留。选择删除时会清理本产品的本地/漫游数据、OpenClaw 数据和登录设置。

静默卸载默认保留数据。需要彻底删除时显式传入：

```powershell
& 'C:\Program Files\AetherStudy\unins000.exe' /VERYSILENT /PURGEUSERDATA=1
```
