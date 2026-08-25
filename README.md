# Shoter Ghost Trees

A Factorio 2.0 mod. A per-player toolbar button (or `Ctrl+Shift+T`) cycles the trees
**in that player's view** between normal, translucent and hidden — for seeing what is
actually behind the forest without deconstructing it. The effect follows the camera
(map view included) and other players keep their own setting.

The player-facing description, as published on the mod portal, is in
[dev/mod-portal-description.md](dev/mod-portal-description.md).

## Status

**Beta.** The swap mechanics are covered by a headless selftest against the real
engine (vanilla + Space Age, and again with Alien Biomes); how the translucent look
actually *renders* can only be judged in game, and the first in-game look is still
pending.

Most of the code was written by Claude, Anthropic's AI. The design calls and the
in-game testing are mine.

## How it works

Two findings shaped the design; both are measured, not guessed:

1. **A tree entity stores its graphics variation in 4 bits.** Writes of 17+ to
   `LuaEntity.graphics_variation` wrap modulo 16 (measured on 2.0.77 by the
   selftest's probe — every tree prototype, whatever its variation count). So the
   obvious design — append translucent/invisible variation *sets* to each tree
   prototype and flip an entity's variation index — cannot work. Vanilla's largest
   tree has exactly 16 variations; now you know why.
2. **The tree shader treats tint alpha as desaturation, not transparency**
   ([posila](https://forums.factorio.com/viewtopic.php?p=547758#p547758)), so simply
   tinting `trunk`/`leaves` yields a dark opaque tree. The `overlay` layer of a
   TreeVariation is drawn as a *regular* sprite, where a premultiplied tint with
   alpha < 1 really is translucency.

So, in the data stage, every tree/plant prototype gets two **hidden clone
prototypes** with the same variation count: `sgt-ghost-<name>` (translucent —
trunk and leaves art moved into `overlay` with an alpha tint, 1×1 empty sprites in
`trunk`/`leaves`) and `sgt-hidden-<name>` (invisible — empty sprites, no shadow,
no reflection). Clones never autoplace. The control stage swaps tree entities
between the three prototypes, carrying graphics variation, health, colour/stage/gray
indices, plant growth (`tick_grown`) and deconstruction orders. The selftest
verifies all of that survives and that refreshes restore every tree exactly.

**Locality.** Tree looks are entities — shared, deterministic game state — so a
truly per-client effect is impossible in Factorio. The honest approximation: each
player who enables the effect carries a rectangular *view bubble* (camera centre +
on-screen extent from `zoom`/`display_resolution`, capped by a per-player setting)
and a 10-tick poller repaints trees as views move, resize or vanish. Where views
overlap, the strongest look wins (hidden > translucent > normal); a player standing
inside someone else's active view does see that area faded — there is no way around
that, and the README says so rather than pretending otherwise.

Two compatibility rules learned from the user's own modset (SE + Alien Biomes):
clone names must not smuggle the substring "tree" into a name that lacked it
(mods sweep `data.raw.tree` behind `string.find(name, "tree")` guards — Alien
Biomes stamps `collision_mask` that way and Space Exploration then reads it
unguarded), and every clone carries an explicit `collision_mask` so an unguarded
`.collision_mask.layers` read can never hit nil. `dev\check-modset.ps1` replays
the full real mods folder headlessly to catch this class of breakage.

**The one consequence to know about:** while trees are ghosted/hidden they *are*
clone entities. Removing the mod in that state deletes them with the save's next
load. Run `/ghosttrees normal` (or click the button back to normal) before
uninstalling.

## Requirements

- Factorio **2.0** (works with Space Age; plants and agricultural towers are handled)
- No dependencies. Optional-depends on `alien-biomes` and `space-age` only to load
  after them.

## Building

```powershell
.\build.ps1
```

Packs the mod into `dist/ShoterGhostTrees_<version>.zip`, reading the version from
`info.json` and refusing to build if the name there disagrees with the zip it is
about to write. `dev/`, `dist/`, `.claude/`, scripts and docs are left out.

```powershell
.\publish_local.ps1
```

Builds, clears any older copy out of `%APPDATA%\Factorio\mods`, and installs the new
zip. It refuses to run while Factorio is open, because the running game holds its mod
zips: pass `-Force` to override, `-ModsDir` to install somewhere else, or `-WhatIf` to
see what it would do.

## Tests

```powershell
.\dev\run-selftest.ps1                    # base + Space Age
.\dev\run-selftest.ps1 -WithAlienBiomes   # + Alien Biomes from the real mods folder
```

Stages the repo with `dev/selftest.lua` wired in, then has a throwaway headless
Factorio create a map — which runs the suite against the real engine, even while the
game is open (the instance lock is moved with a custom config). See
[dev/README.md](dev/README.md) for what is covered and what can only be judged by
playing.

## Layout

| | |
|---|---|
| `control.lua` | control-stage aggregator; every event is wired up here |
| `scripts/core.lua` | clone-name map and the state-carrying entity swap |
| `ghost-lib.lua` | data-stage builders: translucent + hidden clone art, colours, frame bookkeeping |
| `data.lua` | the shortcut (button) and its hotkey |
| `data-final-fixes.lua` | clones every `tree`/`plant` prototype, emits the `mod-data` name map |
| `settings.lua` | startup looks + runtime behaviour settings |
| `dev/` | selftest, its runner, portal description; excluded from the zip |

## Settings worth knowing

- **Translucent tree opacity** (startup, default 35%).
- **Dead and dry trees** — their single sprite may render through the tree shader on
  some versions (dark instead of translucent); can be set to hidden or unchanged.
- **Trunk when translucent** — "Opaque" is the fallback if a layered overlay ever
  misbehaves.
- **Leaf colour** — "Average" bakes the tree type's average leaf colour (reliable);
  "Per tree" keeps individual colouring but needs the engine to multiply tints
  (2.1+; on 2.0.x leaves come out opaque).
- **Effect range cap** (per player, default 64 tiles) — the bubble matches what is
  on screen, up to this half-extent; raise it if you play far zoomed out.
- **Repair sweep speed** — pacing of `/ghosttrees resweep` and of the automatic
  restore-everything sweep after mod updates.
- `/ghosttrees normal|ghost|hidden` acts on your own view; `resweep` repairs the
  whole map; `remote.call("ghosttrees", "set_mode", player_index, 0|1|2)` for
  scripting. Turn your view off (and let others do the same) before uninstalling.
