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
Time Spy → 自定义基准测试设置并启用 **“启用窗口模式”**，停在“运行自定义”让用户点击。
后台 watcher 然后把每个已窗口化的 `3DMarkTimeSpy` 窗口只移动（不 resize）到物理 Basic Display，
并在窗口消失后把主界面置前。当前本机桌面的 `3DMark.lnk` 指向已安装的 `3DMark.bat`；原始
`3DMark.url` 备份在 ProgramData 的 `backups\shortcuts\`。`extras\3dmark-warp-shim` 的新版
只暴露 CpuGraphics 显示器所连接的 WARP（原 dxinfo Flags=2 / WDDM 3.2），过滤掉另外两条，
因此 3DMark/Time Spy 只列出 **1 条** `CpuGraphics Virtual GPU (WARP)` 而不是三条重复项；
它由 `3DMarkSetup.ps1` 默认应用（重装后自动恢复），有需要可以用
`cpu-gfx.exe 3dmark restore` 撤回原始 `Microsoft Basic Render Driver` helpers。
`3DMarkWindow.ps1` 的界面自动化按本机 3DMark 2.32 的固定中文布局
（基准测试 → Time Spy → 自定义 → 启用窗口模式），Steam 版本更新后布局变化可能需要重调坐标。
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
