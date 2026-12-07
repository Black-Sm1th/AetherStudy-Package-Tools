#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
CLIENT_ROOT=${CLIENT_ROOT:-$HOME/MedClaw}
BACKEND_SOURCE_ROOT=${BACKEND_SOURCE_ROOT:-$HOME/openclaw/MedClaw}
QT_ROOT=${QT_ROOT:-$HOME/Qt/6.8.3/macos}
OUTPUT_DIR=${OUTPUT_DIR:-$REPO_DIR/output}
NODE_BIN=${NODE_BIN:-$(command -v node || true)}
PNPM_BIN=${PNPM_BIN:-$(command -v pnpm || true)}
NPM_BIN=${NPM_BIN:-$(command -v npm || true)}
BUILD_JOBS=${BUILD_JOBS:-1}
MINIFORGE_NAME=Miniforge3-26.9.4-2-MacOSX-arm64.sh
MINIFORGE_SHA256=fb567612b76f4ef46de326f04425dbe381b6afc6a66c545f5043255a5ef34258

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
need_file() { [[ -f "$1" ]] || die "缺少文件：$1"; }
[[ $# -le 1 ]] || die "用法：$0 [Main|Image-C|Image-B]"
VARIANT=${1:-Main}
case "$VARIANT" in
  Main)
    QMAKE_CONFIG=(CONFIG+=product_c CONFIG+=network_public)
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_C MEDCLAW_EDITION_MAIN MEDCLAW_NETWORK_PUBLIC)
    ICON_PATH="$CLIENT_ROOT/images/icon.ico"
    PACKAGE_SUFFIX=
    ;;
  Image-C)
    QMAKE_CONFIG=(CONFIG+=product_c CONFIG+=tenant_imaging CONFIG+=network_public)
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_C MEDCLAW_EDITION_IMAGING MEDCLAW_NETWORK_PUBLIC)
    ICON_PATH="$CLIENT_ROOT/images/icon-dark.ico"
    PACKAGE_SUFFIX=-Image-C
    ;;
  Image-B)
    QMAKE_CONFIG=(CONFIG+=product_b CONFIG+=tenant_imaging CONFIG+=network_choose)
    EXPECTED_DEFINES=(MEDCLAW_PRODUCT_B MEDCLAW_TENANT_IMAGING MEDCLAW_EDITION_IMAGING MEDCLAW_NETWORK_CHOOSE)
    ICON_PATH="$CLIENT_ROOT/images/icon-dark.ico"
    PACKAGE_SUFFIX=-Image-B
    ;;
  *) die "用法：$0 [Main|Image-C|Image-B]" ;;
esac
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || die '请在 Apple Silicon macOS 上运行。'
[[ "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]] || die 'BUILD_JOBS 必须是正整数。'
for tool in make python3 pkgbuild productbuild codesign iconutil sips shasum curl shlock; do
  command -v "$tool" >/dev/null || die "缺少工具：$tool"
done
for file in "$CLIENT_ROOT/MedClaw.pro" "$CLIENT_ROOT/updatecontroller.cpp" \
  "$ICON_PATH" "$CLIENT_ROOT/viewer-web/dist/index.html" \
  "$BACKEND_SOURCE_ROOT/package.json" "$BACKEND_SOURCE_ROOT/scripts/pack-tenant-prod.mjs" \
  "$BACKEND_SOURCE_ROOT/tenants/medbuddy/profile.json" \
  "$SCRIPT_DIR/install-local-macos.mjs" "$SCRIPT_DIR/installer-scripts/postinstall" \
  "$SCRIPT_DIR/uninstall-aetherstudy.command"; do
  need_file "$file"
done
[[ -x "$QT_ROOT/bin/qmake" && -x "$QT_ROOT/bin/macdeployqt" ]] || die "找不到 Qt 构建工具：$QT_ROOT/bin"
[[ -x "$NODE_BIN" && -x "$PNPM_BIN" && -x "$NPM_BIN" ]] || die '请通过 NODE_BIN、PNPM_BIN 和 NPM_BIN 指定可执行的 Node.js、pnpm 和 npm。'
NODE_BIN_DIR=$(cd "$(dirname "$NODE_BIN")" && pwd)
export PATH="$NODE_BIN_DIR:$PATH"
"$NODE_BIN" -e 'const [major, minor] = process.versions.node.split(".").map(Number); if (process.platform !== "darwin" || process.arch !== "arm64" || major < 22 || (major === 22 && minor < 16)) process.exit(1)' || die '需要 macOS arm64 Node.js 22.16.0 或更新版本。'
EXPECTED_PNPM=$("$NODE_BIN" -p 'require(process.argv[1]).packageManager.replace(/^pnpm@/, "")' "$BACKEND_SOURCE_ROOT/package.json")
[[ $("$PNPM_BIN" --version) == "$EXPECTED_PNPM" ]] || die "后端要求 pnpm $EXPECTED_PNPM，请设置 PNPM_BIN。"
VERSION=$(sed -nE 's/^[[:space:]]*const QString clientVersion\(QStringLiteral\("v?([0-9]+(\.[0-9]+){2})"\)\);[[:space:]]*$/\1/p' "$CLIENT_ROOT/updatecontroller.cpp")
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die '无法从客户端源码读取版本号。'

mkdir -p "$OUTPUT_DIR"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/aetherstudy-macos-pkg.XXXXXXXX")
LOCK="$BACKEND_SOURCE_ROOT/.aetherstudy-macos-build.lock"
LOCK_HELD=0
TEMP_PKG=
cleanup() {
  if [[ "$LOCK_HELD" == 1 ]]; then rm -f "$LOCK"; fi
  if [[ -n "$TEMP_PKG" ]]; then rm -f "$TEMP_PKG"; fi
  rm -rf "$STAGE"
}
trap cleanup EXIT
shlock -f "$LOCK" -p "$$" || die '已有 macOS 打包任务正在构建该后端。'
LOCK_HELD=1

# build-runtime resolves pnpm beside process.execPath, so provide a matched pair.
mkdir -p "$STAGE/tools"
cp "$NODE_BIN" "$STAGE/tools/node"
export AETHER_PNPM_BIN="$PNPM_BIN" AETHER_NPM_BIN="$NPM_BIN"
cat > "$STAGE/tools/pnpm" <<'EOF'
#!/bin/sh
exec "$AETHER_PNPM_BIN" "$@"
EOF
cat > "$STAGE/tools/npm" <<'EOF'
#!/bin/sh
exec "$AETHER_NPM_BIN" "$@"
EOF
chmod 755 "$STAGE/tools/node" "$STAGE/tools/pnpm" "$STAGE/tools/npm"
export PATH="$STAGE/tools:$PATH"
export LC_ALL=en_US.UTF-8

printf '== 重新构建 AetherStudy %s 客户端 %s ==\n' "$VARIANT" "$VERSION"
mkdir -p "$STAGE/client-build" "$STAGE/root/Applications"
(
  cd "$STAGE/client-build"
  "$QT_ROOT/bin/qmake" "$CLIENT_ROOT/MedClaw.pro" CONFIG+=release "${QMAKE_CONFIG[@]}"
  for define in "${EXPECTED_DEFINES[@]}"; do
    grep -Eq "(^|[[:space:]])-D$define([[:space:]]|$)" Makefile || die "客户端缺少编译配置：$define"
  done
  make -j "$BUILD_JOBS"
)
APP="$STAGE/root/Applications/AetherStudy.app"
[[ -f "$STAGE/client-build/viewer-web/index.html" ]] || die '客户端阅片资源缺失。'
mv "$STAGE/client-build/AetherStudy.app" "$APP"
mkdir -p "$APP/Contents/viewer-web"
mv "$STAGE/client-build/viewer-web" "$APP/Contents/viewer-web/dist"
rm -rf "$STAGE/client-build"

printf '== 安装客户端图标与 Qt 运行库 ==\n'
mkdir -p "$STAGE/AppIcon.iconset" "$APP/Contents/Resources"
sips -s format png "$ICON_PATH" --out "$STAGE/icon.png" >/dev/null
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$STAGE/icon.png" --out "$STAGE/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$STAGE/icon.png" --out "$STAGE/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$STAGE/AppIcon.iconset" -o "$APP/Contents/Resources/icon.icns"
python3 - "$APP/Contents/Info.plist" "$VERSION" <<'PY'
import plistlib, sys
path, version = sys.argv[1:]
with open(path, 'rb') as file:
    info = plistlib.load(file)
info.update(CFBundleIdentifier='cn.aethermind.aetherstudy',
            CFBundleName='AetherStudy', CFBundleDisplayName='Aether Study',
            CFBundleShortVersionString=version, CFBundleVersion=version,
            CFBundleIconFile='icon.icns', NSHighResolutionCapable=True)
with open(path, 'wb') as file:
    plistlib.dump(info, file)
PY
"$QT_ROOT/bin/macdeployqt" "$APP" "-qmldir=$CLIENT_ROOT"
if [[ -d "$APP/Contents/PlugIns/sqldrivers" ]]; then
  find "$APP/Contents/PlugIns/sqldrivers" -type f ! -name '*qsqlite*' -delete
fi

printf '== 重新构建 OpenClaw 后端 ==\n'
(
  cd "$BACKEND_SOURCE_ROOT"
  if [[ ! -d node_modules ]]; then pnpm install --frozen-lockfile; fi
  pnpm build
)
BACKEND="$APP/Contents/runtime/backend"
printf '== 生成 medbuddy 后端运行时 ==\n'
node "$BACKEND_SOURCE_ROOT/scripts/pack-tenant-prod.mjs" --tenant medbuddy --target mac-arm64 --out "$BACKEND"
# Pruning backend dependencies may leave broken command links that invalidate macOS signatures.
if [[ -d "$BACKEND/node_modules/.bin" ]]; then
  find "$BACKEND/node_modules/.bin" -type l ! -exec test -e {} \; -delete
fi
# The backend packer can discover machine-local broker credentials automatically.
rm -f "$BACKEND/broker.token"
for file in "$BACKEND/dist/index.js" "$BACKEND/runtime/node/bin/node" \
  "$BACKEND/scripts/medclaw-deploy.mjs" "$BACKEND/scripts/medclaw-agent-install.mjs" \
  "$BACKEND/openclaw.tenant.json"; do need_file "$file"; done
install -m 644 "$SCRIPT_DIR/install-local-macos.mjs" "$BACKEND/scripts/install-local-macos.mjs"
mkdir -p "$BACKEND/runtime/installers"
MINIFORGE_PATH=${MINIFORGE_INSTALLER:-$STAGE/$MINIFORGE_NAME}
if [[ -z ${MINIFORGE_INSTALLER:-} ]]; then
  printf '== 下载 Miniforge ==\n'
  curl -fL --retry 3 -o "$MINIFORGE_PATH" "https://github.com/conda-forge/miniforge/releases/download/26.9.4-2/$MINIFORGE_NAME"
fi
need_file "$MINIFORGE_PATH"
ACTUAL_SHA256=$(LC_ALL=C shasum -a 256 "$MINIFORGE_PATH" | awk '{print $1}')
[[ "$ACTUAL_SHA256" == "$MINIFORGE_SHA256" ]] || die 'Miniforge 安装文件的 SHA-256 不匹配。'
install -m 644 "$MINIFORGE_PATH" "$BACKEND/runtime/installers/$MINIFORGE_NAME"

install -m 755 "$SCRIPT_DIR/uninstall-aetherstudy.command" "$APP/Contents/Resources/uninstall-aetherstudy.command"

printf '== 签名应用并生成安装包 ==\n'
codesign --force --deep --sign "${CODESIGN_IDENTITY:--}" "$APP"
codesign --verify --deep --strict "$APP"
pkgbuild --analyze --root "$STAGE/root" "$STAGE/components.plist"
python3 - "$STAGE/components.plist" <<'PY'
import plistlib, sys
path = sys.argv[1]
with open(path, 'rb') as file:
    components = plistlib.load(file)
for component in components:
    if component.get('RootRelativeBundlePath') == 'Applications/AetherStudy.app':
        component.update(BundleIsRelocatable=False, BundleIsVersionChecked=False,
                         BundleOverwriteAction='upgrade')
with open(path, 'wb') as file:
    plistlib.dump(components, file)
PY
pkgbuild --root "$STAGE/root" --scripts "$SCRIPT_DIR/installer-scripts" \
  --component-plist "$STAGE/components.plist" --identifier cn.aethermind.aetherstudy.installer \
  --version "$VERSION" --install-location / "$STAGE/AetherStudy-component.pkg"
cat > "$STAGE/Distribution.xml" <<EOF
<?xml version='1.0' encoding='utf-8'?>
<installer-gui-script minSpecVersion="2">
  <title>Aether Study</title>
  <options customize="never" hostArchitectures="arm64"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <volume-check><allowed-os-versions><os-version min="12.0"/></allowed-os-versions></volume-check>
  <choices-outline><line choice="default"><line choice="aetherstudy"/></line></choices-outline>
  <choice id="default"/>
  <choice id="aetherstudy" visible="false"><pkg-ref id="cn.aethermind.aetherstudy.installer"/></choice>
  <pkg-ref id="cn.aethermind.aetherstudy.installer" version="$VERSION" onConclusion="none">AetherStudy-component.pkg</pkg-ref>
</installer-gui-script>
EOF
TEMP_PKG=$(mktemp "$OUTPUT_DIR/.AetherStudy-${VERSION}.XXXXXXXX")
rm -f "$TEMP_PKG"
productbuild --distribution "$STAGE/Distribution.xml" --package-path "$STAGE" "$TEMP_PKG"
OUTPUT="$OUTPUT_DIR/AetherStudy-$VERSION$PACKAGE_SUFFIX-macOS-arm64.pkg"
mv -f "$TEMP_PKG" "$OUTPUT"
TEMP_PKG=
printf '安装包已生成：%s\n' "$OUTPUT"
