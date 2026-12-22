# 验证结果目录

这里保留了最终代码在三种状态下的真实验证输出。验证程序会实际创建渲染设备、编译着色器、
把窗口呈现在对应的 Windows 桌面上，并读回屏幕像素。

| 子目录/文件 | 模式 | 说明 |
| --- | --- | --- |
| `results.json`、`mode.txt`、`d3d-warp.txt`（本目录） | `virtual-display` | 普通模式：VMware SVGA 3D 正常，CpuGFX 1080p 虚拟显示器为扩展屏。OpenGL/Vulkan 的 `results.json`；D3D11 探针在 `d3d-warp.txt` 中。`D3D11_HARDWARE_DEVICE` 可用，adapter=VMware SVGA 3D。 |
| `basicdisplay-disabled/` | `basic-display-mesa` | 保持 Display Guard 运行，`pnputil /disable-device` 禁用 VMware SVGA 3D。Guard 停用 CpuGraphics 虚拟显示设备，唯一活动显示为 `Microsoft Basic Display Driver`（1024×768）。OpenGL PASS、Vulkan PASS、D3D11 WARP PASS（`d3d-warp.txt`）；`results.json` 的 `displays` 只有一个 `virtual=false` 的 Basic Display。 |
| `basicdisplay-tools-fallback/` | `basic-display-mesa` | 用 `devcon update C:\Windows\INF\display.inf <VMware 硬件 ID>` 把 VMware 视频设备临时绑到 Microsoft Basic Display Adapter（服务 `BasicDisplay`），模拟 VMware Tools 显示驱动缺失；不是实际卸载 VMware Tools 产品。唯一活动显示为 `Microsoft Basic Display Adapter`，三个后端全部 PASS。 |

每个模式目录里：

* `mode.txt` — `virtual-display` 或 `basic-display-mesa`；
* `results.json` — `CpuGraphicsProbe` 的 OpenGL/Vulkan 检查、实际读取到的颜色、显示适配器列表；
* `d3d-warp.txt` — `CpuGraphicsD3DProbe`：DXGI 适配器、D3D11 hardware 请求结果、WARP 设备与清屏读回；
* `*.ppm` / `*.png` — 窗口帧、离屏帧和桌面抓屏；
* `verify-console.txt` 或 `acceptance.log` — 完整命令输出 / 验收日志；
* `status*.txt` — 该模式下的 `cpu-gfx.exe status` 输出。

`basicdisplay-*` 的结果由 `source/tests/probes/probe-basicdisplay-verify.ps1` 驱动；它在
Basic Display 模式下直接调用真实的 `cpu-gfx.exe verify`，检查退出码和上述文件后，再恢复
VMware 驱动与普通双屏模式。
