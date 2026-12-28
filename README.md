# WoW Forever Co-Pilot (`CoPilotExport` v2.0.0)

A live **WoW Forever addon + Gemini CLI Co-Pilot** that works across **multiple characters and all 9 classic classes** (Warrior, Paladin, Hunter, Rogue, Priest, Shaman, Mage, Warlock, Druid).

---

## What It Does

1. **Exports live character state** on login, gear/bag/quest/talent/bank changes, logout, and `/export`:
   - Level, stats, gold, zone, professions, talents (`talents.allNodes` live tooltips!), spellbook, action bars, macros, keybinds
   - Equipped gear, bag items, bank items (auto-updated whenever you open the bank)
   - Active quest log + the last 10 quest reward screens **per character**
   - Live Auction House upgrade scans (`/ahscan`) **per character**
2. **Reads straight into Gemini CLI** when you type `sync` — no copy/pasting.
3. **Writes advice back in-game** (`CoPilotAdvice.lua`) so after `/reload`:
   - `/cp` opens a movable advice window with **Route**, **Gear**, **Wishlist**, and **Mats** tabs
   - **Live tooltips** show real-time role score deltas for **every class** on bags, quests, loot, and links
   - **Wishlist drops** flash an alert in chat when looted
   - **One-click gear swaps** (`Equip & Save`, `/gear <role>`, `/gear toggle`, `/gear macros`)
   - **TomTom waypoints** (`Way` button or `/cp way`) if TomTom is installed

---

## 2-Minute Setup

1. **Unzip** `WoW-Forever-CoPilot.zip` anywhere (e.g. `Downloads\WoW-Forever-CoPilot`).
2. **Run the installer** in PowerShell:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install-CoPilot.ps1
   ```
   It auto-detects your WoW Forever `_forever_` folder & account name, installs `CoPilotExport`, and creates your `GEMINI.md` workspace (default: `~\wow-copilot`).
   *(Re-running the installer to update preserves your existing `CoPilotAdvice.lua` unless you pass `-ResetAdvice`.)*
3. **In WoW Forever**: Enable **CoPilotExport** on the Character Select screen, log in, and run **`/reload`** once (this writes your SavedVariables file to disk).
4. **In Gemini CLI**: Open a terminal in your workspace folder (`~\wow-copilot`), run `gemini`, and type:
   ```
   sync
   ```
5. **Back in WoW**: Type **`/reload`**, then **`/cp`**.

---

## Multi-Character Usage

Everything is isolated per character (`CoPilotAdvice.characters[name]`, `_ahScans[name]`, `_lastQuestRewardsByChar[name]`, `_gearSets[name]`, and dismissed route steps):

- **`sync`** — syncs whichever character you last played (`_lastActivePlayer`)
- **`sync <CharName>`** — syncs a specific alt without touching other characters' advice
- **`sync all`** — gives a quick roster overview of every exported character
- **`review ah`** — analyzes your last `/ahscan` for upgrades vs your gold reserve *(skipped on normal `sync` unless you ask)*

---

## In-Game Commands

| Command | What It Does |
| :--- | :--- |
| `/cp` *(or `/copilot`, `/advice`)* | Opens/closes the advice panel (`route`, `gear`, `wishlist`, `mats` tabs) |
| `/cp way` | Sets a TomTom waypoint for your next unfinished route step |
| `/cp chat` | Prints your current summary & active steps to chat |
| `/cp drift` | Checks if equipped gear differs from your active saved loadout |
| `/gear save <name>` | Saves your currently equipped gear to a named loadout (e.g. `/gear save tank`) |
| `/gear <name>` | Equips a saved loadout (out of combat) |
| `/gear toggle` | Cycles through your saved loadouts |
| `/gear list` | Lists saved loadouts for this character |
| `/gear macros` | Creates/updates class-appropriate `CP_<Role>` macros |
| `/gear apply` | Re-applies `recommendedSets` from `CoPilotAdvice.lua` |
| `/ahscan [role]` | Scans the open Auction House (Green+, Lv-8 to Lv+1) for your class & roles |
| `/ahscan page` | Quickly scans only the current AH results page |
| `/ahscan report [role]` | Re-prints your last AH scan results |
| `/export` | Forces a snapshot & opens a copyable text backup window |

### Default Roles Scored Automatically by Class

| Class | Roles |
| :--- | :--- |
| **Druid** | `resto`, `tank`, `feral` *(includes WoW Forever Polearms!)* |
| **Warrior** | `tank`, `dps` |
| **Paladin** | `holy`, `tank`, `ret` |
| **Shaman** | `resto`, `enh`, `ele` |
| **Priest** | `heal`, `shadow` |
| **Hunter** | `dps` *(Hunter)* |
| **Rogue** | `dps` *(Rogue)* |
| **Mage** | `caster` |
| **Warlock** | `caster` |

---

## Optional Companion Addons

- **TomTom** — turns route `Way` buttons and `/cp way` into live crazy-arrow waypoints.
- **ForeverDungeonJournal** — Gemini CLI will read its `Data\Dungeons.lua` automatically for WoW Forever dungeon loot & quests.

---

## Troubleshooting

- **No data when I say `sync`**: WoW only flushes SavedVariables to disk on `/reload` or logout. Run `/reload` first.
- **AH scan says "Open the Auction House window first"**: Keep the AH window open while `/ahscan` runs (it stops automatically when done or after 10 pages).
- **2H Staff vs Off-Hand false positives**: Already fixed in v2.0.0 — Off-Hands/Shields compare against your combined 2H weapon score when your Off-Hand slot is empty.
- **Upgrading later**: Re-run `Install-CoPilot.ps1`; your `CoPilotAdvice.lua` and SavedVariables stay intact.
