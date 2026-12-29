#pragma once
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <SDL2/SDL_metal.h>
#include <glad/gl.h>
#include "Material.h"
#include "MetalDriver.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace xrmetal
{
using Buffer = id<MTLBuffer>;
using Image = id<MTLTexture>;
using Encoder = id<MTLRenderCommandEncoder>;
using Pipeline = id<MTLRenderPipelineState>;
constexpr unsigned maxAttributes = 16, maxImages = 64;
constexpr unsigned geometrySlot = 1;
constexpr auto shared = MTLResourceStorageModeShared;

[[noreturn]] void fail(const char* reason, const char* detail = "");
void installCommands();

template <typename T>
struct Table
{
    std::deque<T> values{1};
    GLuint add() { values.emplace_back(); return GLuint(values.size() - 1); }
    void generate(int n, GLuint* p) { while (n-- > 0) *p++ = add(); }
    T& operator[](GLuint i)
    {
        if (i >= values.size())
            fail("Invalid resource handle");
        return values[i];
    }
    void erase(GLuint i) { if (i && i < values.size()) values[i] = T{}; }
    void erase(int n, const GLuint* p) { while (n-- > 0) erase(*p++); }
};

struct Texture
{
    Image image = nil;
    GLenum format = 0;
    std::array<GLint, 4> channels{GL_RED, GL_GREEN, GL_BLUE, GL_ALPHA};
    GLbitfield clear = 0;
    MTLClearColor color{};
    float depth = 1;
    unsigned stencil = 0;
    bool target = false;
    uint64_t depthFrame = 0;
    uint64_t used = 0;
};
struct TextureUnit
{
    GLuint d2 = 0, d3 = 0, cube = 0, multisample = 0, sampler = 0;
    GLuint& binding(GLenum type);
};
struct SamplerKey
{
    GLenum min = GL_NEAREST_MIPMAP_LINEAR, mag = GL_LINEAR;
    GLenum s = GL_REPEAT, t = GL_REPEAT, r = GL_REPEAT;
    GLenum mode = GL_NONE, func = GL_LEQUAL;
    unsigned anisotropy = 1, border = 0;
    bool operator==(const SamplerKey&) const = default;
};
struct Sampler
{
    SamplerKey key;
    id<MTLSamplerState> state = nil;
};
struct PatchGeometry
{
    Buffer edges = nil, alignedIndices = nil;
};
struct Data
{
    Buffer storage = nil;
    size_t length = 0;
    uint64_t used = 0;
    std::unordered_map<uint64_t, PatchGeometry> patches;
};
struct StreamPool
{
    struct Entry
    {
        Buffer storage = nil;
        uint64_t lastUse = 0;
    };
    std::array<Entry, 2> retired{};
    void replace(id<MTLDevice> device, Data& data, uint64_t completed);
};
struct Layout
{
    struct Attribute
    {
        uint32_t format = 0, offset = 0;
        bool operator==(const Attribute&) const = default;
    };
    std::array<Attribute, maxAttributes> attributes{};
    uint32_t stride = 0;
    bool operator==(const Layout&) const = default;
};
struct Mesh
{
    Layout layout;
    GLuint vertices = 0, indices = 0;
};
struct Framebuffer
{
    std::array<GLuint, 4> colors{};
    GLuint depth = 0, stencil = 0;
    GLenum read = GL_COLOR_ATTACHMENT0;
    uint32_t mask = 1;
    bool operator==(const Framebuffer&) const = default;
};
struct DepthState
{
    uint32_t write = 1, test = 0, function = GL_LESS;
    uint32_t stencil = 0, compare = GL_ALWAYS, readMask = 255, writeMask = 255;
    uint32_t fail = GL_KEEP, zfail = GL_KEEP, pass = GL_KEEP;
    bool operator==(const DepthState&) const = default;
};
struct Blend
{
    uint32_t enabled = 0, writeMask = MTLColorWriteMaskAll;
    GLenum rgbSrc = GL_ONE, rgbDest = GL_ZERO, alphaSrc = GL_ONE, alphaDest = GL_ZERO;
    GLenum rgbOp = GL_FUNC_ADD, alphaOp = GL_FUNC_ADD;
    bool operator==(const Blend&) const = default;
};
struct PipelineKey
{
    uint32_t vs = 0, ps = 0, patch = 0;
    Layout layout;
    Blend blend;
    std::array<uint32_t, 4> colors{};
    uint32_t depth = 0, stencil = 0, samples = 1;
    bool operator==(const PipelineKey&) const = default;
};
struct RenderState
{
    Pipeline object = nil;
    bool needsDefaultInput = false;
};
struct StateHash
{
    template <typename Key>
    size_t operator()(const Key& key) const
    {
        static_assert(std::has_unique_object_representations_v<Key>);
        const auto* bytes = reinterpret_cast<const unsigned char*>(&key);
        size_t h = 0;
        for (size_t i = 0; i < sizeof(Key); i += 4)
        {
            uint32_t v;
            std::memcpy(&v, bytes + i, sizeof v);
            h = (h ^ v) * 1099511628211ull;
        }
        return h;
    }
};
struct Function
{
    Material meta;
    id<MTLFunction> code = nil;
    id<MTLFunction> patch = nil;
    int worldViewOffset = -1;
};
struct Shader
{
    bool vertex = false;
    std::string source, error;
    std::shared_ptr<Function> fn;
};
struct Program
{
    std::shared_ptr<Function> fn;
    std::vector<uint8_t> constants;
    std::vector<uint32_t> units;
    uint64_t generation = 0;
    Buffer page = nil;
    size_t offset = 0;
    uint32_t imageCount = 0;
    // The engine's two tree vertex shaders index a bounded prefix by instance ID.
    struct TreeArray
    {
        uint32_t end = 0, stride = 0, capacity = 0;
        size_t resident = SIZE_MAX;
    } trees;
    void attach(const Shader& shader);
    void set(GLint location, int count, int rows, int columns, bool transpose, const float* data);
    GLint location(const char* name) const;
};
struct Pair { GLuint vs = 0, ps = 0; };
struct Query
{
    Buffer results = nil;
    size_t offset = 0;
    uint64_t serial = 0;
};
struct Scissor { int x = 0, y = 0, w = 0, h = 0; };
struct Completion
{
    std::atomic<uint64_t> last{0};
    std::atomic<bool> error{false};
    std::mutex mutex;
    std::condition_variable changed;

    void signal(uint64_t serial);
    bool wait(uint64_t serial, uint64_t timeoutNs);
};
struct Upload
{
    std::vector<Buffer> pages;
    size_t page = 0, position = 0;
    id<MTLCommandBuffer> last = nil;
};
// Only compare identities here. The command buffer retains every bound
// resource until completion. No references survive an encoder transition.
struct Bindings
{
    const void* constants = nullptr;
    size_t offset = 0;
    std::array<const void*, maxImages> images{};
    std::array<const void*, maxImages> samplers{};
};
struct Encoded
{
    Bindings vertex, fragment;
    const void* vertices = nullptr;
    size_t vertexOffset = 0;
    PipelineKey key;
    DepthState depth;
    MTLViewport viewport{};
    MTLScissorRect scissor{};
    MTLCullMode cull = MTLCullModeNone;
    unsigned stencilRef = 0;
    GLuint reflectionSource = 0;
    bool wire = false, valid = false, hasDefaultInput = false;
};
struct SunCascades
{
    Image maps[3]{};
    uint64_t depth[3]{};
    unsigned name = 0, step = 0;
};
struct SunBounds
{
    id<MTLComputePipelineState> reduce = nil, trace = nil;
    Buffer blocks = nil, tiles = nil, fallback = nil;
    void prepare(id<MTLDevice> device);
};
struct RenderPriority
{
    bool focused = false, raised = false;
    void update(bool active);
};
struct DrawList
{
    const GLsizei* counts;
    const void* const* offsets;
    const GLint* bases;
    unsigned size;
};
struct Driver
{
    RenderPriority priority;
    id<MTLDevice> device = nil;
    id<MTLCommandQueue> queue = nil;
    id<MTLCommandBuffer> cmd = nil;
    id<MTLCommandBuffer> submitted = nil;
    Encoder encoder = nil;
    SDL_MetalView view = nullptr;
    CAMetalLayer* layer = nil;
    id<CAMetalDrawable> drawable = nil;
    std::string name;
    uint64_t serial = 1, frame = 1;
    std::shared_ptr<Completion> complete = std::make_shared<Completion>();
    std::array<Upload, 3> uploads;
    StreamPool vertexPool, indexPool;
    Buffer visibility = nil;
    Buffer aoOffsets = nil;
    SunCascades cascades;
    SunBounds sun;
    Buffer sunBounds(const Program& fragment);
    Image reflectionColor = nil;
    Buffer patchFactors = nil;
    size_t visOffset = 0;
    GLuint activeQuery = 0;
    Table<Query> queries;
    Table<Texture> textures;
    Table<Sampler> samplers;
    Table<Data> buffers;
    Table<Shader> shaders;
    Table<Program> programs;
    Table<Pair> stages;
    Table<Mesh> meshes;
    Table<Framebuffer> frames;
    std::array<TextureUnit, maxImages> units;
    unsigned activeUnit = 0;
    GLuint vertexBuffer = 0, copyWrite = 0, copyRead = 0, pixelBuffer = 0;
    GLuint vao = 0, pipeline = 0, readFB = 0, drawFB = 0;
    Framebuffer attachments;
    Encoded encoded;
    Blend blend;
    DepthState depth;
    MTLViewport viewport{0,0,1,1,0,1};
    Scissor scissor;
    bool scissorOn = false, culling = false, wire = false;
    GLenum cull = GL_BACK;
    unsigned stencilRef = 0;
    int packAlignment = 4;
    MTLClearColor clearColor{};
    float clearDepth = 1;
    unsigned clearStencil = 0;
    unsigned width = 0, height = 0;
    std::unordered_map<PipelineKey, RenderState, StateHash> renderStates;
    std::unordered_map<SamplerKey, id<MTLSamplerState>, StateHash> samplerStates;
    std::unordered_map<DepthState, id<MTLDepthStencilState>, StateHash> depthStates;
    std::unordered_map<std::string, std::shared_ptr<Function>> functions;
    std::array<Image, 4> dummy{};
    id<MTLLibrary> builtin = nil;
    std::unordered_map<uint64_t, Pipeline> blitStates;
    unsigned draws = 0, passes = 0;
    uint64_t headTriangles = 0, pnTriangles = 0, heightTriangles = 0;
    bool trace = false;

    GLuint& boundBuffer(GLenum target);
    GLuint& boundTexture(GLenum target);
    Texture& texture(GLenum target) { return textures[boundTexture(target)]; }
    void allocateTexture(GLenum target, unsigned levels, GLenum format, int w, int h, int d, int samples = 1);
    void uploadTexture(GLenum target, int level, int x, int y, int z, int w, int h, int d,
        GLenum format, GLenum type, const void* pixels, size_t compressed = 0);
    void initializeBuiltins();
    void compile(Shader& shader);
    void data(GLenum target, size_t size, const void* bytes);
    void* map(GLenum target, size_t offset, size_t length, GLbitfield access);
    void begin();
    void end();
    void submit(bool wait);
    void finishFrame();
    void allocateUpload(size_t count, __strong Buffer& page, size_t& offset);
    void uploadConstants(Program& p, size_t instances);
    void beginQuery(GLuint index);
    void endQuery();
    uint64_t query(GLuint index, GLenum pname);
    void attach(GLenum target, GLenum attachment, GLuint texture);
    void clear(GLbitfield flags);
    void clearRect(GLbitfield flags);
    void flushClear(Texture& texture);
    void ensureEncoder();
    void snapshotColor(GLuint index);
    const RenderState& state(const PipelineKey& key);
    id<MTLDepthStencilState> depthStencil(const DepthState& state);
    id<MTLSamplerState> sampler(Sampler& s);
    void bind(Program& p, bool vertex, size_t instances = 1);
    bool usePatches(const Program& vs, const Program& ps) const;
    void drawPatches(Program& vs, Program& ps, Data& ib, size_t first, size_t count);
    void draw(GLenum topology, size_t count, size_t first, int base, size_t instances, bool indexed,
        const void* detailRows = nullptr, unsigned detailCount = 0, const DrawList* batch = nullptr);
    void blit(int sx, int sy, int ex, int ey, int x, int y, int right, int bottom, GLenum filter);
    void read(int x, int y, int w, int h, GLenum format, GLenum type, void* pixels);
    GLuint sourceColor() { auto& fb = frames[readFB]; return fb.colors.at(fb.read - GL_COLOR_ATTACHMENT0); }
    void enable(GLenum feature, bool on);
};
extern Driver* hw;
MTLVertexFormat attribute(GLenum type, int n, bool normalized);
MTLCompareFunction compare(GLenum value);
} // namespace xrmetal
