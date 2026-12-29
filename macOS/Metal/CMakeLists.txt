cmake_minimum_required(VERSION 3.20)
project(OpenXRayMetal LANGUAGES CXX OBJCXX)
add_library(xrMetal STATIC Device.mm Programs.mm Resources.mm States.mm Render.mm Transfer.mm Commands.mm
    Material.cpp Tessellation.cpp Patches.mm SunBounds.mm SunCascades.mm Diagnostics.mm)
target_compile_features(xrMetal PRIVATE cxx_std_20)
set_target_properties(xrMetal PROPERTIES OBJCXX_STANDARD 20 UNITY_BUILD OFF)
target_include_directories(xrMetal SYSTEM PRIVATE "${XRAY_SDK}/include" "${XRAY_DEPS}/include")
target_compile_options(xrMetal PRIVATE -Wall -Wextra -Wno-unused-parameter "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
target_link_libraries(xrMetal PUBLIC
    "${XRAY_DEPS}/lib/libglslang.a" "${XRAY_DEPS}/lib/libglslang-default-resource-limits.a"
    "${XRAY_DEPS}/lib/libspirv-cross-msl.a" "${XRAY_DEPS}/lib/libspirv-cross-glsl.a"
    "${XRAY_DEPS}/lib/libspirv-cross-core.a" "-framework Metal" "-framework QuartzCore" "-framework Foundation")

set(imgui "${XRAY_SDK}/../Externals/imgui")
target_sources(xrMetal PRIVATE ImGui.mm "${imgui}/backends/imgui_impl_metal.mm")
target_include_directories(xrMetal SYSTEM PRIVATE "${imgui}")
target_compile_definitions(xrMetal PRIVATE IMGUI_DISABLE_OBSOLETE_KEYIO IMGUI_DISABLE_OBSOLETE_FUNCTIONS IMGUI_DEFINE_MATH_OPERATORS)

if (XRAY_METAL_TESTS)
    enable_language(C)
    add_executable(xrMetalTests ../Tests/MetalTests.mm "${XRAY_SDK}/include/glad/gl.c")
    set_target_properties(xrMetalTests PROPERTIES OBJCXX_STANDARD 20 UNITY_BUILD OFF)
    target_compile_options(xrMetalTests PRIVATE "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
    target_include_directories(xrMetalTests PRIVATE . "${XRAY_SDK}/include" "${XRAY_DEPS}/include")
    target_compile_definitions(xrMetalTests PRIVATE XRAY_GL_SHADERS="${XRAY_SDK}/../res/gamedata/shaders/gl")
    target_link_libraries(xrMetalTests PRIVATE xrMetal "${XRAY_DEPS}/lib/libSDL2.dylib")
endif()
