# LarpAnimations

An animation hub for Roblox, built entirely on top of the [syde](https://github.com/essencejs/syde) UI library.

Three tabs — **Emotes**, **Packs**, **Configs** — a grid of cards with live 3D previews of your own avatar, favourites, filters, and a watcher that offers to save any animation you play yourself.

```
loadstring(game:HttpGet("https://raw.githubusercontent.com/VoidSupressed/LarpAnimations/main/LarpAnimations.lua"))()
```

---

## What it does

**Emotes**
- Grid of animation cards, each one previewed on a spinning clone of your character
- Ships with the seven free Roblox emotes (Wave, Point, Cheer, Laugh, Dance 1–3) — everything else you add yourself
- Click a card to play the emote on your real character, click again to stop; the card playing it gets an accent ring around the border and the inner preview
- Star a card to favourite it — the newest favourite goes to the top of the list
- Filter by `All` / `Free` / `Mine` / `Fav`, search with a debounce (matches name, price and id), footer shows the visible count
- `Ctrl+F` jumps into the search box, `Esc` empties it, the `×` inside the box clears it with one click
- Long list with a single scrolling frame, no pagination
- Add your own animation by asset id (any `rbxassetid://` link is cleaned down to the id)
- Custom cards carry a small `×` next to the star: one click removes that emote and forgets its favourite
- **Right-click a card for per-emote settings**: bind a key, pin a default speed, turn loop on or off, rename it, copy its id, reset everything — or remove a custom emote from there
- A bound emote shows its key in the corner of the card and fires from anywhere in-game while nothing is typing

**Packs**
- Core movement bundles: run / walk / jump / fall / climb / swim / idle swapped inside the `Animate` script
- Equip a pack, or restore the original ids in one click
- The equipped pack is remembered and re-applied on respawn

**Configs**
- Preview model: `My Character` or `Silhouette`
- Spin, stop-on-move, loop, playback speed
- Notification position: 4 corners, 4 edges, or inside the syde window
- Watcher toggle, add-by-id, clear custom emotes, forget ignored ids
- Discord / GitHub buttons
- Storage controls: save everything, save / load / autoload the interface theme
- Reload saved settings without restarting, reset hub data (keeps `System/`)
- Copy the whole config to the clipboard as json, paste it back to merge it

**Watcher**
- Detects any animation that is not already in the list and shows a notification
- One notification at a time, draggable, fades out without sliding
- `Add` / `Ignore` — ignore is remembered, so it never asks twice

**Playback bar**
- Floats at the bottom center of the screen whenever an emote is running
- Live 3D preview of the emote, with a `LIVE` / `PAUSED` badge
- Progress bar with elapsed / total time for the current cycle
- Speed slider (`0.25×` – `2×`); it edits the playing emote's own speed when one is pinned
- `Loop`, `Pause`, `Restart`, previous / next emote, favourite, copy id, and a big `STOP`
- The `×` dismisses the bar for that emote without stopping it; a new emote brings it back
- Scales itself down on narrow screens and follows the compact syde card styling

---

## Data folder

Everything the hub remembers is written to one folder next to your executor's workspace:

```
LarpAnimations/
  Emotes/
    custom.json        custom emotes you added by id
    favorites.json     starred cards, newest first
    ignored.json       ids you tapped Ignore on
    settings.json      per-emote bind, default speed, loop and name
  Packs/
    selected.json      the movement pack in use
  Configs/
    hub.json           preview mode, toggles, speed, loop, notification slot
    import.json        optional, used by Paste Config when there is no clipboard
  System/
    interface.json     syde theme (element flags + drawer values)
    SettingsConfig.lua theme drawer values, syde's own format
    _autoload.txt      "1" to apply the theme on every boot
    icon.png           brand mark, converted to png
    syde_source.lua    library fallback when the raw link is down
```

The hub reads those files on boot, so favourites, custom emotes, the chosen pack and every toggle survive a rejoin.

`System/` is the interface side: it is meant for theme tweaks. Save it with **Save Interface**, and turn **Interface Autoload** on to have it applied automatically at boot.

**Copy Config To Clipboard** packs custom emotes, favourites, the equipped pack and every toggle into one json. **Paste Config From Clipboard** merges it — executors without a clipboard reader can drop the same json at `Configs/import.json` instead.

---

## Notes

- The UI is 100% syde. The library is vendored in this repo at `lib/syde.lua` and loaded from its raw URL at boot, so the hub no longer depends on the upstream project. If that raw link fails it tries `essencejs/syde` and then the on-disk cache, so a dead link does not brick the hub.
- `lib/syde.lua` carries one compatibility patch over upstream: the shipped `Paragraph` template no longer exposes a child named `Frame`, but syde hardcoded `Para.Frame.title` (and the settings uptime loop calls that every Heartbeat). The title and content labels are now resolved instead of assumed, which kills the `Frame is not a valid member of Frame "Paragraph"` spam.
- Re-executing the script is safe: the previous instance is torn down first (`getgenv().LarpAnimationsCleanup`).
- Ids are animation assets, not catalog items.
- The brand icon is downloaded from a signed Discord URL and converted to png through `images.weserv.nl`, because Roblox cannot decode the webp Discord serves. The png is cached, so the link expiring does not matter.
- RightShift hides the window, the × closes it.

## Links

- Discord: <https://discord.gg/8dFnsMKSGM>
- GitHub: <https://github.com/VoidSupressed?tab=repositories>

---

## Português

Hub de emotes/animações para Roblox, 100% construído em cima da lib **syde**.

- **Emotes**: cards com preview 3D do seu personagem, favoritos (mais recente primeiro), filtros, busca, adicionar por id, e **botão direito no card** para bind de tecla, velocidade padrão, loop, renomear e remover
- **Packs**: troca os ids de run/walk/jump/fall/climb/swim/idle dentro do `Animate`, com botão de restaurar os padrões
- **Configs**: modelo do preview, spin, stop on move, loop, velocidade, posição da notificação, watcher, e toda a parte de armazenamento
- **Barra de playback**: flutua no bottom center enquanto um emote toca, com preview 3D ao vivo, progresso, slider de velocidade, loop, pause, restart, anterior/próximo, favorito, copiar id e o botão STOP. O `×` esconde a barra sem parar o emote; o próximo emote traz ela de volta.

Tudo que o hub lembra fica em `LarpAnimations/`, dividido em `Emotes/`, `Packs/`, `Configs/` e `System/` (tema da interface + autoload).
