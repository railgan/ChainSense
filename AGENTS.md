---
description: Pre-release guardrails for ChainSense (WoW: Forever)
---

# ChainSense Release Guardrails

## Always Target the Latest WoW: Forever Game Version
- Before tagging, packaging, or deploying any release (GitHub Releases, CurseForge, or Google Drive zip), **always verify the current live World of Warcraft: Forever client version** (e.g., via web search, CurseForge game versions, or QuestieDB's latest Forever TOC) and ensure `## Interface:` matches the latest patch.
- **Current known baseline**: WoW: Forever **`1.60.2`** (`## Interface: 16002`).
- Update `## Interface:` in **both** `ChainSense.toc` and `ChainSense_Camelot.toc` (and keep `README.md` / `CHANGELOG.md` version references in sync) before creating a `v*` release tag so CurseForge labels the build for the current live patch instead of an outdated one.
