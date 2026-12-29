// Exercise the real widget update, including its Show/SetText calls. The
// stand-ins reproduce a partial data feed without linking a graphics backend.
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

using u16 = unsigned short;
using u32 = unsigned;
using shared_str = std::string;
using string64 = char[64];
#define IC inline
#define xr_sprintf(buffer, ...) std::snprintf(buffer, sizeof(buffer), __VA_ARGS__)
#define xr_strlen std::strlen
#define color_rgba(...) 0
#include "brief.inl"

struct CGameFont {} large, small;
struct Fonts
{
    CGameFont *pFontGraffiti32Russian = &large, *pFontGraffiti22Russian = &small;
    Fonts& Font() { return *this; }
} fonts;
struct { Fonts* UI = &fonts; } GEnv;
namespace UICore { bool wide = true; bool is_widescreen() { return wide; } }

struct Widget
{
    bool visible = false;
    std::string value;
    CGameFont* font = nullptr;
    void Show(bool on) { visible = on; }
    void SetText(const char* text) { value = text; }
    void SetFont(CGameFont* f) { font = f; }
    void SetTextColor(int) {}
};

struct Item
{
    u16 id = 11;
    std::string live = "3", total = "27", icon = "a";
    bool dirty = false, counted = true;
    unsigned refreshes = 0;
    virtual ~Item() = default;
    u16 object_id() const { return id; }
    Item* cast_weapon() { return counted ? this : nullptr; }
    void ForceUpdateAmmo() { dirty = true; }
    bool GetBriefInfo(II_BriefInfo& data)
    {
        if (!counted)
        {
            data.clear();
            return false;
        }
        data.cur_ammo = live;
        if (!dirty)
            return false;
        dirty = false;
        ++refreshes;
        data.total_ammo = data.fmj_ammo = total;
        data.icon = icon;
        // A provider can fill the fields and still return false.
        return false;
    }
};
using PIItem = Item*;
struct CWeaponMagazined : Item { int m_ammoType = 0; };
struct CWeaponMagazinedWGrenade : CWeaponMagazined { bool m_bGrenadeMode = false; };
template <class T, class U> T smart_cast(U* value) { return dynamic_cast<T>(value); }
struct CActor
{
    Item* item;
    u16 id = 1;
    u32 revision = 10;
    u16 ID() const { return id; }
    CActor& inventory() { return *this; }
    Item* ActiveItem() { return item; }
    u32 ModifyFrame() const { return revision; }
};
struct View { CActor* actor{}; CActor* CurrentViewEntity() { return actor; } };
View& Level() { static View v; return v; }
struct Window { void Update() {} };
struct CUIHudStatesWnd : Window
{
    using inherited = Window;
#include "state.inl"
    std::string hud_zones_list;
    Widget label, icon, current, detail;
    Widget *m_ui_weapon_sign_ammo = &label, *m_ui_weapon_icon = &icon;
    Widget *m_ui_weapon_cur_ammo = &current, *m_ui_weapon_fmj_ammo = &detail;
    Widget *m_ui_weapon_ap_ammo{}, *m_ui_weapon_third_ammo{}, *m_ui_grenade{}, *m_fire_mode{};
    unsigned iconUpdates = 0;
    CUIHudStatesWnd() : m_b_force_update(true) {}
    void SetAmmoIcon(const shared_str& name)
    {
        ++iconUpdates;
        icon.value = name;
        icon.Show(!name.empty());
    }
    void UpdateHealth(CActor*) {}
    void UpdateIndicators(CActor*) {}
    void UpdateZones() {}
    void Load_section() {}
    void Update();
    void UpdateActiveItemInfo(CActor*);
    void reset_ui();
    void on_connected();
    void expect(const std::string& text)
    {
        Update();
        if (label.visible != !text.empty() || (label.visible && label.value != text))
        {
            std::fprintf(stderr, "Expected '%s', got '%s'\n", text.c_str(), label.visible ? label.value.c_str() : "hidden");
            std::exit(1);
        }
    }
};
#include "updates.inl"

int main()
{
    Item first, other, plain;
    CActor actor{&first};
    Level().actor = &actor;
    CUIHudStatesWnd hud;
    hud.expect("3/27");
    hud.expect("3/27");
    for (int i = 0; i < 10000; ++i)
    {
        first.live = std::to_string(i % 10);
        hud.expect(first.live + "/27");
        assert(hud.current.value == first.live && hud.detail.value == "27");
    }
    assert(first.refreshes == 1 && hud.iconUpdates == 1 && hud.label.font == &small);
    first.total = first.live = "0";
    ++actor.revision;
    hud.expect("0/0");
    UICore::wide = false;
    first.icon = "new";
    first.total = "--";
    first.dirty = true;
    hud.expect("0/--");
    assert(hud.icon.value == "new" && hud.label.font == &large);

    other.id = 12;
    other.total = "145";
    other.live = "12";
    actor.item = &other;
    hud.expect("12/145");
    assert(hud.label.font == &small);
    actor.item = nullptr;
    hud.expect("");
    assert(!hud.icon.visible && !hud.current.visible && !hud.detail.visible);
    actor.item = &other;
    other.total = "4";
    hud.expect("12/4");
    plain.id = 13;
    plain.counted = false;
    actor.item = &plain;
    hud.expect("");
    assert(!hud.icon.visible);
    actor.item = &first;
    hud.expect("0/--");

    // Assign a different actor with the same item id and inventory revision.
    other.id = first.id;
    CActor second{&other, 2, actor.revision};
    Level().actor = &second;
    hud.expect("12/4");
    Level().actor = nullptr;
    hud.expect("");
    Level().actor = &second;
    other.total = "7";
    hud.expect("12/7");
    hud.reset_ui();
    assert(!hud.label.visible && !hud.icon.visible);
    other.total = "5";
    hud.expect("12/5");
    hud.on_connected();
    other.total = "9";
    hud.expect("12/9");
    CUIHudStatesWnd another;
    another.expect("12/9");
    another.reset_ui();
    hud.expect("12/9");
    std::puts("HUD passed (10000 partial updates, inventory, item, actor, reload and independent windows)");
}
