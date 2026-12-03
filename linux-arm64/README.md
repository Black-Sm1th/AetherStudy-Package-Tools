# AetherStudy Linux ARM64 打包

在 Ubuntu 24.04 ARM64（`uname -m` 输出 `aarch64`）上打包。每个入口都会重新编译 Qt 客户端，运行 `pnpm build` 重建 OpenClaw，再生成 `medbuddy` 后端运行时和部署工具。客户端、Qt 运行时、Gateway 和部署配置都在同一个 `.deb` 里。

## 准备环境

| 用途 | 环境变量 | 默认路径 |
| --- | --- | --- |
| 客户端源码 | `CLIENT_ROOT` | `/home/admin/Aether_study/MedClaw` |
| 后端源码 | `BACKEND_SOURCE_ROOT` | `/home/admin/MedClaw` |
| Qt 6.8.3 ARM64 | `QT_ROOT` | `/home/admin/Qt/6.8.3/gcc_arm64` |
| 部署配置 | `DEPLOY_CONFIG` | `/home/admin/.config/aetherstudy/medclaw.deploy.json` |

- 打包机需要 Qt 的 `qmake`、Qt WebEngine、Qt PDF，以及 `make`、`g++`、`ld.gold`、`dpkg-deb`、`rsync`、`chrpath`、`flock`、Python 3、Node.js 和 pnpm。Node.js 与 pnpm 版本按后端 `package.json` 的要求安装，验证时使用的是 Node.js 24 和 pnpm 10.23.0。后端构建可能需要联网获取依赖。
- 客户端源码需要包含 `MedClaw.pro`、`updatecontroller.cpp` 和 `viewer-web/dist`。Web 组件源码有更新时，先生成对应的 `viewer-web/dist` 产物，再运行打包脚本。
- 部署配置使用 Linux 端的配置文件，需设置 `modelFromClient: true`，并填写 `embedding` 中的 `baseUrl`、`apiKey`、`model` 和 `dimensions`。配置会封入安装包，请在仓库外保管实际配置，并将含密钥的安装包分发给指定用户。

## 执行打包

在仓库根目录以普通用户执行所需版本的命令。

| 版本 | 命令 | qmake 参数 |
| --- | --- | --- |
| Main | `./linux-arm64/build-main-deb.sh` | 使用项目默认配置 |
| Image-C | `./linux-arm64/build-image-c-deb.sh` | `CONFIG+=product_c CONFIG+=tenant_imaging CONFIG+=network_public` |
| Image-B | `./linux-arm64/build-image-b-deb.sh` | `CONFIG+=product_b CONFIG+=tenant_imaging CONFIG+=network_choose` |

目录不同的打包机可以用环境变量指定路径。

```bash
CLIENT_ROOT=/path/to/client \
BACKEND_SOURCE_ROOT=/path/to/backend \
QT_ROOT=/path/to/Qt/6.8.3/gcc_arm64 \
DEPLOY_CONFIG="$HOME/.config/aetherstudy/medclaw.deploy.json" \
./linux-arm64/build-image-b-deb.sh
```

三个入口共用 `build-aetherstudy-deb.sh` 和 `packaging-assets/aetherstudy.png`。构建成功后，脚本会打印安装包的完整路径。

## 安装包与验证

默认输出到 `linux-arm64/packaging-output/`，可用 `OUTPUT_DIR` 指定其他目录。版本号取自客户端 `updatecontroller.cpp`。以版本 `2.1.0` 为例，三个包分别为 `AetherStudy_2.1.0_Main_arm64.deb`、`AetherStudy_2.1.0_Image-C_arm64.deb` 和 `AetherStudy_2.1.0_Image-B_arm64.deb`。再次打包会在成功后替换同名文件。

在目标机上登录桌面用户，进入安装包所在目录后安装。

```bash
sudo apt install ./AetherStudy_2.1.0_Image-B_arm64.deb
systemctl --user status openclaw-gateway.service --no-pager
```

安装程序会在安装用户的 systemd 会话可用时部署 Gateway。看到 `active (running)` 后可打开 **Aether study**。若安装时提示部署未完成，可在桌面用户的终端运行 `aetherstudy-backend-setup --deploy`，安装部署日志位于 `~/.openclaw/logs/package-install-deploy.log`。

三个包使用同一个软件包名 `aetherstudy` 和安装目录 `/opt/aetherstudy`。安装会替换已有版本，切换同版本的版型时在安装命令中添加 `--reinstall`。

## 卸载客户端和 Gateway

三个版型共用 [卸载脚本](uninstall-aetherstudy.sh)。保存工作并退出客户端后，在目标机上用原安装用户的桌面终端执行。卸载系统文件时，脚本会调用 `sudo`。

```bash
bash ./linux-arm64/uninstall-aetherstudy.sh
```

脚本会停止并移除指向安装目录的用户级 OpenClaw Gateway，卸载 `aetherstudy` 软件包，并清理 `/opt/aetherstudy` 下的残留文件。默认保留当前用户的客户端设置、部署配置和 `~/.openclaw`。

加上 `--purge-data` 会同时删除当前用户的 `~/.openclaw`、部署配置和三个版型的本地客户端数据。先用 `--dry-run` 预览涉及的路径。

```bash
bash ./linux-arm64/uninstall-aetherstudy.sh --purge-data --dry-run
bash ./linux-arm64/uninstall-aetherstudy.sh --purge-data
```
