// Standalone GDI screen-region capture utility used by the FurMark render
// runner. Capturing in a separate process lets the runner enforce a timeout
// instead of blocking while a software-rendered GL app is busy.
//
// Usage: CpuGraphicsCapture.exe <x> <y> <width> <height> <out.bmp>

#define NOMINMAX
#include <windows.h>

#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>

static void Put16(std::vector<uint8_t>& out, uint16_t v)
{
    out.push_back(static_cast<uint8_t>(v & 0xff));
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xff));
}

static void Put32(std::vector<uint8_t>& out, uint32_t v)
{
    out.push_back(static_cast<uint8_t>(v & 0xff));
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xff));
    out.push_back(static_cast<uint8_t>((v >> 16) & 0xff));
    out.push_back(static_cast<uint8_t>((v >> 24) & 0xff));
}

int wmain(int argc, wchar_t** argv)
{
    if (argc != 6)
    {
        std::fwprintf(stderr, L"usage: CpuGraphicsCapture.exe <x> <y> <width> <height> <out.bmp>\n");
        return 2;
    }
    const int x = _wtoi(argv[1]);
    const int y = _wtoi(argv[2]);
    const int width = _wtoi(argv[3]);
    const int height = _wtoi(argv[4]);
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192)
    {
        std::fwprintf(stderr, L"invalid capture rectangle\n");
        return 2;
    }

    SetProcessDPIAware();
    HDC screen = GetDC(nullptr);
    if (!screen)
    {
        return 1;
    }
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
    if (!memory || !bitmap || !bits)
    {
        return 1;
    }
    HGDIOBJ old = SelectObject(memory, bitmap);
    const BOOL copied = BitBlt(memory, 0, 0, width, height, screen, x, y, SRCCOPY | CAPTUREBLT);
    GdiFlush();
    int exitCode = 1;
    if (copied)
    {
        const uint32_t pixelBytes = static_cast<uint32_t>(width) * static_cast<uint32_t>(height) * 4u;
        const uint32_t headerBytes = 14u + 40u;
        std::vector<uint8_t> header;
        header.reserve(headerBytes);
        header.push_back('B');
        header.push_back('M');
        Put32(header, headerBytes + pixelBytes);
        Put16(header, 0);
        Put16(header, 0);
        Put32(header, headerBytes);
        Put32(header, 40);
        Put32(header, static_cast<uint32_t>(width));
        Put32(header, static_cast<uint32_t>(-height)); // top-down DIB
        Put16(header, 1);
        Put16(header, 32);
        Put32(header, BI_RGB);
        Put32(header, pixelBytes);
        Put32(header, 0);
        Put32(header, 0);
        Put32(header, 0);
        Put32(header, 0);
        FILE* file = nullptr;
        if (_wfopen_s(&file, argv[5], L"wb") == 0 && file)
        {
            const bool ok = std::fwrite(header.data(), 1, header.size(), file) == header.size() &&
                std::fwrite(bits, 1, pixelBytes, file) == pixelBytes;
            std::fclose(file);
            exitCode = ok ? 0 : 1;
        }
    }
    SelectObject(memory, old);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(nullptr, screen);
    return exitCode;
}
