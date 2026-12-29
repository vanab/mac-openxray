"""Exercise the patched renderer without starting the game or opening a window."""
from pathlib import Path
import subprocess
import sys
import tempfile


source = Path(sys.argv[1]) / "src"
render = source / "Layers/xrRender"


def extract(path, first, last):
    text = path.read_text()
    start = text.index(first)
    return text[start:text.index(last, start)]


def body(path):
    return "\n".join(line for line in path.read_text().splitlines()
                     if not line.startswith(("#include", "#pragma once")))


parts = [
    body(source / "xrCore/Containers/FixedMap.h"),
    body(render / "r__sync_point.h"),
    body(render / "r__sync_point.cpp"),
    body(render / "r__occlusion.h"),
    body(render / "r__occlusion.cpp"),
    extract(render.parent / "xrRenderGL/glr_constants_cache.h",
            "class MacUniformCache", "inline MacUniformCache"),
    extract(render / "du_sphere_part.h", "#define DU_SPHERE_PART_NUMVERTEX", "namespace"),
    extract(render / "du_sphere_part.cpp", "Fvector du_sphere_part_vertices", "u16 du_sphere_part_faces"),
    extract(render / "light.cpp", "static bool macFaceOutsideView", "#endif"),
    "template<class Map> void reset(Map& m, bool keepPassStorage) {",
    extract(render / "r__dsgraph_structure.h", "const auto resetPass =", "for (int i ="),
    "resetPass(m); }",
]
with tempfile.TemporaryDirectory(prefix="oxr-render-") as folder:
    tmp = Path(folder)
    grid = extract(render / "DetailManager_CACHE.cpp", "void CDetailManager::cache_Task(",
                   "    if (bNeedMegaUpdate)")
    (tmp / "detail-grid.inl").write_text(grid + "    refreshBounds = bNeedMegaUpdate;\n}\n")
    grid_test = tmp / "detail-grid"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                    str(Path(__file__).with_name("DetailGridTests.cpp")), "-o", str(grid_test)], check=True)
    subprocess.run([str(grid_test)], check=True)
    flight = source / "xrEngine/MacFlight.inl"
    (tmp / "weather-fields.inl").write_text(extract(flight, "    char weather[", "    Fvector from"))
    (tmp / "weather-parse.inl").write_text(extract(
        flight, 'if (std::fscanf(file, " %47[', "const auto readVector"))
    (tmp / "weather-apply.inl").write_text(extract(
        flight, 'const char* name = !std::strcmp(r.weather, "cycle_default")', "applyWeather = false;"))
    weather = tmp / "weather-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                    str(Path(__file__).with_name("WeatherTests.cpp")), "-o", str(weather)], check=True)
    subprocess.run([str(weather)], check=True)

    storm = tmp / "storm-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra",
                    "-I", str(source / "xrEngine"), str(Path(__file__).with_name("StormTests.cpp")),
                    "-o", str(storm)], check=True)
    subprocess.run([str(storm)], check=True)

    faces = tmp / "face-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra",
                    "-I", str(render), str(Path(__file__).with_name("FaceTests.cpp")),
                    "-o", str(faces)], check=True)
    subprocess.run([str(faces)], check=True)
    subprocess.run([sys.executable, "-B", str(Path(__file__).with_name("FacePackingTests.py")),
                    str(source.parent / "res/gamedata/shaders/gl")], check=True)

    presentation = tmp / "presentation-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra",
                    "-I", str(source / "xrEngine"), str(Path(__file__).with_name("PresentationTests.cpp")),
                    "-o", str(presentation)], check=True)
    for setting in ("0", "1"):
        subprocess.run([str(presentation), setting], check=True)

    (tmp / "renderer.inl").write_text("\n".join(parts))
    (tmp / "preset.inl").write_text(
        extract(source / "xrEngine/x_ray.cpp",
                'if (std::strstr(Core.Params, "-mac_extreme "))', 'if (MacBenchmark::hidden)'))
    binary = tmp / "render-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-I", str(tmp),
                    str(Path(__file__).with_suffix(".cpp")), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

    (tmp / "font.inl").write_text(
        extract(source / "xrEngine/GameFont.cpp", "float CGameFont::SizeOf_(const char cChar)",
                "float CGameFont::SizeOf_(pcstr s)") +
        extract(render / "dxFontRender.cpp", "inline void dxFontRender::ImprintChar(",
                "} // namespace xray::render"))
    fonts = tmp / "font-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-I", str(tmp),
                    "-I", str(source / "xrEngine"), str(Path(__file__).with_name("FontTests.cpp")),
                    "-o", str(fonts)], check=True)
    subprocess.run([str(fonts)], check=True)

    spatial = source / "xrCDB/ISpatial.h"
    (tmp / "sector.inl").write_text(
        extract(spatial, "class IRender_Sector", "/*") +
        extract(spatial, "class SpatialData", "class XRCDB_API XR_NOVTABLE ISpatial"))
    (tmp / "publish.inl").write_text(
        extract(source / "xrCDB/ISpatial.cpp", "void SpatialBase::spatial_updatesector_internal", "////"))
    (tmp / "sector-read.inl").write_text(
        extract(render / "r__dsgraph_build.cpp", "const u32 type = data.type;", "auto* sector = Sectors[sector_id];"))
    sectors = tmp / "sector-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                    str(Path(__file__).with_name("SectorTests.cpp")), "-o", str(sectors)], check=True)
    subprocess.run([str(sectors)], check=True)

    (tmp / "particles.inl").write_text(
        extract(render / "ModelPool.cpp", "Lock& deferredModelLock()", "\n}\n#endif") +
        "\n" + extract(render / "ModelPool.cpp", "void CModelPool::Delete(",
                       "void CModelPool::Discard(") +
        extract(source / "xrGame/ParticlesObject.cpp", "void CParticlesObject::renderable_Render(",
                "bool CParticlesObject::IsAutoRemove("))
    particles = tmp / "particle-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                    str(Path(__file__).with_name("ParticleTests.cpp")), "-o", str(particles)], check=True)
    subprocess.run([str(particles)], check=True)

    details = render.parent / "xrRenderGL/glDetailManager_VS.cpp"
    if "macPreviousLists" in details.read_text():
        (tmp / "detail-list.inl").write_text(
            extract(render / "DetailManager.h", "struct SlotItemVec :", "#else"))
        (tmp / "detail-light.inl").write_text(
            extract(render / "DetailManager.h", "struct MacLightSlots", "    void packMacDetails();"))
        (tmp / "detail-begin.inl").write_text(
            extract(render / "DetailManager.cpp", "    for (int i = 0; i != 3; ++i)\n    {\n#if defined(XR_PLATFORM_APPLE)",
                    "    CFrustum View;"))
        (tmp / "detail-pack.inl").write_text(
            extract(details, "void CDetailManager::packMacDetails()", "static bool macDetailCasts"))
        history = tmp / "detail-history"
        subprocess.run(["xcrun", "clang++", "-std=c++20", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                        "-DXR_PLATFORM_APPLE", "-DUSE_OGL", str(Path(__file__).with_name("DetailHistoryTests.cpp")),
                        "-o", str(history)], check=True)
        subprocess.run([str(history)], check=True)
    rows = details.with_name("MacGrassRows.h")
    # The batch fixture supplies its own visibility flags. Test the actual
    # submission template here and exercise the frustum in GrassRowsTests.
    helpers = rows.read_text() if rows.exists() else ""
    (tmp / "grass-rows.inl").write_text(helpers[helpers.index("template <typename Iterator"):] if helpers else "")
    (tmp / "details.inl").write_text(extract(details, "u32 CDetailManager::macBatchCapacity", "#endif"))
    (tmp / "submit.inl").write_text(extract(details, "if (!shadowPass)", "#else"))
    (tmp / "range.inl").write_text(extract(render / "FProgressive.h", "const FSlideWindow& macRange", "#endif"))
    batch = tmp / "batch-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-I", str(tmp),
                    str(Path(__file__).with_name("BatchTests.cpp")), "-o", str(batch)], check=True)
    subprocess.run([str(batch)], check=True)

    tree = render.parent / "xrRenderGL/MacShadowBatches.inl"
    (tmp / "tree-rows.inl").write_text(
        extract(render / "FTreeVisual.cpp", "void FTreeVisual::macInstanceRows", "#endif"))
    (tmp / "tree-submit.inl").write_text(
        extract(tree, "struct ShadowDraw", "bool drawMacStaticBatch") +
        "bool submit(CBackend& cmd, std::vector<ShadowDraw> draws, bool shadow) {\n"
        "const bool trees = true, sort = true; int storage = 0; int* rows = &storage;\n" +
        extract(tree, "    const auto byMesh", "        else\n        {\n            GLsizei counts") +
        "    }\n    return true;\n}\n")
    forest = tmp / "forest-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-I", str(tmp),
                    "-I", str(render.parent / "xrRenderPC_GL"),
                    str(Path(__file__).with_name("ForestTests.cpp")), "-o", str(forest)], check=True)
    subprocess.run([str(forest)], check=True)

    sun = render.parent / "xrRender_R2/render_phase_sun.cpp"
    (tmp / "frustum.inl").write_text(
        extract(source / "xrCDB/Frustum.h", "#define FRUSTUM_MAXPLANES", "#define FRUSTUM_SAFE"))
    (tmp / "planes.inl").write_text(
        extract(source / "xrCDB/Frustum.cpp", "void CFrustum::CreateFromMatrix", "\n}") + "\n}")
    (tmp / "fallback.inl").write_text(extract(sun, "if (cull_planes.empty())", "#endif"))
    cascade = tmp / "cascade"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-I", str(tmp),
                    str(Path(__file__).with_name("SunCascadeTests.cpp")), "-o", str(cascade)], check=True)
    subprocess.run([str(cascade)], check=True)

    backend = render.parent / "xrRenderGL/glR_Backend_Runtime.h"
    targets = [
        extract(backend, "IC void CBackend::set_RT(", "IC void CBackend::ClearRT("),
        extract(backend, "IC void CBackend::ClearZB(", "IC bool CBackend::ClearRTRect("),
        extract(backend, "IC void CBackend::set_ColorWriteEnable(", "ICF void CBackend::set_CullMode("),
        extract(backend, "void CBackend::set_pass_targets(", "} // namespace"),
    ]
    (tmp / "targets.inl").write_text("\n".join(targets))
    sun_ps = source.parent / "res/gamedata/shaders/gl/accum_volumetric_sun.ps"
    condition = "#if defined(FILTER_LOW) && defined(XR_MAC_SUN_RAYS)"
    kernel = extract(sun_ps, condition, "#else").split("\n", 1)[1]
    (tmp / "sun-kernel.inl").write_text('R"GLSL(\n' + kernel + ')GLSL"\n')
    driver = tmp / "target-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-I", str(tmp), "-I", str(source),
                    str(Path(__file__).with_name("ShadowTargetTests.cpp")),
                    str(Path(__file__).with_name("SunKernelTests.cpp")),
                    "-framework", "OpenGL", "-o", str(driver)], check=True)
    subprocess.run([str(driver)], check=True)
