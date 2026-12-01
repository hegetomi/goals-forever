# Goals Forever

A per-character goal tracker addon for **World of Warcraft: Forever**.

Set goals for each character (level, profession skill, bags, trained spells and recipes, gold) and see:

- progress per character and overall, weighted by effort
- total XP still needed and how much of it rested XP can cover
- total gold needed for class and profession training, against the gold you have
- which character to level next, so rested XP isn't wasted

## Status

Pre-alpha. The current build is an **API probe**: it records what the Forever client exposes (trainer, profession, spellbook, bag and rested-XP functions), so the real tracker is built on verified API calls.

## Install

Copy the `GoalsForever` folder into `Interface/AddOns` of your WoW: Forever installation, so the path ends in `Interface/AddOns/GoalsForever/GoalsForever.toc`.

## Commands

| Command | What it does |
|---|---|
| `/gf` | Help |
| `/gf chars` | List known characters with level, rested % and gold |
| `/gf snap` | Save this character's state now |
| `/gf probe` | Record what the game API exposes |
| `/gf trainers` | List recorded trainer dumps (recorded automatically when you open a trainer) |
| `/gf resetprobe` | Clear probe data (keeps characters) |

Saved data lives in `WTF/Account/<ACCOUNT>/SavedVariables/GoalsForever.lua` and is written on logout or `/reload`.
