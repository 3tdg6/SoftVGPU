/*++

Copyright (c) 2026 CpuGraphics Project contributors
Portions copyright (c) Microsoft Corporation

Abstract:

    CpuGraphics Virtual Display: a single-monitor indirect display driver (IDD)
    for Windows 11 x64.  This is a display sink, not a 3D/WDDM render engine.
    Mesa's llvmpipe and Lavapipe run OpenGL and Vulkan on the CPU in user mode;
    DWM composes their windows through the normal Windows display stack.

    This file is derived from Microsoft's IddSampleDriver sample, which is
    licensed under the Microsoft Public License (MS-PL). See the adjacent
    LICENSE-Microsoft-IddSampleDriver.txt.

Environment:

    User Mode, UMDF 2.25, IddCx 1.6 headers (1.4 minimum / IddCx0102 extension)

--*/

#include "Driver.h"
#include "CpuGraphicsEdid.h"

#include <cstring>
#include <new>

using namespace CpuGraphics;
using namespace Microsoft::WRL;

namespace
{
    // EDID's detailed timing is 1920x1080p60.  The remaining modes are
    // driver-provided virtual-panel modes; all are accepted by the sink.
    constexpr VirtualMonitorMode kModes[] =
    {
        { 1920, 1080, 60 }, // index 0: preferred, described by EDID
        { 1600,  900, 60 },
        { 1366,  768, 60 },
        { 1280,  720, 60 },
        { 1024,  768, 60 },
    };
    constexpr UINT kModeCount = static_cast<UINT>(ARRAYSIZE(kModes));
    constexpr UINT kPreferredModeIndex = 0;

    // Stable container ID so the virtual panel keeps its identity across
    // restarts (important for Windows display layout and per-monitor DPI).
    constexpr GUID kMonitorContainerId =
        { 0x8e2d0b37, 0x1c54, 0x4f3c, { 0x9e, 0x2d, 0x4f, 0x0a, 0x5c, 0x7b, 0x6a, 0x11 } };

    struct AdapterContextWrapper
    {
        VirtualAdapter* pContext;

        void Cleanup()
        {
            delete pContext;
            pContext = nullptr;
        }
    };

    struct MonitorContextWrapper
    {
        VirtualMonitor* pContext;

        void Cleanup()
        {
            delete pContext;
            pContext = nullptr;
        }
    };

    WDF_DECLARE_CONTEXT_TYPE(AdapterContextWrapper);
    WDF_DECLARE_CONTEXT_TYPE(MonitorContextWrapper);
}

extern "C" DRIVER_INITIALIZE DriverEntry;

EVT_WDF_DRIVER_DEVICE_ADD CpuGraphicsDeviceAdd;
EVT_WDF_DEVICE_D0_ENTRY CpuGraphicsDeviceD0Entry;

EVT_IDD_CX_ADAPTER_INIT_FINISHED CpuGraphicsAdapterInitFinished;
EVT_IDD_CX_ADAPTER_COMMIT_MODES CpuGraphicsAdapterCommitModes;

EVT_IDD_CX_PARSE_MONITOR_DESCRIPTION CpuGraphicsParseMonitorDescription;
EVT_IDD_CX_MONITOR_GET_DEFAULT_DESCRIPTION_MODES CpuGraphicsMonitorGetDefaultModes;
EVT_IDD_CX_MONITOR_QUERY_TARGET_MODES CpuGraphicsMonitorQueryModes;

EVT_IDD_CX_MONITOR_ASSIGN_SWAPCHAIN CpuGraphicsMonitorAssignSwapChain;
EVT_IDD_CX_MONITOR_UNASSIGN_SWAPCHAIN CpuGraphicsMonitorUnassignSwapChain;

namespace
{
    void FillSignalInfo(DISPLAYCONFIG_VIDEO_SIGNAL_INFO& Mode, DWORD Width, DWORD Height,
                        DWORD VSync, bool MonitorMode)
    {
        Mode.totalSize.cx = Mode.activeSize.cx = Width;
        Mode.totalSize.cy = Mode.activeSize.cy = Height;

        Mode.AdditionalSignalInfo.vSyncFreqDivider = MonitorMode ? 0 : 1;
        Mode.AdditionalSignalInfo.videoStandard = 255;

        Mode.vSyncFreq.Numerator = VSync;
        Mode.vSyncFreq.Denominator = 1;
        Mode.hSyncFreq.Numerator = VSync * Height;
        Mode.hSyncFreq.Denominator = 1;

        Mode.scanLineOrdering = DISPLAYCONFIG_SCANLINE_ORDERING_PROGRESSIVE;
        Mode.pixelRate = static_cast<UINT64>(VSync) * Width * Height;
    }

    IDDCX_MONITOR_MODE CreateMonitorMode(const VirtualMonitorMode& Source,
                                         IDDCX_MONITOR_MODE_ORIGIN Origin)
    {
        IDDCX_MONITOR_MODE Mode = {};
        Mode.Size = sizeof(Mode);
        Mode.Origin = Origin;
        FillSignalInfo(Mode.MonitorVideoSignalInfo, Source.Width, Source.Height, Source.VSync, true);
        return Mode;
    }

    IDDCX_TARGET_MODE CreateTargetMode(const VirtualMonitorMode& Source)
    {
        IDDCX_TARGET_MODE Mode = {};
        Mode.Size = sizeof(Mode);
        FillSignalInfo(Mode.TargetVideoSignalInfo.targetVideoSignalInfo,
                       Source.Width, Source.Height, Source.VSync, false);
        return Mode;
    }
}

extern "C" BOOL WINAPI DllMain(_In_ HINSTANCE hInstance, _In_ DWORD dwReason,
                               _In_opt_ LPVOID lpReserved)
{
    UNREFERENCED_PARAMETER(hInstance);
    UNREFERENCED_PARAMETER(lpReserved);
    UNREFERENCED_PARAMETER(dwReason);
    return TRUE;
}

_Use_decl_annotations_
extern "C" NTSTATUS DriverEntry(PDRIVER_OBJECT pDriverObject, PUNICODE_STRING pRegistryPath)
{
    WDF_DRIVER_CONFIG Config;
    WDF_OBJECT_ATTRIBUTES Attributes;

    WDF_OBJECT_ATTRIBUTES_INIT(&Attributes);
    WDF_DRIVER_CONFIG_INIT(&Config, CpuGraphicsDeviceAdd);

    return WdfDriverCreate(pDriverObject, pRegistryPath, &Attributes, &Config, WDF_NO_HANDLE);
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsDeviceAdd(WDFDRIVER Driver, PWDFDEVICE_INIT pDeviceInit)
{
    UNREFERENCED_PARAMETER(Driver);

    WDF_PNPPOWER_EVENT_CALLBACKS PnpPowerCallbacks;
    WDF_PNPPOWER_EVENT_CALLBACKS_INIT(&PnpPowerCallbacks);
    PnpPowerCallbacks.EvtDeviceD0Entry = CpuGraphicsDeviceD0Entry;
    WdfDeviceInitSetPnpPowerEventCallbacks(pDeviceInit, &PnpPowerCallbacks);

    IDD_CX_CLIENT_CONFIG IddConfig;
    IDD_CX_CLIENT_CONFIG_INIT(&IddConfig);
    IddConfig.EvtIddCxAdapterInitFinished = CpuGraphicsAdapterInitFinished;
    IddConfig.EvtIddCxParseMonitorDescription = CpuGraphicsParseMonitorDescription;
    IddConfig.EvtIddCxMonitorGetDefaultDescriptionModes = CpuGraphicsMonitorGetDefaultModes;
    IddConfig.EvtIddCxMonitorQueryTargetModes = CpuGraphicsMonitorQueryModes;
    IddConfig.EvtIddCxAdapterCommitModes = CpuGraphicsAdapterCommitModes;
    IddConfig.EvtIddCxMonitorAssignSwapChain = CpuGraphicsMonitorAssignSwapChain;
    IddConfig.EvtIddCxMonitorUnassignSwapChain = CpuGraphicsMonitorUnassignSwapChain;

    NTSTATUS Status = IddCxDeviceInitConfig(pDeviceInit, &IddConfig);
    if (!NT_SUCCESS(Status))
    {
        return Status;
    }

    WDF_OBJECT_ATTRIBUTES Attr;
    WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(&Attr, AdapterContextWrapper);
    Attr.EvtCleanupCallback = [](WDFOBJECT Object)
    {
        auto* pContext = WdfObjectGet_AdapterContextWrapper(Object);
        if (pContext)
        {
            pContext->Cleanup();
        }
    };

    WDFDEVICE Device = nullptr;
    Status = WdfDeviceCreate(&pDeviceInit, &Attr, &Device);
    if (!NT_SUCCESS(Status))
    {
        return Status;
    }

    Status = IddCxDeviceInitialize(Device);
    if (!NT_SUCCESS(Status))
    {
        return Status;
    }

    auto* pContext = WdfObjectGet_AdapterContextWrapper(Device);
    pContext->pContext = new (std::nothrow) VirtualAdapter(Device);
    if (pContext->pContext == nullptr)
    {
        return STATUS_INSUFFICIENT_RESOURCES;
    }

    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsDeviceD0Entry(WDFDEVICE Device, WDF_POWER_DEVICE_STATE PreviousState)
{
    UNREFERENCED_PARAMETER(PreviousState);

    auto* pContext = WdfObjectGet_AdapterContextWrapper(Device);
    pContext->pContext->InitAdapter();
    return STATUS_SUCCESS;
}

// ---------------------------------------------------------------------------
// RenderDevice
// ---------------------------------------------------------------------------

RenderDevice::RenderDevice(LUID AdapterLuid) : AdapterLuid(AdapterLuid)
{
}

HRESULT RenderDevice::Init()
{
    // Do not cache the factory: the OS may replace the render adapter while
    // the display is active (e.g. GPU driver restart or WARP fallback).
    HRESULT hr = CreateDXGIFactory2(0, IID_PPV_ARGS(&DxgiFactory));
    if (FAILED(hr))
    {
        return hr;
    }

    hr = DxgiFactory->EnumAdapterByLuid(AdapterLuid, IID_PPV_ARGS(&Adapter));
    if (FAILED(hr))
    {
        return hr;
    }

    // BGRA support is required by the WHQL display tests and by IddCx.
    hr = D3D11CreateDevice(Adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                           D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
                           &Device, nullptr, &DeviceContext);
    return hr;
}

// ---------------------------------------------------------------------------
// FrameConsumer
// ---------------------------------------------------------------------------

FrameConsumer::FrameConsumer(IDDCX_SWAPCHAIN SwapChain, std::shared_ptr<RenderDevice> Device,
                             HANDLE NewFrameEvent)
    : m_hSwapChain(SwapChain), m_Device(std::move(Device)),
      m_hAvailableBufferEvent(NewFrameEvent)
{
    m_hTerminateEvent.Attach(CreateEventW(nullptr, FALSE, FALSE, nullptr));
    if (m_hTerminateEvent.Get() != nullptr)
    {
        m_hThread.Attach(CreateThread(nullptr, 0, RunThread, this, 0, nullptr));
    }
}

FrameConsumer::~FrameConsumer()
{
    SetEvent(m_hTerminateEvent.Get());
    if (m_hThread.Get() != nullptr)
    {
        WaitForSingleObject(m_hThread.Get(), INFINITE);
    }
}

DWORD CALLBACK FrameConsumer::RunThread(LPVOID Argument)
{
    reinterpret_cast<FrameConsumer*>(Argument)->Run();
    return 0;
}

void FrameConsumer::Run()
{
    // Ask MMCSS to favor the compositor-draining thread under CPU load.
    DWORD AvTask = 0;
    HANDLE AvTaskHandle = AvSetMmThreadCharacteristicsW(L"Distribution", &AvTask);

    RunCore();

    // Deleting the swap-chain lets IddCx create a new one if the session or
    // composition device changes. The object is owned by the monitor thread.
    WdfObjectDelete(reinterpret_cast<WDFOBJECT>(m_hSwapChain));
    m_hSwapChain = nullptr;

    if (AvTaskHandle != nullptr)
    {
        AvRevertMmThreadCharacteristics(AvTaskHandle);
    }
}

void FrameConsumer::RunCore()
{
    ComPtr<IDXGIDevice> DxgiDevice;
    HRESULT hr = m_Device->Device.As(&DxgiDevice);
    if (FAILED(hr))
    {
        return;
    }

    IDARG_IN_SWAPCHAINSETDEVICE SetDevice = {};
    SetDevice.pDevice = DxgiDevice.Get();
    hr = IddCxSwapChainSetDevice(m_hSwapChain, &SetDevice);
    if (FAILED(hr))
    {
        return;
    }

    for (;;)
    {
        ComPtr<IDXGIResource> AcquiredBuffer;
        IDARG_OUT_RELEASEANDACQUIREBUFFER Buffer = {};
        hr = IddCxSwapChainReleaseAndAcquireBuffer(m_hSwapChain, &Buffer);

        if (hr == E_PENDING)
        {
            HANDLE WaitHandles[] = { m_hAvailableBufferEvent, m_hTerminateEvent.Get() };
            DWORD WaitResult = WaitForMultipleObjects(ARRAYSIZE(WaitHandles), WaitHandles,
                                                      FALSE, 16);
            if (WaitResult == WAIT_OBJECT_0 || WaitResult == WAIT_TIMEOUT)
            {
                continue;
            }
            if (WaitResult == WAIT_OBJECT_0 + 1)
            {
                break;
            }
            hr = HRESULT_FROM_WIN32(WaitResult);
            break;
        }
        if (SUCCEEDED(hr))
        {
            // The OS owns the pixels in this D3D surface. CpuGraphics is a
            // scan-out sink, so hold it only long enough to release it.
            AcquiredBuffer.Attach(Buffer.MetaData.pSurface);
            AcquiredBuffer.Reset();

            hr = IddCxSwapChainFinishedProcessingFrame(m_hSwapChain);
            if (FAILED(hr))
            {
                break;
            }
            continue;
        }

        // Abandoned swap-chain (display topology change, access lost, ...).
        break;
    }
}

// ---------------------------------------------------------------------------
// VirtualAdapter
// ---------------------------------------------------------------------------

VirtualAdapter::VirtualAdapter(_In_ WDFDEVICE WdfDevice) : m_WdfDevice(WdfDevice)
{
    m_Adapter = nullptr;
}

VirtualAdapter::~VirtualAdapter()
{
}

void VirtualAdapter::InitAdapter()
{
    IDDCX_ADAPTER_CAPS AdapterCaps = {};
    AdapterCaps.Size = sizeof(AdapterCaps);
    AdapterCaps.MaxMonitorsSupported = kVirtualMonitorCount;
    AdapterCaps.EndPointDiagnostics.Size = sizeof(AdapterCaps.EndPointDiagnostics);
    AdapterCaps.EndPointDiagnostics.GammaSupport = IDDCX_FEATURE_IMPLEMENTATION_NONE;
    AdapterCaps.EndPointDiagnostics.TransmissionType = IDDCX_TRANSMISSION_TYPE_WIRED_OTHER;
    AdapterCaps.EndPointDiagnostics.pEndPointFriendlyName = L"CpuGraphics Virtual Display";
    AdapterCaps.EndPointDiagnostics.pEndPointManufacturerName = L"CpuGraphics Project";
    AdapterCaps.EndPointDiagnostics.pEndPointModelName = L"CpuGraphics Virtual Display";

    IDDCX_ENDPOINT_VERSION Version = {};
    Version.Size = sizeof(Version);
    Version.MajorVer = 1;
    Version.MinorVer = 0;
    AdapterCaps.EndPointDiagnostics.pFirmwareVersion = &Version;
    AdapterCaps.EndPointDiagnostics.pHardwareVersion = &Version;

    WDF_OBJECT_ATTRIBUTES Attr;
    WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(&Attr, AdapterContextWrapper);

    IDARG_IN_ADAPTER_INIT AdapterInit = {};
    AdapterInit.WdfDevice = m_WdfDevice;
    AdapterInit.pCaps = &AdapterCaps;
    AdapterInit.ObjectAttributes = &Attr;

    IDARG_OUT_ADAPTER_INIT AdapterInitOut = {};
    NTSTATUS Status = IddCxAdapterInitAsync(&AdapterInit, &AdapterInitOut);
    if (NT_SUCCESS(Status))
    {
        m_Adapter = AdapterInitOut.AdapterObject;
        auto* pContext = WdfObjectGet_AdapterContextWrapper(m_Adapter);
        pContext->pContext = this;
    }
}

void VirtualAdapter::ConnectMonitor(UINT ConnectorIndex)
{
    if (ConnectorIndex >= kVirtualMonitorCount)
    {
        return;
    }

    WDF_OBJECT_ATTRIBUTES Attr;
    WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(&Attr, MonitorContextWrapper);
    Attr.EvtCleanupCallback = [](WDFOBJECT Object)
    {
        auto* pContext = WdfObjectGet_MonitorContextWrapper(Object);
        if (pContext)
        {
            pContext->Cleanup();
        }
    };

    IDDCX_MONITOR_INFO MonitorInfo = {};
    MonitorInfo.Size = sizeof(MonitorInfo);
    MonitorInfo.MonitorType = DISPLAYCONFIG_OUTPUT_TECHNOLOGY_HDMI;
    MonitorInfo.ConnectorIndex = ConnectorIndex;
    MonitorInfo.MonitorContainerId = kMonitorContainerId;
    MonitorInfo.MonitorDescription.Size = sizeof(MonitorInfo.MonitorDescription);
    MonitorInfo.MonitorDescription.Type = IDDCX_MONITOR_DESCRIPTION_TYPE_EDID;
    MonitorInfo.MonitorDescription.DataSize = static_cast<UINT>(kEdidSize);
    MonitorInfo.MonitorDescription.pData = const_cast<BYTE*>(kCpuGraphicsEdid);

    IDARG_IN_MONITORCREATE MonitorCreate = {};
    MonitorCreate.ObjectAttributes = &Attr;
    MonitorCreate.pMonitorInfo = &MonitorInfo;

    IDARG_OUT_MONITORCREATE MonitorCreateOut = {};
    NTSTATUS Status = IddCxMonitorCreate(m_Adapter, &MonitorCreate, &MonitorCreateOut);
    if (!NT_SUCCESS(Status))
    {
        return;
    }

    auto* pMonitorContext = WdfObjectGet_MonitorContextWrapper(MonitorCreateOut.MonitorObject);
    pMonitorContext->pContext = new (std::nothrow) VirtualMonitor(MonitorCreateOut.MonitorObject);
    if (pMonitorContext->pContext == nullptr)
    {
        WdfObjectDelete(MonitorCreateOut.MonitorObject);
        return;
    }

    IDARG_OUT_MONITORARRIVAL ArrivalOut = {};
    IddCxMonitorArrival(MonitorCreateOut.MonitorObject, &ArrivalOut);
}

// ---------------------------------------------------------------------------
// VirtualMonitor
// ---------------------------------------------------------------------------

VirtualMonitor::VirtualMonitor(_In_ IDDCX_MONITOR Monitor) : m_Monitor(Monitor)
{
}

VirtualMonitor::~VirtualMonitor()
{
    m_FrameConsumer.reset();
}

void VirtualMonitor::AssignSwapChain(IDDCX_SWAPCHAIN SwapChain, LUID RenderAdapter,
                                     HANDLE NewFrameEvent)
{
    m_FrameConsumer.reset();

    auto Device = std::make_shared<RenderDevice>(RenderAdapter);
    if (FAILED(Device->Init()))
    {
        // Returning the swap-chain to IddCx makes it retry later, for example
        // after the compositor has switched render adapters.
        WdfObjectDelete(SwapChain);
        return;
    }

    auto Consumer = std::unique_ptr<FrameConsumer>(
        new (std::nothrow) FrameConsumer(SwapChain, Device, NewFrameEvent));
    if (!Consumer || !Consumer->IsRunning())
    {
        WdfObjectDelete(SwapChain);
        return;
    }
    m_FrameConsumer = std::move(Consumer);
}

void VirtualMonitor::UnassignSwapChain()
{
    m_FrameConsumer.reset();
}

// ---------------------------------------------------------------------------
// IddCx callbacks
// ---------------------------------------------------------------------------

_Use_decl_annotations_
NTSTATUS CpuGraphicsAdapterInitFinished(IDDCX_ADAPTER AdapterObject,
                                        const IDARG_IN_ADAPTER_INIT_FINISHED* pInArgs)
{
    auto* pContext = WdfObjectGet_AdapterContextWrapper(AdapterObject);
    if (pContext != nullptr && pContext->pContext != nullptr &&
        NT_SUCCESS(pInArgs->AdapterInitStatus))
    {
        for (UINT i = 0; i < kVirtualMonitorCount; ++i)
        {
            pContext->pContext->ConnectMonitor(i);
        }
    }
    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsAdapterCommitModes(IDDCX_ADAPTER AdapterObject,
                                       const IDARG_IN_COMMITMODES* pInArgs)
{
    UNREFERENCED_PARAMETER(AdapterObject);
    UNREFERENCED_PARAMETER(pInArgs);
    // The sink accepts every mode in kModes. No hardware reconfiguration is
    // needed; IddCx re-creates the swap-chain if the topology changes.
    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsParseMonitorDescription(
    const IDARG_IN_PARSEMONITORDESCRIPTION* pInArgs,
    IDARG_OUT_PARSEMONITORDESCRIPTION* pOutArgs)
{
    pOutArgs->MonitorModeBufferOutputCount = kModeCount;

    if (pInArgs->MonitorModeBufferInputCount == 0)
    {
        return STATUS_SUCCESS;
    }
    if (pInArgs->MonitorModeBufferInputCount < kModeCount)
    {
        return STATUS_BUFFER_TOO_SMALL;
    }
    if (pInArgs->MonitorDescription.DataSize != kEdidSize ||
        pInArgs->MonitorDescription.pData == nullptr ||
        memcmp(pInArgs->MonitorDescription.pData, kCpuGraphicsEdid, kEdidSize) != 0)
    {
        return STATUS_INVALID_PARAMETER;
    }

    for (UINT i = 0; i < kModeCount; ++i)
    {
        pInArgs->pMonitorModes[i] =
            CreateMonitorMode(kModes[i], IDDCX_MONITOR_MODE_ORIGIN_MONITORDESCRIPTOR);
    }
    pOutArgs->PreferredMonitorModeIdx = kPreferredModeIndex;
    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsMonitorGetDefaultModes(
    IDDCX_MONITOR MonitorObject, const IDARG_IN_GETDEFAULTDESCRIPTIONMODES* pInArgs,
    IDARG_OUT_GETDEFAULTDESCRIPTIONMODES* pOutArgs)
{
    UNREFERENCED_PARAMETER(MonitorObject);

    pOutArgs->DefaultMonitorModeBufferOutputCount = kModeCount;
    if (pInArgs->DefaultMonitorModeBufferInputCount == 0)
    {
        return STATUS_SUCCESS;
    }
    if (pInArgs->DefaultMonitorModeBufferInputCount < kModeCount)
    {
        return STATUS_BUFFER_TOO_SMALL;
    }

    for (UINT i = 0; i < kModeCount; ++i)
    {
        pInArgs->pDefaultMonitorModes[i] =
            CreateMonitorMode(kModes[i], IDDCX_MONITOR_MODE_ORIGIN_DRIVER);
    }
    pOutArgs->PreferredMonitorModeIdx = kPreferredModeIndex;
    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsMonitorQueryModes(IDDCX_MONITOR MonitorObject,
                                      const IDARG_IN_QUERYTARGETMODES* pInArgs,
                                      IDARG_OUT_QUERYTARGETMODES* pOutArgs)
{
    UNREFERENCED_PARAMETER(MonitorObject);

    pOutArgs->TargetModeBufferOutputCount = kModeCount;
    if (pInArgs->TargetModeBufferInputCount >= kModeCount)
    {
        for (UINT i = 0; i < kModeCount; ++i)
        {
            pInArgs->pTargetModes[i] = CreateTargetMode(kModes[i]);
        }
    }
    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsMonitorAssignSwapChain(IDDCX_MONITOR MonitorObject,
                                           const IDARG_IN_SETSWAPCHAIN* pInArgs)
{
    auto* pContext = WdfObjectGet_MonitorContextWrapper(MonitorObject);
    if (pContext == nullptr || pContext->pContext == nullptr)
    {
        return STATUS_INVALID_STATE_TRANSITION;
    }
    pContext->pContext->AssignSwapChain(pInArgs->hSwapChain, pInArgs->RenderAdapterLuid,
                                        pInArgs->hNextSurfaceAvailable);
    return STATUS_SUCCESS;
}

_Use_decl_annotations_
NTSTATUS CpuGraphicsMonitorUnassignSwapChain(IDDCX_MONITOR MonitorObject)
{
    auto* pContext = WdfObjectGet_MonitorContextWrapper(MonitorObject);
    if (pContext != nullptr && pContext->pContext != nullptr)
    {
        pContext->pContext->UnassignSwapChain();
    }
    return STATUS_SUCCESS;
}
