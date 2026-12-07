#!/usr/bin/env bash
# prep-offline-source.sh —— 修好 Adobe ESD 离线包里的 Application.json 大小写问题
#
# 用法:
#   ./prep-offline-source.sh /path/to/PS2026v27.2/products
#
# 背景:
#   Adobe 的包内清单是小写 application.json, 而 Mud Hut 的 offline.rs 拼的是
#   大写 Application.json。Windows 上无所谓, Linux 区分大小写, 于是:
#       error: no <SAP>/Application.json found in ...
#
#   本脚本给每个产品目录补一个同名【软链】而不是改名:
#     * 改名会让 --dry-run 的清单校验对不上(校验读原名)
#     * 软链删掉就还原, 原始包保持原样
#
# 幂等: 重复执行不会重复建链, 也不会动已有文件。
set -euo pipefail

SOURCE="${1:-}"
[ -n "$SOURCE" ] || { sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[ -d "$SOURCE" ] || { echo "目录不存在: $SOURCE" >&2; exit 1; }

# 允许直接指向包根目录(里面有 products/), 自动下钻
if [ -d "$SOURCE/products" ]; then
    SOURCE="$SOURCE/products"
    echo "→ 自动进入 products/"
fi

total=0
added=0
echo "=== 检查产品目录 ==="
for d in "$SOURCE"/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    total=$((total + 1))
    if [ ! -f "$d/application.json" ]; then
        # 该目录可能本来就不是产品目录(例如只放 payload 的子目录)
        if [ -f "$d/Application.json" ]; then
            echo "  = $name  (已是大写 Application.json, 跳过)"
        else
            echo "  - $name  (无清单, 跳过)"
        fi
        continue
    fi
    if [ -L "$d/Application.json" ]; then
        echo "  = $name  (软链已存在, 跳过)"
    elif [ -e "$d/Application.json" ]; then
        echo "  ! $name  (已存在同名实体, 不覆盖)"
    else
        ln -sfn application.json "$d/Application.json"
        echo "  ✓ $name  (补软链 Application.json -> application.json)"
        added=$((added + 1))
    fi
done

echo
echo "共 $total 个目录, 本次补了 $added 个软链。"
echo
echo "下一步:"
echo "  ./scripts/install-photoshop.sh --prefix <prefix> --source $SOURCE"
