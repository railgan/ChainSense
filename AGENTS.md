---
description: Pre-release guardrails for ChainSense (WoW: Forever)
---

# ChainSense Release Guardrails

## Always Target the Latest WoW: Forever Game Version
- Before tagging, packaging, or deploying any release (GitHub Releases, CurseForge, or Google Drive zip), **always verify the current live World of Warcraft: Forever client version** (e.g., via web search, CurseForge game versions, or QuestieDB's latest Forever TOC) and ensure `## Interface:` matches the latest patch.
- **Current known baseline**: WoW: Forever live **`1.60.1`** (`16001`) + PTR **`1.60.2`** (`16002`) -> use comma-separated `## Interface: 16001, 16002` whenever a PTR patch is active alongside live so live clients never show an "Incompatible" warning while CurseForge still tags the newest version.
- Update `## Interface:` in **both** `ChainSense.toc` and `ChainSense_Camelot.toc` (and keep `README.md` / `CHANGELOG.md` version references in sync) before creating a `v*` release tag so CurseForge labels the build for the current live patch instead of an outdated one.
