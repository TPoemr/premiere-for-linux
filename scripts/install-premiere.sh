#!/usr/bin/env bash
# install-premiere.sh —— 用 Adobe 官方 ESD 离线包在 Neutron prefix 里装 Premiere Pro
#
# 用法:
#   ./install-premiere.sh --check
#   ./install-premiere.sh --dry-run
#   ./install-premiere.sh --prefix <dir> --source <products 目录> [--lang zh_CN]
#
# 例:
#   ./install-premiere.sh \
#     --prefix ~/.local/share/neutron/prefixes/premiere \
#     --source /path/to/Pr2025v25.5/products
#
# 参数:
#   --prefix <dir>   目标 prefix, 默认 ~/.local/share/neutron/prefixes/premiere
#   --source <dir>   离线包里的 products/ 目录
#   --lang <tag>     界面语言, 默认 zh_CN
#   --dry-run        只解析清单与依赖, 不写盘
#   --check          只做前置检查(源、磁盘、mudhut)
#
# 装完记得跑 apply-gpu-workaround.sh (无 NVIDIA/CUDA 的机器必做)。
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
prefix="${PREMIERE_PREFIX:-$HOME/.local/share/neutron/prefixes/premiere}"
source_dir=""
lang="zh_CN"
mode="install"

usage() { sed -n '3,23p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

while (( $# )); do
    case "$1" in
        --prefix)   prefix="${2:-}"; shift 2 ;;
        --source)   source_dir="${2:-}"; shift 2 ;;
        --lang)     lang="${2:-}"; shift 2 ;;
        --dry-run)  mode="dry-run"; shift ;;
        --check)    mode="check"; shift ;;
        -h|--help)  usage ;;
        *) echo "未知参数: $1" >&2; usage ;;
    esac
done

# ---------- 定位 mudhut ----------
neutron_root="${NEUTRON_ROOT:-$HOME/.local/share/neutron}"
mudhut="$neutron_root/bin/mudhut"
[ -x "$mudhut" ] || mudhut="$(command -v mudhut 2>/dev/null || true)"
if [ -z "$mudhut" ] || [ ! -x "$mudhut" ]; then
    echo "找不到 mudhut。先跑 neutron setup，或设 NEUTRON_ROOT。" >&2
    exit 1
fi

echo "=== 环境 ==="
echo "  mudhut : $mudhut"
"$mudhut" --version 2>&1 | head -1 | sed 's/^/           /'
echo "  prefix : $prefix"
echo "  source : ${source_dir:-(未指定)}"
echo "  lang   : $lang"
echo "  模式   : $mode"
echo

# ---------- 离线源准备: 补 Application.json 软链 ----------
if [ -n "$source_dir" ] && [ -d "$source_dir" ]; then
    if [ -d "$source_dir/products" ]; then source_dir="$source_dir/products"; fi
    echo "=== 准备离线源 (补 Application.json 软链) ==="
    bash "$SELF_DIR/prep-offline-source.sh" "$source_dir"
    echo
fi

# ---------- 前置检查 ----------
echo "=== 前置检查 ==="
ok=1
if [ "$mode" != "check" ]; then
    if [ -z "$source_dir" ] || [ ! -d "$source_dir" ]; then
        echo "  ❌ 离线源不存在: ${source_dir:-(未指定)}"
        echo "     用 --source 指定包里的 products/ 目录"
        ok=0
    else
        bad=0
        for d in "$source_dir"/*/; do
            [ -d "$d" ] || continue
            [ -f "$d/application.json" ] || [ -f "$d/Application.json" ] || bad=$((bad+1))
        done
        if [ "$bad" -gt 0 ]; then
            echo "  ❌ 有 $bad 个产品目录缺 application.json —— 软链没补成功？"
            ok=0
        else
            echo "  ✅ 离线源清单齐全"
        fi
    fi
fi

avail_gb=$(df -BG --output=avail "$prefix" 2>/dev/null | tail -1 | tr -dc '0-9')
[ -n "$avail_gb" ] || avail_gb=0
echo "  磁盘可用: ${avail_gb} GB (需要 ≥ 15 GB)"
if [ "$avail_gb" -lt 15 ]; then
    echo "  ⚠️  磁盘可能不够（实测 PR prefix 需 9.3 GB）"
fi

if [ "$mode" = "check" ]; then
    echo
    [ "$ok" -eq 1 ] && echo "前置检查通过。" || echo "前置检查未通过。"
    exit $((1 - ok))
fi
[ "$ok" -eq 1 ] || exit 1

# ---------- 干跑 ----------
if [ "$mode" = "dry-run" ]; then
    echo
    echo "=== 干跑 (--dry-run, 不写盘) ==="
    "$mudhut" install premiere \
        --method offline \
        --source "$source_dir" \
        --prefix "$prefix" \
        --lang "$lang" \
        --dry-run
    exit $?
fi

# ---------- 正式安装 ----------
echo
echo "=== 正式安装 (约 12 分钟, 含 WebView2 294 MiB 下载) ==="
echo "    中途会看到:"
echo "      [  5%] prereqs: prefix init + Win11 spoof + VC++ runtime"
echo "      [ 42%] install: ..."
echo "      [100%] install: installed"
echo "      provision: ok: True"
echo

mkdir -p "$(dirname "$prefix")"
"$mudhut" install premiere \
    --method offline \
    --source "$source_dir" \
    --prefix "$prefix" \
    --lang "$lang"
rc=$?

echo
echo "=== 校验 ==="
if [ $rc -ne 0 ]; then
    echo "  ❌ mudhut 退出码 $rc"
    exit $rc
fi
exe="$prefix/drive_c/Program Files/Adobe/Adobe Premiere Pro 2025/Adobe Premiere Pro.exe"
if [ -f "$exe" ]; then
    echo "  ✅ Adobe Premiere Pro.exe 已安装"
    echo "  ✅ prefix 体积: $(du -sh "$prefix" 2>/dev/null | cut -f1)"
else
    echo "  ❌ 没找到 Adobe Premiere Pro.exe"
    exit 1
fi

echo
echo "下一步:"
echo "  1) 应用 GPU 修复 (无 NVIDIA/CUDA 时必做):"
echo "       ./scripts/apply-gpu-workaround.sh $prefix"
echo "  2) 修字体(中文必需):"
echo "       ./scripts/fix-wine-cjk.sh  $prefix"
echo "  3) 启动:"
echo "       neutron launch premiere --prefix $prefix --log"
