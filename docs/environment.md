# 环境与部署

本文记录本机实测环境、Neutron 部署布局、离线包结构、以及从启动日志里提取的完整 gate 清单。

---

## 1. 硬件与系统

| 项 | 值 | 备注 |
|---|---|---|
| 发行版 | Arch Linux（rolling） | |
| 内核 | `7.3.6-arch1-2` | ntsync 在此版本上以 misc 设备注册 |
| 桌面 | GNOME 51.2 | **Wayland** 会话 |
| 独显 | NVIDIA GTX 1650 Mobile (Max-Q) | TU117M，**本机无驱动** |
| 集显 | AMD Radeon Vega (Cezanne) | RADV RENOIR 26.3.1，**实际走它** |
| freetype2 | 2.15.0-1 | 缺失时安装器会报 `cannot find the FreeType font library` |

**为什么必须是 Wayland**：Neutron 的运行时带了 `winewayland` 补丁，
X11 会话下 Wayland 特有的 gate 不生效，窗口合成与 swapchain 行为也不同。

**为什么没有 NVIDIA 驱动也要装**：DXVK 会枚举 Vulkan 设备，
集显的 RADV 完全够用于 2D 界面与基本编辑。
但 **CUDA 路径不可用** —— 这正是 Premiere 导出冻结的根因，
详见 [troubleshooting.md](troubleshooting.md) §一。

---

## 2. Neutron 组件版本

```
neutron CLI    1.0.0-beta.44
neutron-wine   11.10-240        (TkG ntsync 构建)
Mud Hut        0.3.13 build 0bbda35 (2026-11-29 09:06)
```

> `neutron --version` 里 `neutron-wine not installed` 是因为 XDG 目录被指到了
> 外部盘（`XDG_DATA_HOME` 不在默认位置）。设好 `env.sh` 后即可正常识别。

**锁定运行时版本**很重要：prefix 带「版本戳」（`<prefix>/.update-timestamp`），
运行时版本一变 Neutron 认为 prefix 需要迁移，会跑 `wineboot -u`。
这也是**不能用系统 wine 启动**的根本原因 —— 系统 wine 带的是另一个戳，混用会报：

```
version mismatch 988/950      # 988 = 系统 wine 11.23, 950 = neutron-wine 11.10
```

---

## 3. 部署布局

根分区空间不足，所以 Neutron 的运行时、prefix、缓存全部放在工作区分区的 NTFS 盘上：

```
/data/neutron/            # 或任意你选定的路径
├── Neutron-main/           # CLI 源码
├── neutron-deploy/         # 实际部署
│   ├── env.sh              # 环境变量
│   ├── neutron             # CLI
│   ├── lib32root/          # 本地解包的 32 位库（无 root 方案）
│   ├── prefixes/
│   │   ├── photoshop/      # Photoshop 2026, 13 GB
│   │   └── premiere/      # Premiere Pro 2025, 9.3 GB
│   ├── xdg/data/neutron/
│   │   ├── runtimes/neutron-wine-11.10-240/
│   │   ├── microsoft/      # WebView2 / Mono / Gecko
│   │   ├── mudhut-tools/
│   │   ├── collider/
│   │   └── logs/           # 每次启动一个 session log
│   └── logs/
├── scripts/
└── neutron-arch-premiere/  # 本项目的文档来源
```

`env.sh` 的核心内容：

```bash
export NEUTRON_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 32 位图形/字体库：本地副本, 不污染系统
export NEUTRON_LIB32_ROOT="$NEUTRON_ROOT/lib32root"
export LD_LIBRARY_PATH="$NEUTRON_ROOT/lib32root/usr/lib32${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# 运行时、缓存、配置全部落在工作区分区
export XDG_DATA_HOME="$NEUTRON_ROOT/xdg/data"
export XDG_CACHE_HOME="$NEUTRON_ROOT/xdg/cache"
export XDG_CONFIG_HOME="$NEUTRON_ROOT/xdg/config"

export PATH="$NEUTRON_ROOT:$NEUTRON_ROOT/xdg/data/neutron/bin:$PATH"
```

> 这三个 `XDG_*` 变量**必须在安装前就设好**，并且以后每次启动都要一致，
> 否则 CLI 找不到已装的运行时。

---

## 4. 离线包结构

### Photoshop 27.2（`PS2026v27.2/`）

```
PS2026v27.2/
└── products/                 ← --source 指这里
    ├── APRO/                 ← Photoshop 本体
    │   ├── application.json  ← ★ 小写! 需要补 Application.json 软链
    │   └── AdobePhotoshop...zip
    ├── CameraRaw/
    └── ... (共 12 个产品目录)
```

**12 个产品目录全部是小写 `application.json`** —— 需要补软链。

### Premiere 25.5（`Pr2025v25.5(64bit).zip`，3.2 GB / 319 文件）

```
Pr2025v25.5(64bit)/
└── products/
    ├── PPRO/
    │   ├── application.json  ← 大写, 不需要处理
    │   └── AdobePremierePro25AllTrial.zip
    ├── CCXP/
    ├── UNPP/                 ← 依赖, 实测被跳过
    └── VC14win64/
```

`PPRO/application.json`：

```json
{
  "ProductName": "Premiere Pro",
  "Version": "25.5.0.013",
  "LanguageSet": ["zh_CN", "en_US"],
  "Dependencies": ["CCXP", "UNPP", "VC14win64"]
}
```

> **大小写坑只在某些版本出现**：Premiere 25.5 是大写（不撞），
> Photoshop 27.2 是小写（12 个目录全要处理）。
> 脚本统一处理两种情况，不用人工判断。

---

## 5. 安装产物

| 项 | Photoshop 2026 | Premiere Pro 2025 |
|---|---|---|
| 产品版本 | 27.2.0.15（`APRO`） | 25.5.0.013（`PPRO`） |
| 语言 | `zh_CN` | `zh_CN` |
| prefix 体积 | **13 GB** | **9.3 GB** |
| 应用目录 | 5.5 GB | 6.4 GB |
| 其他 | CameraRaw 2.3 GB | — |
| 桌面入口 | 已创建 | 已创建 |
| 文件关联 | — | `.prproj` 已创建 |
| WebView2 | 已装 | 已装（154.0.4258.62，294 MiB） |

`neutron apps --prefix <p>` 确认：

```
photoshop   installed: True   v2026
premiere    installed: True   v2025
```

---

## 6. 从启动日志提取的 gate 清单

Neutron 的每个「补丁开关」都是一个 `NEUTRON_*` 环境变量。
`neutron gates` 可列出全部，但**实际生效的组合**要看启动日志的头部。

### Photoshop 实际生效的 gate

```
NEUTRON_APP=photoshop
NEUTRON_DISABLE_BTW=1
NEUTRON_FD_HIGH=1                    (floor 1024)
NEUTRON_HEAP_BASE_GUARD=1
NEUTRON_HEAP_LARGE_CACHE=0
NEUTRON_GL_LEGACY_NO_FLOAT=1
NEUTRON_DRAG_OUT=1
NEUTRON_OUTPUT_TRANSFORM=1
NEUTRON_APP_MOVE=1
NEUTRON_KWIN_PLACE=1
NEUTRON_OWNED_SUBSURFACE=1
NEUTRON_OWNED_SUBSURFACE_SAME_MONITOR=1
NEUTRON_OWNED_ZORDER=1
NEUTRON_TOPMOST_KEEPABOVE=1
NEUTRON_CROP_ORIGIN=1
NEUTRON_PTR_HIDDEN_GRAB=1
NEUTRON_POPUP_INPUT_ANCHOR=1
NEUTRON_SUBSURFACE_OWNER_CHAIN=1
NEUTRON_TREE_SHM=1
NEUTRON_WAYLAND_SESSION=1
NEUTRON_WAYLAND_SESSION_STRICT=1
NEUTRON_WAYLAND_LAZY_IME_HKL=1
```

### Premiere 实际生效的 gate（差异部分）

比 PS 多的是**渲染与硬件加速**相关：

```
NEUTRON_APP=premiere
NEUTRON_CEF_MAX_FPS=24               ← CEF 面板限帧
NEUTRON_CUDA_D3D_INTEROP=0           ← ★ 关掉 CUDA/D3D 互操作
NEUTRON_VKD3D_SHARED_BUFFERS=0       ← ★ 关掉 vkd3d 共享缓冲
NEUTRON_DXVK_EXPORT_TEXTURES=0       ← ★ 关掉 DXVK 导出纹理
NEUTRON_D2D_COMPOSEREAD=1
NEUTRON_D2D_DCDIRECT=1
NEUTRON_DCOMP_DIRECT=1
NEUTRON_DCOMP_NATIVE=1
NEUTRON_GDI_PRESENT=1
NEUTRON_WIC_READTHROUGH=1
NEUTRON_WHEEL_NOTCH=1
NEUTRON_HEAP_LARGE_CACHE=1
```

> 带 ★ 的三项就是 `apply-gpu-workaround.sh` 写入的。
> 它们在 `neutron-env.conf` 里被显式设为 `0`，覆盖了硬编码默认值。

### 读取方法

```bash
grep -a -o -E "NEUTRON_[A-Z0-9_]+" \
  ~/.local/share/neutron/logs/premiere-premiere-*.log | sort -u
```

---

## 7. DXVK 配置

两个 prefix 的 `neutron-apps-dxvk.conf` 由 `neutron prefix provision` 生成：

```ini
dxvk.enableGraphicsPipelineLibrary = False
dxgi.enableDummyCompositionSwapchain = True
```

**全局设置** `enableDummyCompositionSwapchain = True` 是给宿主应用用的；
但 CEF/CEP 面板**必须单独禁用**（文件里有按 exe 作用域的配置段）。

原因：现代 CEF 通过 DirectComposition 呈现，
DXVK 会返回一个用 NULL hwnd 构建的 dummy swapchain，
Chromium 正常渲染并 Present，但每帧都被 dcomp bridge 丢弃 → 面板永久白屏。
详见 [troubleshooting.md](troubleshooting.md) §四。

---

## 8. 磁盘占用汇总

| 项 | 大小 |
|---|---|
| Neutron 运行时 + XDG | ~2 GB |
| Photoshop prefix | 13 GB |
| Premiere prefix | 9.3 GB |
| 离线包（解压后） | ~6 GB |
| 32 位库（本地解包） | ~1.5 GB |
| **合计（PS + PR）** | **约 32 GB** |

**建议**：单独装一个 20 GB，装两个 35 GB。

省空间的优先级（实测）：

| 顺序 | 手段 | 能省 | 代价 |
|---|---|---|---|
| 1 | 删 `CameraRaw/CameraProfiles` + `LensProfiles` | **1.3 GiB** | 镜头/相机自动校正失效 |
| 2 | 装完删 `offline/` 解压产物 | 3.0 GiB | 重装要重新解压 |
| 3 | 共享 prefix | 1.22 GiB | 共享组件被改写，无法独立回滚 —— **不划算** |

---

## 9. `ntsync` 需要持久化

内核 7.3.6 把 ntsync 注册成 misc 设备后，devtmpfs **不会自动建节点**，
udev 规则只改权限不建节点。所以重启后 `/dev/ntsync` 会消失。

```ini
# /etc/tmpfiles.d/ntsync.conf
c /dev/ntsync 0666 root root - 10:262
```

`systemd-tmpfiles-setup` 会在开机时创建它。

> 注意区分两件事：
> - **`/dev/ntsync` 节点不存在** → 真问题，需要上面的 tmpfiles 规则；
> - **排查工具看不到 `/dev/ntsync`** → 那是工具沙箱的 `/dev` 被隔离了，不是宿主问题。

---

## 10. 内存

本机 13 GiB 物理内存 + 6.7 GiB zram swap。

```bash
free -h          # 看"可用", 不是"总计"
swapon --show    # swap 用掉一半以上说明已经在换页
```

空闲时「可用」只有 6.6 GiB，swap 已吃掉 3.9 GiB。

**单个 Adobe app 峰值 3–5 GiB。**
要同时开两个，可用内存至少 10 GiB —— **物理内存 16 GiB 起步，24 GiB 更稳**。
13 GiB 只能一次开一个。
