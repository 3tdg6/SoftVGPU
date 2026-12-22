#include "ProbeBackends.h"

#include <GL/gl.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>
#include <string>
#include <vector>

#ifndef GL_FRAGMENT_SHADER
#define GL_FRAGMENT_SHADER 0x8B30
#define GL_VERTEX_SHADER 0x8B31
#define GL_COMPILE_STATUS 0x8B81
#define GL_LINK_STATUS 0x8B82
#define GL_SHADING_LANGUAGE_VERSION 0x8B8C
#define GL_ARRAY_BUFFER 0x8892
#define GL_STATIC_DRAW 0x88E4
#define GL_FRAMEBUFFER 0x8D40
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_RGBA8 0x8058
#define GL_BACK 0x0405
#define GL_TEXTURE_MIN_FILTER 0x2801
#define GL_TEXTURE_MAG_FILTER 0x2800
#define GL_LINEAR 0x2601
#define GL_TEXTURE0 0x84C0
#endif

namespace
{
    using GlCreateShaderFn = GLuint(APIENTRY*)(GLenum);
    using GlShaderSourceFn = void(APIENTRY*)(GLuint, GLsizei, const char* const*, const GLint*);
    using GlCompileShaderFn = void(APIENTRY*)(GLuint);
    using GlGetShaderivFn = void(APIENTRY*)(GLuint, GLenum, GLint*);
    using GlGetShaderInfoLogFn = void(APIENTRY*)(GLuint, GLsizei, GLsizei*, char*);
    using GlDeleteShaderFn = void(APIENTRY*)(GLuint);
    using GlCreateProgramFn = GLuint(APIENTRY*)(void);
    using GlAttachShaderFn = void(APIENTRY*)(GLuint, GLuint);
    using GlLinkProgramFn = void(APIENTRY*)(GLuint);
    using GlGetProgramivFn = void(APIENTRY*)(GLuint, GLenum, GLint*);
    using GlGetProgramInfoLogFn = void(APIENTRY*)(GLuint, GLsizei, GLsizei*, char*);
    using GlUseProgramFn = void(APIENTRY*)(GLuint);
    using GlDeleteProgramFn = void(APIENTRY*)(GLuint);
    using GlGenVertexArraysFn = void(APIENTRY*)(GLsizei, GLuint*);
    using GlBindVertexArrayFn = void(APIENTRY*)(GLuint);
    using GlDeleteVertexArraysFn = void(APIENTRY*)(GLsizei, const GLuint*);
    using GlGenFramebuffersFn = void(APIENTRY*)(GLsizei, GLuint*);
    using GlBindFramebufferFn = void(APIENTRY*)(GLenum, GLuint);
    using GlFramebufferTexture2DFn = void(APIENTRY*)(GLenum, GLenum, GLenum, GLuint, GLint);
    using GlCheckFramebufferStatusFn = GLenum(APIENTRY*)(GLenum);
    using GlDeleteFramebuffersFn = void(APIENTRY*)(GLsizei, const GLuint*);
    using GlActiveTextureFn = void(APIENTRY*)(GLenum);

    struct GlApi
    {
        GlCreateShaderFn CreateShader = nullptr;
        GlShaderSourceFn ShaderSource = nullptr;
        GlCompileShaderFn CompileShader = nullptr;
        GlGetShaderivFn GetShaderiv = nullptr;
        GlGetShaderInfoLogFn GetShaderInfoLog = nullptr;
        GlDeleteShaderFn DeleteShader = nullptr;
        GlCreateProgramFn CreateProgram = nullptr;
        GlAttachShaderFn AttachShader = nullptr;
        GlLinkProgramFn LinkProgram = nullptr;
        GlGetProgramivFn GetProgramiv = nullptr;
        GlGetProgramInfoLogFn GetProgramInfoLog = nullptr;
        GlUseProgramFn UseProgram = nullptr;
        GlDeleteProgramFn DeleteProgram = nullptr;
        GlGenVertexArraysFn GenVertexArrays = nullptr;
        GlBindVertexArrayFn BindVertexArray = nullptr;
        GlDeleteVertexArraysFn DeleteVertexArrays = nullptr;
        GlGenFramebuffersFn GenFramebuffers = nullptr;
        GlBindFramebufferFn BindFramebuffer = nullptr;
        GlFramebufferTexture2DFn FramebufferTexture2D = nullptr;
        GlCheckFramebufferStatusFn CheckFramebufferStatus = nullptr;
        GlDeleteFramebuffersFn DeleteFramebuffers = nullptr;
        GlActiveTextureFn ActiveTexture = nullptr;
    };

    template <typename T>
    void LoadGlProc(T& target, const char* name)
    {
        PROC proc = wglGetProcAddress(name);
        if (!proc || proc == reinterpret_cast<PROC>(1) || proc == reinterpret_cast<PROC>(2) ||
            proc == reinterpret_cast<PROC>(3) || proc == reinterpret_cast<PROC>(-1))
        {
            throw std::runtime_error(std::string("wglGetProcAddress failed for ") + name);
        }
        target = reinterpret_cast<T>(proc);
    }

    std::string GlString(GLenum name)
    {
        const unsigned char* s = glGetString(name);
        return s ? reinterpret_cast<const char*>(s) : "<null>";
    }

    void ThrowGlError(const char* stage)
    {
        GLenum error = glGetError();
        if (error != GL_NO_ERROR)
        {
            throw std::runtime_error(std::string("OpenGL error at ") + stage + ": 0x" +
                                     FormatHex(error, 4));
        }
    }

    bool Near(uint8_t actual, uint8_t expected, int tolerance = 3)
    {
        return std::abs(static_cast<int>(actual) - static_cast<int>(expected)) <= tolerance;
    }

    bool PixelIs(const uint8_t* rgba, int width, int x, int y, uint8_t r, uint8_t g, uint8_t b)
    {
        const uint8_t* p = rgba + (static_cast<size_t>(y) * width + x) * 4;
        return Near(p[0], r) && Near(p[1], g) && Near(p[2], b) && Near(p[3], 255);
    }

    GLuint CompileShader(GLenum type, const char* source, const std::string& label, GlApi& gl)
    {
        GLuint shader = gl.CreateShader(type);
        gl.ShaderSource(shader, 1, &source, nullptr);
        gl.CompileShader(shader);
        GLint status = 0;
        gl.GetShaderiv(shader, GL_COMPILE_STATUS, &status);
        if (!status)
        {
            char log[2048] = {};
            GLsizei length = 0;
            gl.GetShaderInfoLog(shader, sizeof(log) - 1, &length, log);
            gl.DeleteShader(shader);
            throw std::runtime_error(label + " shader compile failed: " + log);
        }
        return shader;
    }
}

void RunOpenGLProbe(ProbeResult& result, const std::string& outputDir, int holdMs)
{
    result.name = "opengl";
    result.ran = true;

    const char* vertexSource = R"GL(#version 330 core
out vec2 vUV;
void main()
{
    vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
    vUV = p;
    gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
}
)GL";
    const char* fragmentSource = R"GL(#version 330 core
out vec4 oColor;
void main()
{
    ivec2 cell = ivec2(floor(gl_FragCoord.xy / 32.0));
    bool odd = (((cell.x + cell.y) & 1) != 0);
    oColor = odd ? vec4(1.0, 0.25, 0.0, 1.0) : vec4(0.0, 0.5, 1.0, 1.0);
}
)GL";

    HDC dc = nullptr;
    HGLRC context = nullptr;
    try
    {
        auto displays = EnumerateDisplayTargets();
        result.Add("display_count", std::to_string(displays.size()));
        ProbeWindow window;
        if (!window.Create(L"CpuGraphics OpenGL Probe - llvmpipe", 640, 480))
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

        HMODULE glModule = GetModuleHandleW(L"opengl32.dll");
        wchar_t modulePath[MAX_PATH] = {};
        GetModuleFileNameW(glModule, modulePath, MAX_PATH);
        result.Add("opengl32_module", WideToUtf8(modulePath));

        dc = GetDC(window.Handle());
        if (!dc)
        {
            throw std::runtime_error("GetDC failed");
        }
        PIXELFORMATDESCRIPTOR pfd = {};
        pfd.nSize = sizeof(pfd);
        pfd.nVersion = 1;
        pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
        pfd.iPixelType = PFD_TYPE_RGBA;
        pfd.cColorBits = 32;
        pfd.cDepthBits = 24;
        pfd.cStencilBits = 8;
        pfd.iLayerType = PFD_MAIN_PLANE;
        int pixelFormat = ChoosePixelFormat(dc, &pfd);
        if (pixelFormat == 0 || !SetPixelFormat(dc, pixelFormat, &pfd))
        {
            throw std::runtime_error("ChoosePixelFormat/SetPixelFormat failed");
        }
        context = wglCreateContext(dc);
        if (!context || !wglMakeCurrent(dc, context))
        {
            throw std::runtime_error("wglCreateContext/wglMakeCurrent failed");
        }

        const std::string vendor = GlString(GL_VENDOR);
        const std::string renderer = GlString(GL_RENDERER);
        const std::string version = GlString(GL_VERSION);
        const std::string glsl = GlString(GL_SHADING_LANGUAGE_VERSION);
        result.Add("vendor", vendor);
        result.Add("renderer", renderer);
        result.Add("version", version);
        result.Add("glsl_version", glsl);
        result.Check("OpenGL renderer is Mesa llvmpipe (CPU)", renderer.find("llvmpipe") != std::string::npos);
        result.Check("OpenGL vendor is Mesa", vendor.find("Mesa") != std::string::npos);
        result.Check("OpenGL version is at least 3.3", version.rfind("4.", 0) == 0 || version.rfind("3.3", 0) == 0);

        GlApi gl;
        LoadGlProc(gl.CreateShader, "glCreateShader");
        LoadGlProc(gl.ShaderSource, "glShaderSource");
        LoadGlProc(gl.CompileShader, "glCompileShader");
        LoadGlProc(gl.GetShaderiv, "glGetShaderiv");
        LoadGlProc(gl.GetShaderInfoLog, "glGetShaderInfoLog");
        LoadGlProc(gl.DeleteShader, "glDeleteShader");
        LoadGlProc(gl.CreateProgram, "glCreateProgram");
        LoadGlProc(gl.AttachShader, "glAttachShader");
        LoadGlProc(gl.LinkProgram, "glLinkProgram");
        LoadGlProc(gl.GetProgramiv, "glGetProgramiv");
        LoadGlProc(gl.GetProgramInfoLog, "glGetProgramInfoLog");
        LoadGlProc(gl.UseProgram, "glUseProgram");
        LoadGlProc(gl.DeleteProgram, "glDeleteProgram");
        LoadGlProc(gl.GenVertexArrays, "glGenVertexArrays");
        LoadGlProc(gl.BindVertexArray, "glBindVertexArray");
        LoadGlProc(gl.DeleteVertexArrays, "glDeleteVertexArrays");
        LoadGlProc(gl.GenFramebuffers, "glGenFramebuffers");
        LoadGlProc(gl.BindFramebuffer, "glBindFramebuffer");
        LoadGlProc(gl.FramebufferTexture2D, "glFramebufferTexture2D");
        LoadGlProc(gl.CheckFramebufferStatus, "glCheckFramebufferStatus");
        LoadGlProc(gl.DeleteFramebuffers, "glDeleteFramebuffers");
        LoadGlProc(gl.ActiveTexture, "glActiveTexture");

        GLuint vertexShader = CompileShader(GL_VERTEX_SHADER, vertexSource, "vertex", gl);
        GLuint fragmentShader = CompileShader(GL_FRAGMENT_SHADER, fragmentSource, "fragment", gl);
        GLuint program = gl.CreateProgram();
        gl.AttachShader(program, vertexShader);
        gl.AttachShader(program, fragmentShader);
        gl.LinkProgram(program);
        GLint linked = 0;
        gl.GetProgramiv(program, GL_LINK_STATUS, &linked);
        gl.DeleteShader(vertexShader);
        gl.DeleteShader(fragmentShader);
        if (!linked)
        {
            char log[2048] = {};
            GLsizei length = 0;
            gl.GetProgramInfoLog(program, sizeof(log) - 1, &length, log);
            throw std::runtime_error(std::string("OpenGL program link failed: ") + log);
        }
        gl.UseProgram(program);
        GLuint vao = 0;
        gl.GenVertexArrays(1, &vao);
        gl.BindVertexArray(vao);
        gl.ActiveTexture(GL_TEXTURE0);

        // Offscreen 256x256 checkerboard, read back and validate two cells.
        constexpr int kOffscreenSize = 256;
        GLuint texture = 0;
        GLuint framebuffer = 0;
        glGenTextures(1, &texture);
        glBindTexture(GL_TEXTURE_2D, texture);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, kOffscreenSize, kOffscreenSize, 0,
                     GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        gl.GenFramebuffers(1, &framebuffer);
        gl.BindFramebuffer(GL_FRAMEBUFFER, framebuffer);
        gl.FramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
        if (gl.CheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE)
        {
            throw std::runtime_error("OpenGL framebuffer is not complete");
        }
        glViewport(0, 0, kOffscreenSize, kOffscreenSize);
        glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        glFinish();
        ThrowGlError("offscreen draw");

        std::vector<uint8_t> offscreen(static_cast<size_t>(kOffscreenSize) * kOffscreenSize * 4);
        glReadPixels(0, 0, kOffscreenSize, kOffscreenSize, GL_RGBA, GL_UNSIGNED_BYTE, offscreen.data());
        ThrowGlError("offscreen readback");
        result.Check("FBO shader draw produced blue cell(0,0)",
                     PixelIs(offscreen.data(), kOffscreenSize, 16, 16, 0, 128, 255));
        result.Check("FBO shader draw produced orange cell(1,0)",
                     PixelIs(offscreen.data(), kOffscreenSize, 48, 16, 255, 64, 0));
        result.AddBool("offscreen_ppm_saved",
                       SavePpm(outputDir + "\\opengl_offscreen.ppm", kOffscreenSize, kOffscreenSize,
                               offscreen.data(), 4, true, false));

        // Draw into the real window's default framebuffer, present, then hold
        // long enough for DWM to compose it on the virtual display.
        gl.BindFramebuffer(GL_FRAMEBUFFER, 0);
        glViewport(0, 0, window.Width(), window.Height());
        glClearColor(0.05f, 0.05f, 0.08f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        glFinish();
        ThrowGlError("window draw");
        std::vector<uint8_t> windowPixels(static_cast<size_t>(window.Width()) * window.Height() * 4);
        glReadBuffer(GL_BACK);
        glReadPixels(0, 0, window.Width(), window.Height(), GL_RGBA, GL_UNSIGNED_BYTE, windowPixels.data());
        int cx = window.Width() / 2;
        int cy = window.Height() / 2;
        bool centerOdd = (((cx / 32) + (cy / 32)) & 1) != 0;
        result.Check("window default-framebuffer shader draw matches checkerboard",
                     centerOdd ? PixelIs(windowPixels.data(), window.Width(), cx, cy, 255, 64, 0)
                               : PixelIs(windowPixels.data(), window.Width(), cx, cy, 0, 128, 255));
        result.AddBool("window_ppm_saved",
                       SavePpm(outputDir + "\\opengl_window_frame.ppm", window.Width(), window.Height(),
                               windowPixels.data(), 4, true, false));
        if (!SwapBuffers(dc))
        {
            throw std::runtime_error("SwapBuffers failed: " + FormatHresult(GetLastError()));
        }
        window.Pump(std::max(50, holdMs));
        result.AddBool("desktop_capture_saved",
                       CaptureClientArea(window.Handle(), outputDir + "\\opengl_desktop_capture.ppm"));
        ThrowGlError("present");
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

    if (context)
    {
        wglMakeCurrent(nullptr, nullptr);
        wglDeleteContext(context);
    }
    if (dc)
    {
        ReleaseDC(nullptr, dc);
    }
    result.passed = result.error.empty() && !result.checks.empty();
}
