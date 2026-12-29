#!/bin/bash
# The 2.1.0.10 offline installer stores all game archives in the first RAR
# volume. The second volume finishes the (unused) Windows DirectX installer.
set -euo pipefail
src="${1:?Укажите папку установщика GOG Clear Sky 2.1.0.10}"
dest="${2:-$HOME/Games/STALKER Clear Sky}"
archive="$src/setup_stalker_cs_2.1.0.10-1.bin"
if [[ ! -f "$archive" ]]; then
    echo "Не найден файл $archive" >&2
    exit 1
fi
if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Папка уже существует. Её содержимое оставлено без изменений. $dest" >&2
    exit 1
fi
command -v unar >/dev/null || { echo 'Для импорта установите unar через Homebrew.' >&2; exit 1; }
mkdir -p "$(dirname "$dest")"
tmp="$(mktemp -d "$(dirname "$dest")/.openxray-cs.XXXXXXXX")"
trap 'if [[ "$tmp" == */.openxray-cs.* ]]; then /bin/rm -r -- "$tmp"; fi' EXIT
unar -D -nr -s -o "$tmp" "$archive" \
    'game/levels/levels.db?' 'game/resources/resources.db?' \
    'game/resources/configs.db' 'game/patches/xpatch_10.db' \
    'game/mp/mp_*.db' 'game/languages/Ru/xrussian.db'
mkdir "$tmp/game/localization"
mv "$tmp/game/languages/Ru/xrussian.db" "$tmp/game/localization/"
rmdir "$tmp/game/languages/Ru" "$tmp/game/languages"
for file in "$tmp/game"/{levels/levels.db{0,1,2},resources/resources.db{0,1,2},resources/configs.db,patches/xpatch_10.db,localization/xrussian.db}; do
    [[ -s "$file" && ! -L "$file" ]] || { echo "Неполный архив $file" >&2; exit 1; }
done
mv "$tmp/game" "$dest"
rmdir "$tmp"
trap - EXIT
echo "$dest"
