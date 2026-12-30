# Changelog

## v1.1.3
- **Live Shift-Hover Refresh**: Pressing or releasing **Shift** while already hovering a quest enemy now immediately expands or collapses the full quest chain in the tooltip (via `MODIFIER_STATE_CHANGED`), without needing to move your cursor off and back on.

## v1.1.2
- Set `## Interface: 16001, 16002` in both `.toc` files so ChainSense loads cleanly on **live WoW: Forever `1.60.1`** without an "Incompatible" warning while also supporting **`1.60.2` PTR**.

## v1.1.1
- Updated TOC `## Interface:` to **`16002`** for **World of Warcraft: Forever `1.60.2`**.

## v1.1.0
### New Features
- **World Map Zone Quest XP**: Added a color-coded `XP: G … Y … O … R …` pill on the World Map (and inside Zone Prep) showing available quest XP per difficulty tier using WoW: Forever's exact XP scaling (`100% / 80% / 60% / 50%` + Classic rounding), plus hover breakdown with quest counts, exact XP, and **% of your current level**.
- **Clickable Zone Quests Popup**: Clicking the World Map XP pill (or the Zone Prep XP bar) now opens a scrollable list of every quest counted for that zone, with `[All] / [G] / [Y] / [O] / [R] / [Grey]` filters, `[In Log]` indicators, chain tags, hover details (quest ID, starter/turn-in NPCs, objectives, chain steps), and click-to-open Chain Inspector.
- **Zone Prep Upgrades**: Added required item quantities (`4x`), difficulty-colored quest levels (`Lv 35–42`), `[My Lv]` filter (persisted across sessions), `(also drops from mobs)` tooltip notes, tradeable Misc quest turn-ins (e.g. *Green Hills of Stranglethorn* pages, *Un'Goro Soil*, *Power Crystals*), buyable quest-starting items, sub-zone mapping, and Class/Profession quest indexing.

### Accuracy & Filtering Fixes
- **Strict Buyable Item Verification**: Strictly rejects BoP, Quest-bound, Quest-class (on AH), Conjured, and Party-Loot items; uses async `C_Item.RequestLoadItemDataByID` with retry so uncached items are never guessed or permanently stuck hidden.
- **Smart Vendor Checks**: Filters vendors by player faction and overworld spawns (skips opposite-faction, dungeon/raid, and Darkmoon Faire vendors) and enforces non-BoP checks on vendor items.
- **Profession & Obtainability Filtering**: Automatically excludes quests requiring professions/specializations you haven't learned, Questie `hiddenQuests`, leftover SoD Nightmare Incursions, holiday/event/BG sorts, completed breadcrumbs/follow-ups, mutually-exclusive (`exclusiveTo`) siblings, level-locked (`requiredLevel > playerLevel`) quests, unspawned/opposite-faction starters, and dungeon/raid quests on overworld maps.
- **Performance & 12.0 Safety**: Added per-zone caching for Zone Prep & Zone XP, live bag/bank count refreshes without recomputing, and full WoW 12.0 / Forever secret-value guards.

## v1.0.0
- Initial release for **World of Warcraft: Forever** (`Interface 16001`).
- **Enemy Tooltips**: Shows chain status, step progress (`X/Y`), follow-up indicator, and next quest name; hold **Shift** while hovering to expand the entire chain.
- **Target Badge**: Compact, combat-safe pill above the Target frame for quest enemies; hover for full chains, click to open the Chain Inspector, **Shift+Drag** to reposition.
- **Quest Log & Pickup**: Compact right-aligned chain tags (`D 1/4>`, `R 2/6>`, `2/5>`, `D 4/4`), hover row tooltips with full chain steps, and clickable `DIALOG`-strata banners on Quest Pickup and Quest Log detail panels.
- **Chain Inspector**: Click any banner or the Target Badge to inspect every step in the chain with level span, red level-gate warnings, zone transitions, objective text, start/turn-in NPCs, XP, and named faction reputation.
- **World Map Zone Prep**: Picking any zone on the World Map shows a compact `Prep (N)` button listing buyable Vendor & Auction House items required for uncompleted leveling quests in that zone (with live bag/bank counts, hover item + quest tooltips, `[All]`/`[Vendor]`/`[AH]` filters, and **Shift+Click** to link items straight into chat or AH search).
- Powered by **QuestieDB** with async chunked reverse-prerequisite indexing and built-in WoW API fallback.
