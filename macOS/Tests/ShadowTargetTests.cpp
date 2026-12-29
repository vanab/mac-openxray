// Exercise the actual GL attachment and clear paths on a shared offscreen FBO.
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>

#define XR_PLATFORM_APPLE
#define IC inline
#define PGO(...)
#define CHK_GL(expr) do { expr; assert(glGetError() == GL_NO_ERROR); } while (false)
#define VERIFY assert
#define TRUE 1
#define glClearDepthf glClearDepth
using u32 = GLuint;
using u8 = GLubyte;
enum { D3DCOLORWRITEENABLE_RED = 1, D3DCOLORWRITEENABLE_GREEN = 2,
       D3DCOLORWRITEENABLE_BLUE = 4, D3DCOLORWRITEENABLE_ALPHA = 8 };
constexpr GLenum D3DFMT_D32F_LOCKABLE = GL_DEPTH_COMPONENT32F;
struct Target { GLuint pRT, pZRT, dwWidth, dwHeight, fmt; };
using ref_rt = const Target*;
struct D3D_VIEWPORT { u32 x, y, w, h; float nearZ, farZ; };
struct CBackend
{
    u32 pRT[3]{}, pZB{}, curr_rt_width{}, curr_rt_height{};
    u32 depth_write_mask{}, stencil_writemask{}, colorwrite_mask = ~0u;
    struct { u32 target_rt{}, target_zb{}; } stat;
    void set_RT(GLuint, u32);
    void set_ZB(GLuint);
    u32 get_RT(u32 id) const { return pRT[id]; }
    u32 get_ZB() const { return pZB; }
    void set_ColorWriteEnable(u32 = 15);
    void ClearZB(GLuint, float);
    void ClearZB(GLuint, float, u8);
    void set_pass_targets(const ref_rt&, const ref_rt&, const ref_rt&, const ref_rt&);
    void SetViewport(const D3D_VIEWPORT& v) { glViewport(v.x, v.y, v.w, v.h); }
};
#include "targets.inl"

static CBackend RCache;
struct { struct { bool msaa{}, gbuffer_opt = true, albedo_wo{}; } o; } RImplementation;
constexpr u32 R2FLAG_EXP_SPLIT_SCENE = 1;
struct {
    u32 flags = R2FLAG_EXP_SPLIT_SCENE;
    bool test(u32 bit) const { return (flags & bit) != 0; }
} ps_r2_ls_flags;
#include "Layers/xrRenderGL/MacFrameTargets.h"

void verifySunKernel();

static void verifyScene(const Target& position, const Target& albedo, const Target& depth)
{
    namespace targets = xray::render::RENDER_NAMESPACE::MacFrameTargets;
    RCache = {};
    RCache.set_pass_targets(&position, &albedo, nullptr, &depth);
    RCache.ClearZB(depth.pZRT, .625f, 19);
    RCache.set_ColorWriteEnable();
    glClearColor(.25f, 1.f, .5f, .75f);
    CHK_GL(glClear(GL_COLOR_BUFFER_BIT));
    RCache.set_ColorWriteEnable(0);
    targets::clearColors();
    for (GLenum output : {GL_COLOR_ATTACHMENT0, GL_COLOR_ATTACHMENT1})
    {
        CHK_GL(glReadBuffer(output));
        GLfloat pixel[4]{1, 1, 1, 1};
        CHK_GL(glReadPixels(31, 31, 1, 1, GL_RGBA, GL_FLOAT, pixel));
        for (float channel : pixel)
            assert(channel == 0.f);
    }
    CHK_GL(glReadBuffer(GL_COLOR_ATTACHMENT0));
    GLfloat z{};
    GLubyte stencil{};
    CHK_GL(glReadPixels(4, 4, 1, 1, GL_DEPTH_COMPONENT, GL_FLOAT, &z));
    CHK_GL(glReadPixels(4, 4, 1, 1, GL_STENCIL_INDEX, GL_UNSIGNED_BYTE, &stencil));
    assert(std::abs(z - .625f) < .00001f && stencil == 19);

    auto keep = [&] { return targets::keepScene(&position, &albedo, &depth); };
    assert(keep());
    assert(!targets::keepScene(&albedo, &position, &depth));
    assert(!targets::keepScene(&position, &position, &depth));
    assert(!targets::keepScene(&position, &albedo, &position));
    ps_r2_ls_flags.flags = 0;
    assert(!keep());
    ps_r2_ls_flags.flags = R2FLAG_EXP_SPLIT_SCENE;
    for (unsigned i = 0; i < 8; ++i)
    {
        RImplementation.o = {bool(i & 1), bool(i & 2), bool(i & 4)};
        assert(keep() == (i == 2));
    }
    RImplementation.o = {};
}

int main()
{
    const CGLPixelFormatAttribute attributes[] = { kCGLPFAOpenGLProfile,
        CGLPixelFormatAttribute(kCGLOGLPVersion_GL4_Core), kCGLPFAAccelerated, CGLPixelFormatAttribute(0) };
    CGLPixelFormatObj format{};
    CGLContextObj ctx{};
    GLint count{};
    if (CGLChoosePixelFormat(attributes, &format, &count) != kCGLNoError || !count ||
        CGLCreateContext(format, nullptr, &ctx) != kCGLNoError)
    {
        if (format) CGLReleasePixelFormat(format);
        std::puts("Skipping GL attachment test (no accelerated OpenGL 4.1 context)");
        return 0;
    }
    assert(CGLSetCurrentContext(ctx) == kCGLNoError);
    GLuint fbo{}, textures[4]{};
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glGenTextures(4, textures);
    auto make = [&](int index, GLenum internal, GLenum fmt, GLenum type, u32 size) {
        const GLuint id = textures[index];
        glBindTexture(GL_TEXTURE_2D, id);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D, 0, internal, size, size, 0, fmt, type, nullptr);
        assert(glGetError() == GL_NO_ERROR);
        return Target{id, id, size, size, internal};
    };
    auto color = make(0, GL_RGBA8, GL_RGBA, GL_UNSIGNED_BYTE, 32);
    auto extra = make(1, GL_RGBA16F, GL_RGBA, GL_FLOAT, 32);
    auto packed = make(2, GL_DEPTH24_STENCIL8, GL_DEPTH_STENCIL, GL_UNSIGNED_INT_24_8, 32);
    auto depth = make(3, GL_DEPTH_COMPONENT32F, GL_DEPTH_COMPONENT, GL_FLOAT, 64);
    for (int i = 0; i < 10; ++i)
    {
        verifyScene(extra, color, packed);
        CBackend world{};
        world.set_pass_targets(&color, &extra, nullptr, &packed);
        world.ClearZB(packed.pZRT, 1.f, 19);
        glClearColor(1.f, 0.f, 0.f, 1.f);
        glClear(GL_COLOR_BUFFER_BIT);
        GLubyte pixel[4]{};
        CHK_GL(glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel));
        assert(pixel[0] == 255 && !pixel[1] && !pixel[2]);
        CBackend shadow{};
        shadow.set_pass_targets(nullptr, nullptr, nullptr, &depth);
        for (auto point : { GL_COLOR_ATTACHMENT0, GL_COLOR_ATTACHMENT1, GL_COLOR_ATTACHMENT2, GL_STENCIL_ATTACHMENT })
        {
            GLint type = -1;
            glGetFramebufferAttachmentParameteriv(GL_FRAMEBUFFER, point, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &type);
            assert(type == GL_NONE);
        }
        glDepthMask(GL_FALSE);
        shadow.ClearZB(depth.pZRT, 0.375f);
        GLfloat value{};
        CHK_GL(glReadPixels(63, 63, 1, 1, GL_DEPTH_COMPONENT, GL_FLOAT, &value));
        assert(std::abs(value - 0.375f) < 0.00001f);
        shadow.set_pass_targets(&color, nullptr, nullptr, &packed);
        GLubyte stencil{};
        CHK_GL(glReadPixels(0, 0, 1, 1, GL_STENCIL_INDEX, GL_UNSIGNED_BYTE, &stencil));
        assert(stencil == 19);
    }
    glDeleteFramebuffers(1, &fbo);
    glDeleteTextures(4, textures);
    verifySunKernel();
    std::printf("Shadow target checks passed on %s\n", glGetString(GL_RENDERER));
    CGLSetCurrentContext(nullptr);
    CGLReleaseContext(ctx);
    CGLReleasePixelFormat(format);
}
