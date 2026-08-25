# dev/

Not shipped. `build.ps1` excludes this directory, and it must stay excluded:
`selftest.lua` destroys and creates entities to make its results deterministic,
which must never run in someone's save.

## Running the tests

```powershell
.\dev\run-selftest.ps1                    # base + Space Age
.\dev\run-selftest.ps1 -WithAlienBiomes   # + Alien Biomes from the real mods dir
.\dev\run-selftest.ps1 -KeepTemp          # keep the temp folder for inspection
```

`run-selftest.ps1` stages the repository into a temp folder with the selftest
wired into `control.lua` (the repo itself is never modified), zips it, and has
Factorio create a throwaway map there — which runs `on_init` and with it the
suite. Results print as `[GT-SELFTEST]` lines ending in
`=== done: N passed, 0 failed ===`; any failure raises, so the run exits loudly.

To wire it by hand instead, add to the **end** of `control.lua`:

```lua
-- TEMPORARY selftest wiring (test build only, never committed)
local selftest = require("dev.selftest")
script.on_init(function()
  init_storage()
  refresh_shortcuts()
  selftest.run()
end)
```

(The second `script.on_init` call *replaces* the first, which is why it repeats
the normal init before running the tests; `init_storage` and `refresh_shortcuts`
are file-scope locals, so the lines must sit at the end of the file.) Then build
a zip that *includes* `dev/` and run:

```
factorio.exe --create <tmp>\t.zip --mod-directory <tmp>\mods
```

## Running while Factorio is open

Factorio takes an instance lock in its write-data directory, so a second copy
normally refuses to start with *"Couldn't create lock file"*. There is no
`--write-data` flag, but `-c` accepts a config file and the path lives in there,
so pointing a throwaway config at a throwaway directory moves the lock with it:

```ini
[path]
read-data=__PATH__system-read-data__
write-data=C:/some/scratch/dir

[general]
locale=auto
```

That also keeps test runs out of the real `script-output`, saves and `mods`
folder. `run-selftest.ps1` does exactly this. One more trap it handles:
`factorio.exe` is a GUI-subsystem binary, so plain `&` in PowerShell returns
immediately — it must be `Start-Process -Wait` with output redirected.

## What is and is not covered

Covered, against the real engine rather than our own tables:

- every covered tree/plant has both clone prototypes, with matching type and
  max health, and the clones can never autoplace;
- a freshly generated map contains only base-look trees;
- `apply()` swaps every covered prototype base -> ghost -> hidden -> base, and
  is a no-op when already in the right look;
- swap state carry: graphics variation, health, tree colour/stage/gray indices,
  plant `tick_grown`, and deconstruction orders all survive the full cycle;
- view-bubble semantics: the strongest covering view wins per tree, ring and
  outside zones stay correct, refreshes are idempotent, and an empty view list
  restores every tree (`bubbles.desired` / `bubbles.refresh_area`, driven with
  synthetic bubble lists - no LuaPlayer needed).

Two engine facts the suite originally *discovered* (the probe that found them
lives in git history, commit the design pivoted in):

- a tree entity stores `graphics_variation` in 4 bits — writes above 16 wrap
  modulo 16, on every tree prototype, whatever its declared variation count;
- `variation_weights` steers only map generation, and `pictures`-trees have no
  weights at all.

Not covered: **anything that draws**. `--create` produces a map with no player,
so nothing is rendered headlessly. Whether the translucent clones actually look
translucent (the tree-shader-vs-overlay reasoning in the top-level README), how
35% opacity feels, whether shadows should stay — only the game with eyes on it
answers that. Also headless-untestable: the player plumbing around the bubbles -
`--create` maps have no players, so view tracking (`player.zoom`,
`display_resolution`, remote view following, the 10-tick poller, join/leave
restore) only gets exercised in game. The bubble maths itself is covered.
