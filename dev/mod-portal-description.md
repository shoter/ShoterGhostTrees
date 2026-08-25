# Shoter Ghost Trees

**One button. The forest gets out of the way.**

A toolbar button (or `Ctrl+Shift+T`) cycles every tree on the map between three
states:

- **Normal** — exactly as before.
- **Translucent** — trunks and leaves fade to a configurable opacity (35% by
  default), so you can finally see the ore patch, the biter nest, or that one
  power pole behind the forest.
- **Hidden** — trees vanish entirely. Shadows, reflections and all.

## Why this one

- **Every tree, from every mod.** No hand-drawn replacement art, no per-mod
  compatibility lists — the translucent and hidden looks are generated from each
  tree's own sprites at load time. Alien Biomes, planet mods, Space Age plants:
  covered automatically.
- **Nothing is lost.** Trees keep their exact appearance variation, colour,
  health, pollution-death stage, growth progress and deconstruction orders
  through every toggle — verified by an automated test suite against the real
  engine, which also checks that a whole-map round trip loses zero trees.
- **Whole map, instantly where it matters.** The area around you switches the
  moment you click; the rest of the map follows in a background sweep whose speed
  is a setting. New chunks, planted saplings and agricultural-tower plantings
  follow the current state automatically.
- Works in multiplayer (the state is shared) and from scripts:
  `/ghosttrees normal|ghost|hidden` and
  `remote.call("ghosttrees", "set_mode", 0|1|2)`.

## Settings

Opacity, shadows on/off, dead-tree handling, sweep speed, and which states the
button cycles through. Note trees stay selectable and collidable when hidden —
this mod changes what is drawn, not what is there.

## Before uninstalling

Click back to **Normal** (or run `/ghosttrees normal`) and let the sweep finish
first. Ghosted trees are technically stand-in prototypes; removing the mod while
they are active deletes those trees from the save.

## Known limits

- Translucency comes from the tree `overlay` layer, so per-tree leaf colour
  variation is averaged per tree type by default (a "per tree" experimental
  setting exists for Factorio 2.1+).
- Shadows cannot be *faded*, only kept or removed (startup setting).
- Mining/dying visuals: leaf and branch particles keep their normal colours.
