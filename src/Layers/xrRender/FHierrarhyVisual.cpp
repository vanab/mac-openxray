// FHierrarhyVisual.cpp: implementation of the FHierrarhyVisual class.
//
//////////////////////////////////////////////////////////////////////

#include "stdafx.h"
#pragma hdrstop

#include "FHierrarhyVisual.h"
#include "xrCore/FMesh.hpp"
#ifdef XR_PLATFORM_APPLE
#   include "xrCore/Animation/Bone.hpp"
#   include "MacFace.h"
#   include "MacFaceMesh.inl"
#endif
#ifdef _EDITOR
#include "Include/xrAPI/xrAPI.h"
#endif

namespace xray::render::RENDER_NAMESPACE
{
//////////////////////////////////////////////////////////////////////
// Construction/Destruction
//////////////////////////////////////////////////////////////////////

FHierrarhyVisual::FHierrarhyVisual() : dxRender_Visual() { bDontDelete = FALSE; }
FHierrarhyVisual::~FHierrarhyVisual()
{
    if (!bDontDelete)
    {
        for (auto& child : children)
            RImplementation.model_Delete((IRenderVisual*&)child, false);
    }
    children.clear();
}

void FHierrarhyVisual::Release()
{
    if (!bDontDelete)
    {
        for (u32 i = 0; i < children.size(); i++)
            children[i]->Release();
    }
}

void FHierrarhyVisual::Load(const char* N, IReader* data, u32 dwFlags)
{
    dxRender_Visual::Load(N, data, dwFlags);
    if (data->find_chunk(OGF_CHILDREN_L))
    {
        // From Link
        u32 cnt = data->r_u32();
        children.resize(cnt);
        for (u32 i = 0; i < cnt; i++)
        {
#ifdef _EDITOR
            THROW;
#else
            u32 ID = data->r_u32();
            children[i] = (dxRender_Visual*)RImplementation.getVisual(ID);
#endif
        }
        bDontDelete = TRUE;
    }
    else
    {
        if (data->find_chunk(OGF_CHILDREN))
        {
            // From stream
            IReader* OBJ = data->open_chunk(OGF_CHILDREN);
            if (OBJ)
            {
                IReader* O = OBJ->open_chunk(0);
                for (int count = 1; O; count++)
                {
                    string_path name_load, short_name, num;
                    xr_strcpy(short_name, N);
                    if (strext(short_name))
                        *strext(short_name) = 0;
                    strconcat(sizeof(name_load), name_load, short_name, ":", xr_itoa(count, num, 10));
                    IReader* stream = O;
#ifdef XR_PLATFORM_APPLE
                    auto copy = MacFace::prepare(*O, *OBJ);
                    IReader adjusted(copy.data(), copy.size());
                    if (!copy.empty())
                        stream = &adjusted;
#endif
                    children.push_back((dxRender_Visual*)RImplementation.model_CreateChild(name_load, stream));
                    O->close();
                    O = OBJ->open_chunk(count);
                }
                OBJ->close();
            }
            bDontDelete = FALSE;
        }
        else
        {
            FATAL("Invalid visual");
        }
    }
}

void FHierrarhyVisual::Copy(dxRender_Visual* pSrc)
{
    dxRender_Visual::Copy(pSrc);

    FHierrarhyVisual* pFrom = (FHierrarhyVisual*)pSrc;

    children.clear();
    children.reserve(pFrom->children.size());
    for (u32 i = 0; i < pFrom->children.size(); i++)
    {
        dxRender_Visual* p = (dxRender_Visual*)RImplementation.model_Duplicate(pFrom->children[i]);
        children.push_back(p);
    }
    bDontDelete = FALSE;
}
} // namespace xray::render::RENDER_NAMESPACE
