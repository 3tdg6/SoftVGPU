// Direct3D 11 software-renderer probe for CpuGraphics's Basic Display mode.
//
// Microsoft Basic Display Driver is a display-only KMDOD. Direct3D rendering
// without a hardware WDDM GPU is provided by Microsoft Basic Render Driver
// through D3D_DRIVER_TYPE_WARP. This program creates a WARP device, clears a
// render target, reads the pixels back and reports whether hardware device
// creation is available as well. It does not require the CpuGraphics virtual
// display or VMware Tools.
//
// Usage: CpuGraphicsD3DProbe.exe
// Exit code 0 = WARP device creation + render/readback succeeded.

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <wrl/client.h>

#include <cmath>
#include <cstdio>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace
{
    static const char* HrText(HRESULT hr, char (&buffer)[24])
    {
        std::snprintf(buffer, sizeof(buffer), "0x%08X", static_cast<unsigned int>(hr));
        return buffer;
    }

    static bool AdapterName(ID3D11Device* device, char (&name)[256])
    {
        name[0] = '\0';
        ComPtr<IDXGIDevice> dxgiDevice;
        ComPtr<IDXGIAdapter> adapter;
        if (!device || FAILED(device->QueryInterface(IID_PPV_ARGS(&dxgiDevice))) ||
            FAILED(dxgiDevice->GetAdapter(&adapter)))
        {
            return false;
        }
        DXGI_ADAPTER_DESC desc = {};
        if (FAILED(adapter->GetDesc(&desc))) return false;
        WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, name, 256, nullptr, nullptr);
        return true;
    }

    struct DeviceAttempt
    {
        HRESULT hr = E_FAIL;
        D3D_FEATURE_LEVEL level = static_cast<D3D_FEATURE_LEVEL>(0);
        ComPtr<ID3D11Device> device;
        ComPtr<ID3D11DeviceContext> context;
        char adapter[256] = {};
    };

    static DeviceAttempt TryCreate(D3D_DRIVER_TYPE type)
    {
        DeviceAttempt result;
        D3D_FEATURE_LEVEL levels[] = {
            D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0,
            D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0
        };
        result.hr = D3D11CreateDevice(nullptr, type, nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
            &result.device, &result.level, &result.context);
        if (SUCCEEDED(result.hr))
        {
            AdapterName(result.device.Get(), result.adapter);
        }
        return result;
    }

    static bool RenderAndReadback(ID3D11Device* device, ID3D11DeviceContext* context,
                                  D3D_FEATURE_LEVEL* usedLevel, HRESULT* failingHr,
                                  unsigned char (&pixel)[4])
    {
        D3D11_TEXTURE2D_DESC desc = {};
        desc.Width = 64;
        desc.Height = 64;
        desc.MipLevels = 1;
        desc.ArraySize = 1;
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;

        ComPtr<ID3D11Texture2D> texture;
        HRESULT hr = device->CreateTexture2D(&desc, nullptr, &texture);
        if (FAILED(hr)) { *failingHr = hr; return false; }
        ComPtr<ID3D11RenderTargetView> view;
        hr = device->CreateRenderTargetView(texture.Get(), nullptr, &view);
        if (FAILED(hr)) { *failingHr = hr; return false; }

        // R=0.25, G=0.50, B=0.75, A=1.0. In a BGRA8 render target the bytes are
        // [B,G,R,A] = [~191,~128,~64,255].
        const float clearColor[4] = { 0.25f, 0.50f, 0.75f, 1.0f };
        context->ClearRenderTargetView(view.Get(), clearColor);
        context->Flush();

        D3D11_TEXTURE2D_DESC stagingDesc = desc;
        stagingDesc.Usage = D3D11_USAGE_STAGING;
        stagingDesc.BindFlags = 0;
        stagingDesc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        stagingDesc.MiscFlags = 0;
        ComPtr<ID3D11Texture2D> staging;
        hr = device->CreateTexture2D(&stagingDesc, nullptr, &staging);
        if (FAILED(hr)) { *failingHr = hr; return false; }
        context->CopyResource(staging.Get(), texture.Get());
        D3D11_MAPPED_SUBRESOURCE mapped = {};
        hr = context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped);
        if (FAILED(hr)) { *failingHr = hr; return false; }
        std::memcpy(pixel, mapped.pData, 4);
        context->Unmap(staging.Get(), 0);
        *usedLevel = device->GetFeatureLevel();
        return true;
    }
}

int wmain()
{
    // Report DXGI enumerated adapters. Microsoft Basic Render Driver is the
    // WARP adapter when no hardware WDDM GPU is installed.
    ComPtr<IDXGIFactory1> factory;
    HRESULT factoryHr = CreateDXGIFactory1(IID_PPV_ARGS(&factory));
    if (SUCCEEDED(factoryHr))
    {
        for (UINT i = 0; ; ++i)
        {
            ComPtr<IDXGIAdapter1> adapter;
            if (factory->EnumAdapters1(i, &adapter) == DXGI_ERROR_NOT_FOUND) break;
            DXGI_ADAPTER_DESC1 desc = {};
            if (SUCCEEDED(adapter->GetDesc1(&desc)))
            {
                char name[256] = {};
                WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, name, sizeof(name), nullptr, nullptr);
                std::printf("DXGI_ADAPTER[%u]: %s (software=%s, vendor=0x%04X, device=0x%04X)\n",
                    i, name, (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ? "true" : "false",
                    desc.VendorId, desc.DeviceId);
            }
        }
    }
    else
    {
        char hrText[24];
        std::printf("DXGI_FACTORY: FAIL hr=%s\n", HrText(factoryHr, hrText));
    }

    DeviceAttempt hardware = TryCreate(D3D_DRIVER_TYPE_HARDWARE);
    {
        char hrText[24];
        std::printf("D3D11_HARDWARE_DEVICE: %s hr=%s feature_level=0x%X adapter=%s\n",
            SUCCEEDED(hardware.hr) ? "AVAILABLE" : "UNAVAILABLE", HrText(hardware.hr, hrText),
            SUCCEEDED(hardware.hr) ? static_cast<unsigned int>(hardware.level) : 0u, hardware.adapter);
        if (SUCCEEDED(hardware.hr))
        {
            D3D_FEATURE_LEVEL hardwareUsedLevel = static_cast<D3D_FEATURE_LEVEL>(0);
            HRESULT hardwareRenderHr = S_OK;
            unsigned char hardwarePixel[4] = {};
            bool hardwareRenderOk = RenderAndReadback(hardware.device.Get(), hardware.context.Get(),
                &hardwareUsedLevel, &hardwareRenderHr, hardwarePixel);
            if (hardwareRenderOk)
            {
                const int expected[4] = { 191, 128, 64, 255 };
                for (int i = 0; i < 4; ++i)
                {
                    if (std::abs(static_cast<int>(hardwarePixel[i]) - expected[i]) > 1) hardwareRenderOk = false;
                }
            }
            std::printf("D3D11_HARDWARE_CLEAR_READBACK: %s hr=%s feature_level=0x%X pixel_BGRA=%u,%u,%u,%u\n",
                hardwareRenderOk ? "PASS" : "FAIL", HrText(hardwareRenderHr, hrText),
                static_cast<unsigned int>(hardwareUsedLevel),
                hardwarePixel[0], hardwarePixel[1], hardwarePixel[2], hardwarePixel[3]);
        }
    }

    DeviceAttempt warp = TryCreate(D3D_DRIVER_TYPE_WARP);
    {
        char hrText[24];
        std::printf("D3D11_WARP_DEVICE: %s hr=%s feature_level=0x%X adapter=%s\n",
            SUCCEEDED(warp.hr) ? "PASS" : "FAIL", HrText(warp.hr, hrText),
            SUCCEEDED(warp.hr) ? static_cast<unsigned int>(warp.level) : 0u, warp.adapter);
    }
    if (FAILED(warp.hr)) return 1;

    D3D_FEATURE_LEVEL usedLevel = static_cast<D3D_FEATURE_LEVEL>(0);
    HRESULT renderHr = S_OK;
    unsigned char pixel[4] = {};
    bool renderOk = RenderAndReadback(warp.device.Get(), warp.context.Get(), &usedLevel, &renderHr, pixel);
    if (renderOk)
    {
        // Float clear values are converted with round-to-nearest by WARP.
        const int expected[4] = { 191, 128, 64, 255 }; // B,G,R,A for B8G8R8A8_UNORM
        for (int i = 0; i < 4; ++i)
        {
            if (std::abs(static_cast<int>(pixel[i]) - expected[i]) > 1) renderOk = false;
        }
    }
    {
        char hrText[24];
        std::printf("D3D11_WARP_CLEAR_READBACK: %s%s hr=%s feature_level=0x%X pixel_BGRA=%u,%u,%u,%u\n",
            renderOk ? "PASS" : "FAIL", renderOk ? "" : "",
            HrText(renderHr, hrText), static_cast<unsigned int>(usedLevel),
            pixel[0], pixel[1], pixel[2], pixel[3]);
    }
    std::printf("RESULT: %s (Direct3D 11 WARP software rendering; no hardware GPU required)\n",
        renderOk ? "PASS" : "FAIL");
    return renderOk ? 0 : 1;
}
