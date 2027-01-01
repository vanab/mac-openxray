// UICheckButton.cpp: класс кнопки, имеющей 2 состояния:
// с галочкой и без
//////////////////////////////////////////////////////////////////////

#include "pch.hpp"
#include "UICheckButton.h"
#include "Hint/UIHint.h"
#include "xrEngine/xr_input.h"

CUICheckButton::CUICheckButton()
{
    TextItemControl()->SetTextAlignment(CGameFont::alLeft);
    SetButtonAsSwitch(true);
    m_pDependControl = NULL;
}

void CUICheckButton::SetDependControl(CUIWindow* pWnd) { m_pDependControl = pWnd; }
void CUICheckButton::Update()
{
    CUI3tButton::Update();
    if (m_pDependControl)
        m_pDependControl->Enable(GetCheck());
}

void CUICheckButton::SetCurrentOptValue()
{
    SetCheck(GetOptBoolValue());
}

void CUICheckButton::SaveOptValue()
{
    CUIOptionsItem::SaveOptValue();
    SaveOptBoolValue(GetCheck());
}

void CUICheckButton::SaveBackUpOptValue()
{
    m_opt_backup_value = GetCheck();
}

bool CUICheckButton::IsChangedOptValue() const { return m_opt_backup_value != GetCheck(); }
void CUICheckButton::UndoOptValue()
{
    SetCheck(m_opt_backup_value);
    CUIOptionsItem::UndoOptValue();
}

void CUICheckButton::InitCheckButton(Fvector2 pos, Fvector2 size, LPCSTR texture_name)
{
    InitButton(pos, size);
    InitTexture2(texture_name);
    TextItemControl()->m_wndPos.set(pos);
    TextItemControl()->m_wndSize.set(
        Fvector2().set(size.x, m_background->Get(S_Enabled)->GetStaticItem()->GetSize().y));
}

void CUICheckButton::InitTexture2(LPCSTR texture_name)
{
    CUI3tButton::InitTexture(texture_name); // "ui_checker"
    Frect r = m_background->Get(S_Enabled)->GetStaticItem()->GetTextureRect();
    const bool classicChecker = (ShadowOfChernobylMode || ClearSkyMode) && 0 == xr_strcmp(texture_name, "ui_checker");
    const bool copChecker = CallOfPripyatMode && 0 == xr_strcmp(texture_name, "ui_inGame2_checkbox");
    if (classicChecker || copChecker)
    {
        // Fit each image separately. In Clear Sky the highlighted image is wider.
        // Keep the clickable area and label position specified by the layout.
        const float kx = UI().get_current_kx();
        for (const auto state : { S_Enabled, S_Disabled, S_Highlighted, S_Touched })
        {
            auto* image = m_background->Get(state);
            if (!image)
                continue;
            const Frect rect = image->GetStaticItem()->GetTextureRect();
            if (rect.width() <= 0.f || rect.height() <= 0.f)
                continue;

            const float aspect = rect.width() / rect.height() * kx;
            const float width = _min(GetWidth(), GetHeight() * aspect);
            const float height = _min(GetHeight(), GetWidth() / aspect);
            // Only SoC uses a wide hit area that includes the label.
            const float x = ShadowOfChernobylMode ? 0.f : (GetWidth() - width) * 0.5f;
            image->SetWndPos(Fvector2().set(x, (GetHeight() - height) * 0.5f));
            image->SetWndSize(Fvector2().set(width, height));
        }
    }
    TextItemControl()->m_TextOffset.x = TextItemControl()->m_TextOffset.x + r.width();
}

bool CUICheckButton::OnMouseDown(int mouse_btn)
{
    if (mouse_btn == MOUSE_1)
    {
        if (GetButtonState() == BUTTON_NORMAL)
        {
            SetButtonState(BUTTON_PUSHED);
            GetMessageTarget()->SendMessage(this, CHECK_BUTTON_SET, nullptr);
        }
        else
        {
            SetButtonState(BUTTON_NORMAL);
            GetMessageTarget()->SendMessage(this, CHECK_BUTTON_RESET, nullptr);
        }
    }
    GetMessageTarget()->SendMessage(this, BUTTON_CLICKED, nullptr);
    return true;
}

bool CUICheckButton::OnMouseAction(float x, float y, EUIMessages mouse_action)
{
    return CUIWindow::OnMouseAction(x, y, mouse_action);
}
