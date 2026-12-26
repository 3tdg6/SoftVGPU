# 从源码重新构建

构建不需要安装 Visual Studio 或完整 WDK；本项目使用便携 MSVC 和 NuGet 中的 WDK/SDK
头文件、库与工具。构建只在 Windows 11 x64 上验证过。

下文假设把分发包的 `source/` 解压为构建根目录（例如 `C:\cpu-gfx-src`），其下应包含
`driver\`、`tests\`、`installer\`、`scripts\`、`tools\`、`licenses\`、`README.md` 等。

## 1. 准备 vendor 目录

在构建根目录创建 `vendor\`，放入以下内容（版本与分发包 `vendor-manifest.json` 一致）：

| 放到 | 下载并解压 |
| --- | --- |
| `vendor\mesa\` | `https://github.com/pal1000/mesa-dist-win/releases/download/26.3.2/mesa3d-26.3.2-release-msvc.7z`（用 7zr/7-Zip 解压；脚本使用 `x64\` 与 `x86\` 下的文件） |
| `vendor\wdk\` | `https://api.nuget.org/v3-flatcontainer/microsoft.windows.wdk.x64/10.0.26100.6584/microsoft.windows.wdk.x64.10.0.26100.6584.nupkg`（扩展名改成 `.zip` 后解压） |
| `vendor\microsoft.windows.sdk.cpp\` | `https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.cpp/10.0.26100.9457/microsoft.windows.sdk.cpp.10.0.26100.9457.nupkg` |
| `vendor\microsoft.windows.sdk.cpp.x64\` | `https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.cpp.x64/10.0.26100.9457/microsoft.windows.sdk.cpp.x64.10.0.26100.9457.nupkg` |
| `vendor\vulkan-headers\Vulkan-Headers-vulkan-sdk-1.4.370.0\` | `https://codeload.github.com/KhronosGroup/Vulkan-Headers/zip/refs/tags/vulkan-sdk-1.4.370.0` |
| `vendor\glslang\` | `https://github.com/KhronosGroup/glslang/releases/download/16.7.0/glslang-16.7.0-windows-x86_64-release.zip`（仅重新生成 SPIR-V 时需要） |
| `vendor\msvc\` | 运行便携构建工具 `PortableBuildTools.exe accept_license target=x64 host=x64 env=none path=<构建根>\vendor\msvc`。下载：`https://github.com/Data-Oriented-House/PortableBuildTools/releases/download/v2.10.2/PortableBuildTools.exe` |

`vendor\msvc` 应包含 `VC\Tools\MSVC\14.44.35207\bin\Hostx64\x64\cl.exe` 和 `lib\x64` 下的
CRT 库。SDK.CPP 包提供 `ucrt/um/shared/winrt` 头文件和 x64 导入库；WDK 包提供
`Include\wdf\umdf\2.25`、`Include\10.0.26100.0\um\iddcx\1.6`、`WdfDriverStubUm.lib`、
`IddCxStub.lib`、`stampinf.exe`、`Inf2Cat.exe`；`devcon.exe` 位于
`vendor\wdk\c\tools\10.0.26100.0\x64\devcon.exe`。

可选的 `7zr.exe`（`https://www.7-zip.org/a/7zr.exe`）不能解压 nupkg（ZIP），nupkg 请用
`Expand-Archive` 或 `tar.exe -xf` 解压。`vendor-manifest.json` 记录了上面所有下载文件的
SHA-256。

## 2. 生成 EDID（可选）

EDID C++ 头文件已随源码提供。修改 `tools\make_edid.py` 后重新生成：

```powershell
python tools\make_edid.py --header driver\src\CpuGraphicsEdid.h --binary dist\CpuGraphics-EDID.bin
```

EDID 的 PNP ID 为 `CPG`，产品码 `0x0C01`，串号 1，名称 `CpuGFX 1080p`，首选 1920×1080p60。

## 3. 构建驱动

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File driver\build.ps1
```

脚本做以下事情：

1. 隔离 `INCLUDE`/`LIB`，只使用 `vendor` 中的 MSVC、SDK、WDK 与 `driver\src`；
2. `cl.exe /c /O2 /MT /EHsc /std:c++17` 编译 `driver\src\Driver.cpp`；
3. `rc.exe` 编译版本资源；
4. `link.exe /DLL` 链接 `WdfDriverStubUm.lib`、`IddCxStub.lib`、`OneCoreUAP.lib`、`avrt.lib`、
   `d3d11.lib`、`dxgi.lib`、`ntdll.lib` 及静态 CRT（`libcmt`、`libcpmt`、`libvcruntime`、`libucrt`）。
   **不要**给链接器传 `/ENTRY:FxDriverEntryUm`：`WdfDriverStubUm.lib` 自动导出它，PE 入口仍应是
   CRT 的 `DllMainCRTStartup`，否则 `LoadLibrary` 会以 `DllMain` 参数误调 WDF 入口并崩溃；
5. 用 `stampinf.exe -a amd64 -d * -v 1.0.0.0 -u 2.25.0 -k 1.15` 填写 INF 的架构、日期和版本；
6. 在 `Cert:\CurrentUser\My` 中查找或创建 `CN=CpuGraphics Local Test Signing` 自签名代码签名
   证书，先用 `signtool.exe` 签 DLL，再运行 `Inf2Cat.exe /os:10_X64` 生成 catalog，再签 catalog；
7. 输出 `driver\build\package\CpuGraphicsVirtualDisplay.{dll,inf,cat,cer}`。

要得到无签名包用于调试，可用 `driver\build.ps1 -SkipSign`。证书默认有效期 5 年；若不存在
`signing` 私钥，脚本会创建。构建使用 WDK 10.0.26100.6584 与 SDK 10.0.26100.9457；
驱动定义 `UMDF_VERSION_MINOR=25`、`IDDCX_VERSION_MINOR=6`、`IDDCX_MINIMUM_VERSION_REQUIRED=4`，
INF 中 UMDF 扩展为 `IddCx0102`。

## 4. 构建验证程序

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\build.ps1
```

输出 `tests\build\CpuGraphicsProbe.exe`（OpenGL/Vulkan）和
`tests\build\CpuGraphicsD3DProbe.exe`（Direct3D 11 WARP）以及
`tests\build\CpuGraphicsD3D12Probe.exe`（仅诊断：枚举 DXGI 适配器并查询
D3D12 Feature Level；源码 `tests/src/D3D12CapabilityProbe.cpp`，链接 d3d12.lib/dxgi.lib）。
脚本使用 `vendor\vulkan-headers`
和 `tests\src` 的头文件，动态加载 `vulkan-1.dll`，对 OpenGL 链接 `opengl32.lib`（加载系统
`opengl32.dll`）；D3D 探针链接 `d3d11.lib`/`dxgi.lib`，会创建 WARP 设备、清屏并读回校验。
测试程序的 SPIR-V 头已提供；重新生成用：

```powershell
vendor\glslang\bin\glslang.exe -V --vn vk_fullscreen_vert_spv tests\shaders\vk_fullscreen.vert -o tests\src\vk_fullscreen_vert_spv.h
vendor\glslang\bin\glslang.exe -V --vn vk_fullscreen_frag_spv tests\shaders\vk_fullscreen.frag -o tests\src\vk_fullscreen_frag_spv.h
```

## 5. 构建管理命令启动器

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File installer\build-launcher.ps1
```

输出 `installer\bin\cpu-gfx.exe`。它只是把 `..\cpu-gfx.ps1 <参数>` 交给系统
Windows PowerShell 并返回退出码。做成编译后的控制台程序而不是 `.cmd` 批处理，是因为
`uninstall` 会删除 `C:\ProgramData\CpuGraphics`（包括入口文件所在目录），映像已加载的 exe
可以正常等待卸载器并返回正确退出码。

Human Fall Flat 的启动器不再编译成 exe：`installer\HumanFallFlat.bat`（Steam 路径、
AppID、OpenGL 窗口参数等可改设置在文件顶部）和 `installer\HumanFallFlatWindow.ps1`
（窗口恢复、居中、置前的纯文本辅助脚本）随包安装到 `C:\ProgramData\CpuGraphics\`，
桌面快捷方式直接指向 `.bat`。修改启动参数只需编辑 `.bat`，重新安装/打包时也会自动包含
这两个文本文件。

3DMark 用同样形式的 `installer\3DMark.bat` + `installer\3DMarkWindow.ps1`：前者可编辑
Steam 路径/AppID 223850；后者在 Windows PowerShell 中启动并置前主窗口，自动走到
Time Spy → 自定义基准测试设置，把分辨率选成 **640×480 (4:3)**，保持窗口模式为“否”，
停在“运行自定义”让用户点击。后台 watcher 只记录 `3DMarkTimeSpy` 原生全屏窗口位置与状态，
不移动/resize/抢焦点。当前本机桌面的 `3DMark.lnk` 指向已安装的 `3DMark.bat`；原始
`3DMark.url` 备份在 ProgramData 的 `backups\shortcuts\`。`extras\3dmark-warp-shim` 的新版
只暴露 CpuGraphics 显示器所连接的 WARP（原 dxinfo Flags=2 / WDDM 3.2），过滤掉另外两条，
因此 3DMark/Time Spy 只列出 **1 条** `CpuGraphics Virtual GPU (WARP)` 而不是三条重复项；
它由 `3DMarkSetup.ps1` 默认应用（重装后自动恢复），有需要可以用
`cpu-gfx.exe 3dmark restore` 撤回原始 `Microsoft Basic Render Driver` helpers。
`3DMarkWindow.ps1` 的界面自动化按本机 3DMark 2.32 的固定中文布局
（基准测试 → Time Spy → 自定义 → 分辨率列表），Steam 版本更新后布局变化可能需要重调坐标。
**2026-12-24 21:25 的最终路径：** 只选择 `640×480 (4:3)`，**不启用窗口模式**，也不移动
workload 窗口。分辨率由真实键盘输入选：点击下拉框后 Up×60 夹到顶部640×480，然后 Enter
（Home 在这个 Chromium select 弹窗中不起作用）。新启动默认窗口模式为“否”，脚本不再点击
该开关；watcher 只记录原始全屏窗口矩形，不调用 SetWindowPos/FocusExisting。

为什么放弃窗口化：12-24 晚间带录屏重测表明，即使640×480、停用异步计算、曲面细分1、换回
三适配器旧 shim，windowed GT1 仍会在几帧后进入 Not Responding/livelock（HUD FRAME增长但
TIME冻结），1024/640 均不稳定；详见 `recordings/retest-2026-12-24-1732-report.md` 和五段录像。
改回640×480 **原生全屏**（留在 CpuGraphics 显示器）后，3DMark状态层曾三次SUCCESS
（18:40:23–18:42:19、19:00:03–19:01:57、19:07:19–19:09:15）；但用户检查录像指出实际只有约2帧。
我们复核后**撤回了“三次稳定完成”的结论**：SUCCESS不是渲染完成证据，高FPS主要来自加载阶段。
loop_count=5后来也被证实只是重复了5次短时间线：归档原始 `BM/FPSTimes:E` 普通单次6项，
五次循环合计也仅26项，不是上千真实帧，该“完整场景”结论已撤回。
**2026-12-25 最终修复是单次无循环的 fixed-FPS：** 新生成的真实 GT1 workload JSON 被设为
`rendering_resolution=[640,480]`、`enable_fixed_fps=true`、`fixed_fps=30`、
`is_looping_enabled=false`。执行者是 `installer\src\3DMarkWorkloadPatcher.cs` /
`installer\3DMarkWorkloadPatcher.exe`（重建 `installer\build-3DMarkWorkloadPatcher.ps1`），由
`3DMarkWindow.ps1` 在等用户点“运行自定义”前启动；一次性打完补丁就退出，画质保持默认。
最终GT1 `13:37:19.446→18:25:21.932`，墙钟4小时48分02.486秒自然结束；归档GT1
`statusCode=SUCCESS`（整份归档因随后主动停GT2为FAILED）。`RawMonitoringData.json`的
`BM/FPSTimes:E`共**1741项，全部唯一且严格递增**；这是单个GT1的1741个真实帧，无loop_count。
全程连续2fps右屏录像 `recordings\gt1-fixed30-640x480-full.mp4` 有34853个视频帧、17426.5秒、
2.92GB；ffmpeg完整解码返回0，像素变化统计和HUD FRAME增长均交叉印证。完整方法/对照/中止
尝试见 `recordings\fixedfps-gt1-investigation.md`，最终归档在 `logs\t25c-fixed30-complete-GT1`。

**2026-12-26 最新：GT2也完整、并改在物理显示器渲染。** `3DMarkWorkloadPatcher`持续等待并同时
识别新 `TimeSpyGt1C`/`TimeSpyGt2C` jobs，对两者都设 fixed_fps=30、no-loop、640×480、debug log，
还从原版 `adapter_info.real.exe` 的 primaryDisplay=true 对象取规范 deviceId和物理WARP LUID，
把任务的 `display_id`、`dxgi_adapter_luid` 成对重定向（本次物理LUID44821，primary `\\.\DISPLAY1`
1024×768）。替换JSON必须先写临时文件再File.Replace原子发布；否则会JSON parsing failed。只改
display_id为规范物理ID但保留旧虚拟LUID，或物理LUID配非规范大小写路径，会让TimeSpy在初始化
崩 c0000005 RVA dbe54。成功后物理屏从加载画面起显示真实GT2场景和HUD。最终只勾选GT2做验证：
21:59:15.784 patch→07:52:01.115自然End约9h52m45s，正常`-0-`归档状态SUCCESS，
`BM/FPSTimes:E`共**2191个唯一严格递增帧**（73×30+1）；连续1024×768/2fps录像
`recordings\gt2-fixed30-physical-1024x768-full.mp4`有71381视频帧/35690.5s/3.36GB，完整解码
返回0，像素变化统计~2191与HUD到2147印证。报告 `recordings\gt2-physical-fixedfps-report.md`，
证据 `logs\t26d-gt2-physical-complete`。GT1此前全帧验收在虚拟屏完成；最终代码会对GT1/GT2
都应用物理重定向（CPU不patch）。仍须关闭其他抢焦点程序；本次验证用logs里的FocusGuard防误点。
旧报告 `recordings\fullscreen-640x480-GT1-stability-report.md` 已加撤回声明，只留作历史记录。
全屏是“看得到画面”的反向取舍：它在 CpuGraphics 虚拟屏而不是物理 Basic Display，如需看
实时画面须抓右屏/录右屏。

历史窗口化运行（2026-12-24 14:31–15:15，1024×768）也曾完整跑完一次44分41秒（GT1/GT2/CPU
全SUCCESS），但之后多次重测无法复现，不能再作为稳定性依据。旧记录位于
`extras\3dmark-warp-shim\results\full-run-1024x768-monitoring.txt`。
`installer\3DMarkSetup.ps1` 是可重复执行的 3DMark 恢复脚本（`cpu-gfx.exe 3dmark`）：
设 `cpugraphics` 策略 + 可见拓扑、应用单渲染设备 WARP shim、恢复 `3DMark.lnk`；
`-RestoreOriginal`（`cpu-gfx.exe 3dmark restore`）恢复原始 helper。`install.ps1` 在安装验证后
检测 Steam appmanifest，存在 Human Fall Flat / 3DMark 时自动调用相应恢复，因此卸载后重新安装
会重新启用 CpuGraphics、恢复两个游戏启动器，并让 Time Spy 检测到恰好 1 条可用的 WARP 渲染设备。
卸载时 `uninstall.ps1` 会自动撤销 shim，恢复原 helper。

## 5.1 构建 Display Guard

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File guard\build.ps1
```

输出 `guard\bin\CpuGraphicsDisplayGuard.exe`。Guard 是普通 .NET Framework x64 控制台程序，
使用系统自带的 `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` 编译，不需要额外
依赖。安装器把它放在 `C:\ProgramData\CpuGraphics\guard\` 并注册 SYSTEM 计划任务
`\CpuGraphics\Display Guard`；源码在 `source/guard/CpuGraphicsGuard.cs`，设计说明和实测见
`guard/README.md`。`guard\README.md` 也会随包放入 `source/guard/` 和 `guard/`。

## 6. 组装并安装

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\assemble-dist.ps1
```

输出 `dist\CpuGraphics-1.0.0\`，并生成 `checksums.sha256`。若已有一组验证截图，可加
`-VerificationDir <目录>` 复制到 `verification\`。

在干净的 Windows 11 x64 测试机上管理员运行 `dist\CpuGraphics-1.0.0\install.cmd`；安装器会把
文件和状态复制到 `C:\ProgramData\CpuGraphics`，安装驱动、注册 ICD、重启动过绑定的显示适配器，
注册并启动 Display Guard 任务，最后执行 `verify.ps1`。再次安装前先运行已安装的
`bin\cpu-gfx.exe uninstall`（它会先停止并删除 Guard 任务）。

打包脚本还会把 `vendor\mesa\x86\opengl32.dll` 与 `libgallium_wgl.dll` 放入
`runtime\x86\`。这是 32 位应用按需部署（`cpu-gfx.exe deploy` 按 PE 架构自动选目录）的
运行时，当前用于 `cpu-gfx.exe human-fall-flat`；它不会改 WOW64 系统注册。

## 手工验证与排错

* `C:\ProgramData\CpuGraphics\logs\install.log` 是安装日志；
  `%TEMP%\CpuGraphics-uninstall.log` 是卸载日志。
* `C:\ProgramData\CpuGraphics\logs\display-guard.log` 是 Display Guard 日志；可用
  `C:\ProgramData\CpuGraphics\guard\CpuGraphicsDisplayGuard.exe --status` 查看真实显示
  驱动与停用状态。`HKLM\SOFTWARE\CpuGraphics\DisplayGuard` 的 `Parked` 记录 CpuGraphics
  是否是由 Guard 主动停用。
* `C:\ProgramData\CpuGraphics\state.json` 记录原始 OpenGL/Vulkan/环境值、备份的 `mesadrv.dll`、
  证书信任状态和验证结果。
* 系统日志：`Microsoft-Windows-DriverFrameworks-UserMode/Operational`（可用
  `wevtutil sl Microsoft-Windows-DriverFrameworks-UserMode/Operational /e:true` 启用）和
  `C:\Windows\INF\setupapi.dev.log`。
* 驱动若启动失败（黄色感叹号 / 代码 31）：确认证书已加入 `LocalMachine\Root` 与
  `LocalMachine\TrustedPublisher`，且没有其它 `System32\mesadrv.dll` 冲突；本机 Secure Boot
  关闭、未启用 testsigning。
* 如果 OpenGL 仍显示 VMware SVGA ICD：OpenGL 运行时会在显示适配器初始化时读取 ICD。
  管理员运行 `pnputil /restart-device "<VMware SVGA 3D 的实例 ID>"` 或重启 Windows；
  然后运行 `cpu-gfx.exe verify`。`cpu-gfx.exe deploy <exe>` 可以先让指定应用立即加载随包的
  Mesa `opengl32.dll`。
* `verify.ps1` 会根据 Display Guard 的 `Parked` 状态自动选择 `virtual-display` 或
  `basic-display-mesa`（输出目录的 `mode.txt`）：前者要求 `CpuGFX 1080p` 虚拟屏，后者要求
  唯一的物理 Basic Display 屏幕，不调用 `/extend`。两种模式都会在 `results.json` 记录
  OpenGL/Vulkan 检查，并运行 `CpuGraphicsD3DProbe.exe` 将 D3D11 WARP 结果写入
  `d3d-warp.txt`。三项全部通过才返回退出码 0；退出码 1 表示至少一项未通过。
* Basic Display 单屏 + Mesa 的现场测试脚本在 `source\tests\probes\`（例如
  `probe-basicdisplay-verify.ps1` 与 `probe-basicdisplay-mesa.ps1`）。
