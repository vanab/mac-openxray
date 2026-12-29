#include "stdafx.h"
#if defined(XR_PLATFORM_APPLE) && defined(USE_OGL)
#   include "Layers/xrRenderGL/MacFrameTargets.h"
#endif

namespace xray::render::RENDER_NAMESPACE
{
void CRenderTarget::phase_occq()
{
#if defined(XR_PLATFORM_APPLE) && defined(USE_OGL)
    // Light visibility queries only test the current depth/stencil. Switching
    // to the back buffer between the two halves of the scene would force a
    // store and reload of the G-buffer. Leave the lighting queries in place.
    if (!MacFrameTargets::keepScene(rt_Position, rt_Color, rt_MSAADepth))
#endif
    {
        if (!RImplementation.o.msaa)
            u_setrt(RCache, Device.dwWidth, Device.dwHeight, get_base_rt(), 0, 0, rt_MSAADepth);
        else
            u_setrt(RCache, Device.dwWidth, Device.dwHeight, 0, 0, 0, rt_MSAADepth);
    }
    RCache.set_Shader(s_occq);
    RCache.set_CullMode(CULL_CCW);
    RCache.set_Stencil(TRUE, D3DCMP_LESSEQUAL, 0x01, 0xff, 0x00);
    RCache.set_ColorWriteEnable(FALSE);
}
} // namespace xray::render::RENDER_NAMESPACE
