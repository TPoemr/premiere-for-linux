#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# fix-wine-fonts.sh —— 把 wine prefix 的字体环境做成和真 Windows 一致
#
# 背景：
#   Neutron 用 `fc-list` 把主机 Linux 字体全量写进注册表 Fonts 键（Z:\home\... 路径），
#   而真正需要的 C:\windows\Fonts\*.ttf 反而一条都没注册。结果是：
#     - Fonts 键 210 条全是 Z: 路径，Windows 程序枚举字体时看到的是一堆畸形条目
#     - SystemLink 里引用的 SIMSUN.TTC / MSYH.TTC 等文件在 PS/PR 的 prefix 里压根不存在
#     - GDI/DirectWrite 找不到中文字形 → 所有中文渲染成 "?"（不是豆腐块，是问号）
#
# 做法：
#   1. 把宿主 Windows 的 C:\Windows\Fonts 整库同步进 prefix 的 C:\windows\Fonts
#      （只同步 ttf/ttc/otf；.fon 是老式位图字体，wine 用不上）
#   2. 清空 Fonts 键里的 Z: 条目，按 prefix 里实际存在的字体文件重建（Windows 语义）
#   3. 保留 SystemLink（中文 fallback 链，wine 自带值已经正确）
#
# 用法：
#   ./fix-wine-fonts.sh --dry-run prefixes/photoshop        # 只看会做什么
#   ./fix-wine-fonts.sh prefixes/photoshop prefixes/premiere prefixes/autocad2025
# ---------------------------------------------------------------------------
set -uo pipefail

# 宿主 Windows 分区的 C:\Windows\Fonts。
# 默认值是本机路径 —— 换机器请用 WIN_FONTS 环境变量或 --win-fonts 指定。
WIN_FONTS="${WIN_FONTS:-}"
DRY_RUN=0
PREFIXES=()

while (( $# )); do
    case "$1" in
        --dry-run) DRY_RUN=1; shift ;;
        --win-fonts) WIN_FONTS="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
        *) PREFIXES+=("$1"); shift ;;
    esac
done

if (( ${#PREFIXES[@]} == 0 )); then
    echo "用法: $0 [--dry-run] [--win-fonts <宿主 Windows/Fonts 目录>] <prefix> [<prefix>...]" >&2
    exit 1
fi
if [[ -z "$WIN_FONTS" ]]; then
    echo "请用 --win-fonts 指定宿主 Windows 的 C:\\Windows\\Fonts 目录（或设 WIN_FONTS 环境变量）" >&2
    exit 1
fi
if [[ ! -d "$WIN_FONTS" ]]; then
    echo "找不到宿主字体目录: $WIN_FONTS" >&2
    exit 1
fi

SELF_DIR=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
WS=$(find "$SELF_DIR/.." -maxdepth 8 -path "*/runtimes/*/bin/wineserver" 2>/dev/null | head -1)

for P in "${PREFIXES[@]}"; do
    P=$(readlink -f "$P")
    [[ -f "$P/system.reg" ]] || { echo "!! 跳过（不是 prefix）: $P" >&2; continue; }

    echo "=================================================================="
    echo "prefix: $P"

    if (( DRY_RUN )); then
        python3 - "$P/system.reg" "$P/drive_c/windows/Fonts" "$WIN_FONTS" --dry-run <<'PY'
import sys, os
reg, dest, src = sys.argv[1], sys.argv[2], sys.argv[3]

def scan(d):
    out = {}
    if os.path.isdir(d):
        for f in os.listdir(d):
            if f.lower().endswith((".ttf", ".ttc", ".otf")):
                out[f.lower()] = os.path.getsize(os.path.join(d, f))
    return out

have, want = scan(dest), scan(src)
missing = [f for f in want if f not in have]
diff = [f for f in want if f in have and have[f] != want[f]]
print(f"  字体源 {len(want)} 个 → 目标现有 {len(have)} 个")
print(f"  需新增 {len(missing)}，需覆盖 {len(diff)}，已是最新 {len(want)-len(missing)-len(diff)}")

sec = None; z = c = 0
for line in open(reg, encoding="utf-8", errors="replace"):
    line = line.rstrip("\n")
    if line.startswith("["):
        sec = line
    elif line.startswith('"') and sec and "CurrentVersion\\\\Fonts]" in sec:
        if 'Z:\\\\' in line: z += 1
        elif 'C:\\\\windows\\\\Fonts' in line: c += 1
print(f"  现有 Fonts 键: Z: 路径 {z} 条，C:\\windows 路径 {c} 条 → 将全部重建")
PY
        continue
    fi

    # --- 1) 停 wineserver，否则它退出时会用内存里的注册表覆盖我们的改动 ---
    if [[ -n "$WS" && -x "$WS" ]]; then
        WINEPREFIX="$P" "$WS" -k 2>/dev/null
        sleep 1
    else
        echo "  (警告: 未找到 wineserver，跳过强制停止)"
    fi

    # --- 2) 备份 ---
    TS=$(date +%m%d-%H%M%S)
    cp -n "$P/system.reg" "$P/system.reg.bak-fonts-$TS"
    echo "  已备份: system.reg.bak-fonts-$TS"

    # --- 3) 同步字体 + 4) 重建注册表 ---
    python3 - "$P/system.reg" "$P/drive_c/windows/Fonts" "$WIN_FONTS" <<'PY'
import sys, os, shutil, subprocess

reg, dest, src = sys.argv[1], sys.argv[2], sys.argv[3]

# ---------- 3) 同步字体文件 ----------
os.makedirs(dest, exist_ok=True)
added = updated = 0
for f in sorted(os.listdir(src)):
    if not f.lower().endswith((".ttf", ".ttc", ".otf")):
        continue
    s = os.path.join(src, f)
    if not os.path.isfile(s):
        continue
    t = os.path.join(dest, f)
    if not os.path.exists(t):
        shutil.copy2(s, t); added += 1
    elif os.path.getsize(s) != os.path.getsize(t):
        shutil.copy2(s, t); updated += 1
n_total = sum(1 for f in os.listdir(dest)
              if f.lower().endswith((".ttf", ".ttc", ".otf")))
print(f"  字体文件: 新增 {added}，覆盖 {updated}，目录共 {n_total} 个")

# ---------- 4) 重建 Fonts 键 ----------
def font_names(path):
    try:
        r = subprocess.run(["fc-scan", "--format", "%{family}\t%{style}\n", path],
                           capture_output=True, text=True, timeout=25)
    except Exception:
        return [], ""
    if r.returncode != 0:
        return [], ""
    fams, styles = [], []
    for line in r.stdout.splitlines():
        fam, _, sty = line.partition("\t")
        for x in fam.split(","):
            x = x.strip()
            if x and x not in fams:
                fams.append(x)
        s = (sty.split(",")[0] or "").strip()
        if s and s not in styles:
            styles.append(s)
    return fams, (styles[0] if len(styles) == 1 else "")

entries, seen = [], {}
files = sorted(f for f in os.listdir(dest) if f.lower().endswith((".ttf", ".ttc", ".otf")))
skip_style = {"Regular", "常规"}
for f in files:
    fams, style = font_names(os.path.join(dest, f))
    if not fams:
        continue
    name = " & ".join(fams[:2])              # Windows 习惯：主名 & 次名
    if style and style not in skip_style:
        name += " " + style
    key = f'"{name} (TrueType)"'
    if key in seen:
        seen[key] += 1
        key = f'"{name} #{seen[key]} (TrueType)"'
    else:
        seen[key] = 1
    entries.append(f'{key}="C:\\\\windows\\\\Fonts\\\\{f}"')

lines = open(reg, encoding="utf-8", errors="replace").read().split("\n")
out, i, inside, found = [], 0, False, False
while i < len(lines):
    l = lines[i]
    if l.startswith("["):
        inside = False
        if "CurrentVersion\\\\Fonts]" in l:
            found = inside = True
            out.append(l)
            i += 1
            while i < len(lines) and lines[i].startswith("#time="):
                out.append(lines[i]); i += 1
            out.extend(entries)
            continue
    if inside:
        i += 1
        continue
    out.append(l)
    i += 1

if not found:
    print("  !! 未找到 Fonts 段，放弃写注册表")
    sys.exit(1)

open(reg, "w", encoding="utf-8").write("\n".join(out))
print(f"  Fonts 键已重建: {len(entries)} 条（全部指向 C:\\windows\\Fonts）")
PY

done

echo "=================================================================="
echo "完成。重新打开应用即可（wine 会重新加载字体）。"
