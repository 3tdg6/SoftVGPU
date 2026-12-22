#include "ProbeBackends.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace
{
    std::string IsoUtcNow()
    {
        std::time_t now = std::time(nullptr);
        std::tm tm = {};
        gmtime_s(&tm, &now);
        char buffer[32] = {};
        std::strftime(buffer, sizeof(buffer), "%Y-%m-%dT%H:%M:%SZ", &tm);
        return buffer;
    }

    std::string RectString(const RECT& rect)
    {
        return std::to_string(rect.left) + "," + std::to_string(rect.top) + "," +
               std::to_string(rect.right) + "," + std::to_string(rect.bottom);
    }

    void RequireVirtualDisplay(ProbeResult& result)
    {
        bool onVirtual = false;
        for (const auto& field : result.fields)
        {
            if (field.first == "window_on_virtual_display")
            {
                onVirtual = field.second == "true";
            }
        }
        result.Check("window was placed on the CpuGraphics virtual display", onVirtual);
        result.passed = result.error.empty() && !result.checks.empty();
    }
}

int main(int argc, char** argv)
{
    bool runOpenGl = false;
    bool runVulkan = false;
    bool requireVirtualDisplay = false;
    int holdMs = 1200;
    std::string outputDir = ".";
    for (int i = 1; i < argc; ++i)
    {
        const std::string arg = argv[i];
        if (arg == "--opengl") runOpenGl = true;
        else if (arg == "--vulkan") runVulkan = true;
        else if (arg == "--all") { runOpenGl = true; runVulkan = true; }
        else if (arg == "--require-virtual-display") requireVirtualDisplay = true;
        else if (arg == "--output" && i + 1 < argc) outputDir = argv[++i];
        else if (arg == "--hold-ms" && i + 1 < argc) holdMs = std::max(0, std::atoi(argv[++i]));
        else if (arg == "--help" || arg == "-h")
        {
            std::cout << "Usage: CpuGraphicsProbe [--all|--opengl|--vulkan] [--output DIR] "
                         "[--hold-ms N] [--require-virtual-display]\n";
            return 0;
        }
        else
        {
            std::cerr << "Unknown or incomplete option: " << arg << "\n";
            return 2;
        }
    }
    if (!runOpenGl && !runVulkan)
    {
        runOpenGl = true;
        runVulkan = true;
    }

    std::error_code errorCode;
    std::filesystem::create_directories(outputDir, errorCode);
    outputDir = std::filesystem::absolute(outputDir).string();

    EnableDpiAwareness();
    auto displays = EnumerateDisplayTargets();
    std::vector<ProbeResult> results;
    if (runOpenGl)
    {
        ProbeResult result;
        RunOpenGLProbe(result, outputDir, holdMs);
        if (requireVirtualDisplay) RequireVirtualDisplay(result);
        results.push_back(result);
    }
    if (runVulkan)
    {
        ProbeResult result;
        RunVulkanProbe(result, outputDir, holdMs);
        if (requireVirtualDisplay) RequireVirtualDisplay(result);
        results.push_back(result);
    }

    bool allPassed = true;
    for (const auto& result : results)
    {
        allPassed = allPassed && result.ran && result.passed;
    }

    std::string json = "{\n";
    json += "  \"probe\": \"CpuGraphicsProbe 1.0.0\",\n";
    json += "  \"generated_utc\": \"" + IsoUtcNow() + "\",\n";
    json += "  \"output_dir\": \"" + JsonEscape(outputDir) + "\",\n";
    json += "  \"displays\": [\n";
    for (size_t i = 0; i < displays.size(); ++i)
    {
        const auto& display = displays[i];
        json += "    {\"adapter\": \"" + JsonEscape(WideToUtf8(display.adapterDescription)) +
                "\", \"adapter_name\": \"" + JsonEscape(WideToUtf8(display.adapterName)) +
                "\", \"monitor\": \"" + JsonEscape(WideToUtf8(display.monitorName)) +
                "\", \"monitor_id\": \"" + JsonEscape(WideToUtf8(display.monitorId)) +
                "\", \"width\": " + std::to_string(display.width) +
                ", \"height\": " + std::to_string(display.height) +
                ", \"rect\": \"" + RectString(display.rect) +
                "\", \"virtual\": " + (display.isVirtual ? "true" : "false") + "}" +
                (i + 1 == displays.size() ? "\n" : ",\n");
    }
    json += "  ],\n";
    json += "  \"results\": [\n";
    for (size_t i = 0; i < results.size(); ++i)
    {
        json += results[i].ToJson();
        json += (i + 1 == results.size() ? "\n" : ",\n");
    }
    json += "  ],\n";
    json += std::string("  \"passed\": ") + (allPassed ? "true" : "false") + "\n";
    json += "}\n";

    std::ofstream file(std::filesystem::path(outputDir) / "results.json", std::ios::binary);
    file << json;
    file.close();
    std::cout << json;

    for (const auto& result : results)
    {
        std::cout << "\n[" << result.name << "] "
                  << (result.passed ? "PASSED" : "FAILED");
        if (!result.error.empty()) std::cout << ": " << result.error;
        std::cout << "\n";
    }
    return allPassed ? 0 : 1;
}
