#pragma once

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <windows.h>

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

struct ProbeResult
{
    std::string name;
    bool ran = false;
    bool passed = false;
    std::vector<std::pair<std::string, std::string>> fields;
    std::vector<std::string> checks;
    std::string error;

    void Add(const std::string& key, const std::string& value);
    void AddBool(const std::string& key, bool value);
    void Check(const std::string& description, bool ok);
    std::string ToJson() const;
};

struct DisplayTarget
{
    std::wstring adapterName;
    std::wstring adapterDescription;
    std::wstring monitorName;
    std::wstring monitorId;
    RECT rect{};
    int width = 0;
    int height = 0;
    bool isVirtual = false;
};

void EnableDpiAwareness();
std::vector<DisplayTarget> EnumerateDisplayTargets();
bool FindVirtualDisplay(DisplayTarget& out);

std::string WideToUtf8(const std::wstring& value);
std::wstring Utf8ToWide(const std::string& value);
std::string FormatHresult(long hr);
std::string JsonEscape(const std::string& value);
std::string FormatHex(uint64_t value, int digits = 0);

bool SavePpm(const std::string& path, int width, int height, const uint8_t* pixels,
             int bytesPerPixel, bool bottomUp, bool bgra);
bool CaptureClientArea(HWND window, const std::string& ppmPath);

class ProbeWindow
{
public:
    ~ProbeWindow();
    bool Create(const wchar_t* title, int clientWidth, int clientHeight);
    void Pump(int milliseconds);
    void Destroy();

    HWND Handle() const { return m_hwnd; }
    int Width() const { return m_width; }
    int Height() const { return m_height; }
    const DisplayTarget& Target() const { return m_target; }
    bool OnVirtualDisplay() const { return m_target.isVirtual; }
    RECT ClientScreenRect() const;

private:
    HWND m_hwnd = nullptr;
    int m_width = 0;
    int m_height = 0;
    DisplayTarget m_target{};
};
