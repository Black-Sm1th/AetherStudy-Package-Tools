# AetherStudy macOS arm64 打包

在 Apple Silicon Mac 上运行。三个入口分别构建客户端和 medbuddy OpenClaw 后端，生成适用于 macOS 12 及以上 Apple Silicon 电脑的安装包。

| 版本 | 入口 | qmake 配置 | 安装包文件名示例 |
| --- | --- | --- | --- |
| 主版本 | ./macos-arm64/build-main-pkg.sh | product_c、network_public | AetherStudy-2.1.0-macOS-arm64.pkg |
| 影像 C 端 | ./macos-arm64/build-image-c-pkg.sh | product_c、tenant_imaging、network_public | AetherStudy-2.1.0-Image-C-macOS-arm64.pkg |
| 影像 B 端 | ./macos-arm64/build-image-b-pkg.sh | product_b、tenant_imaging、network_choose | AetherStudy-2.1.0-Image-B-macOS-arm64.pkg |

三个入口共用 build-aetherstudy-pkg.sh。直接运行该脚本时也可传入 Main、Image-C 或 Image-B，省略参数时构建主版本。每次都会重新编译客户端和后端，并生成生产运行时。版本号取自客户端 updatecontroller.cpp，成功后会替换同名安装包。客户端和后端当前源码的本地修改也会参与构建。

打包机需要 Xcode 命令行工具、Qt 6.8.3（包含 WebEngine 和 PDF）、Python 3、后端要求的 Node.js、npm 和 pnpm，以及后端源码的依赖。缺少后端依赖目录时，脚本会执行冻结锁文件的安装。打包过程需要联网下载 Miniforge，后端依赖安装和生产运行时生成也可能需要联网。

| 环境变量 | 默认值 |
| --- | --- |
| CLIENT_ROOT | ~/MedClaw |
| BACKEND_SOURCE_ROOT | ~/openclaw/MedClaw |
| QT_ROOT | ~/Qt/6.8.3/macos |
| OUTPUT_DIR | 仓库的 output 目录 |
| NODE_BIN、NPM_BIN、PNPM_BIN | 从 PATH 查找 |
| BUILD_JOBS | 1 |

在仓库根目录运行所需的入口。可以通过环境变量指定工具或源码路径。MINIFORGE_INSTALLER 可指向已下载的 Miniforge 26.9.4-2 macOS arm64 安装脚本，构建时会校验其 SHA-256。

```bash
CLIENT_ROOT="$HOME/MedClaw" \
BACKEND_SOURCE_ROOT="$HOME/openclaw/MedClaw" \
NODE_BIN="/path/to/node" NPM_BIN="/path/to/npm" PNPM_BIN="/path/to/pnpm" \
MINIFORGE_INSTALLER="/path/to/Miniforge3-26.9.4-2-MacOSX-arm64.sh" \
./macos-arm64/build-image-c-pkg.sh
```

三个版本共用应用和安装记录。安装其他版本时会覆盖当前版本。安装时需要已登录的 macOS 桌面用户和管理员权限，客户端安装在 /Applications/AetherStudy.app。安装器会为当前桌面用户部署 Miniforge 和 OpenClaw Gateway，客户端登录后会更新模型和知识库配置。安装日志可在 macOS 安装器日志中查看，Conda 安装日志位于 ~/.openclaw/logs/conda-install.log。

默认使用临时应用签名，安装包没有开发者签名或公证。设置 CODESIGN_IDENTITY 可指定应用签名身份，安装包签名和公证需要另行处理。

## 卸载客户端与 OpenClaw Gateway

保存工作并退出客户端后，双击安装后的应用内 Contents/Resources/uninstall-aetherstudy.command，或在安装用户的终端运行仓库中的脚本。系统会提示输入管理员密码。脚本移除 /Applications/AetherStudy.app、安装记录和当前用户由该应用启动的 OpenClaw Gateway。默认保留 ~/.openclaw 和客户端用户数据。

```bash
./macos-arm64/uninstall-aetherstudy.command
```

可以先预览操作。添加 --purge-data 会同时删除当前用户的 OpenClaw 数据（包括 Conda 环境）和三个版本的客户端设置、数据及缓存。

```bash
./macos-arm64/uninstall-aetherstudy.command --dry-run
./macos-arm64/uninstall-aetherstudy.command --purge-data
```
