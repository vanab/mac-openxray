#include "Backend.h"
#include <imgui.h>
#include <backends/imgui_impl_metal.h>

namespace xrmetal
{
void uiCreate() { ImGui_ImplMetal_Init(hw->device); }
void uiDestroy() { ImGui_ImplMetal_Shutdown(); }
void uiResetBegin() { ImGui_ImplMetal_DestroyDeviceObjects(); }
void uiResetEnd() { ImGui_ImplMetal_CreateDeviceObjects(hw->device); }
void uiFrame()
{
    @autoreleasepool
    {
        auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = hw->dummy[0];
        ImGui_ImplMetal_NewFrame(pass);
    }
}

// The renderer keeps framebuffer row zero at the lower edge of the image.
// Mirror the overlay's screen positions and clips for this draw only.
static void invert(ImDrawData& data)
{
    const float edge = data.DisplayPos.y * 2.f + data.DisplaySize.y;
    for (auto* list : data.CmdLists)
    {
        for (auto& v : list->VtxBuffer)
            v.pos.y = edge - v.pos.y;
        for (auto& c : list->CmdBuffer)
        {
            const float y = edge - c.ClipRect.w;
            c.ClipRect.w = edge - c.ClipRect.y;
            c.ClipRect.y = y;
        }
    }
}

void uiRender(ImDrawData* data)
{
    if (!data || !data->CmdListsCount) return;
    @autoreleasepool
    {
        auto& target = hw->textures[hw->frames[hw->drawFB].colors[0]];
        if (!target.image) return;
        hw->end();
        hw->begin();
        hw->flushClear(target);
        auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = target.image;
        pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        ImGui_ImplMetal_NewFrame(pass);
        auto encoder = [hw->cmd renderCommandEncoderWithDescriptor:pass];
        invert(*data);
        ImGui_ImplMetal_RenderDrawData(data, hw->cmd, encoder);
        invert(*data);
        [encoder endEncoding];
    }
}
} // namespace xrmetal
