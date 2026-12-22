# Human Fall Flat（人类一败涂地）在 CpuGraphics / 无 VMware Tools 环境下的修复

## 结论

游戏本身是 **32 位 Unity 2017.4.13f1（PE machine 0x014C，Mono）**。它默认请求
Direct3D 11；在 VMware SVGA 3D 驱动缺失时，D3D11 由 Microsoft Basic Render Driver
（WARP，软件光栅器）实现。这个 32 位进程的私有内存很快涨到约 4.0 GB（LARGE_ADDRESS_AWARE
32 位进程的用户地址空间上限），随后大量 `CreateTexture2D` 返回 `0x887A0005`
`DXGI_ERROR_DEVICE_REMOVED`、`0x8007000E` `E_OUTOFMEMORY`，最后 FMOD 的一次 5.4 MB
分配都失败，游戏以 `0xC0000005` 退出。

安装 CpuGraphics 不会改变这条 Direct3D 路径：CpuGraphics 是 IddCx 间接显示驱动，没有
Direct3D 渲染引擎。安装后的 Display Guard 还会在没有 VMware WDDM 驱动时把 CpuGraphics
虚拟显示停用；不过即使让它保持启用，游戏仍然会使用 Microsoft Basic Render Driver。
所以原版 D3D11 配置下，无论是否安装 CpuGraphics 驱动，这个游戏都无法在无硬件 WDDM
显卡驱动的环境里运行。

**可行修复**：使用 Unity 自带但默认不选的 **OpenGL Core** 渲染器，旁边部署 **32 位
Mesa LLVMpipe**，由 CPU 渲染 OpenGL 4.6；通过 Steam 传参数启动，并让 Guard 的
`cpugraphics` 策略保持 CpuGraphics 启用。

## 自动修复命令

已安装后管理员或普通用户运行（会自动请求管理员权限）：

```bat
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe human-fall-flat
```

命令执行以下操作：

1. 把 Display Guard 策略设为 `cpugraphics`：没有 VMware WDDM 驱动也保持 CpuGraphics
   虚拟显示启用（如果之前被 `basicdisplay` 策略停用，会重新启用）。
2. 把显示拓扑设为 **Microsoft Basic Display 主屏（1024×768）+ CpuGraphics 扩展启用**。
   CpuGraphics 是 IddCx 虚拟显示器，没有物理扫描输出；如果它被 Windows 选成主屏，物理控制台
   上既看不到桌面图标/任务栏，也看不到游戏窗口（看起来像“游戏被最小化、无法置前”）。
   这个拓扑保留 CpuGraphics 设备 `OK` 且活动，同时让桌面出现在真实控制台可见的 Basic Display
   上。主屏设置用 `ChangeDisplaySettingsEx(..., CDS_UPDATEREGISTRY)` 写入注册表。
3. 通过 Steam 的 `appmanifest_477160.acf` 找到 `Human.exe`；按 EXE 的 PE 头识别它是
   x86，使用包内新加入的 `runtime\x86\opengl32.dll` 和 `libgallium_wgl.dll`
   （Mesa 26.3.2 的 32 位 LLVMpipe）作为 app-local DLL 部署到游戏目录。
   不修改 32 位系统 OpenGL 注册，也不改动游戏原始 EXE。
4. 备份原来的桌面 `.url` 到
   `C:\ProgramData\CpuGraphics\backups\shortcuts\HumanFallFlat.url`，把它改成同名
   `人类一败涂地  Human Fall Flat.lnk`：目标是可编辑的文本批处理
   `C:\ProgramData\CpuGraphics\HumanFallFlat.bat`（快捷方式以最小化启动它）。`.bat` 顶部
   集中了可修改的设置，通过 Steam 执行：

   ```text
   -applaunch 477160 -force-glcore -screen-width 960 -screen-height 600 -screen-fullscreen 0
   ```

   它不是编译型 EXE，而是可读可改的文本：`HumanFallFlat.bat` 读取顶部变量并调用同目录的
   `HumanFallFlatWindow.ps1`（也是文本）。PowerShell 等待 Unity 主窗口出现：如果窗口被最小化
   就恢复（`ShowWindow(SW_RESTORE)`），把窗口移到物理 Basic Display 工作区并居中，再通过
   `SetForegroundWindow`（含同线程输入队列附加）置前并短暂重试；此机实测窗口为居中
   962×627，完整落在 1024×720 工作区内。如果已有 Human 窗口，启动器直接把该窗口
   显示/置前，不重复启动游戏。首次加载可能需要几十秒；CPU 使用率会很高，这是 LLVMpipe
   软件渲染的预期行为。

### 如何修改这个 `.bat`

用记事本打开 `C:\ProgramData\CpuGraphics\HumanFallFlat.bat`，顶部可改的变量有：

```bat
set "STEAM_EXE=C:\Program Files (x86)\Steam\steam.exe"
set "STEAM_APP_ID=477160"
set "GAME_OPTIONS=-force-glcore -screen-width 960 -screen-height 600 -screen-fullscreen 0"
set "PROCESS_NAME=Human"
set "WINDOW_TITLE=Human"
set "WAIT_SECONDS=150"
```

例如改窗口大小为 800×600，只需把 `GAME_OPTIONS` 改成
`-force-glcore -screen-width 800 -screen-height 600 -screen-fullscreen 0`（若大于屏幕
工作区，窗口辅助脚本会自动缩到能放下），保存后重新运行桌面快捷方式或直接双击 `.bat`
即可，无需重新编译。若改了 Steam 安装位置，修改 `STEAM_EXE`。请保留
`-force-glcore`，否则会回到会耗尽 32 位地址空间的 Direct3D/WARP 路径。`.bat` 应保持
纯英文/ASCII 内容以避免 cmd.exe 代码页问题。窗口恢复与置前这一步在
`HumanFallFlatWindow.ps1`，同样是可用记事本改的纯文本。`cpu-gfx.exe human-fall-flat`
给这两个文件添加了 `BUILTIN\Users:(M)` 修改权限（只放宽这两个文件，不是整个目录），
普通用户可以不用管理员权限直接编辑保存。

也可手动查看/切换策略：

```bat
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe mode
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe mode cpugraphics
C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe mode basicdisplay
```

`basicdisplay` 保持上一版的 Basic Display 单屏 + Mesa 行为；`cpugraphics` 则让
CpuGraphics 在没有 VMware Tools/SVGA 3D 驱动时保持启用（设备管理器中不再被 Guard 自动
禁用）。两种策略只改变 CpuGraphics 虚拟显示设备是否停用，不会改 Mesa 的 CPU 渲染能力。

## 实测证据

测试环境：Windows 11 Enterprise LTSC 26100、VMware SVGA 3D 驱动与 VMware Tools 均已
卸载（显示设备是 Microsoft Basic Display Adapter，service=`BasicDisplay`）、12 vCPU、
32 GB RAM、CpuGraphics 1.0.0 包（已包含 32 位 runtime）。

| 配置 | 结果 |
| --- | --- |
| 原版 D3D11，Display Guard 停用 CpuGraphics，Basic Display 单屏（1024×768） | 启动约 4.16 s 后退出 `0xC0000005`；日志报告 `Renderer: Microsoft Basic Render Driver`，304 次 `0x887A0005`、6 次 `0x8007000E`、310 次 SRV 失败，峰值私有字节约 4.02 GB，FMOD `Out of memory`。见 [崩溃日志](results/baseline-d3d11-warp-crash-output_log.txt) |
| 原版 D3D11，启用 CpuGraphics 后 | 未把这条路径作为成功方案：CpuGraphics 是显示 sink，不提供 D3D11 渲染；D3D11 仍由 Microsoft Basic Render Driver/WARP 承担，因此本修复改用 OpenGL Core |
| 32 位 Mesa + `-force-glcore`，CpuGraphics 被 Guard 停用，Basic Display 单屏（1024×768） | 通过 Steam `-applaunch` 启动，进入主菜单；渲染器 `llvmpipe (LLVM 23.1.7, 256 bits)`，OpenGL 4.6 Core/Mesa 26.3.2。见 [Basic Display 菜单截图](results/menu-on-basicdisplay.png) |
| 32 位 Mesa + `-force-glcore`，**CpuGraphics 启用并为主屏**，BasicDisplay 为扩展屏，无 VMware Tools | 进入主菜单，依次选择“开始 → 本地 → 继续”，成功加载并显示 **River** 关卡；游戏进程保持响应，窗口在 CpuGraphics 虚拟显示器上（1920×1080 桌面中 1024×768 窗口），私有内存约 3.68 GB。见 [CpuGraphics 主菜单](results/menu-on-cpugraphics.png)、[River 关卡画面](results/gameplay-river-on-cpugraphics.png) 和 [成功运行日志](results/river-run-opengl-llvmpipe-output_log.txt) |
| **最终可见拓扑**：Basic Display 主屏（1024×768）+ CpuGraphics 扩展并启用；从桌面 `.lnk` 冷启动（`HumanFallFlat.bat`） | 游戏在物理 Basic Display 上出现为居中的前景窗口（962×627）；按空格从标题画面进入主菜单，进程响应且渲染器仍是 `llvmpipe`。运行中的游戏若原来位于虚拟主屏，再次运行启动器会把它恢复/移回 Basic Display 并置前。见 [冷启动标题画面](results/visible-window-title-on-basicdisplay.png)、[可见主菜单](results/visible-window-mainmenu-on-basicdisplay.png)、[移回可见屏后的 River 画面](results/gameplay-river-visible-on-basicdisplay.png) 和 [冷启动运行日志](results/cold-launch-opengl-llvmpipe-output_log.txt) |
| **3DMark WARP 实验后的回归**（15:44 左右） | 再次从桌面 `.lnk` → `HumanFallFlat.bat` 启动：进入 `OpenGL Core`、`Renderer: llvmpipe (LLVM 23.1.7, 256 bits)` 的可见前台窗口；按空格进入主菜单，进程响应。见 [回归标题画面](results/retest-after-3dmark-title.png) 与 [回归主菜单](results/retest-after-3dmark-mainmenu.png) |

成功运行的日志开头包含：

```text
Initialize engine version: 2017.4.13f1 (6902ad48015d)
Forcing GfxDevice: OpenGL Core
Renderer: llvmpipe (LLVM 23.1.7, 256 bits)
Vendor:   Mesa
Version:  4.6 (Core Profile) Mesa 26.3.2
OPENGL LOG: Creating OpenGL 4.6 graphics device ; Context level  <OpenGL 4.5> ; Context handle 2
...
OnSceneLoaded: Startup  mode=2
[Steamworks:RichPresence] steam_display:#Menu
OnSceneLoaded: River  mode=Single
```

在 River 关卡日志中有一个 `NullReferenceException` at `WaterRender.Start()`（OpenGL
渲染器下水面初始化差异），但没有终止游戏，后续画面正常且进程持续响应；这个异常已如实保留
在日志里。

## 限制与恢复

* **这不是把 Direct3D 修好了**。修复后的游戏使用 OpenGL Core / Mesa LLVMpipe；Direct3D
  11 WARP 原版路径仍然不可用。游戏未测试 Vulkan 路径（游戏 build 自己报告未编译 Vulkan
  shader，强制 Vulkan 会报 “Forced GfxDevice 'Vulkan' was not built from editor”）。
* 这是 **32 位进程中的软件渲染**，私有内存仍接近 4 GB 上限（本机实测 River 关卡约
  3.68 GB），只验证了菜单和 River 关卡，未保证所有官方地图、联机、高分辨率纹理或
  长时间运行；若内存继续增长仍可能崩溃。降低分辨率、画质或纹理质量、关闭后台程序可留出余量。
* 32 位 Mesa 是 **按应用部署**（游戏目录旁），没有修改 WOW64 系统级 OpenGL/Vulkan 注册。
  游戏更新或 Steam 验证文件后若 DLL 被移除，重新运行 `cpu-gfx.exe human-fall-flat`。
* 原版桌面 `.url` 备份在 `C:\ProgramData\CpuGraphics\backups\shortcuts\HumanFallFlat.url`。
  `cpu-gfx.exe uninstall` 会恢复原始 `.url`、替换的桌面 `.lnk`、游戏目录里的两个
  Mesa DLL 和普通系统注册。
* 桌面快捷方式使用文本启动器 `HumanFallFlat.bat` + `HumanFallFlatWindow.ps1` 调用
  `steam.exe -applaunch ...`，需要 Steam 已安装；不经过 Steam 直接运行 Human.exe 时游戏
  会通过 SteamAPI 重启自身，可能丢失命令行参数，所以请用新桌面链接。若之后手动把
  CpuGraphics 改回主屏，再运行一次这个启动器即可把 Human 窗口迁到物理 Basic Display 并
  置前；`cpu-gfx.exe human-fall-flat` 也会恢复主屏布局。旧的编译型 HffLauncher.exe 已从
  安装目录和包中移除。
* 该修复仅在这台 Windows 11 26100 虚拟机的当前 Human Fall Flat（Steam build
  26159008，v109791198）和 Mesa 26.3.2 x86 上验证过。
