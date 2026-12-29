// Compare the width used for line wrapping with the actual glyph quad.
#include "MacFontScale.h"
#include <cassert>
#include <cmath>
#include <cstdio>

using u8 = unsigned char;
using u16 = unsigned short;
using u32 = unsigned;
using xr_wide_char = u16;
struct Fvector { float x, y, z; };
constexpr Fvector g_current_font_scale{1, 1, 0};
bool fis_zero(float v) { return v == 0.f; }
bool IsNeedSpaceCharacter(xr_wide_char ch) { return ch == ' '; }
namespace FVF
{
struct TL
{
    float x, y, u, v;
    void set(float a, float b, u32, float s, float t) { *this = {a, b, s, t}; }
};
}
struct CGameFont
{
    float glyphScale;
    Fvector vTS{256, 256, 0}, vInterval{1, 1, 0};
    float fTCHeight = 24.f / 256, fXStep = 12.f;
    Fvector GetCharTC(u16) const { return {32, 64, 10}; }
    bool IsMultibyte() const { return false; }
    float SizeOf_(char c);
};
struct dxFontRender
{
    static void ImprintChar(Fvector, const CGameFont&, FVF::TL*&, float&, float, u32, float, u32,
                            xr_wide_char*, int);
};
#include "font.inl"

int main()
{
    static_assert(MacFontScale(1280, 720) == 1.f && MacFontScale(1920, 1080) == 1.f);
    static_assert(MacFontScale(3840, 2160) == 2.f && MacFontScale(5120, 2880) == 2.f);
    static_assert(MacFontScale(3840, 1080) == 1.f);
    for (unsigned h : {1080u, 1440u, 2160u})
    {
        const float scale = MacFontScale(3840, h);
        CGameFont font{scale};
        FVF::TL vertices[4], *v = vertices;
        float x = 10.f;
        dxFontRender::ImprintChar(font.GetCharTC('F'), font, v, x, 24 * scale, 0, 0, 0, nullptr, 0);
        assert(v == vertices + 4);
        assert(std::abs(x - 10.f - font.SizeOf_('F')) < .0001f);
        assert(std::abs(vertices[2].x - vertices[0].x - 10 * scale) < .0001f);
        assert(vertices[0].u == 32.f / 256 && vertices[2].u == 42.f / 256);
        assert(vertices[0].v == 88.f / 256 && vertices[1].v == 64.f / 256);
    }
    std::puts("Font layout, glyph sizes and atlas coordinates passed from 1080p to 4K.");
}
