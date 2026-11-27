-- Guild primary skills for discworld-vitals.
--
-- A primary is a skill your guild teaches you up to level 300, at the guild
-- advance price (cost.guild_advance_cost) — cheaper than any other way to
-- buy a level. Which fifteen skills those are depends on the guild and, for
-- most guilds, the specialisation, both of which arrive in GMCP char.info as
-- `guild` and `guildspec`.
--
-- Source: the Discworld MUD wiki (dwmud.fyi/wiki/Guilds and each guild's
-- page, read 2026-11-27). Every specialisation's list was checked to hold
-- exactly fifteen skills (fourteen for priests, who have all of faith), and
-- every skill name appears in skill_data.STAT_CODES.
--
-- Matching the GMCP strings: only guild "wizards" / guildspec "red" has been
-- seen on the wire so far, so names are matched loosely — lowercased,
-- letters only, "guild" dropped — against each entry's aliases, exactly
-- first and then as a substring (longest alias first), so "hedge red",
-- "Mrs. Widgery's Lodgers" and "Palace Guards" all land.
--
-- Pure Lua; unit-tested under tests/guild_primaries_test.lua.

local M = {}

M.GUILDS = {
  assassins = {
    label = "Assassins' Guild",
    aliases = { "assassin", "assassins" },
    -- Seven primaries shared by every specialisation; each adds eight more.
    skills = {
      "covert.hiding.person",
      "covert.items.weapons",
      "covert.lockpick.doors",
      "covert.points",
      "covert.stealth.inside",
      "covert.stealth.outside",
      "fighting.defence.dodging",
    },
    specs = {
      ["conlegium sicariorum"] = {
        label = "Conlegium Sicariorum",
        aliases = { "conlegiumsicariorum", "conlegium", "sicariorum", "ankhmorpork" },
        skills = {
          "covert.items.poisons",
          "covert.items.traps",
          "covert.lockpick.traps",
          "fighting.melee.dagger",
          "fighting.range.thrown",
          "fighting.range.fired",
          "adventuring.movement.climbing.rock",
          "adventuring.movement.climbing.rope",
        },
      },
      ["hashishim"] = {
        label = "Hashishim",
        aliases = { "hashishim" },
        skills = {
          "covert.casing.person",
          "covert.hiding.object",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.range.thrown",
          "adventuring.movement.climbing.rock",
          "adventuring.movement.climbing.rope",
          "adventuring.movement.riding.camel",
        },
      },
      ["mano rossa"] = {
        label = "Mano Rossa",
        aliases = { "manorossa" },
        skills = {
          "covert.casing.person",
          "covert.items.traps",
          "covert.lockpick.traps",
          "fighting.melee.dagger",
          "fighting.range.thrown",
          "fighting.unarmed.grappling",
          "adventuring.movement.climbing.rock",
          "adventuring.movement.climbing.tree",
        },
      },
      ["ninja"] = {
        label = "Ninja",
        aliases = { "ninja" },
        skills = {
          "covert.items.poisons",
          "covert.lockpick.traps",
          "covert.manipulation.sleight-of-hand",
          "fighting.melee.sword",
          "fighting.range.fired",
          "fighting.unarmed.striking",
          "people.culture.agatean",
          "adventuring.movement.climbing.rope",
        },
      },
    },
  },
  fools = {
    label = "Fools' Guild",
    aliases = { "fool", "fools" },
    -- Thirteen fixed primaries; the other two are the player's choice from
    -- FOOLS_CHOICES (the in-game "specialisation" command), which GMCP isn't
    -- known to report — add them with /primaries add.
    skills = {
      "adventuring.movement.riding.horse",
      "adventuring.movement.riding.camel",
      "adventuring.movement.climbing.rope",
      "adventuring.acrobatics.tumbling",
      "adventuring.acrobatics.vaulting",
      "adventuring.acrobatics.balancing",
      "covert.hiding.object",
      "covert.manipulation.sleight-of-hand",
      "crafts.arts.theatre",
      "crafts.points",
      "fighting.range.thrown",
      "fighting.defence.dodging",
      "people.culture.ankh-morporkian",
    },
  },
  priests = {
    label = "Priests' Guild",
    aliases = { "priest", "priests" },
    -- Fourteen, shared by every god: priests have every faith skill as a
    -- primary, so there's no fifteenth. guildspec (the god) doesn't matter.
    skills = {
      "faith.rituals.offensive.area",
      "faith.rituals.offensive.target",
      "faith.rituals.defensive.area",
      "faith.rituals.defensive.self",
      "faith.rituals.defensive.target",
      "faith.rituals.curing.self",
      "faith.rituals.curing.target",
      "faith.rituals.misc.area",
      "faith.rituals.misc.self",
      "faith.rituals.misc.target",
      "faith.rituals.special",
      "faith.items.rod",
      "faith.items.scroll",
      "faith.points",
    },
    any_spec = true,
  },
  thieves = {
    label = "Thieves' Guild",
    aliases = { "thief", "thieves" },
    specs = {
      ["mugger"] = {
        label = "Mugger",
        aliases = { "mugger" },
        skills = {
          "covert.stealth.inside",
          "covert.stealth.outside",
          "covert.hiding.person",
          "covert.hiding.object",
          "covert.lockpick.doors",
          "covert.manipulation.palming",
          "covert.manipulation.stealing",
          "covert.casing.person",
          "covert.casing.place",
          "covert.points",
          "fighting.melee.sword",
          "fighting.melee.mace",
          "fighting.range.thrown",
          "people.trading.valueing.gems",
          "people.trading.valueing.jewellery",
        },
      },
      ["cutpurse"] = {
        label = "Cutpurse",
        aliases = { "cutpurse" },
        skills = {
          "covert.stealth.inside",
          "covert.stealth.outside",
          "covert.hiding.person",
          "covert.hiding.object",
          "covert.lockpick.doors",
          "covert.manipulation.palming",
          "covert.manipulation.passing",
          "covert.manipulation.sleight-of-hand",
          "covert.manipulation.stealing",
          "covert.casing.person",
          "covert.points",
          "fighting.melee.dagger",
          "fighting.range.thrown",
          "people.trading.valueing.gems",
          "people.trading.valueing.jewellery",
        },
      },
      ["prowler"] = {
        label = "Prowler",
        aliases = { "prowler" },
        skills = {
          "covert.stealth.inside",
          "covert.stealth.outside",
          "covert.hiding.person",
          "covert.hiding.object",
          "covert.lockpick.doors",
          "covert.lockpick.traps",
          "covert.manipulation.palming",
          "covert.manipulation.passing",
          "covert.manipulation.stealing",
          "covert.casing.person",
          "covert.casing.place",
          "covert.points",
          "fighting.range.thrown",
          "people.trading.valueing.gems",
          "people.trading.valueing.jewellery",
        },
      },
      ["safecracker"] = {
        label = "Safecracker",
        aliases = { "safecracker" },
        skills = {
          "covert.stealth.inside",
          "covert.stealth.outside",
          "covert.hiding.person",
          "covert.hiding.object",
          "covert.lockpick.doors",
          "covert.lockpick.safes",
          "covert.lockpick.traps",
          "covert.manipulation.passing",
          "covert.manipulation.sleight-of-hand",
          "covert.casing.place",
          "covert.items.traps",
          "covert.points",
          "fighting.range.thrown",
          "people.trading.valueing.gems",
          "people.trading.valueing.jewellery",
        },
      },
      ["smuggler"] = {
        label = "Smuggler",
        aliases = { "smuggler" },
        skills = {
          "covert.stealth.inside",
          "covert.stealth.outside",
          "covert.hiding.person",
          "covert.hiding.object",
          "covert.manipulation.palming",
          "covert.manipulation.passing",
          "covert.points",
          "fighting.melee.sword",
          "fighting.range.thrown",
          "people.trading.valueing.gems",
          "people.trading.valueing.jewellery",
          "people.trading.valueing.weapons",
          "people.trading.valueing.armour",
          "adventuring.evaluating.armour",
          "adventuring.evaluating.weapons",
        },
      },
    },
  },
  warriors = {
    label = "Warriors' Guild",
    aliases = { "warrior", "warriors" },
    specs = {
      ["palace guards"] = {
        label = "Palace Guards",
        aliases = { "palaceguard" },
        skills = {
          "crafts.smithing.black.weapons",
          "crafts.medicine.firstaid",
          "fighting.melee.sword",
          "fighting.melee.heavy-sword",
          "fighting.melee.mace",
          "fighting.melee.flail",
          "fighting.range.thrown",
          "fighting.unarmed.striking",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.evaluating.weapons",
          "adventuring.evaluating.armour",
        },
      },
      ["weapon masters"] = {
        label = "Weapon Masters",
        aliases = { "weaponmaster" },
        skills = {
          "crafts.smithing.black.weapons",
          "crafts.medicine.firstaid",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.melee.mace",
          "fighting.melee.flail",
          "fighting.range.thrown",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.defence.dodging",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.evaluating.weapons",
          "adventuring.evaluating.armour",
        },
      },
      ["djelian guards"] = {
        label = "Djelian Guards",
        aliases = { "djelianguard", "djelian" },
        skills = {
          "crafts.smithing.black.weapons",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.melee.mace",
          "fighting.melee.polearm",
          "fighting.range.fired",
          "fighting.unarmed.grappling",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.evaluating.weapons",
          "adventuring.evaluating.armour",
          "adventuring.direction",
        },
      },
      ["foreign legion"] = {
        label = "Foreign Legion",
        aliases = { "foreignlegion", "legion" },
        skills = {
          "crafts.medicine.firstaid",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.melee.mace",
          "fighting.melee.polearm",
          "fighting.range.fired",
          "fighting.unarmed.striking",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.movement.riding.camel",
          "adventuring.evaluating.weapons",
          "adventuring.direction",
        },
      },
      ["barbarians"] = {
        label = "Barbarians",
        aliases = { "barbarian" },
        skills = {
          "crafts.materials.leatherwork",
          "crafts.medicine.firstaid",
          "fighting.melee.heavy-sword",
          "fighting.melee.axe",
          "fighting.melee.mace",
          "fighting.melee.flail",
          "fighting.range.thrown",
          "fighting.unarmed.striking",
          "fighting.unarmed.grappling",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.defence.dodging",
          "fighting.special.weapon",
          "fighting.points",
          "adventuring.movement.riding.horse",
        },
      },
      ["hunters"] = {
        label = "Hunters",
        aliases = { "hunter" },
        skills = {
          "crafts.hunting.tracking",
          "crafts.hunting.trapping",
          "crafts.materials.leatherwork",
          "crafts.medicine.firstaid",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.melee.axe",
          "fighting.melee.mace",
          "fighting.range.fired",
          "fighting.defence.parrying",
          "fighting.defence.dodging",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.movement.climbing.tree",
        },
      },
      ["highlanders"] = {
        label = "Highlanders",
        aliases = { "highlander" },
        skills = {
          "crafts.smithing.black.weapons",
          "crafts.hunting.tracking",
          "crafts.medicine.firstaid",
          "fighting.melee.sword",
          "fighting.melee.axe",
          "fighting.melee.mace",
          "fighting.melee.polearm",
          "fighting.range.fired",
          "fighting.unarmed.striking",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.movement.riding.horse",
        },
      },
      ["imperial guards"] = {
        label = "Imperial Guards",
        aliases = { "imperialguard", "imperial" },
        skills = {
          "crafts.smithing.black.weapons",
          "fighting.melee.sword",
          "fighting.melee.mace",
          "fighting.melee.flail",
          "fighting.melee.polearm",
          "fighting.range.fired",
          "fighting.unarmed.grappling",
          "fighting.defence.parrying",
          "fighting.defence.blocking",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.movement.climbing.rock",
          "adventuring.evaluating.weapons",
          "adventuring.evaluating.armour",
        },
      },
      ["samurai"] = {
        label = "Samurai",
        aliases = { "samurai" },
        skills = {
          "crafts.smithing.black.weapons",
          "crafts.arts.calligraphy",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.melee.heavy-sword",
          "fighting.melee.polearm",
          "fighting.range.fired",
          "fighting.unarmed.striking",
          "fighting.defence.parrying",
          "fighting.defence.dodging",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.movement.riding.horse",
          "adventuring.evaluating.weapons",
        },
      },
      ["musketeers"] = {
        label = "Musketeers",
        aliases = { "musketeer" },
        skills = {
          "crafts.music.instruments.stringed",
          "crafts.music.instruments.vocal",
          "fighting.melee.dagger",
          "fighting.melee.sword",
          "fighting.melee.flail",
          "fighting.melee.polearm",
          "fighting.range.thrown",
          "fighting.unarmed.grappling",
          "fighting.defence.parrying",
          "fighting.defence.dodging",
          "fighting.special.weapon",
          "fighting.special.tactics",
          "fighting.points",
          "adventuring.movement.riding.horse",
          "adventuring.acrobatics.tumbling",
        },
      },
    },
  },
  witches = {
    label = "Witches' Guild",
    aliases = { "witch", "witches" },
    skills = {
      "magic.spells.offensive",
      "magic.spells.defensive",
      "magic.spells.misc",
      "magic.spells.special",
      "magic.methods.mental.channeling",
      "magic.methods.mental.charming",
      "magic.methods.mental.cursing",
      "magic.methods.physical.brewing",
      "magic.methods.physical.chanting",
      "magic.methods.physical.dancing",
      "magic.items.held.broom",
      "magic.items.worn.amulet",
      "magic.items.worn.ring",
      "magic.items.talisman",
      "magic.points",
    },
    any_spec = true,
  },
  wizards = {
    label = "Wizards' Guild",
    aliases = { "wizard", "wizards" },
    -- Hedge orders clone their Unseen University colour, and the three
    -- Klatchian orders share the Lodgers' (Red) set, so eight sets cover
    -- all nineteen orders. A wizard below guild level 40 hasn't joined an
    -- order yet; with no recognised guildspec only the primaries every
    -- order shares are assumed (see M.lookup).
    specs = {
      ["white"] = {
        label = "Sages of the Unbroken Circle (White)",
        aliases = { "white", "unbrokencircle", "circle" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.elemental.air",
          "magic.methods.elemental.earth",
          "magic.methods.elemental.fire",
          "magic.methods.elemental.water",
          "magic.methods.mental.channeling",
          "magic.methods.mental.convoking",
          "magic.methods.physical.binding",
          "magic.methods.physical.evoking",
          "magic.methods.spiritual.summoning",
          "magic.items.held.staff",
          "magic.points",
        },
      },
      ["blue"] = {
        label = "Hoodwinkers (Blue)",
        aliases = { "blue", "hoodwinkers", "hoodwinker" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.elemental.air",
          "magic.methods.mental.animating",
          "magic.methods.mental.channeling",
          "magic.methods.mental.charming",
          "magic.methods.mental.convoking",
          "magic.methods.physical.binding",
          "magic.methods.physical.evoking",
          "magic.methods.spiritual.conjuring",
          "magic.methods.spiritual.summoning",
          "magic.items.held.staff",
          "magic.points",
        },
      },
      ["red"] = {
        label = "Mrs. Widgery's Lodgers (Red)",
        aliases = { "red", "lodgers", "lodger", "widgery", "dynasticcrescent", "djinndiviners", "scintillatingscarab", "klatchian" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.mental.animating",
          "magic.methods.mental.channeling",
          "magic.methods.mental.convoking",
          "magic.methods.physical.binding",
          "magic.methods.physical.dancing",
          "magic.methods.physical.enchanting",
          "magic.methods.physical.evoking",
          "magic.methods.spiritual.summoning",
          "magic.items.held.staff",
          "magic.items.scroll",
          "magic.points",
        },
      },
      ["brown"] = {
        label = "Brothers of the Silver Star (Brown)",
        aliases = { "brown", "silverstar" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.physical.binding",
          "magic.methods.physical.enchanting",
          "magic.items.held.wand",
          "magic.items.held.rod",
          "magic.items.held.staff",
          "magic.items.worn.ring",
          "magic.points",
          "crafts.smithing.gold",
          "crafts.carpentry.turning",
          "crafts.carpentry.whittling",
          "crafts.points",
        },
      },
      ["green"] = {
        label = "Venerable Council of Seers (Green)",
        aliases = { "green", "seers", "seer" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.mental.animating",
          "magic.methods.mental.channeling",
          "magic.methods.mental.convoking",
          "magic.methods.physical.binding",
          "magic.methods.physical.enchanting",
          "magic.methods.physical.evoking",
          "magic.methods.physical.scrying",
          "magic.methods.spiritual.divining",
          "magic.items.held.staff",
          "magic.items.scroll",
          "magic.points",
        },
      },
      ["black"] = {
        label = "Sages of the Unknown Shadow (Black)",
        aliases = { "black", "unknownshadow", "shadow" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.elemental.fire",
          "magic.methods.mental.charming",
          "magic.methods.mental.cursing",
          "magic.methods.physical.binding",
          "magic.methods.physical.chanting",
          "magic.methods.physical.dancing",
          "magic.methods.spiritual.abjuring",
          "magic.methods.spiritual.banishing",
          "magic.methods.spiritual.summoning",
          "magic.items.held.staff",
          "magic.points",
        },
      },
      ["grey"] = {
        label = "Order of Midnight (Grey)",
        aliases = { "grey", "gray", "midnight" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.mental.animating",
          "magic.methods.mental.charming",
          "magic.methods.mental.convoking",
          "magic.methods.physical.binding",
          "magic.methods.physical.enchanting",
          "magic.methods.physical.healing",
          "magic.methods.spiritual.abjuring",
          "magic.methods.spiritual.summoning",
          "magic.items.held.staff",
          "magic.items.scroll",
          "magic.points",
        },
      },
      ["octarine"] = {
        label = "The Last Order (Octarine)",
        aliases = { "octarine", "lastorder" },
        skills = {
          "magic.spells.offensive",
          "magic.spells.defensive",
          "magic.spells.misc",
          "magic.spells.special",
          "magic.methods.elemental.fire",
          "magic.methods.mental.animating",
          "magic.methods.mental.channeling",
          "magic.methods.mental.convoking",
          "magic.methods.physical.binding",
          "magic.methods.physical.evoking",
          "magic.methods.physical.scrying",
          "magic.methods.spiritual.summoning",
          "magic.items.held.staff",
          "magic.items.scroll",
          "magic.points",
        },
      },
    },
  },
  adventurers = {
    label = "Adventurers",
    aliases = { "adventurer", "adventurers" },
    -- Not a real guild (no guild house, so nothing is ever guild-taught),
    -- but these fifteen set an adventurer's guild level.
    skills = {
      "fighting.melee.dagger",
      "fighting.melee.sword",
      "fighting.melee.heavy-sword",
      "fighting.melee.mace",
      "fighting.range.thrown",
      "fighting.range.fired",
      "fighting.unarmed.striking",
      "fighting.defence.parrying",
      "fighting.defence.dodging",
      "fighting.special.weapon",
      "fighting.special.unarmed",
      "fighting.special.tactics",
      "adventuring.evaluating.weapons",
      "adventuring.evaluating.armour",
      "adventuring.points",
    },
    any_spec = true,
  },
}

M.FOOLS_CHOICES = {
  "crafts.arts.drawing",
  "crafts.arts.painting",
  "crafts.arts.sculpture",
  "crafts.music.instruments.keyboard",
  "crafts.music.instruments.percussion",
  "crafts.music.instruments.stringed",
  "crafts.music.instruments.vocal",
  "crafts.music.instruments.wind",
  "people.culture.agatean",
  "people.culture.genuan",
  "people.culture.klatchian",
  "people.culture.lancrastian",
}

-- ---------------------------------------------------------------------
-- Matching
-- ---------------------------------------------------------------------

-- Lowercase letters only, with "guild" removed: "Thieves' Guild" → "thieves".
function M.normalise(s)
  if type(s) ~= "string" then return "" end
  return (s:lower():gsub("guild", ""):gsub("[^a-z]", ""))
end

-- The entry in `entries` (key → { aliases = {...} }) that `name` names, or
-- nil. Exact alias first; failing that, the longest alias the name contains.
local function match(entries, name)
  local n = M.normalise(name)
  if n == "" then return nil end
  for key, e in pairs(entries) do
    for _, a in ipairs(e.aliases) do
      if a == n then return key, e end
    end
  end
  local best_key, best, best_len = nil, nil, 0
  for key, e in pairs(entries) do
    for _, a in ipairs(e.aliases) do
      if #a > best_len and n:find(a, 1, true) then
        best_key, best, best_len = key, e, #a
      end
    end
  end
  return best_key, best
end

local function add_all(set, list)
  for _, s in ipairs(list or {}) do set[s] = true end
end

-- Skills every specialisation of `g` has as a primary.
local function shared_by_all_specs(g)
  local count, n = {}, 0
  for _, sp in pairs(g.specs) do
    n = n + 1
    for _, s in ipairs(sp.skills) do count[s] = (count[s] or 0) + 1 end
  end
  local out = {}
  for s, c in pairs(count) do
    if c == n then out[#out + 1] = s end
  end
  return out
end

-- Sorted list of a set's members.
function M.sorted(set)
  local out = {}
  for s in pairs(set or {}) do out[#out + 1] = s end
  table.sort(out)
  return out
end

-- ---------------------------------------------------------------------
-- lookup(guild, guildspec) — the primaries a character in that guild and
-- specialisation has. Returns nil and "unknown_guild" when the guild isn't
-- recognised; otherwise a table:
--
--   guild, guild_label   canonical key + display name
--   spec,  spec_label    the specialisation matched, or nil
--   set                  { [skill path] = true, ... }
--   partial              true when the set is known to be incomplete:
--                          · a guild with specialisations but no recognised
--                            guildspec (not joined yet, or a name we don't
--                            know) gets only what every specialisation shares
--                          · fools, whose two chosen primaries aren't known
--   reason               why it's partial: "no_spec" | "unknown_spec" |
--                        "fools_choice"
-- ---------------------------------------------------------------------
function M.lookup(guild, guildspec)
  local gkey, g = match(M.GUILDS, guild)
  if not g then return nil, "unknown_guild" end
  local out = { guild = gkey, guild_label = g.label, set = {}, partial = false }
  add_all(out.set, g.skills)
  if g.specs then
    local skey, sp = match(g.specs, guildspec)
    if sp then
      out.spec, out.spec_label = skey, sp.label
      add_all(out.set, sp.skills)
    else
      add_all(out.set, shared_by_all_specs(g))
      out.partial = true
      out.reason = (M.normalise(guildspec) == "") and "no_spec" or "unknown_spec"
    end
  elseif gkey == "fools" then
    out.partial, out.reason = true, "fools_choice"
  end
  return out
end

-- ---------------------------------------------------------------------
-- apply_overrides(set, overrides) — a character's own corrections on top of
-- the guild's set: overrides = { add = { [path] = true }, rm = { [path] =
-- true } }. Either argument may be nil. Returns a new set (never mutates).
-- ---------------------------------------------------------------------
function M.apply_overrides(set, overrides)
  local out = {}
  for s in pairs(set or {}) do out[s] = true end
  if type(overrides) == "table" then
    for s in pairs(overrides.add or {}) do out[s] = true end
    for s in pairs(overrides.rm or {}) do out[s] = nil end
  end
  return out
end

function M.is_primary(set, path)
  return type(set) == "table" and set[path] == true
end

return M
