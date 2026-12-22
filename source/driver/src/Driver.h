#pragma once
//
// CpuGraphics Virtual Display - user-mode indirect display driver (UMDF 2.25).
//
// Derived from Microsoft's Windows-driver-samples IddSampleDriver (MS-PL).
// See LICENSE-Microsoft-IddSampleDriver.txt in this directory.
//

#define NOMINMAX
#include <windows.h>
#include <bugcodes.h>
#include <wudfwdm.h>
#include <wdf.h>
#include <iddcx.h>

#include <dxgi1_5.h>
#include <d3d11_2.h>
#include <avrt.h>
#include <wrl.h>

#include <memory>

namespace Microsoft
{
    namespace WRL
    {
        namespace Wrappers
        {
            // Thread handle wrapper missing from the stock WRL handle wrappers.
            typedef HandleT<HandleTraits::HANDLENullTraits> Thread;
        }
    }
}

namespace CpuGraphics
{
    // The virtual panel's EDID advertises one preferred 1920x1080p60 mode.
    // Extra modes are provided by the driver and are supported by the display
    // sink as scan-out formats; all frames are discarded after composition.
    constexpr UINT kVirtualMonitorCount = 1;
    constexpr size_t kEdidSize = 128;

    struct VirtualMonitorMode
    {
        DWORD Width;
        DWORD Height;
        DWORD VSync;
    };

    // Creates the D3D11 device that IddCx uses for the OS-owned composition
    // surface.  Rendering by OpenGL/Vulkan applications is done by Mesa on
    // the CPU; this device is only how Windows hands us desktop frames.
    struct RenderDevice
    {
        explicit RenderDevice(LUID AdapterLuid);
        HRESULT Init();

        LUID AdapterLuid;
        Microsoft::WRL::ComPtr<IDXGIFactory5> DxgiFactory;
        Microsoft::WRL::ComPtr<IDXGIAdapter1> Adapter;
        Microsoft::WRL::ComPtr<ID3D11Device> Device;
        Microsoft::WRL::ComPtr<ID3D11DeviceContext> DeviceContext;
    };

    // Drains one IddCx swap-chain.  This driver is a display sink: the CPU
    // renderers draw into ordinary Win32 windows, DWM composes those windows,
    // and we release every frame immediately so the OS can recycle it.
    class FrameConsumer
    {
    public:
        FrameConsumer(IDDCX_SWAPCHAIN SwapChain, std::shared_ptr<RenderDevice> Device,
                      HANDLE NewFrameEvent);
        ~FrameConsumer();
        bool IsRunning() const
        {
            return m_hThread.Get() != nullptr && m_hTerminateEvent.Get() != nullptr;
        }

    private:
        static DWORD CALLBACK RunThread(LPVOID Argument);
        void Run();
        void RunCore();

        IDDCX_SWAPCHAIN m_hSwapChain;
        std::shared_ptr<RenderDevice> m_Device;
        HANDLE m_hAvailableBufferEvent;
        Microsoft::WRL::Wrappers::Thread m_hThread;
        Microsoft::WRL::Wrappers::Event m_hTerminateEvent;
    };

    class VirtualAdapter
    {
    public:
        explicit VirtualAdapter(_In_ WDFDEVICE WdfDevice);
        virtual ~VirtualAdapter();

        void InitAdapter();
        void ConnectMonitor(UINT ConnectorIndex);

    protected:
        WDFDEVICE m_WdfDevice;
        IDDCX_ADAPTER m_Adapter;
    };

    class VirtualMonitor
    {
    public:
        explicit VirtualMonitor(_In_ IDDCX_MONITOR Monitor);
        virtual ~VirtualMonitor();

        void AssignSwapChain(IDDCX_SWAPCHAIN SwapChain, LUID RenderAdapter, HANDLE NewFrameEvent);
        void UnassignSwapChain();

    private:
        IDDCX_MONITOR m_Monitor;
        std::unique_ptr<FrameConsumer> m_FrameConsumer;
    };
}
