#pragma once

// Keep the two scene colors and depth together on tile-based GPUs. All
// attachments remain full size, including the position used for SSAO.
namespace xray::render::RENDER_NAMESPACE::MacFrameTargets
{
inline bool twoColors()
{
    const auto& options = RImplementation.o;
    return !options.msaa && options.gbuffer_opt && !options.albedo_wo;
}

inline bool keepScene(const ref_rt& position, const ref_rt& color, const ref_rt& depth)
{
    return twoColors() && ps_r2_ls_flags.test(R2FLAG_EXP_SPLIT_SCENE) &&
        RCache.get_RT(0) == position->pRT && RCache.get_RT(1) == color->pRT &&
        RCache.get_ZB() == depth->pZRT;
}

inline void clearColors()
{
    // u_setrt has selected both draw buffers. ClearRT would reattach its
    // argument to slot zero, leaving the cached attachment out of date.
    RCache.set_ColorWriteEnable();
    CHK_GL(glClearColor(0.f, 0.f, 0.f, 0.f));
    CHK_GL(glClear(GL_COLOR_BUFFER_BIT));
}
}
