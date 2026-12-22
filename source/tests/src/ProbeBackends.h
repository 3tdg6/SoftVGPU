#pragma once

#include "ProbeCommon.h"

#include <string>

void RunOpenGLProbe(ProbeResult& result, const std::string& outputDir, int holdMs);
void RunVulkanProbe(ProbeResult& result, const std::string& outputDir, int holdMs);
