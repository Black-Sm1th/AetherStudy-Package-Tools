#!/bin/bash
set -euo pipefail

usage() {
  cat <<'EOF'
用法：uninstall-aetherstudy.command [--dry-run] [--purge-data]

请以安装 Aether Study 的 macOS 用户运行。删除应用和安装记录时会请求管理员密码。
默认卸载客户端和随包部署的 OpenClaw Gateway，保留用户数据。
  --dry-run     预览将要执行的操作
  --purge-data  同时删除当前用户的 OpenClaw 数据和三个版本的客户端数据
EOF
}

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
dry_run=false
purge_data=false
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=true ;;
    --purge-data) purge_data=true ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "未知参数 $arg" ;;
  esac
done

[[ $(uname -s) == Darwin ]] || die '请在 macOS 上运行。'
[[ $EUID -ne 0 ]] || die '请以安装软件的普通用户运行。'
[[ ${HOME:-} == /* && $HOME != / ]] || die '无法确认当前用户的主目录。'

app=/Applications/AetherStudy.app
backend="$app/Contents/runtime/backend"
legacy_backend="$app/Contents/Resources/runtime/backend"
domain="gui/$(id -u)"
receipt=cn.aethermind.aetherstudy.installer
plist_dir="$HOME/Library/LaunchAgents"

run() {
  if "$dry_run"; then
    printf '[预览]'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

is_packaged_node() {
  case "$1" in
    "$backend/runtime/node/bin/node"|"$legacy_backend/runtime/node/bin/node") return 0 ;;
    *) return 1 ;;
  esac
}

stop_service() {
  local label="$1" details program
  details=$(launchctl print "$domain/$label" 2>/dev/null) || return 0
  program=$(printf '%s\n' "$details" | sed -n 's/^[[:space:]]*program = //p' | head -n 1)
  if ! is_packaged_node "$program"; then
    die "服务 $label 当前使用其他运行时，请检查服务后重试。"
  fi
  if "$dry_run"; then
    run launchctl bootout "$domain/$label"
  elif ! launchctl bootout "$domain/$label"; then
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
      die "无法停止后台服务 $label。"
    fi
  fi
}

has_receipt=false
if pkgutil --pkg-info "$receipt" >/dev/null 2>&1; then has_receipt=true; fi
if [[ -e "$app" || -L "$app" ]] || "$has_receipt"; then
  run sudo -v
fi

found_default_plist=false
for plist in "$plist_dir"/ai.openclaw*.plist; do
  [[ -f "$plist" ]] || continue
  entry=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' "$plist" 2>/dev/null) || continue
  case "$entry" in
    "$backend/dist/index.js"|"$legacy_backend/dist/index.js") ;;
    *) continue ;;
  esac
  label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist" 2>/dev/null) || die "无法读取服务名称：$plist"
  [[ "$label" == ai.openclaw.* && "$label" != */* ]] || die "无效的服务名称：$label"
  if [[ "$label" == ai.openclaw.gateway ]]; then found_default_plist=true; fi
  stop_service "$label"
  run rm -f "$plist"
done

# A service can remain loaded after its launch agent file has been removed.
if ! "$found_default_plist"; then
  details=$(launchctl print "$domain/ai.openclaw.gateway" 2>/dev/null || true)
  program=$(printf '%s\n' "$details" | sed -n 's/^[[:space:]]*program = //p' | head -n 1)
  if is_packaged_node "$program"; then stop_service ai.openclaw.gateway; fi
fi

# Match only this user's executable inside the installed app.
pattern='^/Applications/AetherStudy[.]app/Contents/MacOS/AetherStudy([[:space:]]|$)'
find_app_pids() {
  local matches status
  if matches=$(pgrep -u "$(id -u)" -f "$pattern"); then
    printf '%s\n' "$matches"
  else
    status=$?
    [[ $status -eq 1 ]] || die '无法检查客户端进程，请从桌面用户终端重试。'
  fi
}
pids=$(find_app_pids)
for pid in $pids; do
  run kill -TERM "$pid"
done
if ! "$dry_run" && [[ -n "$pids" ]]; then
  for ((attempt = 0; attempt < 50; attempt++)); do
    pids=$(find_app_pids)
    [[ -z "$pids" ]] && break
    sleep 0.2
  done
  [[ -z "$pids" ]] || die '客户端仍在运行，请退出后重试。'
fi

if [[ -e "$app" || -L "$app" ]]; then run sudo rm -rf "$app"; fi
if "$has_receipt"; then run sudo pkgutil --forget "$receipt"; fi

if "$purge_data"; then
  for path in \
    "$HOME/.openclaw" \
    "$HOME/Library/Application Support/AetherStudy" \
    "$HOME/Library/Application Support/AetherStudy-B-imaging-choose" \
    "$HOME/Library/Application Support/Aether_ClawDESK" \
    "$HOME/Library/Caches/AetherMED/Aether study" \
    "$HOME/Library/Caches/AetherMED/Aether study B-imaging-choose" \
    "$HOME/Library/Preferences/AetherStudy"; do
    if [[ -e "$path" || -L "$path" ]]; then run rm -rf "$path"; fi
  done
  for preference in 'com.aethermed.Aether study' 'com.aethermed.Aether study B-imaging-choose' 'com.aethermed.Aether_ClawDESK'; do
    if defaults read "$preference" >/dev/null 2>&1; then run defaults delete "$preference"; fi
  done
else
  printf '保留当前用户的客户端设置和 ~/.openclaw 数据。\n'
fi

if "$dry_run"; then
  printf '卸载预览完成。\n'
else
  printf 'Aether Study 客户端与随包部署的 OpenClaw Gateway 卸载完成。\n'
fi
