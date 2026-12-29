# Changelog

## v1.0.0
- Initial release for **World of Warcraft: Forever** (`Interface 16001`).
- **Enemy Tooltips**: Shows chain status, step progress (`X/Y`), follow-up indicator, and next quest name; hold **Shift** while hovering to expand the entire chain.
- **Target Badge**: Compact, combat-safe pill above the Target frame for quest enemies; hover for full chains, click to open the Chain Inspector, **Shift+Drag** to reposition.
- **Quest Log & Pickup**: Compact right-aligned chain tags (`D 1/4>`, `R 2/6>`, `2/5>`, `D 4/4`), hover row tooltips with full chain steps, and clickable `DIALOG`-strata banners on Quest Pickup and Quest Log detail panels.
- **Chain Inspector**: Click any banner or the Target Badge to inspect every step in the chain with level span, red level-gate warnings, zone transitions, objective text, start/turn-in NPCs, XP, and named faction reputation.
- **World Map Zone Prep**: Picking any zone on the World Map shows a compact `Prep (N)` button listing buyable Vendor & Auction House items required for uncompleted leveling quests in that zone (with live bag/bank counts, hover item + quest tooltips, `[All]`/`[Vendor]`/`[AH]` filters, and **Shift+Click** to link items straight into chat or AH search).
- Powered by **QuestieDB** with async chunked reverse-prerequisite indexing and built-in WoW API fallback.
