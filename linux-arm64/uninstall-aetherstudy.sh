#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

usage() {
  cat <<'EOF'
用法：uninstall-aetherstudy.sh [--dry-run] [--purge-data]

请从安装 Aether Study 的桌面用户终端运行。系统文件的卸载会调用 sudo。
默认停止并移除随包部署的 OpenClaw Gateway，卸载 Aether Study，保留用户数据。
  --dry-run     预览卸载命令和涉及的路径
  --purge-data  同时删除当前用户的 OpenClaw 数据及三个版型的客户端设置和数据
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

[[ $EUID -ne 0 ]] || die '请用安装软件的普通用户运行此脚本。'
[[ ${HOME:-} == /* && $HOME != / ]] || die '无法确认当前用户的主目录。'

install_dir=/opt/aetherstudy
backend_dir=$install_dir/runtime/backend
unit_dir=$HOME/.config/systemd/user
units=()
backups=()

for file in "$unit_dir"/openclaw-gateway*.service "$unit_dir"/openclaw-gateway*.service.bak; do
  if grep -Eq '^ExecStart=.+[[:space:]]"?/opt/aetherstudy/runtime/backend/dist/index\.js"?[[:space:]]+gateway([[:space:]]|$)' "$file"; then
    case "$file" in
      *.service) units+=("$file") ;;
      *.service.bak) backups+=("$file") ;;
    esac
  elif "$purge_data" && [[ $file == *.service ]]; then
    die "发现独立的 OpenClaw 服务 $file，可能共用 ~/.openclaw。请使用默认卸载模式。"
  fi
done

package_status=not-installed
if status=$(dpkg-query -W -f='${db:Status-Status}' aetherstudy 2>/dev/null); then
  package_status=$status
elif [[ $? -ne 1 ]]; then
  die '无法查询 aetherstudy 软件包状态。'
fi

run() {
  if "$dry_run"; then
    printf '[预览]'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

if ((${#units[@]} > 0)) && ! "$dry_run"; then
  for file in "${units[@]}"; do
    unit=${file##*/}
    exec_start=$(systemctl --user show "$unit" -p ExecStart --value) || \
      die '无法连接用户级 systemd，请从安装用户的桌面终端重试。'
    if [[ -n $exec_start && $exec_start != *"$backend_dir/dist/index.js "* ]]; then
      die "服务 $unit 当前指向其他运行时，请核对服务配置。"
    fi
  done
fi

if ! "$dry_run" && [[ $package_status != not-installed || -e $install_dir || -L $install_dir ]]; then
  sudo -v
fi

for file in "${units[@]}"; do
  unit=${file##*/}
  run systemctl --user disable --now "$unit"
  run rm -f -- "$file"
done
if ((${#units[@]} > 0)); then run systemctl --user daemon-reload; fi
for file in "${backups[@]}"; do run rm -f -- "$file"; done

# 只处理当前用户从安装目录启动的客户端和未注册为服务的 Gateway。
is_packaged_process() {
  local exe
  exe=$(readlink -- "/proc/$1/exe" 2>/dev/null) || return 1
  exe=${exe% (deleted)}
  case "$exe" in
    "$install_dir/client/AetherStudy"|"$install_dir/client/libexec/QtWebEngineProcess"|"$backend_dir/runtime/node/bin/node") return 0 ;;
    *) return 1 ;;
  esac
}

user_pids=$(ps -u "$EUID" -o pid=)
stopping=()
for pid in $user_pids; do
  if is_packaged_process "$pid"; then
    if ! run kill -TERM "$pid"; then
      if is_packaged_process "$pid"; then die "无法停止进程 $pid。"; fi
    fi
    stopping+=("$pid")
  fi
done
if ! "$dry_run"; then
  for pid in "${stopping[@]}"; do
    for ((attempt = 0; attempt < 50; attempt++)); do
      if ! is_packaged_process "$pid"; then break; fi
      sleep 0.2
    done
    if is_packaged_process "$pid"; then die "进程 $pid 仍在运行，请退出客户端后重试。"; fi
  done
fi

if [[ $package_status != not-installed ]]; then
  run sudo dpkg --purge aetherstudy
fi
if [[ -e $install_dir || -L $install_dir ]]; then
  run sudo rm -rf --one-file-system -- "$install_dir"
fi

if "$purge_data"; then
  config_dir=${XDG_CONFIG_HOME:-$HOME/.config}
  data_dir=${XDG_DATA_HOME:-$HOME/.local/share}
  cache_dir=${XDG_CACHE_HOME:-$HOME/.cache}
  [[ $config_dir == /* ]] || config_dir=$HOME/.config
  [[ $data_dir == /* ]] || data_dir=$HOME/.local/share
  [[ $cache_dir == /* ]] || cache_dir=$HOME/.cache
  for path in \
    "$HOME/.openclaw" "$HOME/.config/aetherstudy/medclaw.deploy.json" \
    "$data_dir/AetherStudy" "$data_dir/AetherStudy-B-imaging-choose"; do
    if [[ -e $path || -L $path ]]; then run rm -rf --one-file-system -- "$path"; fi
  done
  for name in 'Aether study' 'Aether study B-imaging-choose'; do
    for path in "$config_dir/AetherMED/$name.conf" "$data_dir/AetherMED/$name" "$cache_dir/AetherMED/$name"; do
      if [[ -e $path || -L $path ]]; then run rm -rf --one-file-system -- "$path"; fi
    done
  done
else
  printf '保留当前用户的客户端设置和 ~/.openclaw 数据。\n'
fi

if "$dry_run"; then
  printf '卸载预览完成。\n'
else
  printf 'Aether Study 客户端与随包部署的 OpenClaw Gateway 卸载完成。\n'
fi
