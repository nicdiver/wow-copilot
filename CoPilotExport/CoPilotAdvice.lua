-- CoPilotAdvice: Multi-character advice payload updated by Gemini CLI on each `sync`.
-- WoW never overwrites this file, so every /reload picks up fresh advice live.
--
-- Schema v2:
--   characters = {
--     ["CharName"] = {
--       updatedAt = "YYYY-MM-DD HH:MM",
--       setsVersion = "YYYY-MM-DD HH:MM",
--       summary = "1-2 sentence overview",
--       recommendedSets = { dps = { [slot] = itemID, ... } }, -- optional auto-applied loadouts
--       route = { { id = "r1", priority = "HIGH", title = "...", npc = "...", zone = "...", mapID = 1453, x = 50.0, y = 50.0, note = "..." } },
--       gear = { { id = 12345, name = "...", slot = "Hands", action = "EQUIP", role = "dps", note = "..." } },
--       wishlist = { { id = 12345, name = "...", source = "...", role = "dps", note = "..." } },
--       materials = { { id = 12345, name = "...", action = "CRAFT", profession = "Leatherworking", note = "..." } },
--     },
--   }

CoPilotAdvice = {
    schemaVersion = 2,
    characters = {},
}
