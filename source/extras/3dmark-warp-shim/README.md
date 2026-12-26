# 3DMark Time Spy 1.2 + Microsoft Basic Render Driver 实验记录

## 结论

用户关于“3DMark 不认为 CpuGraphics / Basic Display 是真正的 DirectX 12 GPU”的判断是对的；
但**这不是修改 CpuGraphics 的 IddCx 驱动就能解决的**。本次没有把 CpuGraphics 变成 WDDM
硬件 GPU，而是做了一个**可逆的 3DMark 本机实验 shim**，让 3DMark 接受 Microsoft Basic
Render Driver（WARP）作为 D3D12 渲染适配器。

结果：

* 原始 3DMark：Time Spy 页面显示“您无法运行此测试。要运行该测试，您需要使用兼容 DirectX 12
  的 GPU”，渲染设备下拉框为空（`results/before-shim-gpu-rejected.png`）。
* 启用 shim 后：警告消失、橙色“运行”按钮可用（`results/after-shim-runnable.png`），
  点击后 **Time Spy v1.2 完整跑完 Graphics Test 1、Graphics Test 2、CPU Test 三个 workload**，
  到达 `Time Spy (v1.2)` 结果页面（`results/after-shim-result-zero.png`）。
* 但最终显示 **Time Spy 分数 0 / 显卡分数 0 / CPU 分数 0**，日志记录
  `CPU and/or GPU was not identified`，这是一次**非官方、无有效分数**的绕过实验。
  CPU Test 还因 `window_focus_lost: Keyboard focus lost to explorer.exe` 以 ERROR 结束；
  GPU 名称是 shim 造的 `CpuGraphics Virtual GPU (WARP)`，不在 3DMark 的 GPU 数据库中。
  因此不能用于排行榜/官方跑分，只能证明 Time Spy 的 D3D12 workload 能在 WARP 上启动并执行。

## 2026-12-22 最终方案：内置窗口模式 + launcher 自动移动窗口

用户从 Steam 打开时能看到 3DMark 主界面，但 Time Spy 图形测试运行时的场景不可见（GT1 没窗口，
GT2 黑屏）。最终确认的关键事实：

1. 初版 shim（把三条 WARP 适配器的 description 改为 `CpuGraphics Virtual GPU (WARP)`、dxinfo 的
   FL 改为 12.1、Flags 改为 0）让 3DMark 默认选 **LUID 44384 / CpuGraphics 虚拟屏 DISPLAY2**
   （WDDM 3.2）。这个适配器能真正渲染出 Time Spy 场景（约 0.6–0.8 FPS，见上方结果截图），
   但窗口在虚拟屏 `(1024,0)-(2944,1080)`，物理屏看不到。
2. 把默认全屏 workload 直接 `SetWindowPos` 到物理屏 `1024×768` 会触发 3DMark 的
   `window_focus_lost: Window show state changed`，结果被判无效。**不能靠移动全屏窗口解决。**
3. 曾把 shim 改成“只暴露物理屏的 WARP 44193、把它 WDDM 1.3 改报 3.2”，以为能直接显示。
   实测该项只是 UI 可运行、result status SUCCESS；真正 workload 先显示 Time Spy 加载画面，
   随后 GT1/GT2 的渲染画面为黑屏并最终隐藏窗口（`fm-result` FPS 仅 0/0.03，实际不可看）。
   该方案已弃用并还原；当时曾把启动加载画面误认为实际场景，后续逐秒抓屏已纠正，不能作为
   实际可见场景证据。把自定义显示器改为 DISPLAY1 但适配器仍是 44384 的窗口化测试还曾出现
   `Present failed [0X887A0001]`/挂起；DWM thumbnail 镜像也在真实帧阶段变黑，均未采用。
4. **可用方案：** 保持初版全 WARP 适配器 shim（默认选 44384 / DISPLAY2，真实渲染）；在
   3DMark 自带的自定义设置中启用 **“启用窗口模式”**，让窗口成为 3DMark 明确允许的窗口化
   工作负载。Time Spy 窗口出现在 CpuGraphics 屏后，launcher 用
   `SetWindowPos(..., SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)` **只移动、不改变大小**
   到物理屏左上角 `0,-30`（标题栏移出屏幕上沿），窗口/任务栏让出后可见 1024×768 的真实场景。
   不要 resize；一次测试中运行中改大小后画面也变黑。

桌面 `3DMark.lnk` 指向 `C:\ProgramData\CpuGraphics\3DMark.bat`（原 `3DMark.url` 备份在
`C:\ProgramData\CpuGraphics\backups\shortcuts\3DMark.url`）。`3DMarkWindow.ps1` 的新逻辑：

* 用 `steam.exe -applaunch 223850` 启动并等主窗口、置前；
* **新启动时自动操作 3DMark 2.32 固定界面**：`基准测试 → Time Spy → 自定义基准测试设置 →
  启用窗口模式=是`，最后停在“运行自定义”页面，等用户点这个橙色按钮（脚本不会自动开始耗时测试）；
* 用户点“运行自定义”后，后台 watcher 监听 `3DMarkTimeSpy.exe`。每个 GT1/GT2/CPU Test 窗口
  一出现就只移动（不 resize）并确认 foreground；窗口隐藏后把主界面置前。脚本把事件写到
  `%TEMP%\CpuGraphics\3DMarkWindow.log`；关闭 3DMark 后脚本自动结束。

**最终实测（2026-12-22 18:29–18:33）：** 18:29:37 用户点击“运行自定义”；
18:29:59 launcher 日志 `workload appeared ... moved 1024,0,3600,1100 -> 0,-30,2576,1070 fg=True`；
18:30:23 抓取物理屏，显示 **真实 Time Spy Graphics Test 1 博物馆场景**（不是加载画面）；
18:31:23 GT1 窗口隐藏，launcher 自动把焦点还给主界面；
18:32:35 又自动移动第二个 GT2 窗口；18:33:12 抓取物理屏，显示 **真实 Graphics Test 2 教堂场景**，
不是黑屏。证据：`results/windowed-gt1-on-basicdisplay.png`、
`results/windowed-gt2-on-basicdisplay.png`、`results/windowed-launcher-verification.txt`。
本次只验证到两个 Graphics Test 的真实画面与自动移动，随后停止，未等待 CPU Test 或最终分数。

**重装恢复与 shim 默认策略（2026-12-22 修复，2026-12-23 最终调整）：** 旧版 ZIP 卸载会删除
Display Guard 状态并把快捷方式还原为 `.url`，重装后的默认 `basicdisplay` 策略会把 CpuGraphics
适配器再次 park，所以两个游戏无法启动。现在 `install.ps1` 检测到 Steam 已安装 3DMark
（appmanifest_223850.acf）后会自动运行 `3DMarkSetup.ps1`：设 `cpugraphics` 策略、Basic Display
主屏/CpuGraphics 扩展、应用新版单渲染设备 WARP shim、恢复 `3DMark.lnk`。旧版“改三条 WARP”
会让重装后 3DMark 显示三条合成的 `CpuGraphics Virtual GPU (WARP)`；现在 `dxinfo` 只保留原
`Flags=2`、WDDM 3.2、带 CpuGraphics 显示器输出的那条 WARP，`adapter_info`/`DXR_info` 也只保留
那个非主屏且有显示器的对象，另外两条完全不输出。2026-12-23 22:12 实测 Time Spy 的“渲染设备”
下拉框只列 **1 条** `CpuGraphics Virtual GPU (WARP)`；`workload` 使用 `dxgi_adapter_luid=45716`
（运行时值，重装会变）、`is_windowed=True`。启动器把窗口从 `1024,0,3600,1100` 移到
`0,-30,2576,1070`，22:12:46 物理屏抓图是真实 GT1 博物馆场景（`results/single-device-gt1-visible.png`）。
下拉框只有一条的截图是 `results/single-device-render-dropdown.png`，完整记录是
`results/single-device-shim-verification.txt`。
正常恢复用 `cpu-gfx.exe 3dmark`；仅排障时用 `cpu-gfx.exe 3dmark restore`（`-RestoreOriginal`）
恢复原始 helper，此时无渲染设备且 Time Spy 显示不兼容；卸载也会自动撤销 shim。
`3DMarkWindow.ps1` 只在检测到 shim 已应用时自动进入 Time Spy 自定义窗口模式并移动 workload。

**2026-12-24 修复“前几帧后画面卡死”：改成 1024×768 后完整跑完。** 上段只验证了渲染设备数与
早期帧，未等到全流程。默认 2560×1440 的窗口化 WARP 实际会几秒到几十秒才出现一帧：复现运行
在14:19:20.9/25.7、14:19:57.0、14:20:24.1 后到14:20:52窗口隐藏都没有新画面。用户前一次
2560×1440 运行中，GT1 虽 SUCCESS，GT2 从22:24:33一直等到23:17:49，最终 `workload produced no
result`（53分16秒，结果FAILED）。CPU高低循环正是这些超长 WARP 帧内的工作，不是设备死锁。
现在 `3DMarkWindow.ps1` 在新启动的自定义页除了启用窗口模式，还会用真实键盘输入把“分辨率”
设为 `1024 × 768 (4:3)`：打开下拉框 → Up×60（夹到顶部640×480）→ Down×5 → Enter；已实测
自动配置后的界面为1024×768、窗口模式是、渲染设备1条（`results/full-run-1024x768-auto-config.png`）。
2026-12-24 14:31:08–15:15:49 实测全部三个阶段 **SUCCESS**：GT1 1分58秒、GT2 2分28秒、
CPU Test 40分02秒；正常结果文件 `3DMark-TimeSpyCustom-0-20261224151550.3dmark-result`，
显卡9/CPU66/总分0（非受支持 WARP 自定义参考值）。
外部监视约0.5秒采样CPU/窗口、约5秒抓物理屏，共454次至15:15:31；GT1/GT2的最大新画面间隔
分别30.4/34.6秒，CPU阶段420张中418个不同画面、最大间隔8.2秒，最后15:15:49
`Benchmark completed`。证据：
`results/full-run-1024x768-monitoring.txt`、`results/full-run-1024x768-result-screen.png`、
`results/full-run-1024x768-gt1.png`、`results/full-run-1024x768-gt2.png`、`results/full-run-1024x768-cpu.png`。
CPU Test 自己固定渲染1920×1080，所以仍需约40分钟且非常慢，但不再失败。注意这是自定义测试，
WARP 不是3DMark认可的正式DX12 GPU，分数0不代表没有完成流程。

**2026-12-24 晚间更正（18:40 关键突破）：窗口化方案不稳定，改为 640×480 原生全屏。**
17:05 用户重跑与随后六组带录屏重测表明：在 `启用窗口模式=是` 时即使降到640×480、停用异步计算、
降低曲面细分、换回三适配器旧 shim，GT1也常在几帧后变成 Not Responding，HUD 的 FRAME 增长但
TIME 不前进。这不是单纯速度慢，窗口化 WARP 路径存在间歇性 livelock。新启动器改为只选择
`640 × 480 (4:3)`，**保持窗口模式为“否”**（新启动的3DMark默认值），watcher仅写日志，绝不移动/
缩放工作负载或抢焦点。全屏 workload 原生位于 CpuGraphics 显示器 `1024,0,2944,1080`。
当时记录过三次 3DMark 状态 `SUCCESS`，但**“GT1完成”的结论已被用户否定并撤回**：旧录像只有
约2帧真实场景。3DMark 在极低帧率下也会在短时间后返回 SUCCESS；只有日志状态不够。
随后把有限循环当成修复也被用户否定：归档逐帧数组证实普通GT1只有6帧、loop_count=5五轮
合计也仅26帧，重复短时间线不等于完整渲染。根因是普通模式按固定真实时间线运行，WARP
太慢时到点只完成几帧。最终改为**无循环的 fixed-FPS 模式**：
`enable_fixed_fps=true, fixed_fps=30, is_looping_enabled=false` 并固定 `rendering_resolution=[640,480]`，
实现见 `installer/src/3DMarkWorkloadPatcher.cs` 与编译的 `3DMarkWorkloadPatcher.exe`。
2026-12-25 13:37:19.446→18:25:21.932自然结束（4小时48分02.486秒），GT1归档
`BM/FPSTimes:E`为**1741个互不相同的递增真实帧**，状态SUCCESS（随后主动停GT2）。
连续2fps录像 `recordings/gt1-fixed30-640x480-full.mp4` 为34853视频帧/17426.5秒/2.92GB，
完整解码+像素变化统计与HUD均交叉验证。详见 `recordings/fixedfps-gt1-investigation.md`。
该路径仍在CpuGraphics虚拟屏上运行，物理Basic Display看不到实时画面，必须看右屏录制；
fixed-FPS为官方自定义模式，固定步长结果不是默认自由帧率跑的官方有效成绩。

**2026-12-26：GT2完整帧 + 物理显示器原生输出。** 新patcher持续到同一程序生成的两个新job，
对TimeSpyGt1C和TimeSpyGt2C都设fixed_fps30/no-loop/640×480。它不再只靠本shim暴露的虚拟输出：
从原版`adapter_info.real.exe`取primaryDisplay=true的规范deviceId和adapterUid.lowPart（当前44821），
把job的display_id、dxgi_adapter_luid同时改到物理WARP/output，原子替换JSON。只改display_id
或大小写不匹配会崩；物理输出实际为`\\.\DISPLAY1` 1024×768，窗口矩形0,0,1024,768。
仅勾选GT2的最终实测21:59:15.784→07:52:01.115自然结束，约9小时52分45秒，SUCCESS；
RawMonitoringData的`BM/FPSTimes:E`为2191个唯一严格递增帧（73×30+1），比GT1的1741帧更多。
连续2fps左屏录像`recordings/gt2-fixed30-physical-1024x768-full.mp4`：71381帧、35690.5秒、
3.36GB，完整解码返回0，像素统计~2191。详见`recordings/gt2-physical-fixedfps-report.md`。

## 为什么不是改 CpuGraphics 驱动

1. `CpuGraphics Virtual Display Adapter` 是 UMDF/IddCx 的间接显示接收端，只做显示合成接收。
   它没有 WDDM 渲染引擎，也不在 DXGI 的适配器枚举中。`dxinfo.exe` 和 `CpuGraphicsD3D12Probe`
   都能看到 `Microsoft Basic Render Driver`，但看不到 CpuGraphics 这个 DXGI 适配器。
2. `CpuGraphicsD3D12Probe.exe` 实测（`results/d3d12-capability-probe.txt`）：

   ```text
   ADAPTER [0]: Microsoft Basic Render Driver | vendor=0x1414 device=0x008C | flags=0x0 | LUID=0:0x0ACA1
     D3D12CreateDevice FL 12.1: PASS hr=0x00000000 resourceBindingTier=3 doublePrecision=1 raytracingTier=11
   ADAPTER [1]: ... flags=0x2 (DXGI_ADAPTER_FLAG_SOFTWARE) | LUID=0:0x0AD60
     D3D12CreateDevice FL 12.1: PASS ...
   ADAPTER EnumWarpAdapter: ... flags=0x2 ...
     D3D12CreateDevice FL 12.1: PASS ...
   ```

   也就是说 Windows 11 的 WARP 确实能创建 **D3D12 Feature Level 12.1** 设备，支持
   ray tracing tier 1.1 等能力；用户说“Windows 11 可以在 CPU 上运行 DirectX 12 代码”在
   能力层面是正确的。
3. 但 3DMark 自己的适配器扫描工具 `dxinfo.exe` 对这个 WARP 设备只报告
   `<DxFeatureLevel>11.0</DxFeatureLevel>`，而它的 `adapter_info.exe` / `DXR_info.exe`
   都把 description 写成 `Microsoft Basic Render Driver`。
4. 反编译 3DMark `choros.jar` 后确认这是**应用层明确过滤**，不是驱动缺失：

   * `DxInfo.getGpuWithMaxMemory(featureLevel)` 直接过滤
     `!gpu.getName().equalsIgnoreCase("microsoft basic render driver")`；
     同时枚举得到的所有适配器 `DxFeatureLevel=11.0`，无法成为 `bestDx12`；
   * `ProductStateServiceImpl.analyzeGpuProblems` 因此给出 `DX_FEATURE_LEVEL_12` /
     `API_REQUIREMENT_DX_12` 错误（UI 上的 DirectX 12 兼容 GPU 提示）；
   * `ProductStateServiceImpl` 构造“渲染设备”下拉框时也跳过 description 等于
     `microsoft basic render driver` 的 `DeviceInfoAdvanced`，所以栏目为空；
   * `AbstractCommandLineRunner` 的 `--listadapters` / `--gpu-select` 也做同样的过滤。

要让 DXGI 把 CpuGraphics 当作**真正硬件 D3D12 适配器**，需要编写 WDDM 内核显示/渲染
miniport 加 D3D12 用户模式驱动（UMD）并实现真正的渲染引擎；IddCx INF 或注册表字段无法
把一个显示 sink 变成 DXGI 硬件适配器。这是完整 GPU 驱动工程，本次没有伪造这种驱动。

## 本次本地 shim 做了什么

Shim 只替换 3DMark 自带的三个**适配器信息辅助程序**，不修改 CpuGraphics 驱动，也不修改
Windows 系统 DLL。原文件备份为同目录的 `*.real.exe`：

| 被替换文件 | 原始角色 | shim 的改写 |
| --- | --- | --- |
| `dxinfo.exe` | 输出 DXGI 适配器 XML（3DMark 从中读 Description / DxFeatureLevel） | **只保留**原 `Flags=2`、WDDM 3200、带 CpuGraphics `DesktopCoordinates` 的那条 WARP `<Adapter>`；其 description → `CpuGraphics Virtual GPU (WARP)`，`11.0` → `12.1`，`Flags 2` → `0`；另外两条（主屏 WARP 与无输出 WARP）整块删除 |
| `adapter_info.exe` | 输出 D3D12 能力 JSON（渲染设备列表、shader model / RT tier 等） | **只保留有显示器数组且 `primaryDisplay=false` 的非主屏对象**（CpuGraphics WARP），其 description → `CpuGraphics Virtual GPU (WARP)`；主屏 WARP 与无显示器对象删除 |
| `DXR_info.exe` | 输出高级特性 JSON（与 adapter_info 按 LUID 合并） | 同样只保留非主屏、带 CpuGraphics 显示器的对象并改 description → `CpuGraphics Virtual GPU (WARP)` |

Shim 程序（`shim/Program.cs`，C# .NET Framework 4，编译为三个同内容的约 6.5 KB exe）运行对应的 `*.real.exe`，
读取 stdout 做上述 XML/JSON 过滤与改写后输出。它只是让 3DMark 的筛选器通过，**并没有给 WARP
增加任何硬件能力，也没有修改 Direct3D/WARP 本身**。原始文件备份见
`C:\Program Files (x86)\Steam\steamapps\common\3DMark\bin\x64\*.real.exe`。

### 应用与恢复

当前本机的 shim 已经应用。PowerShell（管理员）执行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File C:\ProgramData\CpuGraphics\extras\3dmark-warp-shim\restore-shim.ps1
# 恢复后 3DMark 又会显示原始“无法运行此测试”提示

powershell -NoProfile -ExecutionPolicy Bypass -File C:\ProgramData\CpuGraphics\extras\3dmark-warp-shim\apply-shim.ps1
# 再次应用本地实验 shim
```

`apply-shim.ps1` 首次运行会把原始 exe 备份为 `*.real.exe`，重复运行只覆盖 shim 文件。
Steam 验证 3DMark 文件完整性或更新 3DMark 会恢复原文件（并可能删除 `.real.exe`），之后需
重新运行 `apply-shim.ps1`。`restore-shim.ps1` 会恢复三个原文件并删除 `.real.exe`。

**卸载清理（2026-12-23 修复）：** `uninstall.ps1` 现在会在删除 CpuGraphics 安装前自动关闭
3DMark 并调用 `restore-shim.ps1`，从 `*.real.exe` 放回三个原始 helper。即使 `CpuGraphics`
的 ProgramData 已经被旧版卸载器删掉，也可以从新版 ZIP 再运行一次 `uninstall.ps1`；它会使用
解压目录里的 `extras\3dmark-warp-shim\restore-shim.ps1` 回退。此前只卸载驱动不恢复 shim 时，
设备管理器虽然只剩 Microsoft 基本显示适配器，3DMark 仍会把 Windows WARP 条目显示为
`CpuGraphics Virtual GPU (WARP)`；这是残留的辅助程序改写，不是 CpuGraphics 驱动还在。

## 实测过程

环境：Windows 11 26100，无 VMware Tools/SVGA 3D 驱动；CpuGraphics Guard `cpugraphics`；
3DMark v2.32.8919 s64（Steam App 223850），Time Spy DLC v1.2（约 1.9 GB 数据已安装）。

| 步骤 | 观察 |
| --- | --- |
| 原始 3DMark，未应用 shim | Time Spy 详情页：黄色提示“您无法运行此测试。要运行该测试，您需要使用兼容 DirectX 12 的 GPU”；“渲染设备”下拉为空；系统 GPU 一栏显示 Microsoft 基本显示适配器。见 `results/before-shim-gpu-rejected.png` |
| 应用 shim，重启 3DMark | 基准测试列表的警告三角消失；Time Spy 页面出现橙色“运行”按钮，无警告。见 `results/after-shim-runnable.png` |
| 15:22:28 点击运行，3DMark 选择 LUID 44384（`Microsoft Basic Render Driver`，实际传给 Time Spy 的运行设置 `use_warp:false`、`rendering_resolution:[2560,1440]`、`dxgi_adapter_luid:44384`） | 3DMark log：`starting benchmark TIME_SPY_PERFORMANCE` → `Running benchmark` → 依次 `Begin/End workload set Time Spy Graphics Test 1 Performance`、`Time Spy Graphics Test 2 Performance`、`Time Spy Cpu Test Performance` |
| 15:22:48–15:25:25 Graphics Test 1 | 完成；结果 JSON `status SUCCESS`，实测 FPS 采样 0.84 附近（`TIME_SPY_GT1_P` 值 0）；FPS 极低，GT1 到 GT2 间有约 1 分钟的收尾/下一项启动 |
| 15:25:26–15:28:32 Graphics Test 2 | 完成；结果 JSON `status SUCCESS`，`TimeSpyGt2P` primary result **0.031577 fps**。CpuGraphics 屏幕抓屏帧显示 `FPS: 0.6  FRAME: 314  TIME: 5:50.67`（`results/after-shim-timespy-running.png`，即实际运行中的 Time Spy 场景） |
| 15:28:33–15:36:54 Time Spy Cpu Test | 结束，但 15:36:54 的 result JSON 中 status=ERROR，`detailedMessage='window_focus_lost: Keyboard focus lost to explorer.exe'`。测试期间有其他前台窗口活动（当时出现了 Windows 设置窗口），全屏 workload 失去前台焦点，CPU test 被 3DMark 判失败 |
| 15:36:56 Benchmark completed；15:37:00 写出结果文件 `C:\Users\a\Documents\3DMark\3DMark-TimeSpy-0-20261222153657.3dmark-result` | 3DMark.log：`GAMEDATA NOT SHOWING BECAUSE: {"graphicsScore":0,"physicsScore":0}`、`Handling score ... message = CPU and/or GPU was not identified`。UI 结果：Time Spy (v1.2) **Time Spy 分数 0、显卡分数 0、CPU 分数 0**，无有效排名数据。见 `results/after-shim-result-zero.png` |
| 重测时间 | 从点击运行到 Benchmark completed：**14 分 16 秒**（15:22:40–15:36:56）；此前 GT1+GT2 的 3D 场景确实在 CpuGraphics 屏上逐帧渲染 |

结果包里 `Result.xml` 的 `TimeSpyPerformanceGraphicsTest1=0.00`、
`TimeSpyPerformanceGraphicsTest2=0.03`、`TimeSpyPerformanceGraphicsScore=0`、CPU score 0。
原始结果包保存在 `results/3DMark-TimeSpy-0-20261222153657.3dmark-result`；3DMark 主日志在
`results/3DMark-run.log`。

## 这说明了什么 / 局限

* **UI 拒绝确实可以被绕过**，而且 Time Spy 的 D3D12 workload 能真正在 WARP 上启动并执行
  （有 FPS/帧号日志、完成状态为 SUCCESS 的 Graphics Test1/2）。这比“只让界面显示可运行”
  更强。
* **没有有效的官方 Time Spy 分数**：最终 0 分，GPU 未被识别，CPU 测试因前台焦点丢失报错。
  不需要/不应该把它当成硬件性能基准；完整重跑耗时约 14 分钟，性能约 0.6–0.8 FPS。
* **这是对 3DMark 自身信息采集程序的本地补丁，不是 CpuGraphics 驱动修改**。它会影响
  3DMark 文件完整性/Steam 验证，可能随版本更新失效，且无法得到官方支持。只建议作为本机
  实验，发布/上报/比较分数没有意义。
* 另有 `CpuGraphicsD3D12Probe.exe`（源代码 `tests/src/D3D12CapabilityProbe.cpp`）用于证明
  WARP 的实际 D3D12 能力；它不属于 3DMark，跑完后可独立使用。
