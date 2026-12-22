// D3D12CapabilityProbe.exe - diagnostic only.
// Enumerates DXGI adapters and asks D3D12 directly what feature levels the
// runtime can create (including the Microsoft Basic Render Driver / WARP).
#define NOMINMAX
#include <windows.h>
#include <dxgi1_4.h>
#include <d3d12.h>
#include <cstdio>
#include <cwchar>

static const wchar_t* kLevels[] = {
    L"12.1", L"12.0", L"11.1", L"11.0", L"10.1", L"10.0"
};
static const D3D_FEATURE_LEVEL kFeatureLevels[] = {
    D3D_FEATURE_LEVEL_12_1, D3D_FEATURE_LEVEL_12_0, D3D_FEATURE_LEVEL_11_1,
    D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0
};

static const wchar_t* LevelName(D3D_FEATURE_LEVEL level)
{
    for (size_t i = 0; i < _countof(kFeatureLevels); ++i)
        if (kFeatureLevels[i] == level) return kLevels[i];
    return L"unknown";
}

static void ProbeAdapter(const wchar_t* label, IDXGIAdapter1* adapter)
{
    DXGI_ADAPTER_DESC1 desc = {};
    if (adapter) {
        adapter->GetDesc1(&desc);
        wprintf(L"ADAPTER %s: %s | vendor=0x%04X device=0x%04X | flags=0x%X%s | LUID=%08lX:%08lX | dedicated=%llu MB shared=%llu MB\n",
            label, desc.Description, desc.VendorId, desc.DeviceId, desc.Flags,
            (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ? L" (DXGI_ADAPTER_FLAG_SOFTWARE)" : L"",
            desc.AdapterLuid.HighPart, desc.AdapterLuid.LowPart,
            (unsigned long long)(desc.DedicatedVideoMemory / 1048576ULL),
            (unsigned long long)(desc.SharedSystemMemory / 1048576ULL));
    } else {
        wprintf(L"ADAPTER %s: <default/null> (D3D12CreateDevice null)\n", label);
    }

    for (size_t i = 0; i < _countof(kFeatureLevels); ++i) {
        ID3D12Device* device = nullptr;
        HRESULT hr = D3D12CreateDevice(adapter, kFeatureLevels[i], IID_PPV_ARGS(&device));
        if (SUCCEEDED(hr) && device) {
            D3D12_FEATURE_DATA_D3D12_OPTIONS options = {};
            HRESULT opt = device->CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS, &options, sizeof(options));
            wprintf(L"  D3D12CreateDevice FL %s: PASS hr=0x%08X", kLevels[i], (unsigned)hr);
            if (SUCCEEDED(opt)) {
                wprintf(L" resourceBindingTier=%d doublePrecision=%d",
                    (int)options.ResourceBindingTier, (int)options.DoublePrecisionFloatShaderOps);
            }
            D3D12_FEATURE_DATA_D3D12_OPTIONS5 options5 = {};
            if (SUCCEEDED(device->CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS5, &options5, sizeof(options5)))) {
                wprintf(L" raytracingTier=%d", (int)options5.RaytracingTier);
            }
            wprintf(L"\n");
            device->Release();
            break;
        }
        wprintf(L"  D3D12CreateDevice FL %s: FAIL hr=0x%08X\n", kLevels[i], (unsigned)hr);
    }
}

int wmain()
{
    wprintf(L"CpuGraphics D3D12 capability probe\n");
    IDXGIFactory4* factory = nullptr;
    HRESULT hr = CreateDXGIFactory1(IID_PPV_ARGS(&factory));
    if (FAILED(hr) || !factory) {
        wprintf(L"CreateDXGIFactory1 FAILED hr=0x%08X\n", (unsigned)hr);
        return 1;
    }
    wprintf(L"DXGI adapters:\n");
    for (UINT index = 0;; ++index) {
        IDXGIAdapter1* adapter = nullptr;
        HRESULT er = factory->EnumAdapters1(index, &adapter);
        if (er == DXGI_ERROR_NOT_FOUND) break;
        if (FAILED(er) || !adapter) {
            wprintf(L"EnumAdapters1[%u] FAILED hr=0x%08X\n", index, (unsigned)er);
            break;
        }
        wchar_t label[32];
        swprintf_s(label, L"[%u]", index);
        ProbeAdapter(label, adapter);
        adapter->Release();
    }

    // Explicitly probe the adapter returned by EnumWarpAdapter. This is the
    // software D3D12 device on Windows 11 when no hardware WDDM GPU exists.
    IDXGIAdapter* warp = nullptr;
    hr = factory->EnumWarpAdapter(IID_PPV_ARGS(&warp));
    if (SUCCEEDED(hr) && warp) {
        ProbeAdapter(L"EnumWarpAdapter", static_cast<IDXGIAdapter1*>(warp));
        warp->Release();
    } else {
        wprintf(L"EnumWarpAdapter FAILED hr=0x%08X\n", (unsigned)hr);
    }
    ProbeAdapter(L"null", nullptr);
    factory->Release();
    return 0;
}
