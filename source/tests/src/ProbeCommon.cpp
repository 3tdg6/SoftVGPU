#include "ProbeCommon.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <thread>

void ProbeResult::Add(const std::string& key, const std::string& value)
{
    fields.emplace_back(key, value);
}

void ProbeResult::AddBool(const std::string& key, bool value)
{
    fields.emplace_back(key, value ? "true" : "false");
}

void ProbeResult::Check(const std::string& description, bool ok)
{
    checks.push_back(std::string(ok ? "PASS: " : "FAIL: ") + description);
    if (!ok && error.empty())
    {
        error = description;
    }
}

std::string JsonEscape(const std::string& value)
{
    std::string out;
    out.reserve(value.size() + 8);
    for (unsigned char c : value)
    {
        switch (c)
        {
        case '"': out += "\\\""; break;
        case '\\': out += "\\\\"; break;
        case '\b': out += "\\b"; break;
        case '\f': out += "\\f"; break;
        case '\n': out += "\\n"; break;
        case '\r': out += "\\r"; break;
        case '\t': out += "\\t"; break;
        default:
            if (c < 0x20)
            {
                char buf[8];
                std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                out += buf;
            }
            else
            {
                out.push_back(static_cast<char>(c));
            }
        }
    }
    return out;
}

std::string ProbeResult::ToJson() const
{
    std::ostringstream os;
    os << "{\n";
    os << "  \"name\": \"" << JsonEscape(name) << "\",\n";
    os << "  \"ran\": " << (ran ? "true" : "false") << ",\n";
    os << "  \"passed\": " << (passed ? "true" : "false") << ",\n";
    os << "  \"fields\": {\n";
    for (size_t i = 0; i < fields.size(); ++i)
    {
        os << "    \"" << JsonEscape(fields[i].first) << "\": \"" << JsonEscape(fields[i].second) << "\"";
        os << (i + 1 == fields.size() ? "\n" : ",\n");
    }
    os << "  },\n";
    os << "  \"checks\": [\n";
    for (size_t i = 0; i < checks.size(); ++i)
    {
        os << "    \"" << JsonEscape(checks[i]) << "\"" << (i + 1 == checks.size() ? "\n" : ",\n");
    }
    os << "  ],\n";
    os << "  \"error\": \"" << JsonEscape(error) << "\"\n";
    os << "}";
    return os.str();
}

void EnableDpiAwareness()
{
    using SetDpiContextFn = BOOL(WINAPI*)(DPI_AWARENESS_CONTEXT);
    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    auto setContext = reinterpret_cast<SetDpiContextFn>(
        reinterpret_cast<void*>(GetProcAddress(user32, "SetProcessDpiAwarenessContext")));
    if (!setContext || !setContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))
    {
        SetProcessDPIAware();
    }
}

std::vector<DisplayTarget> EnumerateDisplayTargets()
{
    std::vector<DisplayTarget> result;
    for (DWORD adapterIndex = 0;; ++adapterIndex)
    {
        DISPLAY_DEVICEW adapter = {};
        adapter.cb = sizeof(adapter);
        if (!EnumDisplayDevicesW(nullptr, adapterIndex, &adapter, 0))
        {
            break;
        }
        if ((adapter.StateFlags & DISPLAY_DEVICE_ACTIVE) == 0)
        {
            continue;
        }

        for (DWORD monitorIndex = 0;; ++monitorIndex)
        {
            DISPLAY_DEVICEW monitor = {};
            monitor.cb = sizeof(monitor);
            if (!EnumDisplayDevicesW(adapter.DeviceName, monitorIndex, &monitor, 0))
            {
                break;
            }
            if ((monitor.StateFlags & DISPLAY_DEVICE_ACTIVE) == 0)
            {
                continue;
            }

            DEVMODEW mode = {};
            mode.dmSize = sizeof(mode);
            if (!EnumDisplaySettingsExW(adapter.DeviceName, ENUM_CURRENT_SETTINGS, &mode, 0))
            {
                continue;
            }

            DisplayTarget target;
            target.adapterName = adapter.DeviceName;
            target.adapterDescription = adapter.DeviceString;
            target.monitorName = monitor.DeviceString;
            target.monitorId = monitor.DeviceID;
            target.rect.left = mode.dmPosition.x;
            target.rect.top = mode.dmPosition.y;
            target.rect.right = target.rect.left + static_cast<LONG>(mode.dmPelsWidth);
            target.rect.bottom = target.rect.top + static_cast<LONG>(mode.dmPelsHeight);
            target.width = static_cast<int>(mode.dmPelsWidth);
            target.height = static_cast<int>(mode.dmPelsHeight);
            target.isVirtual =
                target.monitorId.find(L"CPG0C01") != std::wstring::npos ||
                target.monitorName.find(L"CpuGFX") != std::wstring::npos ||
                target.adapterDescription.find(L"CpuGraphics") != std::wstring::npos;
            result.push_back(target);
        }
    }
    return result;
}

bool FindVirtualDisplay(DisplayTarget& out)
{
    auto targets = EnumerateDisplayTargets();
    for (const auto& target : targets)
    {
        if (target.isVirtual)
        {
            out = target;
            return true;
        }
    }
    return false;
}

std::string WideToUtf8(const std::wstring& value)
{
    if (value.empty())
    {
        return {};
    }
    int size = WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                                   nullptr, 0, nullptr, nullptr);
    std::string result(static_cast<size_t>(size), '\0');
    WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                        result.data(), size, nullptr, nullptr);
    return result;
}

std::wstring Utf8ToWide(const std::string& value)
{
    if (value.empty())
    {
        return {};
    }
    int size = MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0);
    std::wstring result(static_cast<size_t>(size), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), size);
    return result;
}

std::string FormatHex(uint64_t value, int digits)
{
    std::ostringstream os;
    os << std::hex << std::uppercase << value;
    std::string s = os.str();
    if (digits > static_cast<int>(s.size()))
    {
        s = std::string(static_cast<size_t>(digits - static_cast<int>(s.size())), '0') + s;
    }
    return s;
}

std::string FormatHresult(long hr)
{
    std::ostringstream os;
    os << "0x" << FormatHex(static_cast<uint32_t>(hr), 8);
    return os.str();
}

bool SavePpm(const std::string& path, int width, int height, const uint8_t* pixels,
             int bytesPerPixel, bool bottomUp, bool bgra)
{
    std::ofstream file(path, std::ios::binary);
    if (!file)
    {
        return false;
    }
    file << "P6\n" << width << " " << height << "\n255\n";
    std::vector<uint8_t> row(static_cast<size_t>(width) * 3);
    for (int y = 0; y < height; ++y)
    {
        int sourceY = bottomUp ? (height - 1 - y) : y;
        const uint8_t* source = pixels + static_cast<size_t>(sourceY) * width * bytesPerPixel;
        for (int x = 0; x < width; ++x)
        {
            uint8_t a = source[x * bytesPerPixel + 0];
            uint8_t b = source[x * bytesPerPixel + 1];
            uint8_t c = source[x * bytesPerPixel + 2];
            row[x * 3 + 0] = bgra ? c : a;
            row[x * 3 + 1] = b;
            row[x * 3 + 2] = bgra ? a : c;
        }
        file.write(reinterpret_cast<const char*>(row.data()), static_cast<std::streamsize>(row.size()));
    }
    return static_cast<bool>(file);
}

bool CaptureClientArea(HWND window, const std::string& ppmPath)
{
    RECT client = {};
    if (!GetClientRect(window, &client))
    {
        return false;
    }
    POINT origin = {0, 0};
    if (!ClientToScreen(window, &origin))
    {
        return false;
    }
    const int width = client.right - client.left;
    const int height = client.bottom - client.top;
    if (width <= 0 || height <= 0)
    {
        return false;
    }

    HDC screen = GetDC(nullptr);
    HDC memory = CreateCompatibleDC(screen);
    BITMAPINFO info = {};
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height; // top-down
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    HGDIOBJ old = SelectObject(memory, bitmap);
    BOOL copied = BitBlt(memory, 0, 0, width, height, screen, origin.x, origin.y, SRCCOPY);
    GdiFlush();
    bool saved = copied && bits &&
        SavePpm(ppmPath, width, height, static_cast<const uint8_t*>(bits), 4, false, true);
    if (old)
    {
        SelectObject(memory, old);
    }
    if (bitmap)
    {
        DeleteObject(bitmap);
    }
    DeleteDC(memory);
    ReleaseDC(nullptr, screen);
    return saved;
}

static LRESULT CALLBACK ProbeWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
    if (msg == WM_ERASEBKGND)
    {
        return 1;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

ProbeWindow::~ProbeWindow()
{
    Destroy();
}

bool ProbeWindow::Create(const wchar_t* title, int clientWidth, int clientHeight)
{
    HINSTANCE instance = GetModuleHandleW(nullptr);
    static const wchar_t* kClassName = L"CpuGraphicsProbeWindow";
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = ProbeWndProc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    wc.lpszClassName = kClassName;
    RegisterClassExW(&wc); // fails harmlessly if the class already exists

    RECT wanted = {0, 0, clientWidth, clientHeight};
    DWORD style = WS_OVERLAPPEDWINDOW | WS_VISIBLE;
    AdjustWindowRectEx(&wanted, style, FALSE, 0);
    int outerWidth = wanted.right - wanted.left;
    int outerHeight = wanted.bottom - wanted.top;

    int left = 40;
    int top = 40;
    m_target = {};
    if (FindVirtualDisplay(m_target))
    {
        left = m_target.rect.left + std::max(0, (m_target.width - outerWidth) / 2);
        top = m_target.rect.top + std::max(0, (m_target.height - outerHeight) / 2);
    }
    else
    {
        m_target = {};
    }

    m_hwnd = CreateWindowExW(0, kClassName, title, style, left, top, outerWidth, outerHeight,
                             nullptr, nullptr, instance, nullptr);
    if (!m_hwnd)
    {
        return false;
    }
    ShowWindow(m_hwnd, SW_SHOW);
    UpdateWindow(m_hwnd);
    Pump(100);
    RECT client = {};
    GetClientRect(m_hwnd, &client);
    m_width = client.right - client.left;
    m_height = client.bottom - client.top;
    return m_width > 0 && m_height > 0;
}

void ProbeWindow::Pump(int milliseconds)
{
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(milliseconds);
    do
    {
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE))
        {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    } while (std::chrono::steady_clock::now() < deadline);
}

void ProbeWindow::Destroy()
{
    if (m_hwnd)
    {
        DestroyWindow(m_hwnd);
        m_hwnd = nullptr;
        Pump(50);
    }
}

RECT ProbeWindow::ClientScreenRect() const
{
    RECT result = {};
    if (m_hwnd)
    {
        POINT origin = {0, 0};
        ClientToScreen(m_hwnd, &origin);
        RECT client = {};
        GetClientRect(m_hwnd, &client);
        result.left = origin.x;
        result.top = origin.y;
        result.right = origin.x + (client.right - client.left);
        result.bottom = origin.y + (client.bottom - client.top);
    }
    return result;
}
