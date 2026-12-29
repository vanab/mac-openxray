#pragma once
struct SDL_Window;
struct ImDrawData;

namespace xrmetal
{
void uiFrame();
void uiRender(ImDrawData* data);
void uiCreate();
void uiDestroy();
void uiResetBegin();
void uiResetEnd();
void markTarget(unsigned id);
bool beginSunCascades(unsigned texture);
void selectSunCascade(unsigned index, bool writing);
inline constexpr unsigned detailGroupSize = 32, detailCapacity = 4096;
bool hasDetailRows();
unsigned drawDetails(unsigned first, int vertex, unsigned indices, unsigned instances, const void* rows, unsigned geometry);
void setAoOffsets(const float* offsets, unsigned count);
bool requested();
bool tessellation(bool gameSetting);
bool supported();
bool diagnose();
bool create(SDL_Window* window, bool hidden);
void destroy();
void resignFocus();
void vsync(bool enabled);
void present();
void size(int& width, int& height);
bool makeCurrent(bool enabled);
bool current();
} // namespace xrmetal
