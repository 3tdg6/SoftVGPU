# CpuGraphics Virtual Display 1.0.0

Windows 11 x64 的虚拟显示适配器 + 纯 CPU 的 OpenGL / Vulkan 图形栈。
它在本机（Windows 11 Enterprise LTSC 26100、VMware SVGA 3D、12 vCPU、32 GB RAM）
安装并实测通过：OpenGL 与 Vulkan 都把窗口画到新增的 **CpuGFX 1080p** 虚拟显示器上。
**Display Guard** 还提供 **Basic Display 单屏 + Mesa** 模式：禁用 VMware SVGA 3D 或卸载
VMware Tools 时，`Microsoft Basic Display Driver` 单独驱动物理屏幕（通常 1024×768），
不以 CpuGraphics 虚拟屏作为输出；这个屏幕上的 Direct3D 使用 WARP，OpenGL/Vulkan 使用
同一套 Mesa LLVMpipe/Lavapipe CPU 渲染器。

![OpenGL llvmpipe 在虚拟显示器上的实际桌面抓屏](verification/opengl_desktop_capture.png)

## 先看结论

| 项目 | 实测结果 |
| --- | --- |
| 虚拟显示适配器 | `CpuGraphics Virtual Display Adapter`，设备类 Display，状态 OK，问题代码 0 |
| 虚拟显示器 | `Generic Monitor (CpuGFX 1080p)`，1920×1080 @ 60 Hz 首选；本机扩展桌面右侧，坐标 1482,0（GDI 设备名由 Windows 分配，重装后会变化） |
| 驱动 | UMDF 2.25 / IddCx 的间接显示驱动，`CpuGraphicsVirtualDisplay.dll` 版本 1.0.0.0 |
| OpenGL | 系统 `C:\Windows\System32\opengl32.dll` → Mesa ICD `mesadrv.dll`；Vendor `Mesa`，Renderer `llvmpipe (LLVM 23.1.7, 256 bits)`，Version `4.6 (Compatibility Profile) Mesa 26.3.2`，GLSL 4.60 |
| Vulkan | 系统 `vulkan-1.dll` 只枚举到 1 个物理设备：`llvmpipe (LLVM 23.1.7, 256 bits)`，`VK_PHYSICAL_DEVICE_TYPE_CPU`，设备 API 1.4.363 |
| 渲染验证 | OpenGL 与 Vulkan 均通过：全屏三角形着色器 → 32 像素蓝/橙棋盘格 → FBO/离屏读回逐像素校验 → Win32 窗口/交换链呈现 → 等待 DWM 合成 → 桌面抓屏与渲染结果一致；另有 Direct3D 11 WARP 设备创建/清屏读回校验 |
| 黑屏保护 | Display Guard 以 SYSTEM 计划任务运行。VMware 显示驱动失效时先暂时停用仅属于 CpuGraphics 的 PnP 设备，让 Windows 的 `Microsoft Basic Display Driver` 驱动真实屏幕；驱动恢复后自动恢复 CpuGraphics 与 llvmpipe 的 OpenGL 绑定。详见 [`guard/README.md`](guard/README.md) |
| Basic Display 单屏 + Mesa | Guard 停用 CpuGraphics 虚拟显示设备后，`Microsoft Basic Display Driver` 是唯一活动显示适配器；Direct3D 走 Microsoft Basic Render Driver/WARP，OpenGL/Vulkan 走 LLVMpipe/Lavapipe，都渲染到这一块物理屏幕上的普通窗口。`cpu-gfx.exe verify` 会自动识别该模式；实测三个后端全部 PASS |
| Human Fall Flat | 无 VMware Tools/SVGA 3D 驱动时原版 32 位 D3D11/WARP 会耗尽 32 位地址空间退出；新增 `cpu-gfx.exe human-fall-flat` 用 32 位 Mesa LLVMpipe + Unity OpenGL Core 运行，实测在保持 CpuGraphics 启用的同一环境下进入菜单和 River 关卡。详见 [`extras/human-fall-flat/README.md`](extras/human-fall-flat/README.md) |
| 3DMark Time Spy 1.2 | 原始 UI 因只识别 WARP 的软件适配器而拒绝运行；用本地可逆 shim 改写 3DMark 自带的 `dxinfo.exe` / `adapter_info.exe` / `DXR_info.exe` 对 WARP 的描述后，Time Spy v1.2 跑完 Graphics Test 1/2 和 CPU Test 共 14 分 16 秒，**最终分数 0、无有效排名**（GPU 未识别，CPU Test 因失焦报 ERROR）。这是实验性绕过，不是驱动修复。详见 [`extras/3dmark-warp-shim/README.md`](extras/3dmark-warp-shim/README.md) |
| 本机安装状态 | 驱动、运行库与系统级注册均已完成；安装器最后一步自动运行了上述验证 |

> **关键设计说明**：Windows 的显示适配器模型没有“在显示驱动里执行 Vulkan/OpenGL”的 WDDM
> 渲染路径；WARP 只服务 Direct3D。因此这个项目不是一个“把 GPU 搬进内核的驱动”，而是两部分协作：
>
> 1. **CpuGraphics Virtual Display Adapter**：UMDF 2 / IddCx 间接显示驱动，提供虚拟显示器和显示输出，不执行着色器。
> 2. **Mesa CPU 渲染器**：用户态的 Lavapipe（Vulkan）与 LLVMpipe（OpenGL）在 CPU 上完成实际渲染。
>
> 应用把画面画进普通 Win32 窗口，DWM 将桌面合成到虚拟显示器的 IddCx 交换链，驱动立即释放帧。
> 这样 Vulkan/OpenGL 代码无需修改，虚拟显示器也能真正显示这些应用；安装包通过系统 Vulkan ICD 注册、
> OpenGL ICD 绑定和 Mesa 环境变量把这些部件接成一个整体。
> Direct3D、WARP 和 Windows 自带的 `vulkan-1.dll` / `opengl32.dll` 加载器均保持原样。

```text
 Vulkan 应用 ──> vulkan-1.dll ──> vulkan_lvp.dll（Lavapipe，CPU）
                                          │
 OpenGL 应用 ──> opengl32.dll ──> mesadrv.dll（LLVMpipe，CPU）──> Win32 窗口
                                                                      │
                         DWM 合成（VMware SVGA / WARP）<─────────────┘
                                           │
                         IddCx 交换链 ──> CpuGraphicsVirtualDisplay（释放帧）
                                           │
                                  CpuGFX 1080p 虚拟显示器
```

## 禁用 VMware SVGA 3D / 卸载 VMware Tools：Basic Display 单屏 + Mesa

这是本包针对“没有 VMware 显卡驱动，但还要在物理控制台用 CPU 渲染”的正式模式。

**为什么需要它。** `CpuGraphics Virtual Display Adapter` 是 IddCx 间接显示 sink，只接收并
释放 DWM 合成的帧，没有真实显卡那样的物理扫描输出。VMware SVGA 3D 的 WDDM 显示驱动
被禁用、卸载或被 Microsoft Basic Display 接管后，Windows 若仍看到状态正常的 CpuGraphics，
会把它优先选为剩余的唯一活动显示适配器。此时桌面、DWM 甚至 GDI 抓屏都还在，但帧全部
送进虚拟 sink，真实控制台黑屏。所以 Basic Display 模式的第一步是让 CpuGraphics **显示
设备**暂时停用，而不是移除它的软件渲染器。

**模式行为。** 安装包包含 `guard\CpuGraphicsDisplayGuard.exe` 和 Windows 计划任务
`\CpuGraphics\Display Guard`（SYSTEM，AtStartup）：

* Guard 每秒读取 Display 设备类。仅当另一个真实 WDDM 显示适配器正常工作（problem 0，
  服务不是 `BasicDisplay`/`BasicRender`）时，CpuGraphics 虚拟显示器才保持启用；
* 没有可用 WDDM 硬件显示驱动而 CpuGraphics 正常时，Guard 写入 `Parked=1`，只停用
  `Root\CpuGraphicsVirtualDisplay` 这一个 PnP 设备。Windows 随后让
  `Microsoft Basic Display Driver` 成为唯一活动显示适配器，物理屏幕一般工作在 1024×768；
* 在这个 **Basic Display 单屏**上，Direct3D 使用 Microsoft Basic Render Driver / WARP；
  OpenGL 应用由系统 MSOGL → `C:\Windows\System32\mesadrv.dll` 的 LLVMpipe 渲染，Vulkan
  应用由 Lavapipe 渲染。它们把画面画进普通 Win32 窗口，DWM 将这些窗口与 Direct3D/WARP
  窗口合并在同一块 Basic Display 物理屏幕的桌面上。**不需要 CpuGraphics 虚拟屏处于活动
  状态**，也不会出现第二块虚拟显示器；
* Guard 在停用期间仍维护 Mesa 注册：`OpenGLDriverName`/`MSOGL`、`GALLIUM_DRIVER=llvmpipe`、
  Lavapipe 的 Vulkan ICD 值，以及 `System32\mesadrv.dll` 的完整性；VMware Tools 卸载/重装
  或 Windows 更新扰动这些项时会被写回；
* Guard **不会**自动重新启用被用户禁用的 VMware SVGA 3D。用户恢复 VMware 显示驱动后，
  Guard 重新启用 CpuGraphics，写回被重装覆盖的 OpenGL 绑定，并按需重启 VMware 适配器，
  最后恢复普通双屏模式；如果没自动扩展，运行 `DisplaySwitch.exe /extend` 即可；
* `Parked` 状态在 `HKLM\SOFTWARE\CpuGraphics\DisplayGuard`，日志在
  `C:\ProgramData\CpuGraphics\logs\display-guard.log`。用户自己手动禁用 CpuGraphics 时
  （`Parked` 为空）Guard 不会强行启用它。

**实测结果（本机）。**

* 禁用 VMware SVGA 3D 后，`status` 显示
  `Mode: Basic Display single-screen + Mesa CPU renderers ...`，唯一活动适配器是
  `Microsoft Basic Display Driver`；`cpu-gfx.exe verify` 自动选择 `mode=basic-display-mesa`
  并退出 0：OpenGL PASS、Vulkan PASS、`d3d11-warp: PASS`。D3D 探针创建了
  `Microsoft Basic Render Driver` 的 D3D11 WARP 设备（feature level 11.1），清屏并读回
  BGRA=(191,128,64,255)。
* 用 `display.inf` 把 VMware 视频设备临时绑定到 `Microsoft Basic Display Adapter`，
  模拟卸载 VMware Tools 的显示驱动：Guard 同样切入该模式，`verify` 在唯一的
  `Microsoft Basic Display Adapter` 屏幕上再次让 OpenGL/Vulkan/D3D11-WARP 三项全部 PASS。
* 恢复 VMware 驱动后 Guard 自动回到普通模式，两个活动显示与 LLVMpipe 验证通过；从最终
  ZIP 全新卸载并重装也再次通过。

完整验证输出在 [`verification/`](verification/README.md)：根目录是普通虚拟显示模式的
OpenGL/Vulkan JSON、D3D11 WARP 输出和截图；[`verification/basicdisplay-disabled/`](verification/basicdisplay-disabled/)
是禁用 VMware 适配器后的 Basic Display 单屏结果，[`verification/basicdisplay-tools-fallback/`](verification/basicdisplay-tools-fallback/)
是模拟卸载 Tools 显示驱动后的结果。每个目录都有 `mode.txt`、`results.json`、`d3d-warp.txt` 和实际抓屏。

> 本次没有真正卸载 VMware Tools 整个产品；测试的是它造成的显示驱动回退等价状态
> （VMware 视频设备服务变为 `BasicDisplay`），以及 VMware 显示适配器被禁用的状态。
> Direct3D 在 Basic Display 模式下是软件 WARP；要求硬件 GPU 特性/性能的游戏仍不保证。

## 快速开始

要求：Windows 11 x64（build 22000+；实测 26100）、管理员权限。测试机的 Secure Boot 为关闭状态；
驱动包由本地测试证书签名，安装器会把该**公钥证书**加入 `LocalMachine\Root` 和
`LocalMachine\TrustedPublisher`。本机没有开启 testsigning。

1. 解压这个目录，例如解压到 `C:\CpuGraphics-1.0.0`。
2. 双击 [`install.cmd`](install.cmd)，或在管理员 PowerShell 中运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```

   安装器会自己请求管理员权限并等待完成。约 30 秒内完成安装和测试；屏幕可能会因显卡适配器
   重启闪烁一次，这是为了让 Windows 重新读取 OpenGL ICD 绑定。
3. 在 Windows「设置 → 系统 → 显示」里应能看到第二台显示器 **CpuGFX 1080p**。
   如果没有自动扩展桌面，选择“扩展这些显示器”或“检测”。
4. 用下面的命令查看状态和复测：

   ```bat
   C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe status
   C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe verify
   ```

安装器写入的东西（全部记录在 `C:\ProgramData\CpuGraphics\state.json`，卸载时恢复）：

* 驱动包、根枚举设备（硬件 ID `Root\CpuGraphicsVirtualDisplay`）及证书信任；
* 运行库复制到 `C:\ProgramData\CpuGraphics\runtime\x64`，以及供按应用部署的
  `runtime\x86\opengl32.dll`、`runtime\x86\libgallium_wgl.dll`；
* 系统 Vulkan ICD 值 `HKLM\SOFTWARE\Khronos\Vulkan\Drivers\<...>\lvp_icd.x86_64.json = 0`；
* Mesa WGL ICD `C:\Windows\System32\mesadrv.dll`（由 `libgallium_wgl.dll` 复制）及
  `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers\MSOGL`；
* 各显示适配器原来的 `OpenGLDriverName` 改为 `System32\mesadrv.dll`（原值写入状态文件）；
* 系统环境变量 `GALLIUM_DRIVER=llvmpipe`；
* 重启动过 OpenGL 绑定的显示适配器。
* 计划任务 `\CpuGraphics\Display Guard` 与 `C:\ProgramData\CpuGraphics\guard\` 下的常驻保护程序。

> 如果安装器因故没有重启显示适配器，或复测仍显示 VMware 的 OpenGL 驱动，请**重启 Windows**
> 再运行 `cpu-gfx.exe verify`。Windows 会在显示适配器初始化时缓存 OpenGL ICD；本机实测
> 用 `pnputil /restart-device` 重启 VMware SVGA 3D 即可生效，无需整机重启。

## 如何确认驱动在工作

1. **看 Windows 是否出现虚拟屏**：在「设置 → 系统 → 显示」里应看到第二台显示器
   `CpuGFX 1080p`。如果长时间空闲后只剩一块屏幕，运行 `DisplaySwitch.exe /extend`，或在显示
   设置里选择“扩展这些显示器”。`cpu-gfx.exe verify` 在没有检测到第二块活动屏幕时也会自动执行
   这一步。
2. **看状态**：运行 `C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe status`。关键行应类似：

   ```text
   Display adapter: OK  CpuGraphics Virtual Display Adapter  [ROOT\DISPLAY\0000]  driver=1.0.0.0 problem=0
   Virtual monitor: OK  Generic Monitor (CpuGFX 1080p)  [DISPLAY\CPG0C01\...]
   Active desktop displays: 2 (expected 2 with CpuGFX attached)
   WUDFHost running: True
   Display Guard: state=Running; process=True; parked=False
     Hardware display driver in use: usable-peer [...] VMware SVGA 3D service=vm3dmp_loader problem=0 statusOk=True
   Vulkan Lavapipe ICD registered: True
   System32\mesadrv.dll present: True; matches CpuGraphics Mesa: True
   GALLIUM_DRIVER (machine): llvmpipe
   ```

   `Display adapter` 必须是 `OK` 且 `problem=0`；`WUDFHost running: True` 表示虚拟显示驱动宿主进程
   正在运行。
   当 VMware 显示驱动被禁用/卸载时，`Display Guard` 会把 `parked` 显示为 `True` 并切入
   Basic Display 单屏 + Mesa 模式：

   ```text
   Mode        : Basic Display single-screen + Mesa CPU renderers (OpenGL/Vulkan); CpuGraphics display is parked.
   Display adapter: Error (parked by Display Guard)  CpuGraphics Virtual Display Adapter  [...] problem=22
   Active desktop displays: 1 (expected 1 while Display Guard has CpuGFX parked; 2 normally)
   WUDFHost running: False
   Display Guard: state=Running; process=True; parked=True
     No usable WDDM hardware display driver; Basic Display single-screen + Mesa mode.
   ```

   这里 CpuGraphics 只是显示设备被有意停用，Mesa 的 OpenGL/Vulkan 运行时仍在工作。恢复 VMware
   显示驱动后 Guard 会自动还原。重启后若 VMware 驱动仍不可用，Guard 在启动后会自动进入同一
   模式，不需要手动执行 `DisplaySwitch.exe /extend`。
3. **跑自带的真实渲染测试**：`cpu-gfx.exe verify` 会根据 Guard 的 `Parked` 状态自动切换测试
   对象：
   * 普通模式：要求两块活动屏幕，并在 CpuGFX 1080p 上验证 OpenGL/Vulkan；
   * Basic Display 模式：不调用 `/extend`，要求唯一的物理屏幕是 `Microsoft Basic Display
     Driver/Adapter`，在该屏幕上验证 Mesa OpenGL/Vulkan 以及 Direct3D 11 WARP。

   输出中会有 `Mode: virtual-display` 或 `Mode: basic-display-mesa`，退出码 0 表示相应模式的
   OpenGL、Vulkan 和 Direct3D 11 WARP 三项全部 PASS。例如 Basic Display 模式：

   ```text
   CpuGraphics verification summary (Basic Display single-screen + Mesa):
     opengl: PASS (llvmpipe (LLVM 23.1.7, 256 bits))
     vulkan: PASS (llvmpipe (LLVM 23.1.7, 256 bits))
     Mode: basic-display-mesa
     d3d11-warp: PASS (Direct3D 11 WARP software device + clear/readback)
   ```
4. **用第三方程序交叉验证**：本机用 Geeks3D **FurMark 2.11.0.4** 的 OpenGL 与 Vulkan demo
   在虚拟显示器上实际渲染了毛皮圆环压力场景：

   | FurMark demo | API / 渲染器 | 分辨率 / 时长 | 实际帧数 | 进程 CPU 时间 |
   | --- | --- | --- | --- | --- |
   | `furmark-gl` | OpenGL 4.6 / llvmpipe (LLVM 23.1.7) | 960×540 / 24.44 s | 8 帧（约 3.3 s/帧） | 119.5 s，约 4 核平均 |
   | `furmark-vk` | Vulkan 1.4.363 / llvmpipe (LLVM 23.1.7) | 960×540 / 24.59 s | 7 帧（约 3.8–4.3 s/帧） | 118.6 s，约 4.06 核平均 |

两次运行的标题栏和 FurMark 内嵌面板均显示 `llvmpipe (LLVM 23.1.7, 256 bits)`；截图、日志、
逐像素验证和可重复运行的抓屏脚本位于 [`extras/furmark/`](extras/furmark/README.md)。
FurMark 是重型 CPU 3D 场景，这里约 0.25–0.3 FPS 属于正常软件渲染结果；关键是它在
CpuGFX 1080p 虚拟显示器上确实完成了多帧渲染并被桌面合成显示出来。

## Human Fall Flat（人类一败涂地）兼容修复

本机在无 VMware Tools、无 VMware SVGA 3D 驱动（Microsoft Basic Display Adapter，
service=`BasicDisplay`）的状态下验证：Human Fall Flat 是 32 位 Unity 2017.4.13f1，
默认 Direct3D 11 走 Microsoft Basic Render Driver/WARP，32 位 LAA 进程的私有内存
涨到约 4.02 GB 后，`CreateTexture2D` 大量返回 `0x887A0005`/`0x8007000E`，最后 FMOD
OOM 并以 `0xC0000005` 退出。CpuGraphics 是显示 sink，不提供 Direct3D 渲染，因此安装它
本身不能修复这条 D3D11/WARP 路径。

新增的 `cpu-gfx.exe human-fall-flat` 用 **Unity OpenGL Core + 32 位 Mesa LLVMpipe**
绕过该问题：

* 把 Display Guard 设为 `cpugraphics` 策略：没有 WDDM 硬件驱动时也保持 CpuGraphics 启用；
  同时把 **Microsoft Basic Display 设为物理主屏、CpuGraphics 保持扩展启用**。CpuGraphics 是
  没有物理扫描输出的虚拟显示器；它若是主屏，控制台用户会看不到桌面/游戏窗口（表现得像
  “游戏运行了但最小化、无法置前”）；
* 按 PE 头识别 `Human.exe` 是 x86，把包内 `runtime\x86` 的 `opengl32.dll` 与
  `libgallium_wgl.dll`（Mesa 26.3.2 x86）部署到游戏目录（app-local，不改游戏 EXE，也不改
  WOW64 系统注册）；
* 将桌面 `.url` 链接替换为同名 `.lnk`（原 `.url` 备份在 `ProgramData`），目标为可编辑的
  文本批处理 `C:\ProgramData\CpuGraphics\HumanFallFlat.bat`。`.bat` 顶部集中了可修改的
  `STEAM_EXE`、`STEAM_APP_ID`、`GAME_OPTIONS` 等变量；它通过 Steam 以
  `-applaunch 477160 -force-glcore -screen-width 960 -screen-height 600 -screen-fullscreen 0`
  启动，并调用同目录的文本 PowerShell 辅助脚本 `HumanFallFlatWindow.ps1`：在 Unity 窗口
  出现时恢复最小化状态、把窗口移到 Basic Display 工作区居中并置前；若已有 Human 窗口则
  直接把该窗口迁回可见屏并置前，不重复启动。两个启动相关文件都是纯文本，不需要编译；
  `human-fall-flat` 会给它们添加 `BUILTIN\Users:(M)` 修改权限，方便普通用户直接编辑保存。

实测结果：日志确认 `Renderer: llvmpipe (LLVM 23.1.7, 256 bits)`、`Version: 4.6 (Core
Profile) Mesa 26.3.2`，依次到达主菜单并加载 **River** 关卡，进程持续响应。最初也验证了
CpuGraphics 主屏时可在其虚拟显示器上渲染（[CpuGraphics 主菜单](extras/human-fall-flat/results/menu-on-cpugraphics.png)）；
但因为物理控制台看不到虚拟主屏，最终拓扑改为 Basic Display 主屏、CpuGraphics 扩展启用。
从桌面 `.lnk` 冷启动后，游戏以居中的前景 962×627 窗口出现在 Basic Display 上，按空格从标题
画面进入主菜单。详见
[`extras/human-fall-flat/README.md`](extras/human-fall-flat/README.md)、
[可见主菜单截图](extras/human-fall-flat/results/visible-window-mainmenu-on-basicdisplay.png)、
[可见 River 关卡截图](extras/human-fall-flat/results/gameplay-river-visible-on-basicdisplay.png)。

这是 **OpenGL/LLVMpipe 路线**，不是修好了 Direct3D/WARP；仍是 CPU 软件渲染，32 位进程
私有内存约 3.68 GB，接近 4 GB 地址空间上限。只在这一个游戏 build 和 River 关卡验证。
原版 32 位 D3D11 修复前不可用，强制 Vulkan 也会因游戏 build 未包含 Vulkan shader 失败。

## 3DMark Time Spy 1.2（WARP 实验）

安装的 3DMark 为 v2.32.8919 s64，Time Spy DLC 为 v1.2。原始 UI 的 Time Spy 页显示
“您无法运行此测试。要运行该测试，您需要使用兼容 DirectX 12 的 GPU”，且“渲染设备”为空。
这与用户判断一致，但 **不是修改 CpuGraphics 的 IddCx 驱动能修复的**：CpuGraphics 不在
DXGI 适配器枚举中；3DMark 自己的 `dxinfo.exe` 把唯一能创建 D3D12 的
`Microsoft Basic Render Driver`（WARP，实测 D3D12 Feature Level 12.1）报成 DxFeatureLevel
11.0，而且 `choros.jar` 的 `DxInfo.getGpuWithMaxMemory` 等代码明确按
`"microsoft basic render driver"` 名称过滤掉 WARP。真正要让它变成 DXGI 硬件 GPU，需要新写
WDDM 渲染驱动 + D3D12 UMD，不是 INF/IddCx 可以做到的。

**桌面启动器（最终，2026-12-22 18:29 实测）：** 桌面原来的 `3DMark.url` 已换成
`3DMark.lnk`，指向可编辑文本 `C:\ProgramData\CpuGraphics\3DMark.bat`（原 `.url` 备份在
`C:\ProgramData\CpuGraphics\backups\shortcuts\3DMark.url`）。`.bat` 顶部可改 `STEAM_EXE`、
`STEAM_APP_ID=223850` 等。同目录的纯文本 `3DMarkWindow.ps1` 调用 Steam 启动，等主窗口出现、
恢复并置前；**新启动时还会自动走完 3DMark 固定界面的 `基准测试 → Time Spy → 自定义基准测试设置`，
把“启用窗口模式”切到“是”，停在“运行自定义”页面。** 用户只需点击橙色的 **运行自定义**。
随后该脚本在后台监听 `3DMarkTimeSpy.exe` 的工作负载窗口：每当 GT1/GT2/CPU Test 的窗口出现，
就把已经是窗口模式的窗口从 CpuGraphics 虚拟屏坐标 `1024,0,3600,1100` **只移动不缩放**到
`0,-30,2576,1070`，让客户区覆盖可见的 1024×768 Basic Display 并保持前台。标题栏移出屏幕上沿，
底部少量被任务栏挡住，但真正的 Time Spy 场景清晰可见；不要手动改变窗口大小。

**实测（自动配置版）：** 18:29:37 点击 `运行自定义`；18:29:59 launcher 日志记录 GT1 窗口
`1024,0,3600,1100 -> 0,-30,2576,1070 fg=True`，18:30:23 的物理屏截图显示的是**真实 Time Spy
Graphics Test 1 博物馆场景**（不是加载画面）；18:32:35 又自动捕获并移动 GT2 窗口，18:33:12
截图显示的是**真实 Graphics Test 2 教堂场景**，不再是黑屏。证据：
[GT1 场景](extras/3dmark-warp-shim/results/windowed-gt1-on-basicdisplay.png)、
[GT2 场景](extras/3dmark-warp-shim/results/windowed-gt2-on-basicdisplay.png)、
[自动配置与移动日志](extras/3dmark-warp-shim/results/windowed-launcher-verification.txt)。
本次只验证到两个 Graphics Test 的实际画面与自动移动，之后停止了测试，未等待 CPU Test 或最终分数。

**重装后的显示适配器与游戏恢复（2026-12-22 19:50–19:56 修复）：** 旧式“卸载→从 ZIP 重装”
会把 Display Guard 状态（含 `Mode=cpugraphics`）和按应用部署的 Mesa 删除，桌面链接也还原为
原 `.url`。新装默认策略是 `basicdisplay`，所以 Guard 会自动反复禁用 CpuGraphics 适配器
（设备管理器显示“已禁用”，手动启用后又会被 park）；这会让 3DMark 和 Human Fall Flat 都无法
正常使用。现在 `install.ps1` 在安装验证后会检测 Steam 的 appmanifest：有 Human Fall Flat 就自动
执行 `cpu-gfx.exe human-fall-flat`；有 3DMark 就自动执行新的 `3DMarkSetup.ps1`（等价于
`cpu-gfx.exe 3dmark`）。两者都会设置 `cpugraphics` 策略和 Basic Display 主屏/CpuGraphics 扩展
启用；前者重新部署 32 位 Mesa，后者应用新版**单渲染设备** WARP shim 并恢复桌面启动链接。
手动修复命令：

```powershell
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe human-fall-flat
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe 3dmark
# 仅排障时撤销 WARP shim，恢复原始 3DMark adapter helper：
# C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe 3dmark restore
```

已在本机重装后实测：执行恢复后 `CpuGraphics Virtual Display Adapter` 为 **OK / problem=0**，
`CpuGraphicsDisplayGuard` 为 `parked=False`，桌面有2个活动显示器（Basic Display 主屏 + CpuGraphics
扩展）；桌面 `人类一败涂地  Human Fall Flat.lnk` 冷启动进入标题画面并到达主菜单。

**2026-12-23 最终修复：从“三条重复”变成“一条真正可用的渲染设备”，并保留重装后自动恢复。**
上一版先自动应用了把三条 WARP 都改名的 shim，所以重装后 3DMark 列出三条
`CpuGraphics Virtual GPU (WARP)`；随后改成默认完全不打 shim 又导致重装后 Time Spy
“检测不出来任何渲染设备”。现在 shim 的 `dxinfo.exe` **只保留原 `Flags=2`、WDDM 3.2 且挂在
CpuGraphics 显示器上的那条 WARP**（另外两条直接不输出），并把它的 description 改为
`CpuGraphics Virtual GPU (WARP)`、FL 改为 12.1、Flags 改为 0；`adapter_info.exe` / `DXR_info.exe`
也只保留该非主屏、带 CpuGraphics 显示器对象的条目。2026-12-23 22:12 实测：

* 3DMark Time Spy“渲染设备”下拉框只有 **1 条** `CpuGraphics Virtual GPU (WARP)`（不是3条），
  显示器为 CpuGraphics 的 `\\.\DISPLAY9`；`dxinfo` 只有 1 个 adapter block。
* 启动器自动把“启用窗口模式”设为“是”；点“运行自定义”后，22:12:24 窗口从
  `1024,0,3600,1100` 移动到 `0,-30,2576,1070` 且 `fg=True`；该次 workload 的
  `dxgi_adapter_luid=45716`（本机本次的真实值，重装后可变，不能用硬编码 LUID），
  `is_windowed=True`。22:12:46 物理屏抓图显示真实 Graphics Test 1 博物馆场景
  （[单设备 GT1 抓图](extras/3dmark-warp-shim/results/single-device-gt1-visible.png)；
  [只列一条渲染设备的下拉框](extras/3dmark-warp-shim/results/single-device-render-dropdown.png)；
  [验证记录](extras/3dmark-warp-shim/results/single-device-shim-verification.txt)）。
  仍是非官方、无有效分数的实验。
* `install.ps1` / `cpu-gfx.exe 3dmark` **默认重新应用这个单渲染设备 shim**，因此重装后
  Time Spy 能检测到恰好一个渲染设备。`cpu-gfx.exe 3dmark restore`（或卸载）恢复原始
  `Microsoft Basic Render Driver` helpers；此时 3DMark 如实提示需要兼容DX12的GPU且无渲染设备。
  `3DMarkWindow.ps1` 仅在 shim 已应用时自动进入 Time Spy 自定义窗口模式。

**为什么必须用 3DMark 内置窗口模式：** 新 shim 只暴露 CpuGraphics 显示器所连接的 WARP
适配器（原 dxinfo 的 `Flags=2`、WDDM 3.2），它能真正渲染 Time Spy；把主屏 Basic Display 的
WARP（WDDM 1.3）单独暴露时，UI 可运行但实际画面在加载后变黑/窗口消失，已弃用。也曾把默认的
全屏 workload 直接移动到物理屏；3DMark 会判为窗口化/窗口状态改变并作废结果。现在的做法是
在 3DMark 自己的自定义设置中显式启用窗口模式（让 3DMark 允许窗口化），由 launcher 在窗口
出现时只移动、不改变大小；实测连续两个图形测试都能在物理屏看到真实渲染画面。

本次增加了一个**可逆的本机实验 shim**（`extras/3dmark-warp-shim/`）：备份并替换 3DMark
自己的三个适配器信息工具 `dxinfo.exe`、`adapter_info.exe`、`DXR_info.exe`，把 WARP 的描述
改成 `CpuGraphics Virtual GPU (WARP)`、把 dxinfo 的 feature level 改成 12.1。
应用 shim 后 UI 警告消失、“运行”按钮可用，点击后 Time Spy **完整执行了 Graphics Test 1、
Graphics Test 2、CPU Test 三个 workload**（15:22:40–15:36:56，共 14 分 16 秒）；CpuGraphics
屏幕上可见到 real Time Spy 场景逐帧渲染（约 0.6–0.8 FPS）。实测证据：
[启用 shim 后可运行](extras/3dmark-warp-shim/results/after-shim-runnable.png)、
[运行中的 Time Spy 画面](extras/3dmark-warp-shim/results/after-shim-timespy-running.png)、
[结果页](extras/3dmark-warp-shim/results/after-shim-result-zero.png)。

**但结果不是有效跑分**：结果页 Time Spy (v1.2) 总分/显卡/CPU 均为 **0**，日志
`CPU and/or GPU was not identified`；CPU Test 结束状态还因前台焦点丢失（转给
explorer.exe）为 ERROR。显卡分数为 0 来自 GPU 名称不在 3DMark 数据库；这是应用层伪造
描述、只能证明 WARP 能启动并执行 Time Spy，不是真实硬件基准，也不能用于官方排名。
此 shim 修改的是 3DMark 的第三方文件（原文件备份为 `*.real.exe`），Steam 验证或更新会
恢复原文件；可用随附 `restore-shim.ps1` / `apply-shim.ps1` 切换，具体分析与原始数据见
[`extras/3dmark-warp-shim/README.md`](extras/3dmark-warp-shim/README.md)。
新增独立诊断工具 `CpuGraphicsD3D12Probe.exe`（源码 `source/tests/src/D3D12CapabilityProbe.cpp`）
会枚举 DXGI 并实测 D3D12 WARP 的 Feature Level 12.1。
应用 shim 并跑完 Time Spy 后，按桌面 `HumanFallFlat.bat` 快捷方式重新启动 Human Fall Flat，
仍以 `OpenGL Core / llvmpipe` 在可见前台进入标题画面与主菜单（进程响应正常，见
[回归主菜单](extras/human-fall-flat/results/retest-after-3dmark-mainmenu.png)）。

## 日常使用

管理入口是 `C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe`（也会被安装到安装目录中）：

| 命令 | 作用 |
| --- | --- |
| `cpu-gfx.exe status` | 显示设备、当前模式（虚拟显示或 Basic Display 单屏 + Mesa）、注册状态和上次验证结果 |
| `cpu-gfx.exe verify` | 按当前模式运行 OpenGL、Vulkan 与 Direct3D 11 WARP 校验；结果保存在 `C:\ProgramData\CpuGraphics\verification\`（含 `mode.txt` 和 `d3d-warp.txt`） |
| `cpu-gfx.exe run <exe> [参数...]` | 启动应用，并把 `GALLIUM_DRIVER=llvmpipe`、`VK_DRIVER_FILES`（只加载 Lavapipe）传给该进程 |
| `cpu-gfx.exe deploy <exe>` | 把 Mesa 的 `opengl32.dll` 和 `libgallium_wgl.dll` 放到该应用可执行文件旁，保证该应用立即使用 LLVMpipe（即使系统 ICD 还没重新加载） |
| `cpu-gfx.exe remove <exe>` | 撤销上一条 `deploy`，并恢复被覆盖前的 DLL |
| `cpu-gfx.exe mode [basicdisplay\|cpugraphics]` | 查看/切换 Display Guard 策略；`cpugraphics` 会在无 VMware WDDM 驱动时也保持 CpuGraphics 启用 |
| `cpu-gfx.exe human-fall-flat` | 自动应用 Human Fall Flat 修复：设置 `cpugraphics` 策略、Basic Display 主屏/CpuGraphics 扩展启用、部署 32 位 Mesa、更新桌面启动器 |
| `cpu-gfx.exe 3dmark` | 应用 3DMark 设置：`cpugraphics` 策略、Basic Display 主屏/CpuGraphics 扩展、新版单渲染设备 WARP shim（Time Spy 只列 1 条 CpuGraphics Virtual GPU (WARP)）、恢复 `3DMark.lnk`；重装后自动调用 |
| `cpu-gfx.exe 3dmark restore` | 仅撤销 WARP shim，恢复原始 3DMark adapter helper（无渲染设备、Time Spy 显示不兼容）；`3dmark shim` 仍作为默认启用的别名 |
| `cpu-gfx.exe uninstall` | 完整卸载并恢复系统设置 |

安装完成后，**本机 x64 应用的系统级 OpenGL 默认就是 LLVMpipe**，Vulkan 加载器枚举到的也是
Lavapipe。正常启动应用即可，无需逐应用设置。也可以手动设置环境变量：

```powershell
$env:GALLIUM_DRIVER = 'llvmpipe'
$env:VK_DRIVER_FILES = 'C:\ProgramData\CpuGraphics\runtime\x64\lvp_icd.x86_64.json'
# 旧软件也认这个兼容变量：
$env:VK_ICD_FILENAMES = $env:VK_DRIVER_FILES
```

如果机器后来又装了带 Vulkan ICD 的硬件驱动，Vulkan 会同时枚举出 Lavapipe 和硬件设备；
`cpu-gfx.exe run` 会通过 `VK_DRIVER_FILES` 强制只用 Lavapipe。
`deploy` 仅改变指定目录的 OpenGL DLL 搜索优先级，不改系统文件。

运行库除桌面 OpenGL/Vulkan 外，还附带了 Mesa 的 `libEGL.dll`、`libGLESv2.dll`、
`libGLESv1_CM.dll`，但这些 EGL/GLES 文件没有做系统级注册，也没有作为本次验收项。

## 验证

`verify` 运行 [`CpuGraphicsProbe.exe`](bin/CpuGraphicsProbe.exe) 和
[`CpuGraphicsD3DProbe.exe`](bin/CpuGraphicsD3DProbe.exe)（源码在 `source/tests`），
它们做的是实际的图形工作而不是查询版本号：

1. 用系统 `opengl32.dll` 创建 WGL 上下文（本机验证时是系统 ICD → Mesa），编译并链接着色器；
   渲染 256×256 离屏 FBO，读回并检查两个不同色块的 RGB，再画到真实窗口的默认帧缓冲，交换缓冲区。
2. 用系统 `vulkan-1.dll` 枚举物理设备，验证只有 CPU 类型的 LLVMpipe；创建 Vulkan 1.1 实例/设备、
   `VK_KHR_win32_surface`、交换链、渲染通道、图形管线和 SPIR-V 着色器，离屏渲染并读回校验，
   随后把 2 帧通过 `vkQueuePresentKHR` 呈现到真实窗口。
3. 普通模式下两个后端都把 640×480 窗口定位到 CpuGraphics 虚拟显示器上；Basic Display 模式下
   把窗口定位到唯一的 Basic Display 物理屏幕上。等待 DWM 合成后用 GDI 抓取屏幕上的客户区，
   保存 PPM。校验结果、JSON 和截图在 `verification/` 目录。
4. `CpuGraphicsD3DProbe.exe` 创建 Direct3D 11 WARP 设备（`Microsoft Basic Render Driver`），
   清空一个 `B8G8R8A8_UNORM` 渲染目标并读回检查 BGRA 像素；同时报告 `D3D_DRIVER_TYPE_HARDWARE`
   请求是否可用及实际使用的适配器。Basic Display 单屏时 WARP 路径必须 PASS。

本机最终结果摘要（完整 JSON 见 [`verification/results.json`](verification/results.json)）：

* OpenGL：7 项检查全部通过；`llvmpipe (LLVM 23.1.7, 256 bits)`，Mesa 26.3.2，OpenGL 4.6 Compatibility；
* Vulkan：11 项检查全部通过；唯一 CPU 物理设备，API 1.4.363，`B8G8R8A8_UNORM`，FIFO，
  2 张交换链图像；离屏与交换链读回颜色正确；桌面抓屏与窗口渲染逐像素一致；
* 系统验证：Vulkan 注册后无需环境变量即可发现 Lavapipe；OpenGL 用系统 `opengl32.dll` 加载
  `mesadrv.dll` 并报告 LLVMpipe；窗口确实落在 CpuGFX 1080p 虚拟显示器上（1920×1080，坐标 1482,0）。
* Basic Display 单屏 + Mesa：禁用 VMware 显示适配器以及用 `display.inf` 模拟卸载 Tools
  显示驱动后，活动屏幕只有一个 `Microsoft Basic Display Driver/Adapter`（1024×768）；
  `verify` 输出 `mode=basic-display-mesa`、OpenGL PASS、Vulkan PASS、`d3d11-warp: PASS`。
  在 WARP 设备（feature level 11.1）上清屏读回 `BGRA=(191,128,64,255)`。

除自带探针外，最终还在同一台虚拟显示器上成功运行了 FurMark 2.11.0.4 的 OpenGL 与 Vulkan
毛皮渲染 demo（详见 [`extras/furmark/README.md`](extras/furmark/README.md) 和其中的 PNG 抓屏）。

`verification/opengl_desktop_capture.png` 和 `verification/vulkan_desktop_capture.png` 是上述
DWM 合成后从虚拟显示器区域抓下来的画面（640×480，内容是着色器生成的 32 像素棋盘格）。

驱动还向 Windows 报告以下虚拟面板模式（首选 1920×1080）：1600×900@60、1366×768@60、
1280×720@60、1024×768@60。驱动本身不执行图形渲染，只接收并释放合成器帧，因此这些模式不消耗
额外 GPU 着色能力。

## 卸载

```bat
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe uninstall
```

或在解压目录（管理员 PowerShell）运行 `powershell -ExecutionPolicy Bypass -File .\uninstall.ps1`。
卸载器会：

* 移除 CpuGraphics 根枚举显示设备和驱动包；
* 恢复每个显示适配器原来的 `OpenGLDriverName`、原来的 `MSOGL` 键、原 Vulkan ICD 值和原
  `GALLIUM_DRIVER` 值；恢复备份的 `mesadrv.dll`，若没有备份且文件确实是本包复制的则删除；
* 移除由安装器加入的测试证书信任（`-RemoveSigningCert` 可另外删除当前用户存储里的测试私钥）；
* 还原用 `cpu-gfx.exe deploy` / `human-fall-flat` 做过的按应用 DLL 部署，以及被替换的
  Human Fall Flat 桌面链接（恢复原 `.url`）；
* **恢复被 3DMark WARP shim 替换的三个 helper**：从 `*.real.exe` 放回 `dxinfo.exe`、
  `adapter_info.exe`、`DXR_info.exe` 并删除备份（若 3DMark 正在运行会先关闭它）。这样卸载后
  3DMark 不会再显示“CpuGraphics Virtual GPU (WARP)”，而是恢复原来的 Microsoft Basic Render
  Driver 条目/警告。这一步也支持从新版 ZIP 再次运行卸载器来修复已经先用旧卸载器删掉
  ProgramData 的情况；
* 先停止并删除 `\CpuGraphics\Display Guard` 计划任务与 Guard 状态注册表项，再移除设备和文件；
* 删除 `C:\ProgramData\CpuGraphics`。

卸载后系统 OpenGL 会回到原来的 VMware SVGA3D ICD（若未重启适配器，卸载器会提示重启）。
本机的卸载→重装流程已实际执行验证，包括证书信任和注册表原值的恢复。

## 已知限制与注意事项

* **这是 CPU 软件渲染**。OpenGL/Vulkan 用 LLVMpipe/Lavapipe；Basic Display 单屏模式里的
  Direct3D 用 Microsoft Basic Render Driver/WARP（本次实测 D3D11 WARP 设备、清屏和读回成功）。
  性能取决于 CPU 核心数/频率和场景复杂度，不适合高帧率 3D 游戏。
* 虚拟显示适配器不是 WDDM 3D 引擎，`dxdiag` 中它不会变成 Direct3D 渲染 GPU；Direct3D 仍由
  原有显示适配器或 WARP 完成。它不会加速或接管 CUDA/OpenCL。Basic Display 模式并不提供
  硬件 Direct3D：要求特定 GPU/厂商扩展、反作弊或高帧率的游戏仍可能无法运行；
  **Direct3D 9/12 在本模式下没有单独验证**（新探针只验证 Direct3D 11 WARP）。
* **系统级切换仅 x64**。系统级 `OpenGLDriverName`/Mesa WGL 和 Vulkan 仍只切换 64 位。
  本版为 32 位应用新增按应用部署的 `runtime\x86`（当前用于 Human Fall Flat）；它不修改
  WOW64 系统级 OpenGL/Vulkan 注册，其他 32 位应用需要自行 `deploy` 并选择相应渲染路线。
* 系统级 OpenGL 切换会覆盖所有 x64 显示适配器原有的 64 位 OpenGL ICD 选择。若你希望保留硬件
  OpenGL，请不要安装系统级绑定，只使用 `deploy <exe>` 按应用部署；卸载后可完全恢复原选择。
* 这是测试签名的本地构建。证书 `CN=CpuGraphics Local Test Signing` 的 SHA-1 指纹为
  `09D0F879DC85A6D83C32C6AE9C9FE7E3601456C6`，私钥在制作机的当前用户证书存储中。不要把该
  测试证书作为可信根部署到你不控制的机器；面向其他机器分发时请使用自己的代码签名证书或 WHQL 签名。
* 显卡驱动、VMware Tools 或 Windows 功能更新可能重写显示适配器类键里的 OpenGL ICD 绑定。
  Display Guard 在 VMware 显示驱动恢复时会自动写回绑定并重启该适配器；本次实测恢复后
  `verify` 仍是 LLVMpipe。若更新后 Guard 未在运行，或 `verify` 仍显示 VMware ICD，先重启
  Windows（或重启 VMware SVGA 3D 适配器），再运行 `cpu-gfx.exe verify`。
* **Display Guard 是用户态 SYSTEM 计划任务，不是 WDDM 扫描输出驱动。** 如果任务计划程序被禁用、
  该任务被删除或无法启动，系统又会回到旧的“虚拟屏被优先选中”风险。`cpu-gfx.exe status`
  会报告 Guard 是否在运行。没有真实显示适配器的纯无头环境也不适用此保护逻辑：Guard 会选择
  让基本显示可见，而不是把 CpuGraphics 当作唯一显示。
* 仅验证了本机 Windows 11 Enterprise LTSC 26100、VMware SVGA 3D 虚拟机。其他 Windows 11
  构建/显卡/多显示器布局没有做兼容性矩阵测试；少数应用可能硬编码加载硬件 ICD、优先选择硬件
  Vulkan 设备，或使用自带的 ANGLE/OpenGL 实现，这类应用需要额外配置或不在本方案覆盖范围内。
* 安装器会修改系统级注册表、系统环境、`System32` 下的 Mesa ICD 和受信任证书存储；所有原始值
  都备份在 `C:\ProgramData\CpuGraphics\state.json`，请先阅读脚本再运行。

## 文件、源码与复现

```text
install.cmd / install.ps1        一键安装（会自提权）
uninstall.cmd / uninstall.ps1    卸载并恢复
cpu-gfx.ps1, common.ps1          cpu-gfx 命令实现和公共函数
topology.ps1                      Basic Display 主屏 + CpuGraphics 扩展启用的拓扑函数
bin/CpuGraphicsProbe.exe          OpenGL + Vulkan 验证程序
bin/CpuGraphicsD3DProbe.exe       Basic Display 模式的 Direct3D 11 WARP 验证程序
bin/cpu-gfx.exe                  已安装后的管理入口（编译的控制台启动器）
HumanFallFlat.bat                 Human Fall Flat 可编辑启动器（顶部为 Steam 路径/参数）
HumanFallFlatWindow.ps1           窗口恢复/居中/置前的纯文本辅助脚本（由 .bat 调用）
3DMark.bat                        3DMark 可编辑启动器（Steam AppID 223850）
3DMarkWindow.ps1                  3DMark 主窗口置前、自动开启 Time Spy 自定义窗口模式并移动/聚焦工作负载窗口的纯文本辅助脚本
3DMarkSetup.ps1                   重装后恢复 3DMark 的 cpugraphics 策略/可见拓扑/单渲染设备 WARP shim/桌面链接（cpu-gfx.exe 3dmark；restore 可撤销 shim）
CpuGraphicsD3D12Probe.exe         DXGI/D3D12 WARP 能力诊断程序（可选）
driver/                          已签名驱动包（INF、DLL、CAT、CER）
guard/CpuGraphicsDisplayGuard.exe  Display Guard（.NET Framework x64 控制台程序，由 SYSTEM 计划任务运行）
guard/README.md                  Guard 状态机、实测结果与应急入口
runtime/x64/                     Mesa 26.3.2 运行库
runtime/x86/                     32 位 Mesa LLVMpipe OpenGL（仅供按应用部署）
tools/devcon.exe                 WDK 自带设备安装工具
source/                          C 源代码、驱动/测试构建脚本、EDID 生成器、安装脚本源码
source/BUILDING.md               从源码重新构建的步骤
source/vendor-manifest.json      第三方版本、下载地址与 SHA-256
licenses/, THIRD_PARTY_NOTICES.md 第三方许可与声明
verification/                    最终验证：results.json、mode.txt、d3d-warp.txt、截图（PPM + PNG）
extras/furmark/                  FurMark 实测抓屏、日志和复跑脚本
extras/human-fall-flat/          Human Fall Flat 问题分析、32 位 Mesa 修复和 Menu/River 实测截图
extras/3dmark-warp-shim/          3DMark Time Spy 的 WARP 适配器描述 shim、应用/恢复脚本与实测记录
checksums.sha256                 分发包内所有文件的 SHA-256
```

可直接参考的入口：

* 驱动源码：[`source/driver/src/Driver.cpp`](source/driver/src/Driver.cpp)、[`Driver.h`](source/driver/src/Driver.h)、[`CpuGraphicsEdid.h`](source/driver/src/CpuGraphicsEdid.h)
* 验证程序源码：[`source/tests/src/VulkanProbe.cpp`](source/tests/src/VulkanProbe.cpp)、[`OpenGLProbe.cpp`](source/tests/src/OpenGLProbe.cpp)、[`ProbeCommon.cpp`](source/tests/src/ProbeCommon.cpp)
* D3D11 WARP 探针源码：[`source/tests/src/D3DWarpProbe.cpp`](source/tests/src/D3DWarpProbe.cpp)
* 构建说明：[`source/BUILDING.md`](source/BUILDING.md)
* Display Guard 源码：[`source/guard/CpuGraphicsGuard.cs`](source/guard/CpuGraphicsGuard.cs)；说明：[`guard/README.md`](guard/README.md)

构建时使用的关键版本：Mesa 26.3.2（pal1000 MSVC 发布包）、MSVC 14.44.35207
（cl 19.44.35230）、Windows SDK C++ 10.0.26100.9457、WDK 10.0.26100.6584、
glslang 16.7.0、Vulkan-Headers 1.4.370。驱动用直接 `cl/link` 方式构建：
WdfDriverStubUm.lib + IddCxStub.lib 提供 UMDF/IddCx 入口，CRT 静态链接；
资源版本和 INF 由 `rc.exe`、`stampinf.exe`、`signtool.exe`、`Inf2Cat.exe` 处理。

## 参考项目

* Microsoft IddSampleDriver（间接显示驱动基础）：<https://github.com/microsoft/Windows-driver-samples/tree/main/video/IndirectDisplay>
* Mesa / LLVMpipe：<https://docs.mesa3d.org/drivers/llvmpipe.html>
* Mesa Lavapipe / Vulkan：<https://docs.mesa3d.org/drivers/vulkan.html>
* Mesa Windows 构建（pal1000/mesa-dist-win）：<https://github.com/pal1000/mesa-dist-win>
* Microsoft「Loading an OpenGL Installable Client Driver」：<https://learn.microsoft.com/windows-hardware/drivers/display/loading-an-opengl-installable-client-driver>
* Google SwiftShader（评估参考，未采用）：<https://github.com/google/swiftshader>
* ge9/IddSampleDriver（虚拟 1080p EDID 参考）：<https://github.com/ge9/IddSampleDriver>

本项目自己的新增代码与脚本采用 MIT 许可（见 [`LICENSE`](LICENSE)）；驱动作为 Microsoft
IddSampleDriver 的衍生作品按 MS-PL 发布；Mesa 等第三方组件的许可见
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
