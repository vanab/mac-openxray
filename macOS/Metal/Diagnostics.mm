#include "Backend.h"

namespace xrmetal
{
// Run the same compiler, geometry binding, render encoder and pixel transfer
// used by a game session. This also works without any commercial game data.
bool diagnose()
{
    if (!create(nullptr, true)) return false;
    const auto stage = [](GLenum type, const char* source) -> GLuint {
        GLuint shader = glCreateShader(type);
        glShaderSource(shader, 1, &source, nullptr);
        glCompileShader(shader);
        GLint status = 0;
        glGetShaderiv(shader, GL_COMPILE_STATUS, &status);
        if (!status)
        {
            std::fprintf(stderr, "%s\n", hw->shaders[shader].error.c_str());
            return 0;
        }
        GLuint program = glCreateProgram();
        glAttachShader(program, shader);
        glDeleteShader(shader);
        return program;
    };
    const GLuint vs = stage(GL_VERTEX_SHADER, R"glsl(#version 410
// probe.vs
layout(location = 0) in vec2 coords;
void main() { gl_Position = vec4(coords, 0.0, 1.0); }
)glsl");
    const GLuint ps = stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// probe.ps
layout(location = 0) out vec4 SV_Target;
uniform vec4 tint;
void main() { SV_Target = tint; }
)glsl");
    if (!vs || !ps)
    {
        destroy();
        return false;
    }
    GLuint output, target, pipeline, mesh, vertices;
    glGenTextures(1, &output);
    markTarget(output);
    glBindTexture(GL_TEXTURE_2D, output);
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, 16, 16);
    glGenFramebuffers(1, &target);
    glBindFramebuffer(GL_FRAMEBUFFER, target);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, output, 0);
    glViewport(0, 0, 16, 16);
    glClearColor(0, 0, 1, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glGenProgramPipelines(1, &pipeline);
    glUseProgramStages(pipeline, GL_VERTEX_SHADER_BIT, vs);
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, ps);
    glBindProgramPipeline(pipeline);
    constexpr float triangle[] = {-1,-1, 1,-1, -1,1};
    glGenVertexArrays(1, &mesh);
    glBindVertexArray(mesh);
    glGenBuffers(1, &vertices);
    glBindBuffer(GL_ARRAY_BUFFER, vertices);
    glBufferData(GL_ARRAY_BUFFER, sizeof(triangle), triangle, GL_STATIC_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 8, nullptr);
    glProgramUniform4f(ps, glGetUniformLocation(ps, "tint"), 1, 0, 0, 1);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    using Color = std::array<unsigned char, 4>;
    std::array<Color, 16 * 16> pixels{};
    glReadPixels(0, 0, 16, 16, GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
    const bool ok = pixels[2 * 16 + 2] == Color{255, 0, 0, 255} &&
                    pixels[13 * 16 + 13] == Color{0, 0, 255, 255} && glGetError() == GL_NO_ERROR;
    destroy();
    return ok;
}
} // namespace xrmetal
