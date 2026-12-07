#!/usr/bin/env bash
# apply-gpu-workaround.sh —— 在没有 NVIDIA/CUDA 的机器上修好 Premiere 导出冻结
#
# 用法:
#   ./apply-gpu-workaround.sh <prefix 目录>
#   ./apply-gpu-workaround.sh --check <prefix 目录>      # 只看状态, 不改
#   ./apply-gpu-workaround.sh --remove <prefix 目录>      # 撤销
#
# ------------------------------------------------------------------
# 背景 (2026-12-05 实测)
# ------------------------------------------------------------------
# 现象: 点「导出」后 UI 冻结。会话日志 premiere-premiere-20261205-212640.log 证据:
#   info:  neutron-export: 1691x956 allocation size 7405584 offset 0   (x3)
#   warn:  DxvkMemoryAllocator::createImageResource: Failed to open shared NT handle  (x3)
#   之后 wkd3d 连续创建 3 个 D3D12 设备, 共享内存 Budget 从 2.25 GiB 降到 2.1 GiB
#
# 根因: 这三项全部是 CUDA / D3D 共享内存互操作路径。本机是 Radeon Vega (gfx90c),
#       没有 NVIDIA 驱动、没有 CUDA, 也没有 ROCm, 这条路径不可能成功;
#       只会让每张大纹理被强制设成 SHARED|SHARED_NTHANDLE,
#       再在 CreateSharedHandle 上失败并让导出停住。
#
# 修法: 关掉这三项, Premiere 走主机内存拷贝
#       (Windows 上没有 CUDA 时的正常行为)。
#
# ------------------------------------------------------------------
# 为什么写进 neutron-env.conf
# ------------------------------------------------------------------
# 这是 Neutron 唯一受支持的手改入口:
#   * 格式 KEY=VALUE, # 注释
#   * 在应用 profile 之前生效, 能覆盖硬编码默认值
#   * 对终端 / 桌面菜单 / Collider 全部生效
#   * 逐行删除即可单项 A/B 回退
set -euo pipefail

MODE="apply"
case "${1:-}" in
    --check)  MODE="check";  PREFIX="${2:-}" ;;
    --remove) MODE="remove"; PREFIX="${2:-}" ;;
    --help|-h) sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)        PREFIX="${1:-}" ;;
esac

[ -n "$PREFIX" ] || { echo "用法: $0 [--check|--remove] <prefix 目录>" >&2; exit 1; }

CONF="$PREFIX/neutron-env.conf"
KEYS=(
    NEUTRON_CUDA_D3D_INTEROP
    NEUTRON_VKD3D_SHARED_BUFFERS
    NEUTRON_DXVK_EXPORT_TEXTURES
)

if [ ! -f "$CONF" ]; then
    echo "找不到 $CONF"
    echo
    echo "该文件由 Neutron provision 生成。若 prefix 里确实没有, 先跑一次:"
    echo "  neutron launch premiere --prefix $PREFIX"
    exit 1
fi

echo "=== 目标: $CONF ==="
echo

show_state() {
    local missing=0
    for k in "${KEYS[@]}"; do
        if grep -qE "^${k}=0[[:space:]]*$" "$CONF"; then
            echo "  ✓ $k=0"
        else
            echo "  ✗ $k 未设置或未禁用"
            missing=1
        fi
    done
    return $missing
}

case "$MODE" in
    check)
        show_state
        echo
        if [ $? -eq 0 ]; then
            echo "已全部禁用 —— 无 NVIDIA/CUDA 的机器上导出不会再因互操作失败而冻结。"
        else
            echo "尚未全部禁用。若本机无 NVIDIA 驱动/无 CUDA, 跑:"
            echo "  $0 $PREFIX"
        fi
        ;;

    remove)
        cp -n "$CONF" "$CONF.bak-$(date +%m%d-%H%M%S)" 2>/dev/null || true
        for k in "${KEYS[@]}"; do
            if grep -qE "^${k}=" "$CONF"; then
                sed -i "/^${k}=/d" "$CONF"
                echo "  ✓ 移除 $k"
            else
                echo "  = $k 本就不存在"
            fi
        done
        echo
        echo "已撤销。恢复备份: ls $CONF.bak-*"
        ;;

    apply)
        # 先判断这台机器到底需不需要
        nvidia=0
        if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
            nvidia=1
        fi
        if [ "$nvidia" -eq 1 ]; then
            echo "检测到 NVIDIA 驱动可用 —— CUDA 路径可能工作正常。"
            echo "如果你确实遇到导出冻结, 再跑本脚本; 否则可以跳过。"
            echo
        fi

        cp -n "$CONF" "$CONF.bak-$(date +%m%d-%H%M%S)" 2>/dev/null || true
        echo "备份: $(ls -t "$CONF".bak-* 2>/dev/null | head -1)"
        echo

        for k in "${KEYS[@]}"; do
            if grep -qE "^${k}=0[[:space:]]*$" "$CONF"; then
                echo "  = $k=0 已就位"
            elif grep -qE "^${k}=" "$CONF"; then
                sed -i "s/^${k}=.*/${k}=0/" "$CONF"
                echo "  ✓ $k 改为 0"
            else
                printf '\n%s=0\n' "$k" >> "$CONF"
                echo "  ✓ $k=0 (新增)"
            fi
        done

        echo
        echo "=== 现在的状态 ==="
        show_state || true
        echo
        echo "完成。完全退出 Premiere 后重新启动即可生效。"
        echo "单项 A/B 回退: 直接编辑 $CONF 删掉对应那行。"
        ;;
esac
