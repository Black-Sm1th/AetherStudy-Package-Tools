#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
# Build an ARM64 client and local OpenClaw Gateway package.
ROOT=$(CDPATH= cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
CLIENT_ROOT=${CLIENT_ROOT:-/home/admin/Aether_study/MedClaw}
CLIENT_BUILD_DIR=${CLIENT_BUILD_DIR:-$CLIENT_ROOT/build/Desktop_Qt_6_8_3_Release_choose}
BACKEND_SOURCE_ROOT=${BACKEND_SOURCE_ROOT:-/home/admin/MedClaw}
BACKEND_ROOT=${BACKEND_ROOT:-}
QT_ROOT=${QT_ROOT:-/home/admin/Qt/6.8.3/gcc_arm64}
DEPLOY_CONFIG=${DEPLOY_CONFIG:-/home/admin/.config/aetherstudy/medclaw.deploy.json}
OUTPUT_DIR=${OUTPUT_DIR:-$ROOT/packaging-output}

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
need_file() { [[ -f "$1" ]] || die "缺少文件：$1"; }
[[ $# -le 1 ]] || die "用法：$0 [Main|Image-C|Image-B]"
VARIANT=${1:-}
PACKAGE_VARIANT=$VARIANT
QMAKE_CONFIG=()
case "$VARIANT" in
  Main)
    DESCRIPTION='Main (public network)'
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_C MEDCLAW_EDITION_MAIN MEDCLAW_NETWORK_PUBLIC)
    ;;
  Image-C)
    DESCRIPTION='Image-C (public network)'
    QMAKE_CONFIG=(CONFIG+=product_c CONFIG+=tenant_imaging CONFIG+=network_public)
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_C MEDCLAW_EDITION_IMAGING MEDCLAW_NETWORK_PUBLIC)
    ;;
  Image-B)
    DESCRIPTION='Image-B (selectable network)'
    QMAKE_CONFIG=(CONFIG+=product_b CONFIG+=tenant_imaging CONFIG+=network_choose)
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_B MEDCLAW_TENANT_IMAGING MEDCLAW_EDITION_IMAGING MEDCLAW_NETWORK_CHOOSE)
    ;;
  '')
    # 无参数时仍支持从已有的 Image-B 构建目录打包。
    VERSION=${VERSION:-2.0.1}
    NETWORK_MODE=${NETWORK_MODE:-choose}
    case "$NETWORK_MODE" in
      internal|public|choose) ;;
      *) die 'NETWORK_MODE 必须是 internal、public 或 choose。' ;;
    esac
    PACKAGE_VARIANT="chang2_imaging_b_$NETWORK_MODE"
    DESCRIPTION="Image-B ($NETWORK_MODE network)"
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_B MEDCLAW_TENANT_IMAGING "MEDCLAW_NETWORK_${NETWORK_MODE^^}")
    ;;
  *) die "用法：$0 [Main|Image-C|Image-B]" ;;
esac

[[ $(uname -m) == aarch64 ]] || die "请在 ARM64 Linux 上运行此脚本。"
for tool in dpkg dpkg-deb tar rsync chrpath ldd python3 node pnpm flock; do
  command -v "$tool" >/dev/null || die "缺少构建工具：$tool"
done
if [[ -z ${VERSION:-} ]]; then
  need_file "$CLIENT_ROOT/updatecontroller.cpp"
  VERSION=$(sed -nE 's/^[[:space:]]*const QString clientVersion\(QStringLiteral\("v?([0-9]+(\.[0-9]+){2})"\)\);[[:space:]]*$/\1/p' "$CLIENT_ROOT/updatecontroller.cpp")
  [[ -n "$VERSION" ]] || die "无法从 $CLIENT_ROOT/updatecontroller.cpp 读取客户端版本。"
fi
dpkg --validate-version "$VERSION" || die "软件包版本无效：$VERSION"
OUTPUT=$OUTPUT_DIR/AetherStudy_${VERSION}_${PACKAGE_VARIANT}_arm64.deb

for f in \
  "$ROOT/packaging-assets/aetherstudy.png" \
  "$BACKEND_SOURCE_ROOT/package.json" "$BACKEND_SOURCE_ROOT/scripts/pack-tenant-prod.mjs" \
  "$BACKEND_SOURCE_ROOT/scripts/build-runtime.mjs" "$DEPLOY_CONFIG" \
  "$BACKEND_SOURCE_ROOT/tenants/medbuddy/profile.json" \
  "$QT_ROOT/lib/libQt6Core.so.6.8.3" "$QT_ROOT/plugins/platforms/libqxcb.so" \
  "$QT_ROOT/resources/icudtl.dat" "$QT_ROOT/translations/qtwebengine_locales/en-US.pak"; do need_file "$f"; done
python3 - "$DEPLOY_CONFIG" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    cfg = json.load(f)
if cfg.get("modelFromClient") is not True:
    raise SystemExit("错误：部署配置必须设置 modelFromClient=true。")
embedding = cfg.get("embedding") or {}
if not all(embedding.get(k) for k in ("baseUrl", "apiKey", "model", "dimensions")):
    raise SystemExit("错误：部署配置中的 embedding 参数不完整。")
PY

mkdir -p "$OUTPUT_DIR"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/aetherstudy-deb.XXXXXX")
TEMP_DEB=
cleanup() {
  if [[ -n "$TEMP_DEB" ]]; then rm -f -- "$TEMP_DEB"; fi
  rm -rf -- "$STAGE"
}
trap cleanup EXIT

if [[ -n "$VARIANT" ]]; then
  need_file "$CLIENT_ROOT/MedClaw.pro"
  need_file "$CLIENT_ROOT/viewer-web/dist/index.html"
  [[ -x "$QT_ROOT/bin/qmake" ]] || die "找不到可执行的 qmake：$QT_ROOT/bin/qmake"
  for tool in make g++; do command -v "$tool" >/dev/null || die "缺少构建工具：$tool"; done
  CLIENT_ROOT=$(realpath -e -- "$CLIENT_ROOT")
  QT_ROOT=$(realpath -e -- "$QT_ROOT")
  BUILD_JOBS=${BUILD_JOBS:-8}
  [[ "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]] || die 'BUILD_JOBS 必须是正整数。'
  CLIENT_BUILD_DIR=$STAGE/client-build
  mkdir -p "$CLIENT_BUILD_DIR"
  printf '== 从当前源码重新编译 %s 客户端（%s） ==\n' "$VARIANT" "$VERSION"
  (
    cd "$CLIENT_BUILD_DIR"
    umask 022
    "$QT_ROOT/bin/qmake" "$CLIENT_ROOT/MedClaw.pro" "${QMAKE_CONFIG[@]}"
    make -j "$BUILD_JOBS"
  )
  BACKEND_ROOT=${BACKEND_ROOT:-$STAGE/backend}
elif [[ -z "$BACKEND_ROOT" ]]; then
  mkdir -p "$BACKEND_SOURCE_ROOT/dist/prod"
  BACKEND_ROOT=$(mktemp -d "$BACKEND_SOURCE_ROOT/dist/prod/aetherstudy-${VERSION}-${NETWORK_MODE}.XXXXXX")
fi

for f in "$CLIENT_BUILD_DIR/AetherStudy" "$CLIENT_BUILD_DIR/Makefile" \
  "$CLIENT_BUILD_DIR/viewer-web/index.html"; do need_file "$f"; done
DEFINES=$(awk '/^DEFINES[[:space:]]*=/ { print; exit }' "$CLIENT_BUILD_DIR/Makefile")
for define in "${EXPECTED_DEFINES[@]}"; do
  [[ " $DEFINES " == *" -D$define "* ]] || die "客户端构建缺少 -D$define：$CLIENT_BUILD_DIR/Makefile"
done

# 后端构建与打包会写入同一源码树，串行执行以避免不同版本的构建互相干扰。
(
  printf '== 等待 OpenClaw 后端构建锁 ==\n'
  flock 9
  if [[ -e "$BACKEND_ROOT" || -L "$BACKEND_ROOT" ]]; then
    [[ -d "$BACKEND_ROOT" && ! -L "$BACKEND_ROOT" ]] || die "BACKEND_ROOT 必须是目录：$BACKEND_ROOT"
    first_entry=$(find "$BACKEND_ROOT" -mindepth 1 -maxdepth 1 -print -quit)
    [[ -z "$first_entry" ]] || \
      die "指定的 BACKEND_ROOT 非空，为防止覆盖现有生产包已停止：$BACKEND_ROOT"
  fi
  umask 022
  printf '== 从当前源码重新构建 OpenClaw 后端 ==\n'
  (
    cd "$BACKEND_SOURCE_ROOT"
    if [[ ! -d node_modules ]]; then pnpm install --frozen-lockfile; fi
    pnpm build
  )
  printf '== 重新生成 medbuddy ARM64 后端运行时与部署工具 ==\n'
  node "$BACKEND_SOURCE_ROOT/scripts/pack-tenant-prod.mjs" --tenant medbuddy --out "$BACKEND_ROOT"
) 9<"$BACKEND_SOURCE_ROOT"
find "$BACKEND_ROOT" -type f -exec chmod go+r {} +
chmod 0600 "$BACKEND_ROOT/openclaw.tenant.json"
for f in \
  "$BACKEND_ROOT/dist/index.js" "$BACKEND_ROOT/runtime/node/bin/node" \
  "$BACKEND_ROOT/scripts/medclaw-deploy.mjs" \
  "$BACKEND_ROOT/scripts/medclaw-gateway-restart.mjs" \
  "$BACKEND_ROOT/openclaw.tenant.json"; do need_file "$f"; done
PKG="$STAGE/pkg"
CLIENT="$PKG/opt/aetherstudy/client"
BACKEND="$PKG/opt/aetherstudy/runtime/backend"
mkdir -p "$CLIENT" "$BACKEND" "$PKG/etc/aetherstudy" \
  "$PKG/usr/bin" "$PKG/usr/share/applications" \
  "$PKG/usr/share/pixmaps" \
  "$PKG/usr/share/doc/aetherstudy" "$PKG/DEBIAN"

printf '== 复制客户端与 Qt 运行时（%s） ==\n' "$DESCRIPTION"
BUILD="$CLIENT_BUILD_DIR"
install -m 0755 "$BUILD/AetherStudy" "$CLIENT/AetherStudy"
rsync -a --delete "$BUILD/viewer-web/" "$CLIENT/viewer-web/"
mkdir -p "$CLIENT/lib"
rsync -a --include='libQt6*.so*' --include='libicu*.so*' --exclude='*' \
  "$QT_ROOT/lib/" "$CLIENT/lib/"
for plugin_dir in iconengines imageformats platforminputcontexts platforms sqldrivers tls xcbglintegrations; do
  [[ -d "$QT_ROOT/plugins/$plugin_dir" ]] || die "Qt 插件目录不存在：$plugin_dir"
  mkdir -p "$CLIENT/plugins/$plugin_dir"
  if [[ "$plugin_dir" == sqldrivers ]]; then
    install -m 0644 "$QT_ROOT/plugins/sqldrivers/libqsqlite.so" "$CLIENT/plugins/sqldrivers/libqsqlite.so"
  else
    rsync -a "$QT_ROOT/plugins/$plugin_dir/" "$CLIENT/plugins/$plugin_dir/"
  fi
done
rsync -a --exclude='*.a' --exclude='*.prl' --exclude='objects-*' --exclude='.qt' \
  "$QT_ROOT/qml/" "$CLIENT/qml/"
mkdir -p "$CLIENT/resources" "$CLIENT/translations" "$CLIENT/libexec"
rsync -a --include='*.pak' --include='*.dat' --include='*.bin' --exclude='*' \
  "$QT_ROOT/resources/" "$CLIENT/resources/"
rsync -a "$QT_ROOT/translations/" "$CLIENT/translations/"
rsync -a "$QT_ROOT/libexec/QtWebEngineProcess" "$CLIENT/libexec/QtWebEngineProcess"
for license in LICENSE.Chromium LicenseRef-Qt-Commercial.txt LicenseRef-Tango-Icons-Public-Domain.txt; do
  if [[ -f "$QT_ROOT/../Src/qtwebengine/$license" ]]; then
    install -m 0644 "$QT_ROOT/../Src/qtwebengine/$license" "$CLIENT/$license"
  fi
done
cat > "$CLIENT/qt.conf" <<'EOF'
[Paths]
Prefix=.
Binaries=.
Libraries=lib
Plugins=plugins
QmlImports=qml
Data=.
Translations=translations
LibraryExecutables=libexec
EOF
chmod 0644 "$CLIENT/qt.conf"
chrpath -r '$ORIGIN/lib' "$CLIENT/AetherStudy" >/dev/null

cat > "$PKG/usr/bin/aetherstudy" <<'EOF'
#!/bin/sh
set -eu
APPROOT=/opt/aetherstudy/client
export LD_LIBRARY_PATH="$APPROOT/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export QT_PLUGIN_PATH="$APPROOT/plugins"
export QT_QPA_PLATFORM_PLUGIN_PATH="$APPROOT/plugins/platforms"
export QML2_IMPORT_PATH="$APPROOT/qml"
export QTWEBENGINEPROCESS_PATH="$APPROOT/libexec/QtWebEngineProcess"
export QTWEBENGINE_RESOURCES_PATH="$APPROOT/resources"
export QTWEBENGINE_LOCALES_PATH="$APPROOT/translations/qtwebengine_locales"
exec "$APPROOT/AetherStudy" "$@"
EOF
chmod 0755 "$PKG/usr/bin/aetherstudy"
install -m 0644 "$ROOT/packaging-assets/aetherstudy.png" "$PKG/usr/share/pixmaps/aetherstudy.png"

printf '== 复制预构建 MedClaw Gateway 运行时 ==\n'
rsync -a --delete "$BACKEND_ROOT/" "$BACKEND/"
find "$BACKEND" -type f -exec chmod go+r {} +
chmod 0600 "$BACKEND/openclaw.tenant.json"
printf '== 写入部署配置（密钥不会输出到终端） ==\n'
install -m 0600 "$DEPLOY_CONFIG" "$PKG/etc/aetherstudy/medclaw.deploy.json"

cat > "$PKG/usr/bin/aetherstudy-backend-setup" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
B=/opt/aetherstudy/runtime/backend
N="$B/runtime/node/bin/node"
SOURCE_CONFIG=/etc/aetherstudy/medclaw.deploy.json
CROOT="$HOME/.config/aetherstudy"
C="$CROOT/medclaw.deploy.json"
mkdir -p "$CROOT"
chmod 0700 "$CROOT"
if [ ! -f "$C" ]; then
  if [ -r "$SOURCE_CONFIG" ]; then
    install -m 0600 "$SOURCE_CONFIG" "$C"
  elif command -v sudo >/dev/null 2>&1; then
    sudo install -o "$(id -u)" -g "$(id -g)" -m 0600 "$SOURCE_CONFIG" "$C"
  else
    echo "无法读取部署配置；请通过软件包安装，或联系管理员修复权限。" >&2
    exit 1
  fi
fi
if [ "${1:-}" = --deploy ]; then
  exec "$N" "$B/scripts/medclaw-deploy.mjs" --config "$C" --pkg-root "$B"
fi
echo "部署配置已就绪：$C"
echo "需要手动部署或重试时运行：aetherstudy-backend-setup --deploy"
EOF
chmod 0755 "$PKG/usr/bin/aetherstudy-backend-setup"

cat > "$PKG/usr/share/applications/aetherstudy.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Aether study
Name[zh_CN]=Aether study
Comment=医学影像工作站
Exec=/usr/bin/aetherstudy
TryExec=/usr/bin/aetherstudy
Icon=aetherstudy
Terminal=false
Categories=Office;
StartupNotify=true
EOF
chmod 0644 "$PKG/usr/share/applications/aetherstudy.desktop"
cat > "$PKG/DEBIAN/control" <<EOF
Package: aetherstudy
Version: $VERSION
Section: science
Priority: optional
Architecture: arm64
Maintainer: AetherStudy
Depends: bash, ca-certificates, desktop-file-utils, xdg-utils, libasound2t64 (>= 1.0.17), libbrotli1 (>= 0.6.0), libc6 (>= 2.38), libdbus-1-3 (>= 1.9.14), libdrm2 (>= 2.4.62), libegl1, libevent-2.1-7t64 (>= 2.1.8-stable), libexpat1 (>= 2.1~beta3), libfontconfig1 (>= 2.12.6), libfreetype6 (>= 2.11.1), libgbm1 (>= 17.1.0~rc2), libgcc-s1 (>= 4.2), libgl1, libglib2.0-0t64 (>= 2.26.0), libice6 (>= 1:1.0.0), liblcms2-2 (>= 2.2+git20110628), libminizip1t64, libnspr4 (>= 2:4.9-2~), libnss3 (>= 2:3.30), libopus0 (>= 1.1), libsm6, libsnappy1v5 (>= 1.1.10), libstdc++6 (>= 13.1), libtiff6 (>= 4.0.3), libwayland-client0 (>= 1.20.0), libwayland-cursor0 (>= 1.8.1), libwayland-egl1 (>= 1.15.0), libwebp7 (>= 1.3.2), libwebpdemux2 (>= 1.3.2), libwebpmux3 (>= 1.3.2), libx11-6 (>= 2:1.4.99.1), libx11-xcb1 (>= 1.8.7), libxcb-cursor0 (>= 0.0.99), libxcb-glx0, libxcb-icccm4 (>= 0.4.1), libxcb-image0 (>= 0.2.1), libxcb-keysyms1 (>= 0.4.0), libxcb-randr0 (>= 1.12), libxcb-render-util0, libxcb-render0, libxcb-shape0, libxcb-shm0 (>= 1.10), libxcb-sync1, libxcb-xfixes0, libxcb-xkb1, libxcb1 (>= 1.9.2), libxcomposite1 (>= 1:0.4.5), libxdamage1 (>= 1:1.1), libxext6, libxfixes3, libxkbcommon-x11-0 (>= 0.5.0), libxkbcommon0 (>= 0.5.0), libxkbfile1 (>= 1:1.1.0), libxml2 (>= 2.7.4), libxrandr2, libxslt1.1 (>= 1.1.27), libxtst6, libzstd1 (>= 1.5.5), zlib1g (>= 1:1.2.11)
Description: AetherStudy $DESCRIPTION workstation
 Bundles the ARM64 desktop client, Qt runtime, MedClaw Gateway production runtime,
 and the supplied deployment configuration for one-package installation.
EOF
cat > "$PKG/DEBIAN/conffiles" <<'EOF'
/etc/aetherstudy/medclaw.deploy.json
EOF
cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -u
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi
user=${SUDO_USER:-}
if [ -n "$user" ] && [ "$user" != root ] && id "$user" >/dev/null 2>&1; then
  uid=$(id -u "$user")
  home=$(getent passwd "$user" | cut -d: -f6)
  group=$(id -gn "$user")
  runtime=/run/user/$uid
  config_dir="$home/.config/aetherstudy"
  config="$config_dir/medclaw.deploy.json"
  if [ -n "$home" ]; then
    install -d -o "$user" -g "$group" -m 0700 "$config_dir"
    if [ ! -f "$config" ]; then install -o "$user" -g "$group" -m 0600 /etc/aetherstudy/medclaw.deploy.json "$config"; fi
    install -d -o "$user" -g "$group" -m 0700 "$home/.openclaw"
    backend_dir=/opt/aetherstudy/runtime/backend
    if [ -d "$backend_dir" ]; then
      if ! chgrp -R "$group" "$backend_dir" \
        || ! find "$backend_dir" -type d -exec chmod 0750 {} + \
        || ! find "$backend_dir" -type f -perm /111 -exec chmod 0750 {} + \
        || ! find "$backend_dir" -type f ! -perm /111 -exec chmod 0640 {} +; then
        echo "Unable to grant $user access to the Gateway runtime files." >&2
        exit 1
      fi
      if [ -f "$backend_dir/python-skills.json" ] && ! chmod 0660 "$backend_dir/python-skills.json"; then
        echo "Unable to grant $user write access to python-skills.json." >&2
        exit 1
      fi
    fi
    if [ -S "$runtime/bus" ] && command -v runuser >/dev/null 2>&1; then
      install -d -o "$user" -g "$group" -m 0700 "$home/.openclaw/logs"
      if runuser -u "$user" -- env HOME="$home" XDG_RUNTIME_DIR="$runtime" DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" sh -c 'umask 077; exec /usr/bin/aetherstudy-backend-setup --deploy >> "$HOME/.openclaw/logs/package-install-deploy.log" 2>&1'; then
        echo "AetherStudy Gateway deployed for $user."
      else
        echo "AetherStudy Gateway deployment did not complete; retry with aetherstudy-backend-setup --deploy. Log: $home/.openclaw/logs/package-install-deploy.log" >&2
      fi
    else
      echo "AetherStudy installed. Run aetherstudy-backend-setup --deploy from the desktop user's terminal to deploy Gateway."
    fi
  fi
fi
exit 0
EOF
chmod 0755 "$PKG/DEBIAN/postinst"
cat > "$PKG/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -u
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi
# Preserve ~/.openclaw and the user's deployment configuration on uninstall.
exit 0
EOF
chmod 0755 "$PKG/DEBIAN/postrm"
chmod 0644 "$PKG/DEBIAN/control" "$PKG/DEBIAN/conffiles"
cat > "$PKG/usr/share/doc/aetherstudy/README" <<EOF
AetherStudy $DESCRIPTION ARM64 package
Version: $VERSION

Contains the desktop client, Qt runtime, prebuilt MedClaw Gateway runtime, and
the supplied deployment configuration. Installation deploys the per-user
Gateway when a desktop session is active. Manual retry:
aetherstudy-backend-setup --deploy
Gateway logs: ~/.openclaw/logs/package-install-deploy.log
Uninstall keeps ~/.openclaw and user configuration.

The deployment configuration contains service credentials. Distribute the
package only to intended recipients and rotate shared credentials if needed.
EOF
chmod 0644 "$PKG/usr/share/doc/aetherstudy/README"
find "$PKG" -type d -exec chmod 0755 {} +
chmod 0600 "$PKG/etc/aetherstudy/medclaw.deploy.json"

printf '== 检查客户端和 Qt 插件依赖、部署配置权限 ==\n'
check_ldd() {
  local binary="$1" output
  output=$(LD_LIBRARY_PATH="$CLIENT/lib" ldd "$binary" 2>&1 || true)
  if grep -q 'not found' <<<"$output"; then printf '%s\n' "$output" >&2; die "动态库未解析：$binary"; fi
}
check_ldd "$CLIENT/AetherStudy"
while IFS= read -r plugin; do check_ldd "$plugin"; done < <(find "$CLIENT/plugins" "$CLIENT/qml" -type f -name '*.so' -print)
python3 - "$PKG/etc/aetherstudy/medclaw.deploy.json" <<'PY'
import json, os, stat, sys
p = sys.argv[1]
json.load(open(p, encoding="utf-8"))
mode = stat.S_IMODE(os.stat(p).st_mode)
if mode != 0o600:
    raise SystemExit(f"部署配置权限必须为 0600，实际为 {mode:o}")
PY
printf '== 生成单文件 Debian 安装包 ==\n'
TEMP_DEB=$(mktemp "$OUTPUT_DIR/.aetherstudy-deb.XXXXXX")
dpkg-deb --root-owner-group -Zxz -z6 --build "$PKG" "$TEMP_DEB"
dpkg-deb --info "$TEMP_DEB" | sed -n '1,30p'
dpkg-deb --fsys-tarfile "$TEMP_DEB" | tar -tf - | awk '
  $0 == "./etc/aetherstudy/medclaw.deploy.json" { config = 1 }
  $0 == "./opt/aetherstudy/client/AetherStudy" { client = 1 }
  $0 == "./opt/aetherstudy/runtime/backend/dist/index.js" { gateway = 1 }
  $0 == "./opt/aetherstudy/runtime/backend/scripts/medclaw-deploy.mjs" { deploy = 1 }
  $0 == "./usr/bin/aetherstudy-backend-setup" { setup = 1 }
  END { exit !(config && client && gateway && deploy && setup) }
' || die "生成包缺少必要文件。"
chmod 0600 "$TEMP_DEB"
mv -fT -- "$TEMP_DEB" "$OUTPUT"
TEMP_DEB=
printf '\n安装包已生成：%s\n' "$OUTPUT"
du -h "$OUTPUT"

