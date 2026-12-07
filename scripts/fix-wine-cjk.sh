#!/bin/bash
# fix-wine-cjk.sh —— 补齐 wine prefix 的中文字形，走 Neutron 自己设计的字体替换链
#
# 背景（2026-12-06）：
#   Neutron 会往每个 prefix 写一张 HKCU\Software\Wine\Fonts\Replacements，
#   形如  "SimSun" = "Noto Serif CJK SC\0Source Han Serif SC\0Adobe Clean\0"
#   它自己的测试里写明语义是「Wine 取第一个【已安装】的族」。
#   前缀里 Adobe Clean（纯拉丁的 .otf）是装了的，而 Noto Serif CJK SC 没有，
#   于是每条中文请求最终都落到 Adobe Clean → 汉字没有字形 → 界面全是「?」。
#   改表没用：Neutron 每次启动都会把表重新写回去，只能让第一顺位真实存在。
#
# 做法：把宿主 /usr/share/fonts/noto-cjk 的 TTC（含 Noto {Sans,Serif} CJK SC/TC/JP/KR/HK）
#       复制进 prefix 的 C:\windows\Fonts，并在 Fonts 键登记。
#
# 用法： ./fix-wine-cjk.sh <prefix 目录>...
set -u
SRC=/usr/share/fonts/noto-cjk
FILES=(NotoSansCJK-Regular.ttc NotoSansCJK-Bold.ttc NotoSerifCJK-Regular.ttc NotoSerifCJK-Bold.ttc)
REGIONS=(SC TC JP KR HK)

[ $# -ge 1 ] || { echo "用法: $0 <prefix>..."; exit 1; }
for f in "${FILES[@]}"; do
    [ -r "$SRC/$f" ] || { echo "缺少源字体: $SRC/$f"; exit 1; }
done

for P in "$@"; do
    [ -d "$P/drive_c/windows/Fonts" ] || { echo "跳过（不是 prefix）: $P"; continue; }
    echo "===== $P"
    D="$P/drive_c/windows/Fonts"

    # 1) 字体文件
    for f in "${FILES[@]}"; do
        if [ -f "$D/$f" ] && [ "$(stat -c%s "$D/$f")" = "$(stat -c%s "$SRC/$f")" ]; then
            echo "  已有 $f"
        else
            cp -f "$SRC/$f" "$D/$f" && echo "  复制 $f ($(du -h "$D/$f" | cut -f1))"
        fi
    done

    # 2) 注册表登记（system.reg 的 Fonts 键）
    cp -n "$P/system.reg" "$P/system.reg.bak-cjk-$(date +%m%d-%H%M%S)"
    python3 - "$P/system.reg" "${FILES[0]}" "${FILES[1]}" "${FILES[2]}" "${FILES[3]}" "${REGIONS[@]}" <<'PY'
import sys
path, sans_r, sans_b, serif_r, serif_b = sys.argv[1], *sys.argv[2:6]
regions = sys.argv[6:]
lines = open(path, encoding='utf-8', errors='replace').read().split('\n')

want = {}
for r in regions:
    want[f"Noto Sans CJK {r} (TrueType)"] = sans_r
    want[f"Noto Sans CJK {r} Bold (TrueType)"] = sans_b
    want[f"Noto Serif CJK {r} (TrueType)"] = serif_r
    want[f"Noto Serif CJK {r} Bold (TrueType)"] = serif_b

out, sec, i, added = [], None, 0, 0
while i < len(lines):
    l = lines[i]
    if l.startswith('['):
        sec = l
        out.append(l)
        i += 1
        if 'CurrentVersion' in l and 'Fonts]' in l:
            # 收集该段已有键名
            j, body = i, []
            while j < len(lines) and not lines[j].startswith('['):
                body.append(lines[j]); j += 1
            existing = {b.split('=')[0].strip().strip('"') for b in body if b.startswith('"')}
            for name, fname in want.items():
                if name not in existing:
                    body.append(f'"{name}"="C:\\\\windows\\\\Fonts\\\\{fname}"')
                    added += 1
            out.extend(body)
            i = j
            continue
        continue
    out.append(l)
    i += 1

open(path, 'w', encoding='utf-8').write('\n'.join(out))
print(f"  新增注册条目 {added} 条")
PY
done
echo
echo "完成。重新打开 PS/PR/CAD 验证中文。"
