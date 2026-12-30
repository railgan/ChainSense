# ChainSense (WoW: Forever)

A lightweight, focused quest-chain indicator for **World of Warcraft: Forever** (`Interface 16002`).

No bloat, no map clutter — it answers two questions at a glance so you can prioritize your quests:
1. **Is this quest part of a chain (and does it have a follow-up)?**
2. **What kind of chain is it?** (`Raid Chain`, `Dungeon Chain`, `Class Chain`, `Elite Chain`, `Profession Chain`, `Story Chain`, `Short Chain`, `Breadcrumb`, or `Standalone`)

## Where It Appears
- **Enemy Tooltip**: When you hover over an enemy that belongs to one of your active quests, shows whether that quest has a follow-up, its chain type & step (`e.g. Dungeon Chain (1/4) • Follow-up`), and the next quest name. **Hold Shift** while hovering to expand the **entire quest chain** (completed, current, and upcoming steps with tags and levels).
- **Target Badge**: While targeting/fighting a quest enemy, displays a compact, combat-safe pill above your Target frame showing the highest-priority quest chain on that enemy. **Hover the pill** to see the **entire quest chain** for every matching quest, **click it** to open the **Chain Inspector**, or **Shift+Drag** to reposition. Hidden when targeting non-quest units.
- **Quest Pickup Window**: Shows a clean banner below the NPC quest dialog when accepting/viewing a quest. **Hover the banner** to see the **entire quest chain**, or **click it** to open the **Chain Inspector**.
- **Quest Log**: Adds ultra-compact right-aligned chain tags (`D 1/4>`, `R 2/6>`, `2/5>`, `D 4/4`) to quest rows and a detail banner above the selected quest panel (**hover the banner** for the full chain, or **click it** to open the **Chain Inspector**; hovering quest links/pins also lists all steps).
- **Chain Inspector Popup**: Clicking any ChainSense banner or the Target Badge opens a movable, scrollable popup listing every step in the chain. Click any step to inspect per-step **objectives, zone, level gates, start/turn-in NPCs, XP, and reputation rewards** (re-click to toggle closed; switches automatically as you select other chain quests).
- **World Map Zone Prep**: When viewing any zone on the World Map that has buyable quest items for uncompleted leveling quests, a compact **`Prep (N)`** button appears in the bottom-left corner. Click it to see **Vendor** and **Auction House** items you can buy before heading there — with required quantities (`4x Frost Oil`), difficulty-colored quest levels (`Lv 35–42`), live bag/bank counts (`Have 2/4`), **`[All]` / `[My Lv]` / `[Vendor]` / `[AH]`** filters, hover item + quest tooltips, and **Shift+Click** to paste item links into chat or the Auction House search bar. Automatically excludes BoP items, Quest Items, quests for professions you haven't learned, completed/repeatable quests, and unobtainable quests.
- **World Map Zone Quest XP & Full Quest List**: Displays a compact, color-coded **`XP: G … Y … O … R …`** pill at the bottom-left of the World Map (and inside the Zone Prep header) showing how much quest XP you can earn in the selected area from **Green**, **Yellow**, **Orange**, and **Red** quests using WoW: Forever's exact XP scaling. **Hover the pill** for a full breakdown with quest counts, exact XP per difficulty tier, total available XP, and the **% of your current level** it represents. **Click the pill** to open the scrollable **Zone Quests Popup** listing every quest counted for that area with `[All]` / `[G]` / `[Y]` / `[O]` / `[R]` / `[Grey]` filters, `[In Log]` tags, hover details, and click-to-open **Chain Inspector**. Updates automatically as you accept, abandon, or turn in quests or level up.

## Installation (WoW: Forever)
1. Copy the `ChainSense` folder into:
   ```text
   World of Warcraft/_forever_/Interface/AddOns/ChainSense/
   ```
   *(Make sure `ChainSense.toc` and `ChainSense_Camelot.toc` sit directly inside `AddOns/ChainSense/`.)*
2. *(Recommended)* Install **QuestieDB** (or **Questie + QuestieDB** for WoW Forever) so ChainSense can read the full Classic + WoW Forever quest-chain graph, buyable quest items, and quest XP data. Without QuestieDB, ChainSense still works using Blizzard's built-in `C_QuestLine` / `C_QuestLog` APIs as a fallback; quests not yet present in QuestieDB (or without Blizzard quest-line data) are shown honestly as **Unknown** rather than **Standalone**.
3. Enable **ChainSense** at character select or type `/reload`.

## Slash Commands
- `/cs status` — Show active data source (`QuestieDB`, `Questie`, or `Blizzard`) and current toggles
- `/cs tooltip` — Toggle enemy tooltip chain info
- `/cs target` — Toggle target frame pill badge
- `/cs log` — Toggle quest log row tags & detail banner
- `/cs pickup` — Toggle quest pickup banner
- `/cs prep` — Toggle World Map Zone Prep & Zone Quest XP pill
- `/cs standalone` — Toggle showing `Standalone` / `Unknown` labels on tooltips & banners
- `/cs reset` — Reset target badge and chain inspector positions
