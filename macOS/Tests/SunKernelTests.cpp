// Compare the shipping GLSL march with a single-step reference on the same GPU.
#define GL_SILENCE_DEPRECATION
#include <OpenGL/gl3.h>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

namespace
{
constexpr char vertex[] = R"GLSL(#version 410 core
void main()
{
    gl_Position = vec4(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0, 0.0, 1.0);
}
)GLSL";
constexpr char fragment[] = R"GLSL(
#define float3 vec3
#define float4 vec4
uniform sampler2DShadow s_smap;
// The engine derives these from m_shadow for each frame. Keep the reference
// on the GPU too: a compile-time depth series can round to the other side
// of an exactly equal shadow texel.
uniform vec2 shadowZ;
out vec2 result;
float optimized(float depth, float deltaDepth, vec4 current, vec4 delta, float density, float res)
{
)GLSL"
#include "sun-kernel.inl"
R"GLSL(
    return res;
}
void main()
{
    ivec2 p = ivec2(gl_FragCoord.xy);
    vec2 tc = gl_FragCoord.xy / 64.0;
    // Sky, points on either side of the near cutoff, and odd/even trip counts.
    float depth = p.x < 4 ? float[4](0.0, 0.2999, 0.3, 0.3001)[p.x] : 0.3 + float(p.x-3) / 8.0;
    float stepZ = depth * (float(RAY_SAMPLES) - tc.y) / float(RAY_SAMPLES * RAY_SAMPLES);
    // Test both conditions of the affine shortcut independently.
    vec4 current = vec4(tc, shadowZ.x, p.y % 2 == 0 ? 1.0 : 1.125);
    vec4 delta = vec4(tc - 0.5, shadowZ.y, p.y % 4 < 2 ? 0.0 : 0.125) / float(RAY_SAMPLES);
    float density = 0.75 / float(RAY_SAMPLES);
    float res = depth < 0.01 ? 0.75 : 0.0;
    result.x = optimized(depth, stepZ, current, delta, density, res);
    for (int i = 0; i < RAY_SAMPLES; ++i)
    {
        if (depth > 0.3)
            res += density * textureLod(s_smap, current.xyz / current.w, 0.0);
        depth -= stepZ;
        current -= delta;
    }
    result.y = res;
}
)GLSL";

void attach(GLuint program, GLenum stage, const char* src)
{
    GLuint shader = glCreateShader(stage);
    glShaderSource(shader, 1, &src, nullptr);
    glCompileShader(shader);
    GLint ok{};
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok)
    {
        char message[2048]{};
        glGetShaderInfoLog(shader, sizeof(message), nullptr, message);
        std::fprintf(stderr, "%s\n", message);
    }
    assert(ok);
    glAttachShader(program, shader);
    glDeleteShader(shader);
}
} // namespace

void verifySunKernel()
{
    GLuint vao{}, fbo{}, tex[2]{};
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glGenTextures(2, tex);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, tex[0]);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RG32F, 64, 64, 0, GL_RG, GL_FLOAT, nullptr);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex[0], 0);
    assert(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glViewport(0, 0, 64, 64);

    std::vector<float> data(64 * 64 * 2);
    // Avoid exact ties in the PCF comparison. With 251 as denominator,
    // projected depths below stay over 5e-6 away from the nearest texel
    // even when the driver reassociates scalar and vector subtractions.
    for (unsigned i = 0; i < 64 * 64; ++i)
        data[i] = float((i * 37 + i / 64 * 53) % 251) / 251.f;
    glBindTexture(GL_TEXTURE_2D, tex[1]);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_DEPTH_COMPONENT32F, 64, 64, 0, GL_DEPTH_COMPONENT, GL_FLOAT, data.data());
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_COMPARE_MODE, GL_COMPARE_REF_TO_TEXTURE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);

    for (int taps : {20, 40})
    {
        GLuint program = glCreateProgram();
        attach(program, GL_VERTEX_SHADER, vertex);
        auto src = "#version 410 core\n#define RAY_SAMPLES " + std::to_string(taps) + "\n" + fragment;
        attach(program, GL_FRAGMENT_SHADER, src.c_str());
        glLinkProgram(program);
        GLint ok{};
        glGetProgramiv(program, GL_LINK_STATUS, &ok);
        assert(ok);
        glUseProgram(program);
        const GLint uniform = glGetUniformLocation(program, "shadowZ");
        assert(uniform >= 0);
        for (float delta : {.13f, 0.f, -.125f})
        {
            glUniform2f(uniform, .55f, delta);
            glDrawArrays(GL_TRIANGLES, 0, 3);
            glReadPixels(0, 0, 64, 64, GL_RG, GL_FLOAT, data.data());
            assert(glGetError() == GL_NO_ERROR);
            unsigned partial = 0;
            for (size_t i = 0; i < data.size(); i += 2)
            {
                assert(std::abs(data[i] - data[i + 1]) <= 1e-6f);
                partial += data[i] > 0.f && data[i] < .75f;
            }
            assert(data[0] == .75f && data[2] == 0.f && data[4] == 0.f && partial > 2000);
        }
        glUseProgram(0);
        glDeleteProgram(program);
    }
    glDeleteFramebuffers(1, &fbo);
    glDeleteTextures(2, tex);
    glDeleteVertexArrays(1, &vao);
    std::puts("20/40-tap sun shafts match the scalar march");
}
