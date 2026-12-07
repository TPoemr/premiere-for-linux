# 排障记录：Premiere Pro 2025 on Neutron / wine

> 本文是安装与运行 Premiere Pro 2025 的排障记录，保留原始判据与**已排除的失败路径**。
> 目的不是「给个能用的答案」，而是让后来者别再走一遍死路。
>
> 结论先行：
> - 安装、启动、渲染、中文界面 **全部正常**；
> - **导出冻结**已定位并修复（无 NVIDIA/CUDA 时的互操作路径问题）；
> - 唯一的硬限制是**内存** —— 13 GiB 的机器不能同时开 PR 和 PS。

**环境**：Arch Linux / kernel 7.3.6 · neutron-wine `11.10-240`（TkG ntsync 构建）·
GNOME 51.2 Wayland · AMD Radeon Vega (Cezanne / RADV RENOIR 26.3.1) ·
Premiere Pro 25.5.0.013 `zh_CN` · Mud Hut 0.3.13 · DXVK v2.7.1-634-g3c6f5083+

---

## 一、导出时 UI 冻结（本项目最核心的修复）

### 1.1 症状

点「导出」后 **UI 冻结**，无法响应。

会话日志 `premiere-premiere-20261205-212640.log` 里的证据：

```
info:  neutron-export: 1691x956 allocation size 7405584 offset 0   (x3)
warn:  DxvkMemoryAllocator::createImageResource: Failed to open shared NT handle  (x3)
```

之后 `wkd3d` 连续创建 3 个 D3D12 设备，共享内存 Budget 从 **2.25 GiB 降到 2.1 GiB**。

### 1.2 根因

这三项全部是 **CUDA / D3D 共享内存互操作路径**：

1. `Failed to open shared NT handle` → `CreateSharedHandle` 失败；
2. 本机是 Radeon Vega (gfx90c)，**没有 NVIDIA 驱动、没有 CUDA，也没有 ROCm**，
   这条路径**不可能成功**；
3. 失败的后果：每张大纹理被强制设成 `SHARED|SHARED_NTHANDLE`，
   再在 `CreateSharedHandle` 上失败，然后导出停住。

关键点：**这不是「性能慢」，是「路径走不通」**。
在有 NVIDIA 驱动的机器上这条路径是正常的，不该关掉。

### 1.3 修复

编辑 prefix 里的 `neutron-env.conf`：

```bash
NEUTRON_CUDA_D3D_INTEROP=0
NEUTRON_VKD3D_SHARED_BUFFERS=0
NEUTRON_DXVK_EXPORT_TEXTURES=0
```

关掉后 Premiere 走**主机内存拷贝** —— Windows 上没有 CUDA 时的正常行为。

### 1.4 为什么写进 `neutron-env.conf`

这是 Neutron **唯一受支持的手改入口**：

| 特性 | 说明 |
|---|---|
| 格式 | `KEY=VALUE`，`#` 注释 |
| 生效时机 | 在应用 profile 之前，能覆盖硬编码默认值 |
| 覆盖范围 | 终端 / 桌面菜单 / Collider **全部生效** |
| 回退方式 | 逐行删除即可单项 A/B 回退 |

### 1.5 怎么判断自己的机器需不需要

| 情况 | 是否需要 |
|---|---|
| 有 NVIDIA 卡 + 驱动正常 | **不需要** —— CUDA 路径可用，别关 |
| AMD 卡但有可用 ROCm OpenCL | 视情况，通常不需要 |
| AMD 卡无 ROCm / Intel 核显 | **需要** |
| 日志里有 `Failed to open shared NT handle` | **需要** |

脚本 `scripts/apply-gpu-workaround.sh` 会先探测 NVIDIA 驱动，
存在时给出提示但不强制；也支持 `--check`（只看不改）与 `--remove`（撤销）。

---

## 二、安装期

### 2.1 `no <SAP>/Application.json`

```
error: no <SAP>/Application.json found in ...
```

**根因**：Adobe 的包内清单是**小写** `application.json`，
而 Mud Hut 的 `offline.rs` 拼的是大写 `Application.json`。
Windows 上无所谓，Linux 区分大小写，直接失败。

**修法**：给每个产品目录补一个同名**软链**（不是改名）：

```bash
cd /path/to/products
for d in */; do
    [ -f "$d/application.json" ] && ln -sfn application.json "${d}Application.json"
done
```

> **为什么用软链而不是改名**：
> 改名会让 `--dry-run` 的清单校验对不上（校验读原名），
> 也不好回滚。软链删掉就还原，原始包保持原样。

**本机实测**：Premiere 25.5 的包里是**大写**，不撞这个坑；
**Photoshop 27.2 的包里是小写**，12 个产品目录全部需要处理。
所以这个坑**只在某些版本出现** —— 别以为换版本就绕过去了。
`scripts/prep-offline-source.sh` 统一处理两种情况。

### 2.2 `--source` 指错目录会静默退化成在线下载

**不报错**，只是变慢。

原因：`--source` 要指到 `products/` 这一层。指到上层的包目录，
Mud Hut 找不到产品清单，就走 `download` 方法。

**症状**：体积一样，但没有断点续传，中断就得从 0 开始。
看起来像「装得特别慢」，实际是在重下。

**判据**：看输出里是 `verify`/`extract` 还是 `download` 阶段。

### 2.3 依赖被跳过是正常的

`--dry-run` 输出 `package verified · 2 dep(s) staged`。
依赖里可能有一个被跳过（本机是 `UNPP`），**不影响主程序安装**。

### 2.4 provision 阶段要联网

`provision` 会自动下载 **WebView2**（本机 154.0.4258.62，294 MiB）、
安装 **Mono 11.1.0** 和 **Gecko 2.47.4**，然后创建桌面入口与 `.prproj` 关联。

这一步需要网络，慢的话耐心等，**别 Ctrl-C**。

---

## 三、启动期

### 3.1 会话日志里要看什么

日志在 `~/.local/share/neutron/logs/premiere-premiere-<时间戳>.log`。
头部是环境摘要：

```
=== neutron runtime 11.10-240 | 2026-12-06 21:18:08
    app     : premiere (Premiere Pro)
    exe     : .../Adobe Premiere Pro 2025/Adobe Premiere Pro.exe
    prefix  : .../prefixes/premiere  (stamp 1796356887)
    display : wayland
    gpus    : 0x1002 amdgpu
    nvapi   : DXVK_ENABLE_NVAPI=(unset)  WINEDLLOVERRIDES=ucrtbase=n,b;dwrite=b
    gates   : NEUTRON_APP=premiere NEUTRON_CEF_MAX_FPS=24 NEUTRON_CUDA_D3D_INTEROP=0 ...
```

**三个必看字段**：

| 字段 | 期望值 | 不对说明什么 |
|---|---|---|
| `display` | `wayland` | 不是 wayland 就没走 Wayland 路径 |
| `gpus` | `0x1002 amdgpu` | 认错 GPU 会走错 DXVK 设备 |
| `gates` 里的 `NEUTRON_CUDA_D3D_INTEROP=0` | 应为 `0` | 不是 `0` 说明 GPU 修复没生效 |

### 3.2 崩溃判据

`grep -E "crash|fatal|abort" <日志>` 应为 0 行。
本机 PR 会话 1,109 行，无崩溃记录。

### 3.3 Wayland 能力缺失（非致命）

启动日志里必然出现：

```
Wayland compositor doesn't support optional zwlr_data_control_manager_v1
(clipboard functionality will be limited)
Wayland compositor doesn't support xdg_toplevel_icon_manager_v1
(window icons will not be supported)
```

- **`zwlr_data_control_manager_v1` 缺失** → 跨应用复制粘贴不可用，
  **应用内部**复制粘贴正常。这是 GNOME compositor 的能力缺失，不是 Neutron 的问题。
- **`xdg_toplevel_icon_manager_v1` 缺失** → 窗口图标不显示，不影响功能。

---

## 四、中文显示：三层映射表

Wine 侧有三层互相覆盖的映射表，**后写的会覆盖先写的**。

### 4.1 第一层：`Fonts` 键 —— Neutron 把宿主字体全灌成 `Z:` 路径

Neutron 的 `register_prefix_fonts()` 在 provision 时跑 `fc-list : file`，
把主机字体以 `Z:\home\…`、`Z:\usr\…` 写进 `HKLM\…\CurrentVersion\Fonts`；
而真正需要的 `C:\windows\Fonts\*.ttf` 一条都没有。

更麻烦的是 **wine 每次启动还会把 fontconfig 扫到的字体再写回注册表**（实测 178 → 242 条），
所以只在注册表里删 `Z:` 条目没用 —— 必须让字体文件**真的躺在** `C:\windows\Fonts` 里。

`scripts/fix-wine-fonts.sh` 从宿主 Windows 分区整库同步
（348 个文件里取 138 TTF + 15 TTC，跳过 192 个 wine 用不上的 `.fon` 位图字体），
再用 `fc-scan` 提取族名重建 Fonts 键。

### 4.2 第二层：`Replacements` 表 —— 中文全指向纯拉丁字体

```text
"SimSun"          = "Noto Serif CJK SC\0Source Han Serif SC\0Adobe Clean\0"
"SimHei"          = "Noto Sans CJK SC\0Source Han Sans SC\0Adobe Clean\0"
"Microsoft YaHei" = "Noto Sans CJK SC\0Source Han Sans SC\0Adobe Clean\0"
```

语义是 **Wine 取第一个「已安装」的族**（Neutron 源码 `_installed_replacement_target`
与自己的测试都写明）。前两个 Noto CJK 族没装，于是落到 `Adobe Clean` ——
`AdobeClean-*.otf` 是纯拉丁字体，没有汉字字形，中文全变 `?`。

> **最大的坑**：直接删这 35 条映射**完全无效**。
> Neutron 每次启动都会把表写回去（实测 15:35 删掉 → 15:37:03 文件恢复，
> 字节数与备份完全一致）。
>
> 正确做法是**让第一顺位真实存在**：`scripts/fix-wine-cjk.sh` 把宿主
> `/usr/share/fonts/noto-cjk/{NotoSans,NotoSerif}CJK-{Regular,Bold}.ttc`
> 复制进 prefix 的 `C:\windows\Fonts` 并登记
> （TTC 含 SC/TC/JP/KR/HK 五族，一次覆盖所有 CJK 链）。

> 顺带：prefix 里原有的 `NotoSansSC-VF.ttf` / `NotoSerifSC-VF.ttf` 族名是 `Noto Sans SC`
> （少了 `CJK`），且是**可变字体**，不满足替换链的族名，等于没装。

### 4.3 第三层：`FontLink\SystemLink` —— GDI+ 只认 TrueType 轮廓

Neutron 自己的测试 `tests/test_gdiplus_cjk_links.py` 讲得很清楚：

- GDI+ 遇到字体缺的字，去 `HKLM\…\FontLink\SystemLink` 找链接；
- 链接**按「解析后的族名」查**，且族名必须是 GDI+ 能列出的、**TrueType 轮廓**字体自己的名字；
- **Noto Sans CJK 是 PostScript（CFF）轮廓，GDI+ 直接忽略**。

因此要补的是 `MSYH.TTF,Microsoft YaHei`、`SIMSUN.TTF,SimSun` 这类
指向真正 `.ttf`（glyf 轮廓）的链接，并挂在 `SimSun`、`Arial`、`Tahoma` 等
「GDI+ 实际会解析到」的族下面。

### 4.4 ⚠️ 改注册表前必须 `wineserver -k`

**wineserver 退出时会把内存里的注册表整体写回磁盘。**
如果它在改文件**之前**就已启动，内存里就是旧值 —— 退出时会把改动覆盖掉。

本机实测：11:53 写入 96 条族名，12:20 应用退出后，
再打开发现那 96 条**被精确冲掉 24 条，其余 748 条原封不动**。

「精确冲掉我加的、其余原样保留」正是这个机制的典型特征。

> **硬规则**：改 `system.reg` 前先 `wineserver -k`。
> 需要长期生效的修复，优先落在**字体文件名**上
> （Neutron 按文件名生成注册名，见 §4.2 修法）。

---

## 五、CEF 面板白屏（原理，值得记）

现代 CEF 通过 DirectComposition 呈现。DXVK 的 `CreateSwapChainForComposition`
会返回一个**用 NULL hwnd 构建的 dummy swapchain**
（`dxgi_factory.cpp` 里的 `Creating dummy swap chain`）——
上游本来只想用它满足「查询合成能力」的应用，不是用来显示东西的。

Chromium 于是把整个面板渲染进去并正常 Present。每次 Present 到达 dcomp bridge 时
`hwnd=0`，回落到全局 `pending_hwnd`（DXVK 自己的 320x240 假窗口类），**每帧被丢弃**。

**症状**：面板画了第一帧（空白）然后永久白屏。

**修法**：只对 CEF 拒绝 composition swapchain，让 `CreateSwapChainForComposition`
返回 `E_NOTIMPL`，Chromium 回落到 WINDOWED swapchain（`m_window != 0`）——
这是 Premiere 一直能正常工作的 CEP 面板走的路径。

**实测对比**（Animate）：修复前 9 次 present 全部 `m_window=0`，
之后永久静默；修复后 144 次 present，0 次 `m_window=0`，0 次 null-hwnd 回落，
面板正常渲染与交互。

Neutron 的 `neutron-apps-dxvk.conf` 已默认配好（按 exe 作用域），
全局的 `dxgi.enableDummyCompositionSwapchain = True` 保留给宿主应用。

---

## 六、意外收获：卡退是内存，不是 bug

安装完成后 PR、PS 先后启动，各跑通了主窗口，**一分钟后整机卡死**。

内核日志给出的答案很干脆：

```
23:31:39 kernel: verge-mihomo invoked oom-killer: ...
23:31:39 kernel: oom-kill:constraint=CONSTRAINT_NONE,...,global_oom,...
           task=workbuddy,pid=9250,uid=1000
23:31:39 kernel: Out of memory: Killed process 9250 (workbuddy)
           total-vm:1476911732kB, anon-rss:1666284kB, ...
```

三点值得说清楚：

1. **被杀的不是 PR 也不是 PS，是另一个进程。**
   OOM killer 按 `oom_score` 挑最大的牺牲品，
   你看到的「卡退」来自整个桌面被拖垮，而非 Adobe 应用崩溃。
2. **日志里 `crash=0 fatal=0`。**
   PR 会话 1,109 行、PS 会话 2,048 行，都没有崩溃记录。
   它们不是「被兼容层搞挂了」，是抢不到内存。
3. **这台机器的余量本来就不够。**
   13 GiB 物理内存 + 6.7 GiB zram swap，空闲时「可用」只有 6.6 GiB，
   而 swap 已经吃掉 3.9 GiB。两个 Adobe app 各自带 CEF/UXP 渲染进程，
   峰值叠加轻松超过 6 GiB。

所以这不是 Neutron 的 bug，也不需要调任何 `neutron-env.conf`。
**它是一条硬件边界：13 GiB 内存不适合同时开两个 Adobe app。**

### 判断自己的机器够不够

```bash
free -h          # 看"可用"，不是"总计"
swapon --show    # swap 用掉一半以上说明已经在换页
```

经验值：单个 Adobe app 峰值 3–5 GiB。要同时开两个，可用内存至少 10 GiB，
也就是 **物理内存 16 GiB 起步，24 GiB 更稳**。

---

## 七、硬件加速现状

本机 AMD Radeon Vega (gfx90c)：

- **无 NVIDIA 驱动、无 CUDA**
- **无可用 ROCm OpenCL**（`amd-rocm-opencl` 报「ROCm 不支持 gfx90c」）

`neutron doctor` 会明确报这一条：

```
⚠️  amd-rocm-opencl: ROCm 不支持 gfx90c，Premiere/AE/AME 只能 CPU 渲染
```

所以 PR 只能走 CPU 渲染，导出慢是预期内的。
这台机器上还有一块 GTX 1650，但**没装驱动**，用不上。

---

## 八、其他坑

| 现象 | 根因 | 处理 |
|---|---|---|
| `version mismatch 988/950` | 混用了系统 wine（988=11.23）与 neutron-wine（950=11.10） | 用 Neutron 的 wine；系统 wine 会写入不同的版本戳，触发 `wineboot -u` 迁移 |
| CEF 面板画一帧白屏后永久静止 | CEF 拿到了 DXVK 的 dummy composition swapchain（hwnd=0），每帧都被丢弃 | `neutron-apps-dxvk.conf` 里对 CEF 单独禁用 composition swapchain（Neutron 已默认配好） |
| 导出 UI 冻结 | CUDA/D3D 互操作路径在无 CUDA 的机器上必然失败 | `neutron-env.conf` 关掉三项，见 §一 |
| 改注册表后改动消失 | wineserver 退出时用内存旧表覆盖磁盘 | 改之前 `wineserver -k` |
| `.prproj` 双击打不开 | 桌面入口关联由 provision 创建，未关联的 `.prproj` 走默认程序 | 用 `neutron launch premiere --project <路径>` |

---

## 九、方法论

### 排查工具本身的 `/dev` 是隔离的

- 自动化工具所在 shell 的 `/dev` **只有 7 个基础节点**
  （full/null/random/shm/tty/urandom/zero），连 `/dev/dri`、`/dev/ntsync` 都看不到；
- 在其中跑 32 位程序必段错误、跑 wine 必然 100% 内核态自旋卡死；
- `unshare -Ur` 里也不能 `mknod` 字符设备（需初始用户命名空间的 CAP_MKNOD）；
- 因此**不能在这个环境里判断 wine 的真实运行状态**，
  所有「我实测卡死/崩溃」的结论都要用 `systemd-run --user` 或让用户在本机终端复测。

### 另外三条通用判据

1. **别改二进制**。DWG 等格式有校验和，等长替换会让文件损坏。
2. **同一个字在不同位置表现不同 → 不是字体问题**。
   同一个字体不会时有时无，那是不同实体走了不同渲染路径。
3. **核对字体字形表**再下结论。`simhei.ttf` 的 cmap 有 28522 项，
   常见简体字一个都不缺 —— 方向错了就一直在错的路上找。

---

## 十、脚本清单

| 脚本 | 作用 |
|---|---|
| `scripts/prep-offline-source.sh` | 给 ESD 包补 `Application.json` 软链（解决大小写坑） |
| `scripts/install-premiere.sh` | 离线安装 Premiere（自动做软链 + 前置检查） |
| `scripts/apply-gpu-workaround.sh` | 关掉 CUDA/D3D 互操作，修好导出冻结（支持 `--check` / `--remove`） |
| `scripts/fix-wine-cjk.sh` | 装 Noto CJK，补齐 `Replacements` 第一顺位 |
| `scripts/fix-wine-fonts.sh` | 从宿主 Windows 同步整库字体、重建 Fonts 键 |

> **共同注意**：改注册表前必须 `wineserver -k`，否则 wineserver 退出时会用内存里的旧表覆盖磁盘。
> 脚本都会先备份 `system.reg.bak-*`。这些是对 Neutron 自身映射机制的补救，
> 属于「知道自己在做什么才用」的修复，不是常规安装步骤。
