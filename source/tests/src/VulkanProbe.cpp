#include "ProbeBackends.h"

#define VK_USE_PLATFORM_WIN32_KHR
#include <vulkan/vulkan.h>

#include "vk_fullscreen_frag_spv.h"
#include "vk_fullscreen_vert_spv.h"

#include <algorithm>
#include <cctype>
#include <cstring>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace
{
    struct VkApi
    {
        HMODULE module = nullptr;
        PFN_vkGetInstanceProcAddr GetInstanceProcAddr = nullptr;
        PFN_vkCreateInstance CreateInstance = nullptr;
        PFN_vkEnumerateInstanceExtensionProperties EnumerateInstanceExtensionProperties = nullptr;

        PFN_vkDestroyInstance DestroyInstance = nullptr;
        PFN_vkEnumeratePhysicalDevices EnumeratePhysicalDevices = nullptr;
        PFN_vkGetPhysicalDeviceProperties GetPhysicalDeviceProperties = nullptr;
        PFN_vkGetPhysicalDeviceQueueFamilyProperties GetPhysicalDeviceQueueFamilyProperties = nullptr;
        PFN_vkGetPhysicalDeviceMemoryProperties GetPhysicalDeviceMemoryProperties = nullptr;
        PFN_vkCreateDevice CreateDevice = nullptr;
        PFN_vkEnumerateDeviceExtensionProperties EnumerateDeviceExtensionProperties = nullptr;
        PFN_vkGetPhysicalDeviceSurfaceSupportKHR GetPhysicalDeviceSurfaceSupportKHR = nullptr;
        PFN_vkGetPhysicalDeviceSurfaceCapabilitiesKHR GetPhysicalDeviceSurfaceCapabilitiesKHR = nullptr;
        PFN_vkGetPhysicalDeviceSurfaceFormatsKHR GetPhysicalDeviceSurfaceFormatsKHR = nullptr;
        PFN_vkGetPhysicalDeviceSurfacePresentModesKHR GetPhysicalDeviceSurfacePresentModesKHR = nullptr;
        PFN_vkDestroySurfaceKHR DestroySurfaceKHR = nullptr;
        PFN_vkCreateWin32SurfaceKHR CreateWin32SurfaceKHR = nullptr;

        PFN_vkGetDeviceQueue GetDeviceQueue = nullptr;
        PFN_vkDeviceWaitIdle DeviceWaitIdle = nullptr;
        PFN_vkDestroyDevice DestroyDevice = nullptr;
        PFN_vkCreateSwapchainKHR CreateSwapchainKHR = nullptr;
        PFN_vkDestroySwapchainKHR DestroySwapchainKHR = nullptr;
        PFN_vkGetSwapchainImagesKHR GetSwapchainImagesKHR = nullptr;
        PFN_vkAcquireNextImageKHR AcquireNextImageKHR = nullptr;
        PFN_vkQueuePresentKHR QueuePresentKHR = nullptr;
        PFN_vkQueueSubmit QueueSubmit = nullptr;
        PFN_vkQueueWaitIdle QueueWaitIdle = nullptr;
        PFN_vkCreateImage CreateImage = nullptr;
        PFN_vkDestroyImage DestroyImage = nullptr;
        PFN_vkGetImageMemoryRequirements GetImageMemoryRequirements = nullptr;
        PFN_vkBindImageMemory BindImageMemory = nullptr;
        PFN_vkCreateImageView CreateImageView = nullptr;
        PFN_vkDestroyImageView DestroyImageView = nullptr;
        PFN_vkCreateBuffer CreateBuffer = nullptr;
        PFN_vkDestroyBuffer DestroyBuffer = nullptr;
        PFN_vkGetBufferMemoryRequirements GetBufferMemoryRequirements = nullptr;
        PFN_vkBindBufferMemory BindBufferMemory = nullptr;
        PFN_vkAllocateMemory AllocateMemory = nullptr;
        PFN_vkFreeMemory FreeMemory = nullptr;
        PFN_vkMapMemory MapMemory = nullptr;
        PFN_vkUnmapMemory UnmapMemory = nullptr;
        PFN_vkCreateRenderPass CreateRenderPass = nullptr;
        PFN_vkDestroyRenderPass DestroyRenderPass = nullptr;
        PFN_vkCreateFramebuffer CreateFramebuffer = nullptr;
        PFN_vkDestroyFramebuffer DestroyFramebuffer = nullptr;
        PFN_vkCreateShaderModule CreateShaderModule = nullptr;
        PFN_vkDestroyShaderModule DestroyShaderModule = nullptr;
        PFN_vkCreatePipelineLayout CreatePipelineLayout = nullptr;
        PFN_vkDestroyPipelineLayout DestroyPipelineLayout = nullptr;
        PFN_vkCreateGraphicsPipelines CreateGraphicsPipelines = nullptr;
        PFN_vkDestroyPipeline DestroyPipeline = nullptr;
        PFN_vkCreateCommandPool CreateCommandPool = nullptr;
        PFN_vkDestroyCommandPool DestroyCommandPool = nullptr;
        PFN_vkAllocateCommandBuffers AllocateCommandBuffers = nullptr;
        PFN_vkFreeCommandBuffers FreeCommandBuffers = nullptr;
        PFN_vkBeginCommandBuffer BeginCommandBuffer = nullptr;
        PFN_vkEndCommandBuffer EndCommandBuffer = nullptr;
        PFN_vkCmdBeginRenderPass CmdBeginRenderPass = nullptr;
        PFN_vkCmdEndRenderPass CmdEndRenderPass = nullptr;
        PFN_vkCmdBindPipeline CmdBindPipeline = nullptr;
        PFN_vkCmdDraw CmdDraw = nullptr;
        PFN_vkCmdCopyImageToBuffer CmdCopyImageToBuffer = nullptr;
        PFN_vkCmdPipelineBarrier CmdPipelineBarrier = nullptr;
        PFN_vkCreateSemaphore CreateSemaphore = nullptr;
        PFN_vkDestroySemaphore DestroySemaphore = nullptr;
        PFN_vkCreateFence CreateFence = nullptr;
        PFN_vkDestroyFence DestroyFence = nullptr;
        PFN_vkWaitForFences WaitForFences = nullptr;
        PFN_vkResetFences ResetFences = nullptr;
    };

    void LoadGlobal(VkApi& api, const char* name, FARPROC& target)
    {
        target = GetProcAddress(api.module, name);
        if (!target)
        {
            throw std::runtime_error(std::string("Vulkan loader is missing ") + name);
        }
    }

    void LoadInstance(VkApi& api, VkInstance instance, PFN_vkVoidFunction& target, const char* name)
    {
        target = api.GetInstanceProcAddr(instance, name);
        if (!target)
        {
            throw std::runtime_error(std::string("Vulkan loader returned no entry point for ") + name);
        }
    }

    template <typename T>
    void Load(VkApi& api, VkInstance instance, T& target, const char* name)
    {
        PFN_vkVoidFunction p = api.GetInstanceProcAddr(instance, name);
        if (!p)
        {
            throw std::runtime_error(std::string("Vulkan loader returned no entry point for ") + name);
        }
        target = reinterpret_cast<T>(p);
    }

#define VK_LOAD(api, instance, member) \
    Load((api), (instance), (api).member, "vk" #member)
#define VK_CHECK(expr) \
    do { VkResult _vr = (expr); if (_vr != VK_SUCCESS) { \
        throw std::runtime_error(std::string(#expr) + " failed with VkResult " + std::to_string(_vr)); \
    } } while (0)

    std::string Lower(std::string value)
    {
        std::transform(value.begin(), value.end(), value.begin(),
                       [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        return value;
    }

    std::string VersionString(uint32_t version)
    {
        return std::to_string(VK_API_VERSION_MAJOR(version)) + "." +
               std::to_string(VK_API_VERSION_MINOR(version)) + "." +
               std::to_string(VK_API_VERSION_PATCH(version));
    }

    uint32_t FindMemoryType(VkApi& api, VkPhysicalDevice physical, uint32_t typeBits,
                            VkMemoryPropertyFlags wanted)
    {
        VkPhysicalDeviceMemoryProperties memory = {};
        api.GetPhysicalDeviceMemoryProperties(physical, &memory);
        for (uint32_t i = 0; i < memory.memoryTypeCount; ++i)
        {
            if ((typeBits & (1u << i)) &&
                (memory.memoryTypes[i].propertyFlags & wanted) == wanted)
            {
                return i;
            }
        }
        throw std::runtime_error("No Vulkan memory type satisfies the requested properties");
    }

    VkRenderPass CreateRenderPass(VkApi& api, VkDevice device, VkFormat format)
    {
        VkAttachmentDescription color = {};
        color.format = format;
        color.samples = VK_SAMPLE_COUNT_1_BIT;
        color.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
        color.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
        color.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
        color.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
        color.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        color.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;

        VkAttachmentReference reference = {};
        reference.attachment = 0;
        reference.layout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
        VkSubpassDescription subpass = {};
        subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
        subpass.colorAttachmentCount = 1;
        subpass.pColorAttachments = &reference;

        VkSubpassDependency dependency = {};
        dependency.srcSubpass = VK_SUBPASS_EXTERNAL;
        dependency.dstSubpass = 0;
        dependency.srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        dependency.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        dependency.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;

        VkRenderPassCreateInfo info = {};
        info.sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
        info.attachmentCount = 1;
        info.pAttachments = &color;
        info.subpassCount = 1;
        info.pSubpasses = &subpass;
        info.dependencyCount = 1;
        info.pDependencies = &dependency;
        VkRenderPass renderPass = VK_NULL_HANDLE;
        VK_CHECK(api.CreateRenderPass(device, &info, nullptr, &renderPass));
        return renderPass;
    }

    VkPipeline CreatePipeline(VkApi& api, VkDevice device, VkRenderPass renderPass,
                              VkPipelineLayout layout, VkShaderModule vertexShader,
                              VkShaderModule fragmentShader, VkExtent2D extent)
    {
        VkPipelineShaderStageCreateInfo stages[2] = {};
        stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
        stages[0].module = vertexShader;
        stages[0].pName = "main";
        stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
        stages[1].module = fragmentShader;
        stages[1].pName = "main";

        VkPipelineVertexInputStateCreateInfo vertexInput = {};
        vertexInput.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
        VkPipelineInputAssemblyStateCreateInfo assembly = {};
        assembly.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
        assembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;

        VkViewport viewport = {};
        viewport.width = static_cast<float>(extent.width);
        viewport.height = static_cast<float>(extent.height);
        viewport.maxDepth = 1.0f;
        VkRect2D scissor = {{0, 0}, extent};
        VkPipelineViewportStateCreateInfo viewportState = {};
        viewportState.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
        viewportState.viewportCount = 1;
        viewportState.pViewports = &viewport;
        viewportState.scissorCount = 1;
        viewportState.pScissors = &scissor;

        VkPipelineRasterizationStateCreateInfo raster = {};
        raster.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
        raster.polygonMode = VK_POLYGON_MODE_FILL;
        raster.cullMode = VK_CULL_MODE_NONE;
        raster.frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE;
        raster.lineWidth = 1.0f;
        VkPipelineMultisampleStateCreateInfo multisample = {};
        multisample.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
        multisample.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
        VkPipelineColorBlendAttachmentState blendAttachment = {};
        blendAttachment.colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT |
            VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT;
        VkPipelineColorBlendStateCreateInfo blend = {};
        blend.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
        blend.attachmentCount = 1;
        blend.pAttachments = &blendAttachment;

        VkGraphicsPipelineCreateInfo pipelineInfo = {};
        pipelineInfo.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
        pipelineInfo.stageCount = 2;
        pipelineInfo.pStages = stages;
        pipelineInfo.pVertexInputState = &vertexInput;
        pipelineInfo.pInputAssemblyState = &assembly;
        pipelineInfo.pViewportState = &viewportState;
        pipelineInfo.pRasterizationState = &raster;
        pipelineInfo.pMultisampleState = &multisample;
        pipelineInfo.pColorBlendState = &blend;
        pipelineInfo.layout = layout;
        pipelineInfo.renderPass = renderPass;
        pipelineInfo.subpass = 0;

        VkPipeline pipeline = VK_NULL_HANDLE;
        VK_CHECK(api.CreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &pipelineInfo, nullptr, &pipeline));
        return pipeline;
    }

    void CmdPrepareImageForCopy(VkApi& api, VkCommandBuffer commandBuffer, VkImage image)
    {
        VkImageMemoryBarrier barrier = {};
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
        barrier.dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
        barrier.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        barrier.newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        barrier.image = image;
        barrier.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
        barrier.subresourceRange.levelCount = 1;
        barrier.subresourceRange.layerCount = 1;
        api.CmdPipelineBarrier(commandBuffer, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
                               VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 0, nullptr, 1, &barrier);
    }

    void CmdCopyAndHostBarrier(VkApi& api, VkCommandBuffer commandBuffer, VkImage image,
                               VkBuffer readback, VkExtent2D extent)
    {
        VkBufferImageCopy region = {};
        region.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
        region.imageSubresource.layerCount = 1;
        region.imageExtent = {extent.width, extent.height, 1};
        api.CmdCopyImageToBuffer(commandBuffer, image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                                 readback, 1, &region);
        VkBufferMemoryBarrier bufferBarrier = {};
        bufferBarrier.sType = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER;
        bufferBarrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        bufferBarrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
        bufferBarrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        bufferBarrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        bufferBarrier.buffer = readback;
        bufferBarrier.size = VK_WHOLE_SIZE;
        api.CmdPipelineBarrier(commandBuffer, VK_PIPELINE_STAGE_TRANSFER_BIT,
                               VK_PIPELINE_STAGE_HOST_BIT, 0, 0, nullptr, 1, &bufferBarrier, 0, nullptr);
    }

    bool IsBgra(VkFormat format)
    {
        return format == VK_FORMAT_B8G8R8A8_UNORM || format == VK_FORMAT_B8G8R8A8_SRGB;
    }

    struct ExpectedPixel
    {
        uint8_t r, g, b;
    };

    ExpectedPixel ExpectedAt(int x, int y)
    {
        int cell = (x / 32) + (y / 32);
        return (cell & 1) ? ExpectedPixel{255, 64, 0} : ExpectedPixel{0, 128, 255};
    }

    bool PixelMatches(const uint8_t* pixels, int width, VkFormat format, int x, int y)
    {
        const uint8_t* p = pixels + (static_cast<size_t>(y) * width + x) * 4;
        uint8_t r = IsBgra(format) ? p[2] : p[0];
        uint8_t g = p[1];
        uint8_t b = IsBgra(format) ? p[0] : p[2];
        ExpectedPixel expected = ExpectedAt(x, y);
        auto closeEnough = [](uint8_t a, uint8_t b) {
            return std::abs(static_cast<int>(a) - static_cast<int>(b)) <= 3;
        };
        return closeEnough(r, expected.r) && closeEnough(g, expected.g) &&
               closeEnough(b, expected.b) && closeEnough(p[3], 255);
    }
}

void RunVulkanProbe(ProbeResult& result, const std::string& outputDir, int holdMs)
{
    result.name = "vulkan";
    result.ran = true;
    VkApi api;
    VkInstance instance = VK_NULL_HANDLE;
    VkSurfaceKHR surface = VK_NULL_HANDLE;
    VkDevice device = VK_NULL_HANDLE;

    try
    {
        api.module = LoadLibraryExW(L"vulkan-1.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!api.module)
        {
            throw std::runtime_error("LoadLibraryExW(vulkan-1.dll) failed");
        }
        wchar_t loaderPath[MAX_PATH] = {};
        GetModuleFileNameW(api.module, loaderPath, MAX_PATH);
        result.Add("vulkan_loader_module", WideToUtf8(loaderPath));
        FARPROC p = nullptr;
        LoadGlobal(api, "vkGetInstanceProcAddr", p);
        api.GetInstanceProcAddr = reinterpret_cast<PFN_vkGetInstanceProcAddr>(p);
        LoadGlobal(api, "vkCreateInstance", p);
        api.CreateInstance = reinterpret_cast<PFN_vkCreateInstance>(p);
        LoadGlobal(api, "vkEnumerateInstanceExtensionProperties", p);
        api.EnumerateInstanceExtensionProperties =
            reinterpret_cast<PFN_vkEnumerateInstanceExtensionProperties>(p);

        uint32_t extensionCount = 0;
        VK_CHECK(api.EnumerateInstanceExtensionProperties(nullptr, &extensionCount, nullptr));
        std::vector<VkExtensionProperties> extensions(extensionCount);
        VK_CHECK(api.EnumerateInstanceExtensionProperties(nullptr, &extensionCount, extensions.data()));
        bool hasSurface = false, hasWin32Surface = false;
        for (const auto& extension : extensions)
        {
            if (std::strcmp(extension.extensionName, VK_KHR_SURFACE_EXTENSION_NAME) == 0) hasSurface = true;
            if (std::strcmp(extension.extensionName, VK_KHR_WIN32_SURFACE_EXTENSION_NAME) == 0) hasWin32Surface = true;
        }
        result.Check("loader exposes VK_KHR_surface", hasSurface);
        result.Check("loader exposes VK_KHR_win32_surface", hasWin32Surface);
        if (!hasSurface || !hasWin32Surface)
        {
            throw std::runtime_error("Vulkan loader lacks Win32 surface extensions");
        }

        VkApplicationInfo application = {};
        application.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
        application.pApplicationName = "CpuGraphicsProbe";
        application.applicationVersion = VK_MAKE_VERSION(1, 0, 0);
        application.pEngineName = "none";
        application.apiVersion = VK_API_VERSION_1_1;
        const char* enabledExtensions[] = {VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_WIN32_SURFACE_EXTENSION_NAME};
        VkInstanceCreateInfo instanceInfo = {};
        instanceInfo.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
        instanceInfo.pApplicationInfo = &application;
        instanceInfo.enabledExtensionCount = 2;
        instanceInfo.ppEnabledExtensionNames = enabledExtensions;
        VK_CHECK(api.CreateInstance(&instanceInfo, nullptr, &instance));

        VK_LOAD(api, instance, DestroyInstance);
        VK_LOAD(api, instance, EnumeratePhysicalDevices);
        VK_LOAD(api, instance, GetPhysicalDeviceProperties);
        VK_LOAD(api, instance, GetPhysicalDeviceQueueFamilyProperties);
        VK_LOAD(api, instance, GetPhysicalDeviceMemoryProperties);
        VK_LOAD(api, instance, CreateDevice);
        VK_LOAD(api, instance, EnumerateDeviceExtensionProperties);
        VK_LOAD(api, instance, GetPhysicalDeviceSurfaceSupportKHR);
        VK_LOAD(api, instance, GetPhysicalDeviceSurfaceCapabilitiesKHR);
        VK_LOAD(api, instance, GetPhysicalDeviceSurfaceFormatsKHR);
        VK_LOAD(api, instance, GetPhysicalDeviceSurfacePresentModesKHR);
        VK_LOAD(api, instance, DestroySurfaceKHR);
        VK_LOAD(api, instance, CreateWin32SurfaceKHR);
        VK_LOAD(api, instance, GetDeviceQueue);
        VK_LOAD(api, instance, DeviceWaitIdle);
        VK_LOAD(api, instance, DestroyDevice);
        VK_LOAD(api, instance, CreateSwapchainKHR);
        VK_LOAD(api, instance, DestroySwapchainKHR);
        VK_LOAD(api, instance, GetSwapchainImagesKHR);
        VK_LOAD(api, instance, AcquireNextImageKHR);
        VK_LOAD(api, instance, QueuePresentKHR);
        VK_LOAD(api, instance, QueueSubmit);
        VK_LOAD(api, instance, QueueWaitIdle);
        VK_LOAD(api, instance, CreateImage);
        VK_LOAD(api, instance, DestroyImage);
        VK_LOAD(api, instance, GetImageMemoryRequirements);
        VK_LOAD(api, instance, BindImageMemory);
        VK_LOAD(api, instance, CreateImageView);
        VK_LOAD(api, instance, DestroyImageView);
        VK_LOAD(api, instance, CreateBuffer);
        VK_LOAD(api, instance, DestroyBuffer);
        VK_LOAD(api, instance, GetBufferMemoryRequirements);
        VK_LOAD(api, instance, BindBufferMemory);
        VK_LOAD(api, instance, AllocateMemory);
        VK_LOAD(api, instance, FreeMemory);
        VK_LOAD(api, instance, MapMemory);
        VK_LOAD(api, instance, UnmapMemory);
        VK_LOAD(api, instance, CreateRenderPass);
        VK_LOAD(api, instance, DestroyRenderPass);
        VK_LOAD(api, instance, CreateFramebuffer);
        VK_LOAD(api, instance, DestroyFramebuffer);
        VK_LOAD(api, instance, CreateShaderModule);
        VK_LOAD(api, instance, DestroyShaderModule);
        VK_LOAD(api, instance, CreatePipelineLayout);
        VK_LOAD(api, instance, DestroyPipelineLayout);
        VK_LOAD(api, instance, CreateGraphicsPipelines);
        VK_LOAD(api, instance, DestroyPipeline);
        VK_LOAD(api, instance, CreateCommandPool);
        VK_LOAD(api, instance, DestroyCommandPool);
        VK_LOAD(api, instance, AllocateCommandBuffers);
        VK_LOAD(api, instance, FreeCommandBuffers);
        VK_LOAD(api, instance, BeginCommandBuffer);
        VK_LOAD(api, instance, EndCommandBuffer);
        VK_LOAD(api, instance, CmdBeginRenderPass);
        VK_LOAD(api, instance, CmdEndRenderPass);
        VK_LOAD(api, instance, CmdBindPipeline);
        VK_LOAD(api, instance, CmdDraw);
        VK_LOAD(api, instance, CmdCopyImageToBuffer);
        VK_LOAD(api, instance, CmdPipelineBarrier);
        VK_LOAD(api, instance, CreateSemaphore);
        VK_LOAD(api, instance, DestroySemaphore);
        VK_LOAD(api, instance, CreateFence);
        VK_LOAD(api, instance, DestroyFence);
        VK_LOAD(api, instance, WaitForFences);
        VK_LOAD(api, instance, ResetFences);

        uint32_t physicalCount = 0;
        VK_CHECK(api.EnumeratePhysicalDevices(instance, &physicalCount, nullptr));
        if (physicalCount == 0)
        {
            throw std::runtime_error("Vulkan loader enumerated zero physical devices");
        }
        std::vector<VkPhysicalDevice> physicalDevices(physicalCount);
        VK_CHECK(api.EnumeratePhysicalDevices(instance, &physicalCount, physicalDevices.data()));

        std::ostringstream deviceList;
        VkPhysicalDevice physical = VK_NULL_HANDLE;
        VkPhysicalDeviceProperties chosenProperties = {};
        for (uint32_t i = 0; i < physicalCount; ++i)
        {
            VkPhysicalDeviceProperties properties = {};
            api.GetPhysicalDeviceProperties(physicalDevices[i], &properties);
            if (i) deviceList << "; ";
            deviceList << properties.deviceName << " (type " << properties.deviceType << ")";
            const std::string lowerName = Lower(properties.deviceName);
            if (physical == VK_NULL_HANDLE && properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU &&
                (lowerName.find("llvmpipe") != std::string::npos || lowerName.find("lavapipe") != std::string::npos))
            {
                physical = physicalDevices[i];
                chosenProperties = properties;
            }
        }
        result.Add("physical_device_count", std::to_string(physicalCount));
        result.Add("enumerated_devices", deviceList.str());
        if (physical == VK_NULL_HANDLE)
        {
            throw std::runtime_error("No Lavapipe/llvmpipe CPU Vulkan physical device was enumerated");
        }
        const std::string deviceName = chosenProperties.deviceName;
        result.Add("device_name", deviceName);
        result.Add("device_type", "CPU");
        result.Add("api_version", VersionString(chosenProperties.apiVersion));
        result.Add("driver_version_raw", FormatHex(chosenProperties.driverVersion));
        result.Add("vendor_id", FormatHex(chosenProperties.vendorID, 4));
        result.Add("device_id", FormatHex(chosenProperties.deviceID, 4));
        result.Check("Vulkan enumerated a CPU physical device with llvmpipe/Lavapipe name", true);

        ProbeWindow window;
        if (!window.Create(L"CpuGraphics Vulkan Probe - Lavapipe", 640, 480))
        {
            throw std::runtime_error("CreateWindow failed");
        }
        result.Add("window_size", std::to_string(window.Width()) + "x" + std::to_string(window.Height()));
        result.AddBool("window_on_virtual_display", window.OnVirtualDisplay());
        if (window.OnVirtualDisplay())
        {
            result.Add("window_display", WideToUtf8(window.Target().monitorName));
            result.Add("window_display_rect",
                       std::to_string(window.Target().rect.left) + "," +
                       std::to_string(window.Target().rect.top) + " " +
                       std::to_string(window.Target().width) + "x" +
                       std::to_string(window.Target().height));
        }

        VkWin32SurfaceCreateInfoKHR surfaceInfo = {};
        surfaceInfo.sType = VK_STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR;
        surfaceInfo.hinstance = GetModuleHandleW(nullptr);
        surfaceInfo.hwnd = window.Handle();
        VK_CHECK(api.CreateWin32SurfaceKHR(instance, &surfaceInfo, nullptr, &surface));

        uint32_t queueCount = 0;
        api.GetPhysicalDeviceQueueFamilyProperties(physical, &queueCount, nullptr);
        std::vector<VkQueueFamilyProperties> queueFamilies(queueCount);
        api.GetPhysicalDeviceQueueFamilyProperties(physical, &queueCount, queueFamilies.data());
        uint32_t queueFamilyIndex = UINT32_MAX;
        for (uint32_t i = 0; i < queueCount; ++i)
        {
            VkBool32 present = VK_FALSE;
            api.GetPhysicalDeviceSurfaceSupportKHR(physical, i, surface, &present);
            if ((queueFamilies[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) && present)
            {
                queueFamilyIndex = i;
                break;
            }
        }
        if (queueFamilyIndex == UINT32_MAX)
        {
            throw std::runtime_error("No Vulkan queue family supports both graphics and Win32 presentation");
        }
        result.Add("graphics_present_queue_family", std::to_string(queueFamilyIndex));

        uint32_t deviceExtensionCount = 0;
        VK_CHECK(api.EnumerateDeviceExtensionProperties(physical, nullptr, &deviceExtensionCount, nullptr));
        std::vector<VkExtensionProperties> deviceExtensions(deviceExtensionCount);
        VK_CHECK(api.EnumerateDeviceExtensionProperties(physical, nullptr, &deviceExtensionCount, deviceExtensions.data()));
        bool hasSwapchain = false;
        for (const auto& extension : deviceExtensions)
        {
            if (std::strcmp(extension.extensionName, VK_KHR_SWAPCHAIN_EXTENSION_NAME) == 0) hasSwapchain = true;
        }
        result.Check("Lavapipe device exposes VK_KHR_swapchain", hasSwapchain);
        if (!hasSwapchain)
        {
            throw std::runtime_error("Lavapipe device lacks VK_KHR_swapchain");
        }

        const float priority = 1.0f;
        VkDeviceQueueCreateInfo queueInfo = {};
        queueInfo.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
        queueInfo.queueFamilyIndex = queueFamilyIndex;
        queueInfo.queueCount = 1;
        queueInfo.pQueuePriorities = &priority;
        const char* deviceExtensionsEnabled[] = {VK_KHR_SWAPCHAIN_EXTENSION_NAME};
        VkDeviceCreateInfo deviceInfo = {};
        deviceInfo.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
        deviceInfo.queueCreateInfoCount = 1;
        deviceInfo.pQueueCreateInfos = &queueInfo;
        deviceInfo.enabledExtensionCount = 1;
        deviceInfo.ppEnabledExtensionNames = deviceExtensionsEnabled;
        VK_CHECK(api.CreateDevice(physical, &deviceInfo, nullptr, &device));
        VkQueue queue = VK_NULL_HANDLE;
        api.GetDeviceQueue(device, queueFamilyIndex, 0, &queue);

        VkCommandPoolCreateInfo poolInfo = {};
        poolInfo.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
        poolInfo.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        poolInfo.queueFamilyIndex = queueFamilyIndex;
        VkCommandPool commandPool = VK_NULL_HANDLE;
        VK_CHECK(api.CreateCommandPool(device, &poolInfo, nullptr, &commandPool));

        VkShaderModuleCreateInfo vertexModuleInfo = {};
        vertexModuleInfo.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
        vertexModuleInfo.codeSize = sizeof(vk_fullscreen_vert_spv);
        vertexModuleInfo.pCode = vk_fullscreen_vert_spv;
        VkShaderModule vertexShader = VK_NULL_HANDLE;
        VK_CHECK(api.CreateShaderModule(device, &vertexModuleInfo, nullptr, &vertexShader));
        VkShaderModuleCreateInfo fragmentModuleInfo = {};
        fragmentModuleInfo.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
        fragmentModuleInfo.codeSize = sizeof(vk_fullscreen_frag_spv);
        fragmentModuleInfo.pCode = vk_fullscreen_frag_spv;
        VkShaderModule fragmentShader = VK_NULL_HANDLE;
        VK_CHECK(api.CreateShaderModule(device, &fragmentModuleInfo, nullptr, &fragmentShader));
        VkPipelineLayoutCreateInfo pipelineLayoutInfo = {};
        pipelineLayoutInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
        VkPipelineLayout pipelineLayout = VK_NULL_HANDLE;
        VK_CHECK(api.CreatePipelineLayout(device, &pipelineLayoutInfo, nullptr, &pipelineLayout));

        VkFence fence = VK_NULL_HANDLE;
        VkFenceCreateInfo fenceInfo = {};
        fenceInfo.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
        VK_CHECK(api.CreateFence(device, &fenceInfo, nullptr, &fence));

        // ---- Offscreen render target: 256x256 checkerboard + readback ----
        {
            const VkExtent2D extent = {256, 256};
            VkImageCreateInfo imageInfo = {};
            imageInfo.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
            imageInfo.imageType = VK_IMAGE_TYPE_2D;
            imageInfo.format = VK_FORMAT_R8G8B8A8_UNORM;
            imageInfo.extent = {extent.width, extent.height, 1};
            imageInfo.mipLevels = 1;
            imageInfo.arrayLayers = 1;
            imageInfo.samples = VK_SAMPLE_COUNT_1_BIT;
            imageInfo.tiling = VK_IMAGE_TILING_OPTIMAL;
            imageInfo.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
            imageInfo.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
            imageInfo.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
            VkImage image = VK_NULL_HANDLE;
            VK_CHECK(api.CreateImage(device, &imageInfo, nullptr, &image));
            VkMemoryRequirements imageMemory = {};
            api.GetImageMemoryRequirements(device, image, &imageMemory);
            VkMemoryAllocateInfo allocation = {};
            allocation.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
            allocation.allocationSize = imageMemory.size;
            allocation.memoryTypeIndex = FindMemoryType(api, physical, imageMemory.memoryTypeBits,
                                                        VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
            VkDeviceMemory imageMemoryHandle = VK_NULL_HANDLE;
            VK_CHECK(api.AllocateMemory(device, &allocation, nullptr, &imageMemoryHandle));
            VK_CHECK(api.BindImageMemory(device, image, imageMemoryHandle, 0));
            VkImageViewCreateInfo viewInfo = {};
            viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
            viewInfo.image = image;
            viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D;
            viewInfo.format = imageInfo.format;
            viewInfo.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
            viewInfo.subresourceRange.levelCount = 1;
            viewInfo.subresourceRange.layerCount = 1;
            VkImageView imageView = VK_NULL_HANDLE;
            VK_CHECK(api.CreateImageView(device, &viewInfo, nullptr, &imageView));

            const VkDeviceSize bytes = static_cast<VkDeviceSize>(extent.width) * extent.height * 4;
            VkBufferCreateInfo bufferInfo = {};
            bufferInfo.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
            bufferInfo.size = bytes;
            bufferInfo.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
            bufferInfo.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
            VkBuffer readback = VK_NULL_HANDLE;
            VK_CHECK(api.CreateBuffer(device, &bufferInfo, nullptr, &readback));
            VkMemoryRequirements bufferMemory = {};
            api.GetBufferMemoryRequirements(device, readback, &bufferMemory);
            allocation.allocationSize = bufferMemory.size;
            allocation.memoryTypeIndex = FindMemoryType(api, physical, bufferMemory.memoryTypeBits,
                                                        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                                        VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
            VkDeviceMemory readbackMemory = VK_NULL_HANDLE;
            VK_CHECK(api.AllocateMemory(device, &allocation, nullptr, &readbackMemory));
            VK_CHECK(api.BindBufferMemory(device, readback, readbackMemory, 0));
            void* mapped = nullptr;
            VK_CHECK(api.MapMemory(device, readbackMemory, 0, VK_WHOLE_SIZE, 0, &mapped));

            VkRenderPass renderPass = CreateRenderPass(api, device, imageInfo.format);
            VkFramebufferCreateInfo framebufferInfo = {};
            framebufferInfo.sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
            framebufferInfo.renderPass = renderPass;
            framebufferInfo.attachmentCount = 1;
            framebufferInfo.pAttachments = &imageView;
            framebufferInfo.width = extent.width;
            framebufferInfo.height = extent.height;
            framebufferInfo.layers = 1;
            VkFramebuffer framebuffer = VK_NULL_HANDLE;
            VK_CHECK(api.CreateFramebuffer(device, &framebufferInfo, nullptr, &framebuffer));
            VkPipeline pipeline = CreatePipeline(api, device, renderPass, pipelineLayout, vertexShader,
                                                 fragmentShader, extent);

            VkCommandBufferAllocateInfo commandInfo = {};
            commandInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
            commandInfo.commandPool = commandPool;
            commandInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
            commandInfo.commandBufferCount = 1;
            VkCommandBuffer commandBuffer = VK_NULL_HANDLE;
            VK_CHECK(api.AllocateCommandBuffers(device, &commandInfo, &commandBuffer));
            VkCommandBufferBeginInfo beginInfo = {};
            beginInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
            beginInfo.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
            VK_CHECK(api.BeginCommandBuffer(commandBuffer, &beginInfo));
            VkClearValue clear = {};
            clear.color.float32[3] = 1.0f;
            VkRenderPassBeginInfo passInfo = {};
            passInfo.sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
            passInfo.renderPass = renderPass;
            passInfo.framebuffer = framebuffer;
            passInfo.renderArea.extent = extent;
            passInfo.clearValueCount = 1;
            passInfo.pClearValues = &clear;
            api.CmdBeginRenderPass(commandBuffer, &passInfo, VK_SUBPASS_CONTENTS_INLINE);
            api.CmdBindPipeline(commandBuffer, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
            api.CmdDraw(commandBuffer, 3, 1, 0, 0);
            api.CmdEndRenderPass(commandBuffer);
            CmdPrepareImageForCopy(api, commandBuffer, image);
            CmdCopyAndHostBarrier(api, commandBuffer, image, readback, extent);
            VK_CHECK(api.EndCommandBuffer(commandBuffer));
            VkSubmitInfo submit = {};
            submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
            submit.commandBufferCount = 1;
            submit.pCommandBuffers = &commandBuffer;
            VK_CHECK(api.QueueSubmit(queue, 1, &submit, fence));
            VK_CHECK(api.WaitForFences(device, 1, &fence, VK_TRUE, UINT64_MAX));
            VK_CHECK(api.ResetFences(device, 1, &fence));
            const uint8_t* pixels = static_cast<const uint8_t*>(mapped);
            result.Check("Vulkan offscreen shader output blue cell(0,0)",
                         PixelMatches(pixels, extent.width, imageInfo.format, 16, 16));
            result.Check("Vulkan offscreen shader output orange cell(1,0)",
                         PixelMatches(pixels, extent.width, imageInfo.format, 48, 16));
            result.AddBool("offscreen_ppm_saved",
                           SavePpm(outputDir + "\\vulkan_offscreen.ppm", extent.width, extent.height,
                                   pixels, 4, false, IsBgra(imageInfo.format)));
            api.UnmapMemory(device, readbackMemory);
        }

        // ---- Window surface + swap-chain + real presentation ----
        VkSurfaceCapabilitiesKHR caps = {};
        VK_CHECK(api.GetPhysicalDeviceSurfaceCapabilitiesKHR(physical, surface, &caps));
        uint32_t formatCount = 0;
        VK_CHECK(api.GetPhysicalDeviceSurfaceFormatsKHR(physical, surface, &formatCount, nullptr));
        std::vector<VkSurfaceFormatKHR> formats(formatCount);
        VK_CHECK(api.GetPhysicalDeviceSurfaceFormatsKHR(physical, surface, &formatCount, formats.data()));
        if (formats.empty())
        {
            throw std::runtime_error("Lavapipe Win32 surface has no formats");
        }
        VkSurfaceFormatKHR surfaceFormat = formats[0];
        bool formatChosen = false;
        for (const auto& candidate : formats)
        {
            if (candidate.format == VK_FORMAT_B8G8R8A8_UNORM && candidate.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR)
            {
                surfaceFormat = candidate;
                formatChosen = true;
                break;
            }
        }
        for (const auto& candidate : formats)
        {
            if (!formatChosen && candidate.format == VK_FORMAT_R8G8B8A8_UNORM &&
                candidate.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR)
            {
                surfaceFormat = candidate;
                formatChosen = true;
                break;
            }
        }
        if (!formatChosen)
        {
            for (const auto& candidate : formats)
            {
                if (candidate.format == VK_FORMAT_B8G8R8A8_UNORM || candidate.format == VK_FORMAT_R8G8B8A8_UNORM)
                {
                    surfaceFormat = candidate;
                    formatChosen = true;
                    break;
                }
            }
        }
        if (!formatChosen)
        {
            throw std::runtime_error("Lavapipe Win32 surface has no 8-bit UNORM format usable by the probe");
        }

        uint32_t presentModeCount = 0;
        VK_CHECK(api.GetPhysicalDeviceSurfacePresentModesKHR(physical, surface, &presentModeCount, nullptr));
        std::vector<VkPresentModeKHR> presentModes(presentModeCount);
        VK_CHECK(api.GetPhysicalDeviceSurfacePresentModesKHR(physical, surface, &presentModeCount, presentModes.data()));
        VkPresentModeKHR presentMode = VK_PRESENT_MODE_FIFO_KHR;
        if (std::find(presentModes.begin(), presentModes.end(), VK_PRESENT_MODE_FIFO_KHR) == presentModes.end())
        {
            presentMode = presentModes.empty() ? VK_PRESENT_MODE_FIFO_KHR : presentModes[0];
        }
        VkExtent2D extent = caps.currentExtent;
        if (extent.width == 0xFFFFFFFFu || extent.height == 0xFFFFFFFFu)
        {
            extent.width = static_cast<uint32_t>(window.Width());
            extent.height = static_cast<uint32_t>(window.Height());
            extent.width = std::clamp(extent.width, caps.minImageExtent.width, caps.maxImageExtent.width);
            extent.height = std::clamp(extent.height, caps.minImageExtent.height, caps.maxImageExtent.height);
        }
        uint32_t imageCount = std::max(caps.minImageCount, 2u);
        if (caps.maxImageCount > 0 && imageCount > caps.maxImageCount)
        {
            imageCount = caps.maxImageCount;
        }
        VkCompositeAlphaFlagBitsKHR compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
        if ((caps.supportedCompositeAlpha & compositeAlpha) == 0)
        {
            const VkCompositeAlphaFlagBitsKHR fallbacks[] = {
                VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR,
                VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR,
                VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR
            };
            for (auto candidate : fallbacks)
            {
                if (caps.supportedCompositeAlpha & candidate)
                {
                    compositeAlpha = candidate;
                    break;
                }
            }
        }
        VkSwapchainCreateInfoKHR swapInfo = {};
        swapInfo.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR;
        swapInfo.surface = surface;
        swapInfo.minImageCount = imageCount;
        swapInfo.imageFormat = surfaceFormat.format;
        swapInfo.imageColorSpace = surfaceFormat.colorSpace;
        swapInfo.imageExtent = extent;
        swapInfo.imageArrayLayers = 1;
        swapInfo.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
        swapInfo.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
        swapInfo.preTransform = caps.currentTransform;
        swapInfo.compositeAlpha = compositeAlpha;
        swapInfo.presentMode = presentMode;
        swapInfo.clipped = VK_TRUE;
        VkSwapchainKHR swapchain = VK_NULL_HANDLE;
        VK_CHECK(api.CreateSwapchainKHR(device, &swapInfo, nullptr, &swapchain));
        uint32_t swapImageCount = 0;
        VK_CHECK(api.GetSwapchainImagesKHR(device, swapchain, &swapImageCount, nullptr));
        std::vector<VkImage> swapImages(swapImageCount);
        VK_CHECK(api.GetSwapchainImagesKHR(device, swapchain, &swapImageCount, swapImages.data()));
        result.Add("swapchain_size", std::to_string(extent.width) + "x" + std::to_string(extent.height));
        result.Add("swapchain_format", std::to_string(static_cast<int>(surfaceFormat.format)));
        result.Add("swapchain_present_mode", std::to_string(static_cast<int>(presentMode)));
        result.Add("swapchain_image_count", std::to_string(swapImageCount));
        result.Check("Vulkan created a Win32 swap-chain", swapchain != VK_NULL_HANDLE && swapImageCount >= 2);

        std::vector<VkImageView> swapViews(swapImageCount, VK_NULL_HANDLE);
        std::vector<VkFramebuffer> swapFramebuffers(swapImageCount, VK_NULL_HANDLE);
        VkRenderPass swapRenderPass = CreateRenderPass(api, device, surfaceFormat.format);
        for (uint32_t i = 0; i < swapImageCount; ++i)
        {
            VkImageViewCreateInfo viewInfo = {};
            viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
            viewInfo.image = swapImages[i];
            viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D;
            viewInfo.format = surfaceFormat.format;
            viewInfo.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
            viewInfo.subresourceRange.levelCount = 1;
            viewInfo.subresourceRange.layerCount = 1;
            VK_CHECK(api.CreateImageView(device, &viewInfo, nullptr, &swapViews[i]));
            VkFramebufferCreateInfo framebufferInfo = {};
            framebufferInfo.sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
            framebufferInfo.renderPass = swapRenderPass;
            framebufferInfo.attachmentCount = 1;
            framebufferInfo.pAttachments = &swapViews[i];
            framebufferInfo.width = extent.width;
            framebufferInfo.height = extent.height;
            framebufferInfo.layers = 1;
            VK_CHECK(api.CreateFramebuffer(device, &framebufferInfo, nullptr, &swapFramebuffers[i]));
        }
        VkPipeline swapPipeline = CreatePipeline(api, device, swapRenderPass, pipelineLayout, vertexShader,
                                                 fragmentShader, extent);

        const VkDeviceSize swapBytes = static_cast<VkDeviceSize>(extent.width) * extent.height * 4;
        VkBufferCreateInfo swapBufferInfo = {};
        swapBufferInfo.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
        swapBufferInfo.size = swapBytes;
        swapBufferInfo.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
        swapBufferInfo.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        VkBuffer swapReadback = VK_NULL_HANDLE;
        VK_CHECK(api.CreateBuffer(device, &swapBufferInfo, nullptr, &swapReadback));
        VkMemoryRequirements swapMemoryRequirements = {};
        api.GetBufferMemoryRequirements(device, swapReadback, &swapMemoryRequirements);
        VkMemoryAllocateInfo swapAllocation = {};
        swapAllocation.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
        swapAllocation.allocationSize = swapMemoryRequirements.size;
        swapAllocation.memoryTypeIndex = FindMemoryType(api, physical, swapMemoryRequirements.memoryTypeBits,
                                                        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                                        VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        VkDeviceMemory swapReadbackMemory = VK_NULL_HANDLE;
        VK_CHECK(api.AllocateMemory(device, &swapAllocation, nullptr, &swapReadbackMemory));
        VK_CHECK(api.BindBufferMemory(device, swapReadback, swapReadbackMemory, 0));
        void* swapMapped = nullptr;
        VK_CHECK(api.MapMemory(device, swapReadbackMemory, 0, VK_WHOLE_SIZE, 0, &swapMapped));

        VkSemaphoreCreateInfo semaphoreInfo = {};
        semaphoreInfo.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
        VkSemaphore imageAvailable = VK_NULL_HANDLE;
        VkSemaphore renderFinished = VK_NULL_HANDLE;
        VK_CHECK(api.CreateSemaphore(device, &semaphoreInfo, nullptr, &imageAvailable));
        VK_CHECK(api.CreateSemaphore(device, &semaphoreInfo, nullptr, &renderFinished));

        VkCommandBufferAllocateInfo swapCommandInfo = {};
        swapCommandInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
        swapCommandInfo.commandPool = commandPool;
        swapCommandInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        swapCommandInfo.commandBufferCount = 2;
        VkCommandBuffer swapCommands[2] = {};
        VK_CHECK(api.AllocateCommandBuffers(device, &swapCommandInfo, swapCommands));

        for (int frame = 0; frame < 2; ++frame)
        {
            VK_CHECK(api.ResetFences(device, 1, &fence));
            uint32_t imageIndex = 0;
            VK_CHECK(api.AcquireNextImageKHR(device, swapchain, UINT64_MAX, imageAvailable,
                                             VK_NULL_HANDLE, &imageIndex));
            VkCommandBuffer commandBuffer = swapCommands[frame];
            VkCommandBufferBeginInfo beginInfo = {};
            beginInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
            beginInfo.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
            VK_CHECK(api.BeginCommandBuffer(commandBuffer, &beginInfo));
            VkClearValue clear = {};
            clear.color.float32[0] = 0.05f;
            clear.color.float32[1] = 0.05f;
            clear.color.float32[2] = 0.08f;
            clear.color.float32[3] = 1.0f;
            VkRenderPassBeginInfo passInfo = {};
            passInfo.sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
            passInfo.renderPass = swapRenderPass;
            passInfo.framebuffer = swapFramebuffers[imageIndex];
            passInfo.renderArea.extent = extent;
            passInfo.clearValueCount = 1;
            passInfo.pClearValues = &clear;
            api.CmdBeginRenderPass(commandBuffer, &passInfo, VK_SUBPASS_CONTENTS_INLINE);
            api.CmdBindPipeline(commandBuffer, VK_PIPELINE_BIND_POINT_GRAPHICS, swapPipeline);
            api.CmdDraw(commandBuffer, 3, 1, 0, 0);
            api.CmdEndRenderPass(commandBuffer);
            CmdPrepareImageForCopy(api, commandBuffer, swapImages[imageIndex]);
            CmdCopyAndHostBarrier(api, commandBuffer, swapImages[imageIndex], swapReadback, extent);
            VkImageMemoryBarrier toPresent = {};
            toPresent.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
            toPresent.srcAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
            toPresent.dstAccessMask = 0;
            toPresent.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
            toPresent.newLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
            toPresent.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
            toPresent.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
            toPresent.image = swapImages[imageIndex];
            toPresent.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
            toPresent.subresourceRange.levelCount = 1;
            toPresent.subresourceRange.layerCount = 1;
            api.CmdPipelineBarrier(commandBuffer, VK_PIPELINE_STAGE_TRANSFER_BIT,
                                   VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, nullptr, 0, nullptr,
                                   1, &toPresent);
            VK_CHECK(api.EndCommandBuffer(commandBuffer));

            const VkPipelineStageFlags waitStage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
            VkSubmitInfo submit = {};
            submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
            submit.waitSemaphoreCount = 1;
            submit.pWaitSemaphores = &imageAvailable;
            submit.pWaitDstStageMask = &waitStage;
            submit.commandBufferCount = 1;
            submit.pCommandBuffers = &commandBuffer;
            submit.signalSemaphoreCount = 1;
            submit.pSignalSemaphores = &renderFinished;
            VK_CHECK(api.QueueSubmit(queue, 1, &submit, fence));
            VK_CHECK(api.WaitForFences(device, 1, &fence, VK_TRUE, UINT64_MAX));
            const uint8_t* pixels = static_cast<const uint8_t*>(swapMapped);
            result.Check("Vulkan swap-chain shader frame " + std::to_string(frame) + " matches checkerboard",
                         PixelMatches(pixels, static_cast<int>(extent.width), surfaceFormat.format, 16, 16) &&
                         PixelMatches(pixels, static_cast<int>(extent.width), surfaceFormat.format, 48, 16));
            if (frame == 1)
            {
                result.AddBool("window_ppm_saved",
                               SavePpm(outputDir + "\\vulkan_window_frame.ppm",
                                       static_cast<int>(extent.width), static_cast<int>(extent.height),
                                       pixels, 4, false, IsBgra(surfaceFormat.format)));
            }
            VkPresentInfoKHR present = {};
            present.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
            present.waitSemaphoreCount = 1;
            present.pWaitSemaphores = &renderFinished;
            present.swapchainCount = 1;
            present.pSwapchains = &swapchain;
            present.pImageIndices = &imageIndex;
            VkResult presentResult = api.QueuePresentKHR(queue, &present);
            if (presentResult != VK_SUCCESS && presentResult != VK_SUBOPTIMAL_KHR)
            {
                throw std::runtime_error("vkQueuePresentKHR returned " + std::to_string(presentResult));
            }
            VK_CHECK(api.QueueWaitIdle(queue));
        }
        result.Check("Vulkan Lavapipe presented swap-chain frames on Win32 surface", true);
        window.Pump(std::max(50, holdMs));
        result.AddBool("desktop_capture_saved",
                       CaptureClientArea(window.Handle(), outputDir + "\\vulkan_desktop_capture.ppm"));
    }
    catch (const std::exception& e)
    {
        if (result.error.empty())
        {
            result.error = e.what();
        }
        else
        {
            result.Add("secondary_error", e.what());
        }
    }

    if (device != VK_NULL_HANDLE)
    {
        if (api.DeviceWaitIdle) api.DeviceWaitIdle(device);
        api.DestroyDevice(device, nullptr);
    }
    if (surface != VK_NULL_HANDLE && api.DestroySurfaceKHR)
    {
        api.DestroySurfaceKHR(instance, surface, nullptr);
    }
    if (instance != VK_NULL_HANDLE && api.DestroyInstance)
    {
        api.DestroyInstance(instance, nullptr);
    }
    result.passed = result.error.empty() && !result.checks.empty();
}
