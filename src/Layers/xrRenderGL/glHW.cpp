// glHW.cpp: implementation of the OpenGL specialisation of CHW.
//////////////////////////////////////////////////////////////////////

#include "stdafx.h"
#ifdef XR_PLATFORM_APPLE
#   include "MetalDriver.h"
#endif
#ifdef XR_PLATFORM_APPLE
#   include "xrEngine/MacBenchmark.h"
#   include "xrEngine/MacFramePacer.h"
#   include "xrEngine/MacPresentation.h"
#   include "xrCore/Media/Image.hpp"
#endif
#pragma hdrstop

#include "glHW.h"
#include "xrEngine/XR_IOConsole.h"

namespace xray::render::RENDER_NAMESPACE
{
CHW HW;

void CALLBACK OnDebugCallback(GLenum /*source*/, GLenum /*type*/, GLuint id, GLenum severity, GLsizei /*length*/,
    const GLchar* message, const void* /*userParam*/)
{
    if (severity != GL_DEBUG_SEVERITY_NOTIFICATION)
        Log(message, id);
}

static_assert(std::is_same_v<decltype(&OnDebugCallback), GLDEBUGPROC>);

void UpdateVSync()
{
#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
        return xrmetal::vsync(psDeviceFlags.test(rsVSync));
#endif
#ifdef XR_PLATFORM_WEB
    return; // presentation is paced by the browser
#endif
    if (psDeviceFlags.test(rsVSync))
    {
        // Try adaptive vsync first
        if (SDL_GL_SetSwapInterval(-1) == -1)
            SDL_GL_SetSwapInterval(1);
    }
    else
    {
        SDL_GL_SetSwapInterval(0);
    }
}

CHW::CHW()
{
    if (!ThisInstanceIsGlobal())
        return;

    Device.seqAppActivate.Add(this);
    Device.seqAppDeactivate.Add(this);
}

CHW::~CHW()
{
    if (!ThisInstanceIsGlobal())
        return;

    Device.seqAppActivate.Remove(this);
    Device.seqAppDeactivate.Remove(this);
}

void CHW::OnAppActivate()
{
    if (m_window)
    {
        SDL_RestoreWindow(m_window);
    }
}

void CHW::OnAppDeactivate()
{
#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
        xrmetal::resignFocus();
#endif
    if (m_window)
    {
        if (psDeviceMode.WindowStyle == rsFullscreen || psDeviceMode.WindowStyle == rsFullscreenBorderless)
            SDL_MinimizeWindow(m_window);
    }
}

//////////////////////////////////////////////////////////////////////
// Construction/Destruction
//////////////////////////////////////////////////////////////////////
void CHW::CreateDevice(SDL_Window* hWnd)
{
    ZoneScoped;

    m_window = hWnd;

    R_ASSERT(m_window);

    // Choose the closest pixel format
    SDL_DisplayMode mode;
    SDL_GetWindowDisplayMode(m_window, &mode);
    mode.format = SDL_PIXELFORMAT_RGBA8888;
    // Apply the pixel format to the device context
    SDL_SetWindowDisplayMode(m_window, &mode);

    Caps.fTarget = D3DFMT_A8R8G8B8;
    Caps.fDepth = D3DFMT_D24S8;

#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
    {
        R_ASSERT2(xrmetal::create(m_window, MacBenchmark::hidden), "Metal device creation failed");
        AdapterName = reinterpret_cast<pcstr>(glGetString(GL_RENDERER));
        OpenGLVersionString = "Metal";
        ShadingVersion = "MSL 2.4";
        Msg("* GPU Metal: %s, shaders: %s", AdapterName, ShadingVersion);
        UpdateVSync();
        UpdateViews();
        return;
    }
#endif
    // Create the context
#ifdef XR_PLATFORM_WEB
    EmscriptenWebGLContextAttributes attributes;
    emscripten_webgl_init_context_attributes(&attributes);
    attributes.majorVersion = 2;
    attributes.minorVersion = 0;
    attributes.alpha = false;
    attributes.depth = false;
    attributes.stencil = false;
    attributes.antialias = false;
    attributes.powerPreference = EM_WEBGL_POWER_PREFERENCE_HIGH_PERFORMANCE;

    m_webgl = emscripten_webgl_create_context("#canvas", &attributes);
    if (m_webgl <= 0)
    {
        Log("! WebGL2: could not create drawing context:", m_webgl);
        return;
    }

    if (MakeContextCurrent(IRender::PrimaryContext) != 0)
    {
        Log("! WebGL2: could not make context current");
        return;
    }

    int version;
    {
        ZoneScopedN("gladLoadGLES2");
        version = gladLoadGLES2(reinterpret_cast<GLADloadfunc>(emscripten_webgl_get_proc_address));
    }
    BaseVertexDrawSupported =
        emscripten_webgl_enable_extension(m_webgl, "WEBGL_draw_instanced_base_vertex_base_instance");
    Msg("* WebGL base vertex draws: %s", BaseVertexDrawSupported ? "extension" : "attribute re-pointing");
#else
    m_context = SDL_GL_CreateContext(m_window);
    if (m_context == nullptr)
    {
        Log("! OpenGL: could not create drawing context:", SDL_GetError());
        return;
    }

    if (MakeContextCurrent(IRender::PrimaryContext) != 0)
    {
        Log("! OpenGL: could not make context current:", SDL_GetError());
        return;
    }

    int version;
    {
        ZoneScopedN("gladLoadGL");
        version = gladLoadGL(reinterpret_cast<GLADloadfunc>(SDL_GL_GetProcAddress));
    }
#endif
    if (version == 0)
    {
        Log("! OpenGL: could not initialize GLAD.");
        if (const auto err = SDL_GetError())
            Log("SDL Error:", err);
        return;
    }

    if (ThisInstanceIsGlobal())
    {
        UpdateVSync();

#ifdef DEBUG
        if (glDebugMessageCallback)
        {
            CHK_GL(glEnable(GL_DEBUG_OUTPUT));
            CHK_GL(glDebugMessageCallback((GLDEBUGPROC)OnDebugCallback, nullptr));
        }
#endif // DEBUG
    }

    int iMaxVTFUnits, iMaxCTIUnits;
    glGetIntegerv(GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS, &iMaxVTFUnits);
    glGetIntegerv(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS, &iMaxCTIUnits);

    AdapterName = reinterpret_cast<pcstr>(glGetString(GL_RENDERER));
    OpenGLVersionString = reinterpret_cast<pcstr>(glGetString(GL_VERSION));
    ShadingVersion = reinterpret_cast<pcstr>(glGetString(GL_SHADING_LANGUAGE_VERSION));

    Msg("* GPU vendor: [%s] device: [%s]", glGetString(GL_VENDOR), AdapterName);
    Msg("* GPU OpenGL version: %s", OpenGLVersionString);
    Msg("* GPU OpenGL shading language version: %s", ShadingVersion);
    Msg("* GPU OpenGL VTF units: [%d] CTI units: [%d]", iMaxVTFUnits, iMaxCTIUnits);

#ifdef XR_PLATFORM_WEB
    TextureUploadUnit = u32(iMaxCTIUnits) - 1;
    R_ASSERT2(TextureUploadUnit >= CTexture::rstVertex + CTexture::mtMaxVertexShaderTextures,
        "too few texture units for a dedicated upload unit");
#endif

    ComputeShadersSupported = false; // XXX: Implement compute shaders support

    if (glGenFramebuffers && glBindFramebuffer)
        UpdateViews();
}

void CHW::DestroyDevice()
{
#ifdef XR_PLATFORM_APPLE
    if (offscreenFrame)
    {
        glDeleteFramebuffers(1, &offscreenFrame);
        glDeleteRenderbuffers(1, &offscreenColor);
        offscreenFrame = offscreenColor = 0;
    }
#endif
    if (pFB)
        CHK_GL(glDeleteFramebuffers(1, &pFB));
    pFB = 0;

#ifdef XR_PLATFORM_WEB
    emscripten_webgl_destroy_context(m_webgl);
    m_webgl = 0;
    return;
#endif

#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
        return xrmetal::destroy();
#endif
    if (!m_context)
        return;
    const auto context = SDL_GL_GetCurrentContext();
    if (context == m_context)
        SDL_GL_MakeCurrent(nullptr, nullptr);

    SDL_GL_DeleteContext(m_context);
    m_context = nullptr;
}

//////////////////////////////////////////////////////////////////////
// Resetting device
//////////////////////////////////////////////////////////////////////
void CHW::Reset()
{
    ZoneScoped;

    CHK_GL(glDeleteFramebuffers(1, &pFB));
    pFB = 0;
    UpdateViews();

    UpdateVSync();
}

void CHW::SetPrimaryAttributes(u32& windowFlags)
{
#ifdef XR_PLATFORM_WEB
    return; // the WebGL2 context is created on the canvas directly, not through SDL
#endif
#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
    {
        windowFlags |= SDL_WINDOW_METAL | SDL_WINDOW_ALLOW_HIGHDPI;
        return;
    }
#endif
    windowFlags |= SDL_WINDOW_OPENGL;
#ifdef XR_PLATFORM_APPLE
    windowFlags |= SDL_WINDOW_ALLOW_HIGHDPI;
#endif

    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE);

    SDL_GL_SetAttribute(SDL_GL_RED_SIZE, 8);
    SDL_GL_SetAttribute(SDL_GL_GREEN_SIZE, 8);
    SDL_GL_SetAttribute(SDL_GL_BLUE_SIZE, 8);
    SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 8);

    SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
    SDL_GL_SetAttribute(SDL_GL_STENCIL_SIZE, 8);

    if (!strstr(Core.Params, "-no_gl_context"))
    {
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 4);
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 1);
    }
}

IRender::RenderContext CHW::GetCurrentContext() const
{
#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
        return xrmetal::current() ? IRender::PrimaryContext : IRender::NoContext;
#endif
#ifdef XR_PLATFORM_WEB
    if (emscripten_webgl_get_current_context() == m_webgl)
        return IRender::PrimaryContext;
    return IRender::NoContext;
#else
    const auto context = SDL_GL_GetCurrentContext();
    if (context == m_context)
        return IRender::PrimaryContext;
    return IRender::NoContext;
#endif
}

int CHW::MakeContextCurrent(IRender::RenderContext context) const
{
#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
        return xrmetal::makeCurrent(context == IRender::PrimaryContext) ? 0 : -1;
#endif
    switch (context)
    {
#ifdef XR_PLATFORM_WEB
    case IRender::NoContext:
        return emscripten_webgl_make_context_current(0);

    case IRender::PrimaryContext:
        return emscripten_webgl_make_context_current(m_webgl);
#else
    case IRender::NoContext:
        return SDL_GL_MakeCurrent(nullptr, nullptr);

    case IRender::PrimaryContext:
        return SDL_GL_MakeCurrent(m_window, m_context);
#endif

    default:
        NODEFAULT;
    }
    return -1;
}

void CHW::UpdateViews()
{
    // Create the default framebuffer
    glGenFramebuffers(1, &pFB);
    CHK_GL(glBindFramebuffer(GL_FRAMEBUFFER, pFB));

    BackBufferCount = 1;
}

void CHW::BeginScene() { }
void CHW::EndScene() { }

void CHW::Present()
{
#if 0 // kept for historical reasons
    RImplementation.Target->phase_flip();
#else
    glBindFramebuffer(GL_READ_FRAMEBUFFER, pFB);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
    int width = Device.dwWidth, height = Device.dwHeight;
#ifdef XR_PLATFORM_APPLE
    // A Retina drawable may have a different size than the window, also after
    // dragging between screens. Scale just the final blit, leaving input in points.
    if (MacBenchmark::hidden)
    {
        // Include the final Retina blit in the timings without presenting
        // any pixels to the desktop. Only the compositor is bypassed.
        if (!offscreenFrame)
        {
            offscreenWidth = width;
            offscreenHeight = height;
            int w, h;
            const char* target = std::getenv("OPENXRAY_BENCH_SURFACE");
            if (target && std::sscanf(target, "%dx%d", &w, &h) == 2 &&
                w > 0 && h > 0 && w <= 8192 && h <= 8192)
            {
                offscreenWidth = w;
                offscreenHeight = h;
            }
            glGenFramebuffers(1, &offscreenFrame);
            glGenRenderbuffers(1, &offscreenColor);
            glBindRenderbuffer(GL_RENDERBUFFER, offscreenColor);
            glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, offscreenWidth, offscreenHeight);
            glBindFramebuffer(GL_DRAW_FRAMEBUFFER, offscreenFrame);
            glFramebufferRenderbuffer(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, offscreenColor);
            R_ASSERT(glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
            Msg("* Mac offscreen surface %dx%d", offscreenWidth, offscreenHeight);
        }
        width = offscreenWidth;
        height = offscreenHeight;
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, offscreenFrame);
        if (MacBenchmark::flight)
        {
            const auto& stats = RCache.stat;
            MacBenchmark::draws = stats.render.calls;
            MacBenchmark::solid = stats.r.s_static.verts;
            MacBenchmark::trees = stats.r.s_flora.verts;
            if (MacBenchmark::preview >= 0)
            {
                // Draw a small independent preview, with no desktop capture.
                using namespace XRay::Media;
                const int w = std::min(512, width);
                const int h = std::max(1, w * height / width);
                glBlitFramebuffer(0, 0, Device.dwWidth, Device.dwHeight,
                    0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_LINEAR);
                glBindFramebuffer(GL_READ_FRAMEBUFFER, offscreenFrame);
                xr_vector<u8> pixels(size_t(w)*h*3);
                GLint alignment{};
                glGetIntegerv(GL_PACK_ALIGNMENT, &alignment);
                glPixelStorei(GL_PACK_ALIGNMENT, 1);
                glReadPixels(0, 0, w, h, GL_RGB, GL_UNSIGNED_BYTE, pixels.data());
                glPixelStorei(GL_PACK_ALIGNMENT, alignment);
                glBindFramebuffer(GL_READ_FRAMEBUFFER, pFB);
                char path[48];
                std::snprintf(path, sizeof(path), "shot-%03d.jpg", MacBenchmark::preview);
                if (auto* file = FS.w_open("$screenshots$", path))
                {
                    Image picture{ u32(w), u32(h), pixels.data(), ImageDataFormat::RGB8 };
                    picture.SaveJPEG(*file, 94, true);
                    FS.w_close(file);
                }
            }
        }
    }
    else
        if (xrmetal::requested())
            xrmetal::size(width, height);
        else
            SDL_GL_GetDrawableSize(m_window, &width, &height);

    const auto rect = MacPresentation::viewport(width, height);
    if (rect.w != width || rect.h != height)
    {
        constexpr GLfloat black[4] = {0.f, 0.f, 0.f, 1.f};
        glClearBufferfv(GL_COLOR, 0, black);
    }
    const int left = rect.x;
    const int bottom = height - rect.h - rect.y;
    width = rect.w;
    height = rect.h;
#else
    constexpr int left = 0, bottom = 0;
#endif
    glBlitFramebuffer(
        0, 0, Device.dwWidth, Device.dwHeight,
        left, bottom, left + width, bottom + height,
        GL_COLOR_BUFFER_BIT, (width == int(Device.dwWidth) && height == int(Device.dwHeight)) ? GL_NEAREST : GL_LINEAR);
#endif

#ifdef XR_PLATFORM_APPLE
    if (!GEnv.isDedicatedServer && Device.b_is_Active && !Device.dwPrecacheFrame &&
        !load_screen_renderer.IsActive())
    {
        const int rate = (Device.Paused() || !g_pGameLevel) ? ps_fps_limit_in_menu : ps_fps_limit;
        if (rate > 0 && rate < 501)
            glFlush();
        MacFramePacer::wait(rate);
    }
#endif
#ifndef XR_PLATFORM_WEB
#ifdef XR_PLATFORM_APPLE
    if (xrmetal::requested())
    {
        xrmetal::present();
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, pFB);
    }
    else if (MacBenchmark::hidden)
    {
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, pFB);
        glFlush();
    }
    else
#endif
        SDL_GL_SwapWindow(m_window); // on the web the frame is presented when the loop callback returns
#endif
    CurrentBackBuffer = (CurrentBackBuffer + 1) % BackBufferCount;
}

DeviceState CHW::GetDeviceState() const
{
    //  TODO: OGL: Implement GetDeviceState
    return DeviceState::Normal;
}

std::pair<u32, u32> CHW::GetSurfaceSize()
{
#ifdef XR_PLATFORM_APPLE
    return { Device.dwWidth, Device.dwHeight };
#else
    return { psDeviceMode.Width, psDeviceMode.Height };
#endif
}

bool CHW::ThisInstanceIsGlobal() const
{
    return this == &HW;
}

void CHW::BeginPixEvent(pcstr name) const
{
    if (glPushDebugGroup)
        glPushDebugGroup(GL_DEBUG_SOURCE_APPLICATION, 0, -1, name);
}

void CHW::EndPixEvent() const
{
    if (glPushDebugGroup)
        glPopDebugGroup();
}
} // namespace xray::render::RENDER_NAMESPACE

#ifdef XR_PLATFORM_WEB
namespace xray::render::RENDER_NAMESPACE
{
texture_upload_unit::texture_upload_unit(GLenum target) : target(target)
{
    CHK_GL(glActiveTexture(GL_TEXTURE0 + HW.TextureUploadUnit));
}

texture_upload_unit::~texture_upload_unit()
{
    CHK_GL(glBindTexture(target, 0));
}
} // namespace xray::render::RENDER_NAMESPACE
#endif
