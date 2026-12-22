# FurMark 2 在 CpuGraphics 虚拟显示器上的实测

这里记录了 2026-12-21 在本机（Windows 11 Enterprise LTSC 26100 / VMware SVGA 3D 虚拟机）用
**Geeks3D FurMark 2.11.0.4** 在 CpuGraphics 虚拟显示器上实际渲染的结果，并附带可重复运行的
抓屏脚本。FurMark 本身的二进制文件不随本包分发；请从 Geeks3D 官方下载：
<https://www.geeks3d.com/furmark/downloads/>。

官方 win64 ZIP 的 SHA-256（Geeks3D 下载页给出，本机下载后已核对一致）：
`668EE78FF358CA164C43C86DF84796AB48DD34E694B5C9904CD68CB7697F412F`。

## 先确认驱动在工作

1. 在 Windows「设置 → 系统 → 显示」中应看到第二台显示器 **CpuGFX 1080p**（1920×1080）。
   如果长时间空闲后只剩一块屏幕，可运行 `DisplaySwitch.exe /extend`，或在显示设置里选择
   “扩展这些显示器”。
2. 运行 `C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe status`，应看到：

   ```text
   Display adapter: OK  CpuGraphics Virtual Display Adapter  [ROOT\DISPLAY\0000]  driver=1.0.0.0 problem=0
   Virtual monitor: OK  Generic Monitor (CpuGFX 1080p)  [DISPLAY\CPG0C01\...]
   Active desktop displays: 2 (expected 2 with CpuGFX attached)
   WUDFHost running: True
   System32\mesadrv.dll present: True; matches CpuGraphics Mesa: True
   Vulkan Lavapipe ICD registered: True
   ```

3. 运行 `C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe verify`。它会让 OpenGL 与 Vulkan
   各自渲染并呈现一个着色器棋盘格到虚拟显示器，再抓屏逐像素校验。退出码 0 且 OpenGL/Vulkan
   都显示 PASS 即正常。
4. FurMark 自身的命令行也能确认 CPU 渲染器：

   ```text
   furmark.exe --glinfo
     GL_VENDOR: Mesa
     GL_RENDERER: llvmpipe (LLVM 23.1.7, 256 bits)
     GL_VERSION: 4.6 (Compatibility Profile) Mesa 26.3.2 (git-fe31263565)

   furmark.exe --vkinfo
     [ Vulkan info ]
     - # of devices: 1
     - [device 0]
      - name: llvmpipe (LLVM 23.1.7, 256 bits)
      - API version: 1.4.363
   ```

## 用附带的脚本复跑 FurMark

`Run-FurMarkOnVirtualDisplay.ps1` 会启动 FurMark 的 demo 进程，只选择该进程的
`gmWindow3DClass` 3D 窗口（不会动 FurMark 的控制面板 GUI 窗口），把它移动到 CpuGraphics
虚拟显示器中央，在指定时间点用独立的 `CpuGraphicsCapture.exe` 抓取整个虚拟显示器和 3D 窗口。
抓屏使用独立进程并带 8 秒超时，避免 GDI 抓屏在软件渲染器繁忙时卡住渲染流程。若发现当前桌面
拓扑没有第二块屏幕，脚本会先执行 `DisplaySwitch.exe /extend`。

从分发包根目录运行（路径按实际 FurMark 位置修改）：

```powershell
powershell -ExecutionPolicy Bypass -File .\extras\furmark\Run-FurMarkOnVirtualDisplay.ps1 `
  -FurMarkExe "C:\Tools\FurMark_win64\furmark.exe" `
  -OutputDir "$env:TEMP\FurMark-GL-CpuGFX" -Label furmark-gl `
  -FurMarkArgs "--demo furmark-gl --width 960 --height 540 --max-time 24 --vsync 0 --print-render-speed --disable-demo-options" `
  -TimeoutSeconds 50 -CaptureAt "10,16,23,29"
```

把示例中的 `furmark-gl` 换成 `furmark-vk` 即可跑 Vulkan demo：

```powershell
powershell -ExecutionPolicy Bypass -File .\extras\furmark\Run-FurMarkOnVirtualDisplay.ps1 `
  -FurMarkExe "C:\Tools\FurMark_win64\furmark.exe" `
  -OutputDir "$env:TEMP\FurMark-VK-CpuGFX" -Label furmark-vk `
  -FurMarkArgs "--demo furmark-vk --width 960 --height 540 --max-time 24 --vsync 0 --print-render-speed --disable-demo-options" `
  -TimeoutSeconds 50 -CaptureAt "10,16,23,29"
```

输出包括：`*-stdout.txt`、`*-furmark-log.txt`、`*-scores-maxtime.csv`、`*-summary.txt`、
`*-tNN-virtual-display.bmp`（整个 1920×1080 虚拟显示器的桌面抓屏）和
`*-tNN-window.bmp`（FurMark 3D 窗口）。BMP 可用画图或 Pillow 转成 PNG。
`build-capture.ps1` + `src/ScreenCapture.cpp` 是抓屏辅助程序的源码（需项目 `vendor` 工具链）。

## 本机实测结果

两次都是 960×540、关闭 demo 设置面板（`--disable-demo-options`）、关闭垂直同步（`--vsync 0`），
使用 FurMark 自带的 Fur 毛皮圆环压力场景。窗口被放到虚拟显示器内部：
`1954,250 – 2930,829`（虚拟显示器区域为 `1482,0 – 3402,1080`）。

| 项目 | FurMark (GL) | FurMark (VK) |
| --- | --- | --- |
| FurMark 版本 | 2.11.0.4 | 2.11.0.4 |
| 渲染 API | OpenGL 4.6 Compatibility, Mesa 26.3.2 | Vulkan 1.4.363 |
| 渲染器 | `llvmpipe (LLVM 23.1.7, 256 bits)` | `llvmpipe (LLVM 23.1.7, 256 bits)` |
| 分辨率 / 时长 | 960×540 / 24.44 秒 | 960×540 / 24.59 秒 |
| 实际渲染帧数 | 8 帧（首帧后约 3.3 秒/帧） | 7 帧（约 3.8–4.3 秒/帧） |
| 吞吐（换算） | 约 0.29 FPS | 约 0.24 FPS |
| 进程 CPU 时间（累计） | 119.5 秒 / 30 秒墙钟，约 4 核平均 | 118.6 秒 / 29.2 秒墙钟，约 4.06 核平均 |
| 峰值工作集 | 238 MB | 307 MB |
| 结果 | 场景完成、正常退出、3 组抓屏成功 | 场景完成、正常退出、3 组抓屏成功 |

FurMark 的 `_scores_maxtime.csv` 把平均 FPS 四舍五入为整数，所以小于 0.5 FPS 时显示 `0`；
帧间隔时间在 FurMark 日志、stdout 和截图标题栏中可见。以上帧数和耗时来自
`results/furmark-*-stdout.txt` 与 `results/furmark-*-furmark-log.txt`；CPU 时间来自运行器的
summary（统计的是 `furmark.exe` 进程的 `TotalProcessorTime` 增量）。

截图证据：

* `results/furmark-opengl-virtual-display.png` —— 整个 1920×1080 虚拟显示器抓屏，FurMark 毛皮
  圆环位于虚拟显示器中央；标题栏显示 `FurMark (GL) ... llvmpipe (LLVM 23.1.7, 256 bits)`，
  OSI 面板显示 `OpenGL 4.6 (Compatibility Profile) Mesa 26.3.2`。
* `results/furmark-opengl-window.png` —— OpenGL 3D 窗口抓屏（976×579），更清楚地显示毛皮圆环、
  帧时间 3270 ms、帧数、渲染器。
* `results/furmark-vulkan-virtual-display.png` —— 虚拟显示器整体抓屏，标题栏显示
  `FurMark (VK) ... llvmpipe ...`，OSI 显示 `Vulkan 1.4.363`。
* `results/furmark-vulkan-window.png` —— Vulkan 3D 窗口抓屏，显示 `FurMark (VK)`、帧数和帧时间。

这些是纯 CPU 软件渲染的实测吞吐：FurMark 场景在 CPU 上非常重，960×540 约 3–4 秒一帧，
因此请把它当作“确实在虚拟显示器上完成了软件 3D 渲染”的证明，而不是硬件显卡性能成绩。
