// cpu-gfx.exe - console launcher for the CpuGraphics management script.
// A compiled launcher (rather than a .cmd file) can keep running and return
// the correct exit code while "uninstall" deletes the directory it lives in.

#define NOMINMAX
#include <windows.h>

#include <cstdio>
#include <process.h>
#include <string>
#include <vector>

int wmain(int argc, wchar_t** argv)
{
    wchar_t exePath[MAX_PATH] = {};
    if (GetModuleFileNameW(nullptr, exePath, MAX_PATH) == 0)
    {
        return 1;
    }
    std::wstring module(exePath);
    const size_t slash = module.find_last_of(L"\\/");
    if (slash == std::wstring::npos)
    {
        return 1;
    }
    const std::wstring scriptCandidate = module.substr(0, slash) + L"\\..\\cpu-gfx.ps1";
    wchar_t scriptPath[MAX_PATH] = {};
    if (GetFullPathNameW(scriptCandidate.c_str(), MAX_PATH, scriptPath, nullptr) == 0 ||
        GetFileAttributesW(scriptPath) == INVALID_FILE_ATTRIBUTES)
    {
        std::fwprintf(stderr, L"CpuGraphics is not installed (missing %s).\n", scriptPath);
        return 1;
    }

    wchar_t systemDirectory[MAX_PATH] = {};
    if (GetSystemDirectoryW(systemDirectory, MAX_PATH) == 0)
    {
        return 1;
    }
    const std::wstring powershell =
        std::wstring(systemDirectory) + L"\\WindowsPowerShell\\v1.0\\powershell.exe";

    std::vector<const wchar_t*> args;
    args.push_back(powershell.c_str());
    args.push_back(L"-NoProfile");
    args.push_back(L"-ExecutionPolicy");
    args.push_back(L"Bypass");
    args.push_back(L"-File");
    args.push_back(scriptPath);
    for (int i = 1; i < argc; ++i)
    {
        args.push_back(argv[i]);
    }
    args.push_back(nullptr);

    const intptr_t result = _wspawnv(_P_WAIT, powershell.c_str(), args.data());
    if (result == -1)
    {
        std::fwprintf(stderr, L"Could not launch Windows PowerShell.\n");
        return 1;
    }
    return static_cast<int>(result);
}
