// This runs inside xr_3da, with exactly the libraries and paths used at launch.
// It deliberately stops before InitSettings, which requires commercial game data.
#include "Common/Common.hpp"
#include "xrCore/xrCore.h"
#include "Include/xrRender/xrRender.h"
#include "Metal/MetalDriver.h"

#include <SDL.h>
#include <alc.h>
#include <lua.hpp>

namespace
{
bool CheckFile(pcstr root, pcstr name)
{
    IReader* reader = FS.r_open(root, name);
    const bool ok = reader && reader->length() > 0;
    if (reader)
        FS.r_close(reader);
    std::printf("%s %s%s\n", ok ? "OK" : "MISSING", root, name);
    return ok;
}

bool CheckLua()
{
    lua_State* state = luaL_newstate();
    if (!state)
        return false;
    luaL_openlibs(state);
    const int result = luaL_dostring(state,
        "local s=0; for i=1,10000 do s=s+i end; assert(s==50005000); return jit.version..' '..jit.arch");
    std::printf("%s Lua: %s\n", result ? "ERROR" : "OK", lua_tostring(state, -1));
    lua_close(state);
    return result == 0;
}

bool CheckAudio()
{
    ALCdevice* device = alcOpenDevice(nullptr);
    ALCcontext* context = device ? alcCreateContext(device, nullptr) : nullptr;
    const bool ok = context && alcMakeContextCurrent(context);
    std::printf("%s OpenAL\n", ok ? "OK" : "ERROR");
    if (context)
    {
        alcMakeContextCurrent(nullptr);
        alcDestroyContext(context);
    }
    if (device)
        alcCloseDevice(device);
    return ok;
}
}

int RunMacProbe(pcstr commandLine)
{
    SDL_SetHintWithPriority(SDL_HINT_MAC_BACKGROUND_APP, "1", SDL_HINT_OVERRIDE);
    SDL_SetHintWithPriority(SDL_HINT_VIDEO_ALLOW_SCREENSAVER, "1", SDL_HINT_OVERRIDE);
    if (SDL_Init(SDL_INIT_VIDEO) != 0)
    {
        std::fprintf(stderr, "SDL: %s\n", SDL_GetError());
        return EXIT_FAILURE;
    }

    xrDebug::Initialize(commandLine);
    Core.Initialize("OpenXRay", commandLine, true, "fsgame.ltx");
    auto* renderer = xray::render::render_gl::GetRendererModule();
    const auto& modes = renderer->ObtainSupportedModes();
    bool ok = !modes.empty() && renderer->CheckGameRequirements();
    const bool metal = xrmetal::requested();
    ok &= !modes.empty() && !std::strcmp(modes.front().first, metal ? "renderer_r4" : "renderer_r3");
    if (ok && metal)
        ok = xrmetal::diagnose();
    std::printf("%s %s: %s (%s)\n", ok ? "OK" : "ERROR", metal ? "Metal" : "OpenGL",
        modes.empty() ? "unavailable" : modes.front().first, SDL_GetCurrentVideoDriver());
    ok &= CheckFile("$game_shaders$", "gl\\common.h");
    ok &= CheckFile("$game_config$", "openxray.ltx");
    if (std::strstr(commandLine, "-check_data"))
    {
        ok &= CheckFile("$game_config$", "system.ltx");
        ok &= CheckFile("$game_config$", "game.ltx");
        ok &= CheckFile("$game_data$", "shaders.xr");
    }
    ok &= CheckLua();
    ok &= CheckAudio();

    renderer->ClearEnv();
    Core._destroy();
    SDL_Quit();
    xrDebug::Finalize();
    return ok ? EXIT_SUCCESS : EXIT_FAILURE;
}
