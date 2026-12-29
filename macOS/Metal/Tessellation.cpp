#include "Material.h"

namespace xrmetal
{
Surface surfaceType(const std::string& name)
{
    if (!name.starts_with("deffer_model_bump") && !name.starts_with("deffer_base_bump") &&
        !name.starts_with("deffer_base_lmh_bump"))
        return Surface::triangle;
    if (name.find("(XR_HEAD)") != std::string::npos) return Surface::head;
    if (name.find("(XR_PN)") != std::string::npos) return Surface::pn;
    if (name.find("(XR_HM)") != std::string::npos) return Surface::height;
    if (name.find("(XR_PN_HM)") != std::string::npos) return Surface::pnHeight;
    return Surface::triangle;
}

// The pinned MSL compiler generates the skinning code for zero through four
// bones as well as all static vertex formats. Reuse that code for each control
// point. Keep the ordinary entry point for distant objects and non-patch draws.
// A replacement shader with a different interface remains a regular triangle.
bool addTessellation(Material& shader)
{
    const std::string begin = "vertex main0_out main0(main0_in in [[stage_in]], constant XRConstants& ";
    const std::string end = " [[buffer(0)]])";
    const auto& source = shader.source;
    auto pos = source.find(begin);
    if (pos == std::string::npos || source.find("float4x4 m_P;") == std::string::npos) return false;
    auto arg = pos + begin.size();
    auto stop = source.find(end, arg);
    if (stop == std::string::npos || stop - arg > 64) return false;
    const auto constantName = source.substr(arg, stop - arg);
    if (constantName.find_first_not_of("_abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        != std::string::npos)
        return false;
    constexpr uint32_t basic = 0x1f00u;
    const bool detail = (shader.outputs & (1u << 13)) != 0;
    const bool hemi = (shader.outputs & (1u << 14)) != 0;
    if ((shader.outputs & ~0x6000u) != basic) return false;
    for (auto field : {"v2p_bumped_tcdh", "v2p_bumped_position", "v2p_bumped_M1",
                       "v2p_bumped_M2", "v2p_bumped_M3"})
        if (source.find(field) == std::string::npos) return false;
    if (detail && source.find("v2p_bumped_tcdbump") == std::string::npos) return false;
    if (hemi && source.find("v2p_bumped_lmh") == std::string::npos) return false;

    const bool height = shader.surface == Surface::height || shader.surface == Surface::pnHeight;
    auto& out = shader.source;
    out.replace(pos, stop + end.size() - pos,
        "static inline main0_out xrControl(main0_in in, constant XRConstants& " + constantName + ")");
    if (detail) out += "\n#define XR_DETAIL\n";
    if (hemi) out += "\n#define XR_HEMI\n";
    if (height) out += "\n#define XR_HEIGHT\n";
    if (shader.surface != Surface::height) out += "\n#define XR_PN\n";
    if (shader.surface == Surface::head) out += "\n#define XR_HEAD\n";
    out += R"msl(
vertex main0_out main0(main0_in in [[stage_in]], constant XRConstants& uniforms [[buffer(0)]])
{
    return xrControl(in, uniforms);
}

static inline float3 xrUnit(float3 v)
{
    return v * rsqrt(max(dot(v, v), 1e-12f));
}

// Difference between a cubic PN triangle and its linear base. The final
// term is the contribution of the central Bezier control point. Edge masks
// keep material seams, UV splits and the face-to-hood join watertight.
static inline float3 xrEdge(float3 a, float3 b, float3 na, float3 nb, float x, float y, float z, bool interior)
{
    if (!interior) return float3(0);
    float3 e = b - a;
    float3 da = -dot(e, na) * na;
    float3 db =  dot(e, nb) * nb;
    float smooth = smoothstep(0.45f, 0.9f, dot(na, nb));
    return smooth * x*y * ((x + 0.5f*z)*da + (y + 0.5f*z)*db);
}

[[patch(triangle, 3)]]
vertex main0_out xrPatch(patch_control_point<main0_in> controls [[stage_in]],
    float3 bary [[position_in_patch]], uint patchIndex [[patch_id]],
    constant XRConstants& uniforms [[buffer(0)]],
#ifdef XR_HEIGHT
    texture2d<float> heights [[texture(0)]],
#endif
    device const uchar* edges [[buffer(3)]])
{
    main0_out a = xrControl(controls[0], uniforms);
    main0_out b = xrControl(controls[1], uniforms);
    main0_out c = xrControl(controls[2], uniforms);
    float u = bary.x, v = bary.y, w = bary.z;
    main0_out o = {};
#define XR_LERP(field) o.field = a.field * u + b.field * v + c.field * w
    XR_LERP(gl_Position);
    XR_LERP(v2p_bumped_position);
    XR_LERP(v2p_bumped_tcdh);
    XR_LERP(v2p_bumped_M1);
    XR_LERP(v2p_bumped_M2);
    XR_LERP(v2p_bumped_M3);
#ifdef XR_DETAIL
    XR_LERP(v2p_bumped_tcdbump);
#endif
#ifdef XR_HEMI
    XR_LERP(v2p_bumped_lmh);
#endif
#undef XR_LERP
    float3 na = xrUnit(a.v2p_bumped_M3);
    float3 nb = xrUnit(b.v2p_bumped_M3);
    float3 nc = xrUnit(c.v2p_bumped_M3);
    float3 delta = 0;
    uchar mask = edges[patchIndex];
#ifdef XR_PN
    float3 x = a.v2p_bumped_position.xyz;
    float3 y = b.v2p_bumped_position.xyz;
    float3 z = c.v2p_bumped_position.xyz;
    delta = xrEdge(x,y,na,nb,u,v,w,mask&1) +
            xrEdge(y,z,nb,nc,v,w,u,mask&2) +
            xrEdge(z,x,nc,na,w,u,v,mask&4);
#endif
#ifdef XR_HEAD
    float fade = 1.0f - smoothstep(3.0f, 8.0f, abs(o.gl_Position.w));
    float limit = 0.0015f;
#else
    float fade = 1.0f - smoothstep(5.0f, 18.0f, abs(o.gl_Position.w));
    float limit = 0.012f;
#endif
#ifdef XR_HEIGHT
    constexpr sampler linearRepeat(filter::linear, address::repeat);
    float h = heights.sample(linearRepeat, o.v2p_bumped_tcdh.xy, level(0.0f)).a;
    float inside = 4.0f * ((mask&1 ? u*v:0) + (mask&2 ? v*w:0) + (mask&4 ? w*u:0));
    delta += xrUnit(o.v2p_bumped_M3) * (h - 0.5f) * 0.014f * saturate(inside + 27.0f*u*v*w);
#endif
    delta *= fade * min(1.0f, limit * rsqrt(max(dot(delta,delta), 1e-12f)));
    o.v2p_bumped_position.xyz += delta;
    float4 d = uniforms.m_P * float4(delta, 0);
    o.gl_Position += float4(d.x, -d.y, (d.z+d.w)*0.5f, d.w);
    return o;
}
)msl";
    return true;
}
} // namespace xrmetal
