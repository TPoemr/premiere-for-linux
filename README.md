# Premiere Pro 2025 on Linux（经 Neutron / wine）

在 **Arch Linux** 上用 [Neutron](https://github.com/Nico-LaFoucate/neutron) 提供的打补丁版 wine
运行 **Adobe Premiere Pro 2025（25.5.0.013）简体中文版**的完整记录。

> 本仓库只记录**本机实测验证过**的流程与结论。
> 未验证的部分明确标注「未验证」，不写成「已修好」。

---

## 目录

- [效果与现状](#效果与现状)
- [环境](#环境)
- [快速开始](#快速开始)
- [安装流程](#安装流程)
- [关键修复：无 GPU 时关闭 CUDA/D3D 互操作](#关键修复无-gpu-时关闭-cudad3d-互操作)
- [中文显示：三层映射表](#中文显示三层映射表)
- [踩坑清单](#踩坑清单)
- [性能与资源](#性能与资源)
- [已知未解决](#已知未解决)
- [延伸文档](#延伸文档)
- [免责声明](#免责声明)

---

## 效果与现状

| 项 | 状态 | 说明 |
|---|---|---|
| 安装 | ✅ | Mud Hut 离线安装，PR 25.5.0.013，`installed: True` |
| 启动 | ✅ | `neutron launch premiere` 正常，日志无 crash/fatal |
| 界面渲染 | ✅ | 时间线、工具面板正常（DXVK 走 RADV） |
| 界面中文 | ✅ | 中文界面正常 |
| 导出 | ⚠️ | **需关闭 CUDA/D3D 互操作**（见[关键修复](#关键修复无-gpu-时关闭-cudad3d-互操作)） |
| 硬件加速 | ❌ | 本机无 NVIDIA/CUDA，AMD 无可用 OpenCL，走 CPU 渲染 |
| 与 PS 同时运行 | ⚠️ | 会整机卡死（内存 OOM），详见[性能与资源](#性能与资源) |
| 打印 / 输出到磁带等 | ❌ | 未验证 |

---

## 环境

| 项 | 值 |
|---|---|
| 发行版 | Arch Linux（rolling） |
| 内核 | `7.3.6-arch1-2` |
| 桌面 | GNOME 51.2，**Wayland** 会话 |
| GPU | AMD Radeon Vega (Cezanne / RADV RENOIR 26.3.1) + NVIDIA GTX 1650 |
| Neutron CLI | `1.0.0-beta.44` |
| neutron-wine | `11.10-240`（TkG ntsync 构建） |
| Mud Hut | `0.3.13 build 0bbda35` |
| DXVK | `v2.7.1-634-g3c6f5083+` |
| Premiere Pro | **25.5.0.013**（`PPRO`，win64），`zh_CN` |
| prefix 体积 | **9.3 GB**（应用目录 6.4 GB） |
| 离线包 | `Pr2025v25.5(64bit).zip`，3.2 GB / 319 文件 |

**前置要求**：x86_64 / glibc ≥ 2.39 / Wayland 会话 / 磁盘 ≥ 15 GB / Adobe 官方 ESD 包。

---

## 快速开始

```bash
# 1. 装 Neutron
git clone https://github.com/Nico-LaFoucate/neutron.git
cd neutron && chmod +x scripts/*.sh && ./scripts/install-neutron.sh

# 2. 准备离线包
./scripts/prep-offline-source.sh /path/to/Pr2025v25.5/products

# 3. 安装
./scripts/install-premiere.sh \
    --prefix ~/.local/share/neutron/prefixes/premiere \
    --source /path/to/Pr2025v25.5/products \
    --lang zh_CN

# 4. 应用关键修复 (无 NVIDIA/CUDA 时必做)
./scripts/apply-gpu-workaround.sh ~/.local/share/neutron/prefixes/premiere

# 5. 启动
neutron launch premiere --prefix ~/.local/share/neutron/prefixes/premiere --log
```

---

## 安装流程

### 1. 装 Neutron

```bash
curl -fL --retry 3 -o neutron \
  https://github.com/Nico-LaFoucate/neutron/releases/latest/download/neutron
curl -fL --retry 3 -o SHA256SUMS \
  https://github.com/Nico-LaFoucate/neutron/releases/latest/download/SHA256SUMS

sha256sum -c SHA256SUMS --ignore-missing
chmod +x neutron
./neutron --version
./neutron setup --yes --runtime-version 11.10-240
```

装完体检：`neutron doctor`

> **不能用系统 wine 启动**：prefix 带版本戳（`<prefix>/.update-timestamp`），
> 系统 wine 带的是另一个戳，混用会报 `version mismatch 988/950`。

---

### 2. 准备离线包

用 Adobe 官方 **ESD 离线包**。解压后结构：

```
Pr2025v25.5(64bit)/
└── products/                 ← --source 指这里
    ├── PPRO/                 ← Premiere 本体
    │   ├── application.json
    │   ├── AdobePremierePro25AllTrial.zip
    │   └── ...
    ├── CCXP/
    ├── UNPP/
    └── VC14win64/
```

`application.json` 里写着产品信息：

```json
{
  "ProductName": "Premiere Pro",
  "Version": "25.5.0.013",
  "LanguageSet": ["zh_CN", "en_US"],
  "Dependencies": ["CCXP", "UNPP", "VC14win64"]
}
```

> ⚠️ **`--source` 必须指到 `products/` 这一层。**
> 指错目录**不会报错**，只会退化成在线下载 —— 体积一样，但没有断点续传。

---

### 3. 安装

```bash
mudhut install premiere \
    --method offline \
    --source /path/to/Pr2025v25.5/products \
    --prefix "$HOME/.local/share/neutron/prefixes/premiere" \
    --lang zh_CN
```

**先干跑一遍**：

```bash
mudhut install premiere --method offline --source ... --prefix ... --lang zh_CN --dry-run
```

成功时输出类似 `package verified · 2 dep(s) staged`
（依赖里可能有一个被跳过，本机是 `UNPP`，不影响主程序安装）。

安装阶段进度节点：

```
[  5%] prereqs: prefix init + Win11 spoof + VC++ runtime
[ 42%] install: ...
[100%] install: installed
provision: ok: True
```

`provision` 阶段会自动下载 **WebView2**（本机 154.0.4258.62，294 MiB）、
安装 **Mono 11.1.0** 和 **Gecko 2.47.4**，然后创建桌面入口与 `.prproj` 文件关联。
这一步需要网络，慢的话耐心等。

#### 装完的产物

| 项 | 值 |
|---|---|
| 产品 | Premiere Pro 25.5.0.013（`PPRO`，win64） |
| prefix 体积 | **9.3 GB** |
| 应用目录 | 6.4 GB（`drive_c/Program Files/Adobe/Adobe Premiere Pro 2025`） |
| 安装耗时 | 约 12 分钟（含 WebView2 下载） |
| 桌面入口 / `.prproj` 关联 | 已创建 |

#### prefix 里有什么

```
prefixes/premiere/
├── drive_c/
│   ├── Program Files/Adobe/Adobe Premiere Pro 2025/   # 主程序
│   ├── Program Files (x86)/Common Files/Adobe/        # 共享组件
│   └── users/<user>/                                   # Wine 用户目录
├── .mudhut/                     # 安装台账：不是缓存，删了 Mud Hut 会认为没装过
├── .update-timestamp            # 运行时版本戳（决定是否需要迁移）
├── neutron-env.conf             # ← 唯一受支持的手改入口（见关键修复章节）
├── user.reg / system.reg        # Wine 注册表
└── dosdevices/                  # 盘符映射
```

---

## 关键修复：无 GPU 时关闭 CUDA/D3D 互操作

**这是 Premiere 在没有 NVIDIA 卡的机器上最关键的一步。**

### 症状

点「导出」后 **UI 冻结**。会话日志（`premiere-premiere-20261205-212640.log`）里的证据：

```
info:  neutron-export: 1691x956 allocation size 7405584 offset 0   (x3)
warn:  DxvkMemoryAllocator::createImageResource: Failed to open shared NT handle  (x3)
```

之后 `wkd3d` 连续创建 3 个 D3D12 设备，共享内存 Budget 从 2.25 GiB 降到 2.1 GiB。

### 根因

这三项全部是 **CUDA / D3D 共享内存互操作路径**：

- `Failed to open shared NT handle` → `CreateSharedHandle` 失败；
- 本机是 Radeon Vega (gfx90c)，**没有 NVIDIA 驱动、没有 CUDA，也没有 ROCm**，
  这条路径不可能成功；
- 只会让每张大纹理被强制设成 `SHARED|SHARED_NTHANDLE`，
  再在 `CreateSharedHandle` 上失败并让导出停住。

### 修复

编辑 prefix 里的 `neutron-env.conf`（**唯一受支持的手改入口**），加三行：

```bash
NEUTRON_CUDA_D3D_INTEROP=0
NEUTRON_VKD3D_SHARED_BUFFERS=0
NEUTRON_DXVK_EXPORT_TEXTURES=0
```

关掉后 Premiere 走**主机内存拷贝**（Windows 上没有 CUDA 时的正常行为）。

> `neutron-env.conf` 的格式是 `KEY=VALUE`，`#` 注释，
> 在应用 profile 之前生效，能覆盖硬编码默认值，
> 且对**终端 / 桌面菜单 / Collider** 全部生效。

### 用脚本应用（可逐项 A/B 回退）

```bash
./scripts/apply-gpu-workaround.sh ~/.local/share/neutron/prefixes/premiere
```

脚本会先备份原文件，且**逐行删除即可单项回退**。

### 判断你的机器是否需要

| 情况 | 是否需要 |
|---|---|
| 有 NVIDIA 卡 + 驱动正常 | **不需要** —— CUDA 路径可用，别关 |
| AMD 卡但有可用 ROCm OpenCL | 视情况，通常不需要 |
| AMD 卡无 ROCm / Intel 核显 | **需要** |
| 导出时 UI 冻结且日志有 `Failed to open shared NT handle` | **需要** |

---

## 中文显示：三层映射表

Wine 侧有三层互相覆盖的映射表，**后写的会覆盖先写的**。

| 层 | 位置 | 作用 |
|---|---|---|
| 1 | `HKLM\…\CurrentVersion\Fonts` | 字体文件注册表 |
| 2 | `HKCU\Software\Wine\Fonts\Replacements` | 族名替换链 |
| 3 | `HKLM\…\FontLink\SystemLink` | GDI+ 缺字回退链 |

### 第 2 层：替换链落到纯拉丁字体

Neutron 往每个 prefix 写：

```text
"SimSun"          = "Noto Serif CJK SC\0Source Han Serif SC\0Adobe Clean\0"
"SimHei"          = "Noto Sans CJK SC\0Source Han Sans SC\0Adobe Clean\0"
"Microsoft YaHei" = "Noto Sans CJK SC\0Source Han Sans SC\0Adobe Clean\0"
```

语义是 **Wine 取第一个「已安装」的族**。
`Noto Serif CJK SC` 不存在时落到 `Adobe Clean` —— 纯拉丁字体，没有汉字字形，中文全变 `?`。

> **最大的坑**：直接删这张表**完全无效** ——
> Neutron 每次启动都会把它写回去（实测 15:35 删掉 → 15:37:03 文件恢复，字节数与备份完全一致）。
> 正确做法是**让第一顺位真实存在**。

### 第 3 层：GDI+ 只认 TrueType 轮廓

Neutron 自己的测试 `tests/test_gdiplus_cjk_links.py`：

- GDI+ 遇到字体缺的字，去 `HKLM\…\FontLink\SystemLink` 找链接；
- 链接**按「解析后的族名」查**，且必须是 GDI+ 能列出的、**TrueType 轮廓**字体；
- **Noto Sans CJK 是 PostScript（CFF）轮廓，GDI+ 直接忽略**。

所以光装 Noto CJK 不够，还得补指向真 `.ttf`（glyf 轮廓）的链接。

### 修复脚本

```bash
./scripts/fix-wine-cjk.sh  ~/.local/share/neutron/prefixes/premiere
./scripts/fix-wine-fonts.sh --win-fonts /mnt/c/Windows/Fonts \
                            ~/.local/share/neutron/prefixes/premiere
```

> ⚠️ **改注册表前必须先 `wineserver -k`。**
> 否则 wineserver 退出时会用**内存里的旧表**覆盖磁盘上的改动。
> 脚本都会先备份 `system.reg.bak-*`。

### 分清症状

| 症状 | 含义 | 该查什么 |
|---|---|---|
| 方框 `□` | 字体文件**缺失** | 字体装没装、路径对不对 |
| 问号 `?` | 字体在，但**没有这个字的字形** | **映射链**，不是字体文件 |

---

## 踩坑清单

### 坑一：`Application.json` 大小写（PS 必踩，PR 看版本）

```
error: no <SAP>/Application.json found in ...
```

Adobe 的包内清单是**小写** `application.json`，
而 Mud Hut 的 `offline.rs` 拼的是大写 `Application.json`。
Windows 上无所谓，Linux 区分大小写，于是直接失败。

修法是给每个产品目录补一个同名**软链**（软链，不是改名 —— 改名会让 `--dry-run`
的清单校验对不上，也不好回滚）：

```bash
cd /path/to/products
for d in */; do
    [ -f "$d/application.json" ] && ln -sfn application.json "${d}Application.json"
done
```

> **本机实测：Premiere 25.5 的包里是大写，不撞这个坑；
> Photoshop 27.2 的包里是小写，12 个产品目录全部需要处理。**
> 所以这个坑**只在某些版本出现**。

### 坑二：`--source` 指错目录会静默退化成在线下载

不报错，只是变慢。详见[准备离线包](#2-准备离线包)。

### 坑三：导出时 UI 冻结

见[关键修复](#关键修复无-gpu-时关闭-cudad3d-互操作)。

### 坑四：Wayland 缺 `zwlr_data_control_manager_v1`

启动日志里会出现：

```
Wayland compositor doesn't support optional zwlr_data_control_manager_v1
(clipboard functionality will be limited)
```

应用内部复制粘贴正常；跨应用暂时无解。这是 GNOME compositor 的能力缺失。

同理 `xdg_toplevel_icon_manager_v1` 缺失会导致窗口图标不显示。

### 坑五：CEF 面板画一帧白屏后永久静止

现代 CEF 通过 DirectComposition 呈现。DXVK 的 `CreateSwapChainForComposition`
会返回一个**用 NULL hwnd 构建的 dummy swapchain** —— Chromium 把面板渲染进去并正常 Present，
但每次 Present 到达 dcomp bridge 时 `hwnd=0`，回落到 DXVK 自己的 320x240 假窗口类，**每帧被丢弃**。

症状：面板画了第一帧（空白）然后永久白屏。
修法是只对 CEF 拒绝 composition swapchain，让它回落到 WINDOWED swapchain。

Neutron 的 `neutron-apps-dxvk.conf` 已默认配好，无需手动改。

### 坑六：不能混用系统 wine

见[装 Neutron](#1-装-neutron)。

### 坑七：改注册表后不重启 wineserver 会被覆盖

见[中文显示](#中文显示三层映射表)的警告框。

---

## 性能与资源

### 实测数据

| 项 | 值 |
|---|---|
| prefix 体积 | 9.3 GB |
| 应用目录 | 6.4 GB |
| 安装耗时 | 约 12 分钟（含 WebView2 下载 294 MiB） |
| 单应用峰值内存 | 3–5 GiB |

### 同时开 PR 和 PS 会整机卡死

实测会 OOM，内核杀掉的是**桌面进程**（不是应用本身），表现是整台机器没响应：

```
kernel: oom-kill:constraint=CONSTRAINT_NONE,...,global_oom,...
        task=workbuddy,pid=9250,uid=1000
kernel: Out of memory: Killed process 9250 (workbuddy)
```

**被杀的不是 PR 也不是 PS**，是另一个进程 —— OOM killer 按 `oom_score` 挑最大的牺牲品。
日志里 `crash=0 fatal=0`：PR 会话 1,109 行、PS 会话 2,048 行都没有崩溃记录。
它们不是「被兼容层搞挂了」，是抢不到内存。

本机 13 GiB 物理内存 + 6.7 GiB zram swap，空闲时「可用」只有 6.6 GiB，
而 swap 已吃掉 3.9 GiB。两个 Adobe app 各自带 CEF/UXP 渲染进程，峰值叠加轻松超过 6 GiB。

**这不是 Neutron 的 bug，也不需要调 `neutron-env.conf`。
它是一条硬件边界：13 GiB 内存不适合同时开两个 Adobe app。**

判断自己的机器够不够：

```bash
free -h          # 看"可用"，不是"总计"
swapon --show    # swap 用掉一半以上说明已经在换页
```

经验值：要同时开两个，可用内存至少 10 GiB，
**物理内存 16 GiB 起步，24 GiB 更稳**。

### 硬件加速现状

本机 AMD Radeon Vega (gfx90c)：

- **无 NVIDIA 驱动、无 CUDA**
- **无可用 ROCm OpenCL**（`amd-rocm-opencl` 报「ROCm 不支持 gfx90c」）

所以 PR 只能走 CPU 渲染，导出慢是预期内的。
`neutron doctor` 会明确报这一条：

```
⚠️  amd-rocm-opencl: ROCm 不支持 gfx90c，Premiere/AE/AME 只能 CPU 渲染
```

---

## 已知未解决

| 项 | 状态 |
|---|---|
| 硬件加速 | 无 NVIDIA/CUDA、无 ROCm OpenCL，只能 CPU 渲染（硬件限制） |
| 与 PS 同开 OOM | 内存不足，需扩容或串行使用 |
| 打印 / 磁带输出 / 多机位 | 未验证 |
| Adobe 云功能 / 团队协作 | 未验证 |
| 首启激活 | 需登录**你自己的** Adobe 账号，本仓库不含任何授权绕过 |

---

## 延伸文档

| 文档 | 内容 |
|---|---|
| [docs/troubleshooting.md](docs/troubleshooting.md) | 逐日排障记录：CUDA 互操作冻结分析、三层映射表、OOM 复现与实测 |
| [docs/environment.md](docs/environment.md) | 实测环境、部署布局、离线包结构、gate 清单 |

---

## 免责声明

- 本仓库**不含也不分发**任何 Adobe 二进制、破解件或激活工具。
  安装步骤使用 Adobe 官方公开的离线介质，**需要你自己拥有合法的订阅**。
- Adobe、Premiere Pro 是 Adobe Inc. 的注册商标。本项目与 Adobe 无隶属关系。
- Neutron / neutron-wine / Mud Hut 由 [Nico-LaFoucate](https://github.com/Nico-LaFoucate) 开发，
  本仓库只是记录使用过程。
- 使用 wine 运行商业软件涉及许可条款，请自行确认符合你的当地法规与
  Adobe 的最终用户许可协议（EULA）。

## 参考

- [Neutron](https://github.com/Nico-LaFoucate/neutron)
- [Mud Hut](https://github.com/Nico-LaFoucate/Mud-Hut)
- [Collider](https://github.com/Nico-LaFoucate/Collider)

## 许可证

MIT，见 [LICENSE](LICENSE)。
