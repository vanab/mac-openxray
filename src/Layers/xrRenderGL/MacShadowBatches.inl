// Included by r__dsgraph_render.cpp inside the renderer namespace.
// Batch items sharing one opaque pass. Keep SSA order within each instance group.
// Preserve the exact mesh, slide window (LOD), alpha test and wind deformation.
namespace
{
struct ShadowDraw
{
    SGeometry* geometry;
    FTreeVisual* tree;
    u32 vertex, first, vertices, triangles;
};

bool drawMacStaticBatch(CBackend& cmd, const mapNormalItems& items, bool shadow)
{
    if (items.size() < 2 || (!shadow && ps_r1_force_geomx))
        return false;
    const auto isTree = [](const dxRender_Visual* v) { return v->Type == MT_TREE_ST || v->Type == MT_TREE_PM; };
    const bool trees = isTree(items.front().pVisual);
    static const shared_str arrayName("mac_tree_rows");
    ref_constant rows;
    if (trees)
    {
        static const shared_str litName("mac_tree_lit");
        rows = cmd.get_c(shadow ? arrayName : litName);
        if (!rows)
            return false;
    }

    static thread_local xr_vector<ShadowDraw> draws;
    draws.clear();
    draws.reserve(items.size());
    bool sort = trees;
    for (const auto& item : items)
    {
        auto* visual = item.pVisual;
        IRender_Mesh* mesh;
        FTreeVisual* tree = nullptr;
        const FSlideWindow* range = nullptr;
        if (trees)
        {
            if (!isTree(visual))
                return false;
            tree = static_cast<FTreeVisual*>(visual);
            mesh = tree;
            if (tree->Type == MT_TREE_PM)
                range = &static_cast<FTreeVisual_PM*>(tree)->shadowRange(calcLOD(item.ssa, visual->vis.sphere.R));
        }
        else
        {
            if (visual->Type != MT_NORMAL && visual->Type != MT_PROGRESSIVE)
                return false;
            auto* model = static_cast<Fvisual*>(visual);
            mesh = shadow && model->m_fast ? model->m_fast : model;
            if (model->Type == MT_PROGRESSIVE)
                range = &static_cast<FProgressive*>(model)->macRange(calcLOD(item.ssa, visual->vis.sphere.R), shadow);
        }
        draws.push_back({ mesh->rm_geom._get(), tree, mesh->vBase, mesh->iBase + (range ? range->offset : 0),
            range ? u32(range->num_verts) : mesh->vCount, range ? u32(range->num_tris) : mesh->dwPrimitives });
        sort |= draws.back().geometry != draws.front().geometry;
    }

    const auto byMesh = [trees](const ShadowDraw& a, const ShadowDraw& b)
    {
        if (a.geometry != b.geometry)
            return std::less<SGeometry*>{}(a.geometry, b.geometry);
        return trees && std::tie(a.vertex, a.first, a.triangles, a.vertices) <
            std::tie(b.vertex, b.first, b.triangles, b.vertices);
    };
    if (shadow && sort)
        std::sort(draws.begin(), draws.end(), byMesh);
    else if (trees)
        std::stable_sort(draws.begin(), draws.end(), byMesh);

    for (size_t i = 0; i < draws.size();)
    {
        const auto& head = draws[i];
        auto* geometry = head.geometry;
        cmd.set_Geometry(geometry);
        BindMacGeometry(&*geometry->dcl, geometry->vb, geometry->ib, geometry->vb_stride);
        if (trees)
        {
            // Wind, wave and quantization are shared within the pass.
            if (!i)
                head.tree->FTreeVisual::Render(cmd, 0.f, shadow);
            else if (shadow)
            {
                Fmatrix transform = head.tree->shadowTransform();
                cmd.tree.set_m_xform(transform);
            }
            const u32 limit = shadow ? 64 : 32;
            // The depth shader has 63 additional 3-row transforms. The
            // main shader uses seven rows for each of up to 32 instances.
            Fvector4 transforms[32 * 7];
            u32 n = 1;
            for (; i + n < draws.size() && n < limit; ++n)
            {
                const auto& next = draws[i + n];
                if (next.geometry != geometry || next.vertex != head.vertex || next.vertices != head.vertices ||
                    next.first != head.first || next.triangles != head.triangles)
                    break;
            }
            if (shadow)
            {
                for (u32 j = 1; j < n; ++j)
                {
                    const Fmatrix& m = draws[i + j].tree->shadowTransform();
                    auto* row = transforms + (j - 1) * 3;
                    row[0].set(m._11, m._21, m._31, m._41);
                    row[1].set(m._12, m._22, m._32, m._42);
                    row[2].set(m._13, m._23, m._33, m._43);
                }
                if (n > 1)
                    cmd.set_ca(&*rows, 0, transforms, (n - 1) * 3);
            }
            else
            {
                for (u32 j = 0; j < n; ++j)
                    draws[i + j].tree->macInstanceRows(transforms + 7 * j, cmd.get_xform_view());
                cmd.set_ca(&*rows, 0, transforms, n * 7);
            }
            CHK_GL(glDrawElementsInstancedBaseVertex(GL_TRIANGLES, head.triangles * 3, GL_UNSIGNED_SHORT,
                reinterpret_cast<const void*>(size_t(head.first) * sizeof(GLushort)), n, head.vertex));
            cmd.stat.r.s_flora.add(head.vertices * n);
            cmd.stat.render.polys += head.triangles * n;
            cmd.stat.render.verts += head.vertices * n;
            cmd.stat.render.calls++;
            i += n;
        }
        else
        {
            GLsizei counts[128];
            const void* indices[128];
            GLint bases[128];
            u32 n = 0;
            for (; i < draws.size() && n < 128 && draws[i].geometry == geometry; ++i, ++n)
            {
                const auto& draw = draws[i];
                counts[n] = draw.triangles * 3;
                indices[n] = reinterpret_cast<const void*>(size_t(draw.first) * sizeof(GLushort));
                bases[n] = draw.vertex;
                cmd.stat.r.s_static.add(draw.vertices);
                cmd.stat.render.polys += draw.triangles;
                cmd.stat.render.verts += draw.vertices;
            }
            if (n == 1)
                CHK_GL(glDrawElementsBaseVertex(GL_TRIANGLES, counts[0], GL_UNSIGNED_SHORT, indices[0], bases[0]));
            else
                CHK_GL(glMultiDrawElementsBaseVertex(GL_TRIANGLES, counts, GL_UNSIGNED_SHORT, indices, n, bases));
            cmd.stat.render.calls++;
        }
    }
    return true;
}
}
