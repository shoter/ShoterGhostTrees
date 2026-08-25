-- THROWAWAY. Exercises the clone-swap machinery against a real engine
-- headlessly: clone prototypes exist and never autoplace, apply() swaps
-- entities between the three looks carrying state, and whole-surface sweeps
-- round-trip without losing a tree. Run via `factorio --create`
-- (dev/README.md), read the log, then unwire it.

local core = require("scripts.core")

local selftest = {}

local passed, failed = 0, 0

local function line(fmt, ...)
  log("[GT-SELFTEST] " .. string.format(fmt, ...))
end

local function check(label, condition, detail)
  if condition then
    passed = passed + 1
    line("  PASS  %s", label)
  else
    failed = failed + 1
    line("  FAIL  %s  %s", label, detail or "")
  end
end

-- One quiet counter for checks repeated per prototype; failures are listed.
local function bulk()
  return { ok = 0, bad = 0, details = {} }
end

local function bulk_check(b, condition, detail)
  if condition then
    b.ok = b.ok + 1
  else
    b.bad = b.bad + 1
    if #b.details < 30 then b.details[#b.details + 1] = detail end
  end
end

local function bulk_report(label, b)
  check(string.format("%s (%d checks)", label, b.ok + b.bad), b.bad == 0,
    string.format("%d failed", b.bad))
  for _, d in ipairs(b.details) do line("        | %s", d) end
end

-- Tally every covered tree on generated chunks by its BASE name and by look.
local function census(surface, map)
  local by_base, by_look = {}, { base = 0, ghost = 0, hidden = 0 }
  for chunk in surface.get_chunks() do
    if surface.is_chunk_generated(chunk) then
      for _, e in pairs(surface.find_entities_filtered({ area = chunk.area, type = core.TYPES })) do
        local entry = map[e.name]
        if entry then
          -- border trees appear in several chunk queries; count each once
          local p = e.position
          local cx, cy = math.floor(p.x / 32), math.floor(p.y / 32)
          if cx == chunk.x and cy == chunk.y then
            by_base[entry.base] = (by_base[entry.base] or 0) + 1
            local look = (e.name == entry.base and "base")
              or (e.name == entry.ghost and "ghost") or "hidden"
            by_look[look] = by_look[look] + 1
          end
        end
      end
    end
  end
  return by_base, by_look
end

function selftest.run()
  local surface = game.surfaces[1]
  local map = core.name_map()

  line("=== ghost trees self-test (clone swap) ===")

  -----------------------------------------------------------------------
  -- 1. the mod-data channel: every covered tree has both clones, and the
  --    clones can never appear on their own
  -----------------------------------------------------------------------
  local bases = {}
  for name, entry in pairs(map) do
    if name == entry.base then bases[#bases + 1] = name end
  end
  table.sort(bases)
  check("name map present with at least vanilla coverage", #bases >= 10,
    "bases: " .. #bases)

  local b = bulk()
  for _, name in ipairs(bases) do
    local entry = map[name]
    local proto = prototypes.entity[name]
    bulk_check(b, proto ~= nil, name .. " has no prototype")
    for _, clone_name in ipairs({ entry.ghost, entry.hidden }) do
      local clone = prototypes.entity[clone_name or ""]
      bulk_check(b, clone ~= nil, tostring(clone_name) .. " missing")
      if clone and proto then
        bulk_check(b, clone.type == proto.type, clone_name .. " type differs")
        bulk_check(b, clone.autoplace_specification == nil, clone_name .. " can autoplace")
        bulk_check(b, clone.get_max_health() == proto.get_max_health(), clone_name .. " max_health differs")
      end
    end
  end
  bulk_report("clone prototypes well-formed", b)

  -----------------------------------------------------------------------
  -- 2. a fresh map holds only base-look trees
  -----------------------------------------------------------------------
  surface.request_to_generate_chunks({ x = 0, y = 0 }, 4)
  surface.force_generate_chunk_requests()
  local by_base0, by_look0 = census(surface, map)
  local total0 = 0
  for _, v in pairs(by_base0) do total0 = total0 + v end
  line("map census: %d covered trees (%d base / %d ghost / %d hidden)",
    total0, by_look0.base, by_look0.ghost, by_look0.hidden)
  check("map generation produces only the base look", total0 > 0
    and by_look0.ghost == 0 and by_look0.hidden == 0,
    string.format("%d ghost, %d hidden", by_look0.ghost, by_look0.hidden))

  -----------------------------------------------------------------------
  -- 3. per-prototype swap round trip with state carried
  -----------------------------------------------------------------------
  local SPOT = { x = 500, y = 500 }
  surface.request_to_generate_chunks(SPOT, 2)
  surface.force_generate_chunk_requests()
  for _, e in pairs(surface.find_entities_filtered({
    area = { { SPOT.x - 20, SPOT.y - 20 }, { SPOT.x + 20, SPOT.y + 20 } }, type = core.TYPES,
  })) do
    e.destroy()
  end

  local force = game.forces.player
  local b_create = bulk()
  local b_ghost = bulk()
  local b_hidden = bulk()
  local b_normal = bulk()
  local b_state = bulk()

  for _, name in ipairs(bases) do
    local entry = map[name]
    local e = surface.create_entity({ name = name, position = SPOT })
    bulk_check(b_create, e ~= nil and e.valid, name .. " did not create")
    if e and e.valid then
      -- stamp distinctive state to carry across three swaps
      local v0 = e.graphics_variation
      local h0 = math.max(1, math.floor(e.max_health * 0.4))
      e.health = h0
      local c0, s0, g0
      if e.tree_color_index_max > 0 then
        c0, s0 = e.tree_color_index, e.tree_stage_index
      end
      if e.tree_gray_stage_index_max > 0 then g0 = e.tree_gray_stage_index end
      local grown0
      if e.type == "plant" then
        grown0 = game.tick + 12345
        e.tick_grown = grown0
        grown0 = e.tick_grown -- the engine may clamp; carry whatever it kept
      end
      e.order_deconstruction(force)
      local had_decon = e.to_be_deconstructed()

      local e1 = core.apply(e, core.MODE_GHOST, map)
      bulk_check(b_ghost, e1.valid and e1.name == entry.ghost,
        string.format("%s ghost -> %s", name, e1.valid and e1.name or "invalid"))
      local e1b = core.apply(e1, core.MODE_GHOST, map)
      bulk_check(b_ghost, e1b == e1, name .. " ghost not idempotent")

      local e2 = core.apply(e1b, core.MODE_HIDDEN, map)
      bulk_check(b_hidden, e2.valid and e2.name == entry.hidden,
        string.format("%s hidden -> %s", name, e2.valid and e2.name or "invalid"))

      local e3 = core.apply(e2, core.MODE_NORMAL, map)
      bulk_check(b_normal, e3.valid and e3.name == entry.base,
        string.format("%s normal -> %s", name, e3.valid and e3.name or "invalid"))

      if e3.valid then
        bulk_check(b_state, e3.graphics_variation == v0,
          string.format("%s variation %s -> %s", name, tostring(v0), tostring(e3.graphics_variation)))
        bulk_check(b_state, e3.health == h0,
          string.format("%s health %d -> %d", name, h0, e3.health))
        if c0 then
          bulk_check(b_state, e3.tree_color_index == c0 and e3.tree_stage_index == s0,
            string.format("%s colour/stage %d/%d -> %d/%d", name, c0, s0,
              e3.tree_color_index, e3.tree_stage_index))
        end
        if g0 then
          bulk_check(b_state, e3.tree_gray_stage_index == g0, name .. " gray stage lost")
        end
        if grown0 then
          bulk_check(b_state, e3.tick_grown == grown0,
            string.format("%s tick_grown %d -> %d", name, grown0, e3.tick_grown))
        end
        if had_decon then
          bulk_check(b_state, e3.to_be_deconstructed(), name .. " deconstruction order lost")
        end
        e3.destroy()
      end
    end
  end
  bulk_report("create_entity works on every covered prototype", b_create)
  bulk_report("apply(ghost) swaps to the ghost clone", b_ghost)
  bulk_report("apply(hidden) swaps to the hidden clone", b_hidden)
  bulk_report("apply(normal) swaps back to the base tree", b_normal)
  bulk_report("variation, health, colour, stage, growth and orders survive", b_state)

  -----------------------------------------------------------------------
  -- 4. whole-surface sweep round trip loses nothing
  -----------------------------------------------------------------------
  local grid_names = {}
  for _, candidate in ipairs({ "tree-01", "tree-05", "dry-tree", "dead-grey-trunk" }) do
    if map[candidate] then grid_names[#grid_names + 1] = candidate end
  end
  local planted = 0
  for i, name in ipairs(grid_names) do
    for j = 1, 6 do
      local e = surface.create_entity({ name = name, position = { SPOT.x + j * 2, SPOT.y + i * 2 } })
      if e then planted = planted + 1 end
    end
  end
  line("planted %d trees for the sweep", planted)

  local before_base = census(surface, map)

  core.sweep_surface_sync(surface, core.MODE_GHOST, map)
  local mid_base, mid_look = census(surface, map)
  local total_mid = 0
  for _, v in pairs(mid_base) do total_mid = total_mid + v end
  check(string.format("ghost sweep leaves only the ghost look (%d trees)", total_mid),
    total_mid > 0 and mid_look.base == 0 and mid_look.hidden == 0,
    string.format("%d base, %d hidden remain", mid_look.base, mid_look.hidden))

  core.sweep_surface_sync(surface, core.MODE_NORMAL, map)
  local after_base, after_look = census(surface, map)
  check("normal sweep restores the base look", after_look.ghost == 0 and after_look.hidden == 0,
    string.format("%d ghost, %d hidden remain", after_look.ghost, after_look.hidden))

  local lost = {}
  for base, n in pairs(before_base) do
    if (after_base[base] or 0) ~= n then
      lost[#lost + 1] = string.format("%s %d -> %d", base, n, after_base[base] or 0)
    end
  end
  for base, n in pairs(after_base) do
    if not before_base[base] then lost[#lost + 1] = string.format("%s 0 -> %d", base, n) end
  end
  check("no tree lost or gained across the round trip", #lost == 0, table.concat(lost, "; "))

  -----------------------------------------------------------------------
  line("=== done: %d passed, %d failed ===", passed, failed)
  if failed > 0 then
    error(string.format("[GT-SELFTEST] %d check(s) failed - see log lines above", failed))
  end
end

return selftest
