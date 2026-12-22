# CpuGraphics Display Guard：Basic Display 与 CpuGraphics 策略

## 这个模式解决什么问题

`CpuGraphics Virtual Display Adapter` 是 **IddCx 间接显示接收端**，只接收并释放 DWM 合成的
帧，没有物理扫描输出。若 VMware SVGA 3D 的 WDDM 驱动被禁用、卸载，或其视频设备改由
Microsoft Basic Display 接管，Windows 会把仍然正常的 CpuGraphics 选成唯一活动显示适配器。
这时桌面和 GDI 抓屏都还在，但物理控制台没有扫描输出，会黑屏。

本包正式支持的 **Basic Display 单屏 + Mesa** 模式是：

* **唯一活动显示适配器**：`Microsoft Basic Display Driver` / `Microsoft Basic Display Adapter`
  （本机实测 1024×768，physical 输出）；CpuGraphics 虚拟显示器被 Display Guard 暂时停用，
  桌面只有这一块屏幕，不是扩展屏，也不是无头虚拟屏；
* **Direct3D**：Microsoft Basic Render Driver / WARP 软件渲染（D3D11 探针实测通过）；
* **OpenGL**：系统 `opengl32.dll` → `C:\Windows\System32\mesadrv.dll` → Mesa LLVMpipe（CPU）；
* **Vulkan**：系统 Vulkan loader → Lavapipe ICD（CPU）；
* OpenGL/Vulkan 渲染到普通 Win32 窗口，DWM 把 WARP 的 Direct3D 窗口和 Mesa 窗口合并在同一块
  Basic Display 物理屏上。**不需要启用 CpuGraphics 虚拟显示器**；显示设备停用不会删除或停用
  Mesa 软件渲染器。

这适用于没有 VMware Tools 显示驱动或没有实体 GPU 驱动的可见控制台。Direct3D 是软件 WARP，
不是硬件 GPU 加速；只有 Direct3D 11 WARP 路径经过本包探针验证，要求硬件 D3D 特性/性能的
游戏仍不保证兼容。

## 两种策略

Guard 的策略保存在 `HKLM\SOFTWARE\CpuGraphics\DisplayGuard\Mode`，可用下列命令查看/切换：

```bat
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe mode
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe mode basicdisplay
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe mode cpugraphics
```

| 策略值 | 没有 VMware WDDM 驱动时 | 用途 |
| --- | --- | --- |
| `basicdisplay`（默认） | 写 `Parked=1` 并停用 CpuGraphics 虚拟显示设备，让 Microsoft Basic Display Driver 成为唯一物理屏 | Basic Display 单屏 + Mesa；物理控制台可见 |
| `cpugraphics` | **不停用** CpuGraphics；若之前被旧策略停用则自动重新启用并清除 `Parked` | 没有 VMware Tools/SVGA 3D 驱动时仍保持/启用 CpuGraphics 虚拟显示，例如 Human Fall Flat 的 32 位 Mesa/OpenGL 修复 |

`cpugraphics` 只是“允许 CpuGraphics 在没有 WDDM 硬件驱动时保持启用”，不是硬件 GPU 驱动，
也不改变显示拓扑；Windows 可能把 CpuGraphics 设为主屏、BasicDisplay 设为副屏。Device Manager
里的启用不会再被 Guard 自动撤销。Guard 仍不会自动重新启用被用户手动禁用的 VMware 设备。
由于虚拟显示器没有物理扫描输出，实际使用时建议用 `topology.ps1`（`cpu-gfx.exe human-fall-flat`
会调用）把 BasicDisplay 设回主屏、CpuGraphics 保留为扩展屏，否则物理控制台看不到主屏上的
桌面和窗口。

## Display Guard 的行为

`CpuGraphicsDisplayGuard.exe` 是约 24 KB 的 .NET Framework x64 控制台程序，由计划任务
`\CpuGraphics\Display Guard` 以 `NT AUTHORITY\SYSTEM` 身份在 `AtStartup` 时启动。它每秒枚举
一次 Display 设备类：

* “可用真实显示驱动”指另一个 Display 类设备 `problem 0` 且服务名不是 `BasicDisplay` /
  `BasicRender`（例如 VMware SVGA 3D、`vm3dmp_loader`）；
* 有可用真实显示驱动时，CpuGraphics 虚拟显示保持启用/可扩展，Guard 不改变拓扑；
* 在默认 `basicdisplay` 策略下，没有可用真实显示驱动时 Guard 先写 `Parked=1`，再通过 SetupAPI 只停用
  `Root\CpuGraphicsVirtualDisplay` 这一个 PnP 设备。Windows 随即让 Microsoft Basic Display
  Driver 接管真实屏幕。之后 Guard 持续维护 Mesa 注册和运行时；
* 在 `cpugraphics` 策略下不做上述停用：没有真实显示驱动也保持 CpuGraphics 启用；用户可在
  设备管理器启用它，Guard 不会再自动禁用；如果它是被先前 `basicdisplay` 策略停用的，
  Guard 记录 `POLICY_RESTORE_*` 并重新启用、清除 `Parked`；
* 若真实显示驱动恢复（用户重新启用 VMware 设备或重新安装 Tools），Guard 写回可能被重置的
  OpenGL 绑定并重启一次真实适配器，再启用 CpuGraphics、清除 `Parked`，回到普通模式；
* Guard 不自动重新启用被用户禁用的 VMware 设备，也不操作 VMware 的设备；
* 用户自己手动禁用 CpuGraphics 时（`Parked` 为空），Guard 不强行启用。

Guard 在 `Parked` 状态也保持这些 Mesa 项（缺/变则修复，不删除原状态文件记录）：

* `System32\mesadrv.dll` 与 `CpuGraphics\runtime\x64\libgallium_wgl.dll` 一致；
* `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers\MSOGL`；
* 现有显示适配器类键的 64 位 `OpenGLDriverName`；
* `GALLIUM_DRIVER=llvmpipe`（machine）；
* `HKLM\SOFTWARE\Khronos\Vulkan\Drivers\<...>\lvp_icd.x86_64.json = 0`。

`basicdisplay` 策略的状态机：

| 情况 | Guard 的行为 |
| --- | --- |
| 有可用真实显示驱动，`Parked` 为空 | 正常双显示模式；不改变扩展/主屏拓扑 |
| 没有可用真实显示驱动，CpuGraphics 正常 | 写 `Parked=1`，停用 CpuGraphics → **Basic Display 单屏 + Mesa** |
| 没有可用真实显示驱动，CpuGraphics 已停用且 `Parked=1` | 保持 Basic Display 单屏 + Mesa；重启后仍有效 |
| 没有可用真实显示驱动，CpuGraphics 已停用但 `Parked` 为空 | 视为用户手动禁用，不重新启用它 |
| 真实显示驱动恢复，CpuGraphics 已停用且 `Parked=1` | 必要时写回 OpenGL 绑定并重启真实适配器，重新启用 CpuGraphics、清除 `Parked` |
| 真实显示驱动可用，CpuGraphics 被用户手动停用 | 不重新启用 |
| 没有真实显示驱动，用户又手动启用 CpuGraphics | 再次停用（避免重新回到物理黑屏） |

`cpugraphics` 策略下，没有真实显示驱动时：CpuGraphics 正常 → 保持启用；`Parked=1` 但设备
被旧策略停用 → 重新启用并清 `Parked`；用户自己停用且 `Parked` 为空 → 不强行启用。真实
显示驱动恢复时仍按上表恢复普通模式。

## 检查、验证与日志

```bat
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe status
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe verify
C:\ProgramData\CpuGraphics\guard\CpuGraphicsDisplayGuard.exe --status
```

普通模式（VMware SVGA 3D 工作）的 `status`：

```text
Mode        : CpuGraphics virtual display available; normal WDDM display path.
Display adapter: OK  CpuGraphics Virtual Display Adapter  [...] problem=0
Active desktop displays: 2 (expected 2 with CpuGFX attached)
Display Guard: state=Running; process=True; parked=False
  Hardware display driver in use: usable-peer [...] VMware SVGA 3D service=vm3dmp_loader problem=0 statusOk=True
```

VMware 显示驱动被禁用或卸载后，`status` 自动变成：

```text
Mode        : Basic Display single-screen + Mesa CPU renderers (OpenGL/Vulkan); CpuGraphics display is parked.
Display adapter: Error (parked by Display Guard)  CpuGraphics Virtual Display Adapter  [...] driver=1.0.0.0 problem=22
Virtual monitor: NOT FOUND
Active desktop displays: 1 (expected 1 while Display Guard has CpuGFX parked; 2 normally)
  Basic Display single-screen mode: Microsoft Basic Display Driver drives the physical screen;
  Mesa LLVMpipe/Lavapipe render OpenGL/Vulkan on that same screen; Direct3D uses WARP.
WUDFHost running: False
Display Guard: state=Running; process=True; parked=True
  No usable WDDM hardware display driver; Basic Display single-screen + Mesa mode.
```

`Display Guard` 用 SYSTEM 计划任务运行，普通用户可能看不到它的 Task Scheduler ACL；`status`
同时用进程是否存在显示运行状态。`WUDFHost running: False` 只是虚拟显示设备被有意停用。

`verify` 根据 `Parked` 自动选择模式：

* `Mode: virtual-display`：运行 `CpuGraphicsProbe --all --require-virtual-display`，要求
  CpuGFX 1080p 活动；
* `Mode: basic-display-mesa`（`mode.txt`）：不调用 `DisplaySwitch /extend`，运行
  `CpuGraphicsProbe --all`，检查唯一活动显示确实是物理 Basic Display（`virtual=false`），
  并在该屏幕上运行 Mesa OpenGL 与 Vulkan。

两种模式都会另外运行 `CpuGraphicsD3DProbe.exe` 并生成 `d3d-warp.txt`：它创建 Direct3D 11
WARP 设备（`Microsoft Basic Render Driver`），清空 `B8G8R8A8_UNORM` 渲染目标并读回校验
BGRA=(191,128,64,255)，同时报告 `D3D11_HARDWARE_DEVICE` 请求的结果。三项均 PASS 才是
退出码 0。日志中的常见行：

```text
START pid=... session=0 user=SYSTEM
STATE mode=cpugraphics ... usablePeer=False parkedMarker=True ...   (切换到 cpugraphics 时)
POLICY_RESTORE_OK / POLICY_RESTORE_CLEARED_MARKER: Mode=cpugraphics; ...
PARK_OK: no working WDDM hardware display driver; CpuGraphics parked -> Basic Display single-screen + Mesa OpenGL/Vulkan mode
OPENGL_REBOUND adapterClass=0000 previous=System.String[]
RELOAD_OK exit=0 device=PCI\VEN_15AD&...
RESTORE_OK: real display driver is available again; CpuGraphics re-enabled
```

运行日志在 `C:\ProgramData\CpuGraphics\logs\display-guard.log`（2 MB 轮转）。
`HKLM\SOFTWARE\CpuGraphics\DisplayGuard\Parked` 是停用标记。

## 本次实测

测试机：Windows 11 Enterprise LTSC 26100、VMware SVGA 3D、CpuGraphics Virtual Display
Adapter、Microsoft Basic Display Driver、Mesa 26.3.2。以下测试均在本机完成；“唯一活动显示”
来自 `EnumDisplayDevices`，探针在实际桌面上创建窗口并做渲染/读回。

| 测试 | 操作 | 结果 |
| --- | --- | --- |
| VMware 显示适配器被禁用 | 保持 Display Guard 运行，`pnputil /disable-device <VMware 实例 ID>` | Guard 约 1 秒内写 `Parked=1` 并停用 CpuGraphics；唯一活动显示是 `Microsoft Basic Display Driver`，1024×768。`status` 显示 Basic Display 单屏 + Mesa 模式；`verify` 退出码 0：OpenGL PASS(llvmpipe)、Vulkan PASS(llvmpipe)、`d3d11-warp: PASS`。恢复 VMware 后 Guard 写回绑定/重启/重新启用 CpuGraphics，回到普通双屏；普通 `verify` 仍 PASS |
| 模拟卸载 VMware Tools 的显示驱动 | Guard 保持运行；用 `devcon update C:\Windows\INF\display.inf <VMware 硬件 ID>` 把 VMware 视频设备临时绑定到 `Microsoft Basic Display Adapter`（服务 `BasicDisplay`），然后恢复 `vm3d.inf`。没有真正卸载 VMware Tools 整个产品 | Guard 识别到没有任何非 BasicDisplay 的可用显示驱动，停用 CpuGraphics；唯一活动显示是 `Microsoft Basic Display Adapter`。`verify` 退出码 0：`mode=basic-display-mesa`，OpenGL/Vulkan/D3D11-WARP 三项 PASS。恢复 `vm3d.inf` 后 Guard 记录 `OPENGL_REBOUND`、`RELOAD_OK`，重新启用 CpuGraphics，OpenGL/Vulkan 与双屏恢复 |
| Direct3D WARP | Basic Display 单屏模式中运行 `CpuGraphicsD3DProbe.exe` | `D3D11_WARP_DEVICE: PASS`，feature level 11.1，adapter=Microsoft Basic Render Driver；清屏读回 BGRA=(191,128,64,255)。`D3D_DRIVER_TYPE_HARDWARE` 请求也返回可用，但实际 adapter 仍是 `Microsoft Basic Render Driver`（软件 WARP，不是硬件 GPU） |
| CpuGraphics 策略（本机无 VMware Tools 状态） | `cpu-gfx.exe mode cpugraphics`；停止 Guard 后手动 `pnputil /enable-device ROOT\DISPLAY\0000`，然后安装重启 Guard 任务 | Guard 日志 `POLICY_RESTORE_CLEARED_MARKER: Mode=cpugraphics; CpuGraphics already enabled`；任务重启后 CpuGraphics 保持 `OK`、`parked=False`，不再自动停用。Human Fall Flat 在该模式下经 32 位 Mesa LLVMpipe/OpenGL Core 到达菜单并进入 River 关卡，见 `extras/human-fall-flat/README.md` |
| `basicdisplay` → `cpugraphics` 策略切换（无需手动启用设备） | 保持 Basic Display 为物理主屏、游戏在可见前台；先 `--mode basicdisplay` 让 Guard 写 `Parked=1` 并停用 CpuGraphics，再运行 `cpu-gfx.exe human-fall-flat` 把模式设回 `cpugraphics` | Guard 记录 `POLICY_RESTORE_OK: Mode=cpugraphics; previously parked CpuGraphics re-enabled without a WDDM hardware peer`，设备恢复 `OK`/`problem=0`、`Parked` 清零，拓扑仍为 Basic Display 主屏 + CpuGraphics 扩展（1920×1080）。随后的 `verify` 退出码 0：OpenGL/Vulkan llvmpipe PASS、D3D11 WARP PASS；游戏进程保持响应 |
| 普通模式 / 回归 | 最终 ZIP 全新卸载→安装，启用 VMware 显示驱动 | `install.cmd` 退出 0；普通 `verify` 的 OpenGL/Vulkan/D3D11-WARP 全部 PASS，Display Guard `Running`、`parked=False` |

实测日志（工作区）：`logs/basicdisplay-acceptance-01/`（禁用 VMware）、
`logs/basicdisplay-acceptance-02-sim-uninstalled/`（模拟 Tools 显示驱动卸载），
以及 `C:\ProgramData\CpuGraphics\logs\display-guard.log`。两个验收目录都包含
`status-basicdisplay.txt`、`verify/mode.txt`、`verify/results.json`、`verify/d3d-warp.txt`。

## 边界与应急

* **不是硬件 GPU 驱动**。`basicdisplay` 策略将物理屏交给 Basic Display（1024×768），Direct3D 是 WARP
  软件渲染；对要求硬件 GPU 特性、厂商扩展、反作弊或高帧率的游戏不保证。OpenGL/Vulkan 仍
  只有 x64 系统级绑定；32 位应用只有 `runtime\x86` 按应用部署的 OpenGL（用于 Human Fall Flat，
  不改 WOW64 系统注册）。Direct3D 9/12 没有单独验证，D3D11 WARP 已验证。
* Guard 是用户态 SYSTEM 任务，不是 WDDM 扫描输出驱动。若任务被禁用/删除或 Task Scheduler
  不可用，显示设备的安全切换不会发生；`status` 会报告 Guard 状态。此时可手动
  `pnputil /disable-device "ROOT\DISPLAY\0000"` 让 Basic Display 接管（管理员终端），再用
  `pnputil /enable-device "ROOT\DISPLAY\0000"` 启用虚拟显示。
* 只在这台 VMware 虚拟机验证，未在真实无显卡驱动的实体机上验证。若任务计划被策略限制、
  固件/驱动更新重置服务注册，模式可能失效。
* `basicdisplay` 策略下，用户若手动停用 CpuGraphics（没有 `Parked` 标记），Guard 不会强行启用；
  用户若在没有真实显示驱动时手动启用 CpuGraphics，Guard 会再次停用避免物理黑屏。要让它保持
  启用，用 `cpu-gfx.exe mode cpugraphics` 切换策略。
* 卸载/重装 VMware Tools 的完整产品流程未实际执行；已验证的是其显示驱动回退等价状态
  （VMware 设备绑定 `display.inf`/BasicDisplay）与 VMware 显示适配器被禁用状态。
