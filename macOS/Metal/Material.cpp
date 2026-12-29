#include "Material.h"
#include "MetalDriver.h"
#include <glad/gl.h>
#include <glslang/Public/ResourceLimits.h>
#include <glslang/Public/ShaderLang.h>
#include <glslang/SPIRV/GlslangToSpv.h>
#include <spirv_cross/spirv_msl.hpp>
#include <algorithm>
#include <stdexcept>

namespace xrmetal
{
namespace
{
using namespace spirv_cross;

std::vector<uint32_t> intermediate(const std::string& input, bool vertex)
{
    static const bool initialized = glslang::InitializeProcess();
    if (!initialized)
        throw std::runtime_error("glslang initialization failed");

    // The existing shaders already specify the X-Ray attribute and varying
    // locations. Put their loose constants in one std140 block per stage.
    std::string source = "#version 450\n#define XR_METAL 1\n#define gl_InstanceID gl_InstanceIndex\n"
                         "#define gl_VertexID gl_VertexIndex\n";
    if (vertex)
        source += "#define XR_METAL_DETAIL_ROWS " + std::to_string(detailGroupSize) + "\n";
    source.append(input, input.find('\n') + 1);
    const char* str = source.c_str();
    const auto stage = vertex ? EShLangVertex : EShLangFragment;
    glslang::TShader shader(stage);
    shader.setStrings(&str, 1);
    shader.setEnvInput(glslang::EShSourceGlsl, stage, glslang::EShClientVulkan, 100);
    shader.setEnvClient(glslang::EShClientVulkan, glslang::EShTargetVulkan_1_1);
    shader.setEnvTarget(glslang::EShTargetSpv, glslang::EShTargetSpv_1_3);
    shader.setEnvInputVulkanRulesRelaxed();
    shader.setAutoMapBindings(true);
    shader.setAutoMapLocations(true);
    shader.setGlobalUniformBlockName("XRConstants");
    shader.setGlobalUniformBinding(0);
    const auto flags = EShMessages(EShMsgSpvRules | EShMsgVulkanRules);
    if (!shader.parse(GetDefaultResources(), 450, false, flags))
        throw std::runtime_error(shader.getInfoLog());

    glslang::TProgram program;
    program.addShader(&shader);
    if (!program.link(flags) || !program.mapIO())
        throw std::runtime_error(program.getInfoLog());
    std::vector<uint32_t> result;
    glslang::GlslangToSpv(*program.getIntermediate(stage), result);
    return result;
}

uint32_t constantType(const SPIRType& t)
{
    if (t.columns == 4)
    {
        if (t.vecsize == 4) return GL_FLOAT_MAT4;
        if (t.vecsize == 3) return GL_FLOAT_MAT4x3;
        if (t.vecsize == 2) return GL_FLOAT_MAT4x2;
    }
    if (t.columns != 1 || t.vecsize > 4 || !t.vecsize)
        throw std::runtime_error("Unsupported material constant");
    static constexpr uint32_t floats[] = {GL_FLOAT, GL_FLOAT_VEC2, GL_FLOAT_VEC3, GL_FLOAT_VEC4};
    static constexpr uint32_t ints[] = {GL_INT, GL_INT_VEC2, GL_INT_VEC3, GL_INT_VEC4};
    return (t.basetype == SPIRType::Float ? floats : ints)[t.vecsize-1];
}

bool detailLayout(const CompilerMSL& msl, const Resource& block)
{
    const auto& type = msl.get_type(block.base_type_id);
    if (type.member_types.size() != 1 || !msl.get_buffer_block_flags(block.id).get(spv::DecorationNonWritable))
        return false;
    const auto& t = msl.get_type(type.member_types.front());
    return t.basetype == SPIRType::Float && t.width == 32 && t.columns == 1 && t.vecsize == 4 &&
        t.array.size() == 1 && t.array[0] == 0 && msl.type_struct_member_offset(type, 0) == 0 &&
        msl.type_struct_member_array_stride(type, 0) == 16;
}

uint32_t imageType(const SPIRType& t)
{
    switch (t.image.dim)
    {
    case spv::DimCube: return GL_SAMPLER_CUBE;
    case spv::Dim3D: return GL_SAMPLER_3D;
    case spv::Dim2D:
        return t.image.ms ? GL_SAMPLER_2D_MULTISAMPLE :
            (t.image.depth ? GL_SAMPLER_2D_SHADOW : GL_SAMPLER_2D);
    default: throw std::runtime_error("Unsupported material texture");
    }
}
} // namespace

Material translate(const std::string& src, bool vertex)
{
    Material result;
    auto name = src.find("// ");
    if (name != std::string::npos)
        result.name = src.substr(name + 3, src.find('\n', name) - name - 3);

    if (vertex) result.surface = surfaceType(result.name);
    CompilerMSL msl(intermediate(src, vertex));
    auto config = msl.get_msl_options();
    config.platform = CompilerMSL::Options::macOS;
    config.set_msl_version(2, 4);
    msl.set_msl_options(config);
    auto common = msl.get_common_options();
    // Keep the first row of every offscreen target at logical Y=0.
    // Only the final copy to the drawable needs a vertical inversion.
    common.vertex.fixup_clipspace = true;
    common.vertex.flip_vert_y = true;
    msl.set_common_options(common);

    auto active = msl.get_active_interface_variables();
    const auto resources = msl.get_shader_resources(active);
    msl.set_enabled_interface_variables(std::move(active));
    for (const auto& input : resources.stage_inputs)
        result.attributes |= 1u << msl.get_decoration(input.id, spv::DecorationLocation);
    for (const auto& output : resources.stage_outputs)
    {
        auto location = msl.get_decoration(output.id, spv::DecorationLocation);
        if (!vertex && output.name.compare(0, 9, "SV_Target") == 0)
        {
            location = output.name.size() == 10 ? output.name.back() - '0' : 0;
            msl.set_decoration(output.id, spv::DecorationLocation, location);
        }
        result.outputs |= 1u << location;
    }

    // Query ranges before compilation because SPIRV-Cross may rename members
    // that collide with Metal keywords.
    std::vector<Uniform> constants;
    Uniform projection;
    for (const auto& block : resources.uniform_buffers)
    {
        const auto& type = msl.get_type(block.base_type_id);
        result.bytes = uint32_t(msl.get_declared_struct_size(type));
        auto activeRanges = msl.get_active_buffer_ranges(block.id);
        if (result.surface != Surface::triangle)
        {
            // Displacement lives in eye space. The original vertex stage only
            // consumes m_WVP, the patch stage also needs the projection matrix.
            for (uint32_t index = 0; index < type.member_types.size(); ++index)
                if (msl.get_member_name(block.base_type_id, index) == "m_P" &&
                    constantType(msl.get_type(type.member_types[index])) == GL_FLOAT_MAT4)
                {
                    projection.name = "m_P";
                    projection.type = GL_FLOAT_MAT4;
                    projection.offset = msl.type_struct_member_offset(type, index);
                    break;
                }
        }
        for (const auto& r : activeRanges)
        {
            Uniform u;
            const auto& field = msl.get_type(type.member_types[r.index]);
            u.name = msl.get_member_name(block.base_type_id, r.index);
            u.offset = uint32_t(r.offset);
            u.type = constantType(field);
            if (!field.array.empty())
            {
                u.count = field.array[0];
                u.stride = msl.type_struct_member_array_stride(type, r.index);
            }
            constants.push_back(u);
        }
    }
    for (const auto& block : resources.storage_buffers)
    {
        // Keep the existing binding for the per-draw constants, even if
        // the compiler happens to reflect the read-only table first.
        MSLResourceBinding binding;
        binding.stage = spv::ExecutionModelFragment;
        binding.desc_set = msl.get_decoration(block.id, spv::DecorationDescriptorSet);
        binding.binding = msl.get_decoration(block.id, spv::DecorationBinding);
        if (vertex && block.name == "XRDetailRows" && binding.desc_set == 1 && binding.binding == 2 &&
            detailLayout(msl, block))
        {
            binding.stage = spv::ExecutionModelVertex;
            binding.msl_buffer = detailBufferIndex;
            msl.add_msl_resource_binding(binding);
            result.usesDetailRows = true;
            continue;
        }
        if (!vertex && block.name == "XRSunBounds" && binding.desc_set == 1 && binding.binding == 1 &&
            msl.get_declared_struct_size(msl.get_type(block.base_type_id)) == sunStride * sunStride * 2 * sizeof(float))
        {
            binding.msl_buffer = sunBufferIndex;
            msl.add_msl_resource_binding(binding);
            result.usesSunBounds = true;
            continue;
        }
        if (vertex || block.name != "XRAoOffsets" || binding.desc_set != 1 || binding.binding != 0 ||
            msl.get_declared_struct_size(msl.get_type(block.base_type_id)) != aoFloatCount * sizeof(float))
            throw std::runtime_error("Unexpected storage buffer in " + result.name);
        binding.msl_buffer = aoBufferIndex;
        msl.add_msl_resource_binding(binding);
        result.usesAoOffsets = true;
    }
    result.source = msl.compile();
    if (result.surface != Surface::triangle)
    {
        if (projection.name.empty() || !addTessellation(result))
            result.surface = Surface::triangle;
        else if (std::none_of(constants.begin(), constants.end(),
                     [](const Uniform& u) { return u.name == "m_P"; }))
            constants.push_back(projection);
    }
    for (const auto& image : resources.sampled_images)
    {
        Uniform u;
        u.name = image.name;
        u.type = imageType(msl.get_type(image.type_id));
        u.texture = int(msl.get_automatic_msl_resource_binding(image.id));
        u.sampler = int(msl.get_automatic_msl_resource_binding_secondary(image.id));
        if (u.name == "s_bumpX" && u.type == GL_SAMPLER_2D)
            result.heightIndex = int(result.uniforms.size());
        result.uniforms.push_back(u);
    }
    result.uniforms.insert(result.uniforms.end(), constants.begin(), constants.end());
    return result;
}
} // namespace xrmetal
