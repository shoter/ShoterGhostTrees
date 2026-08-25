-- The clone-name arithmetic and the state-carrying entity swap.
-- control.lua drives this from events; dev/selftest.lua drives it synchronously.
--
-- Per-prototype clone names come from the mod-data prototype written in
-- data-final-fixes.lua; they are read fresh each session and never stored.
-- A tree entity stores its graphics variation in 4 bits, so a tree cannot
-- carry extra variation sets - hence clone prototypes and swapping.

local core = {}

core.MODE_NORMAL, core.MODE_GHOST, core.MODE_HIDDEN = 0, 1, 2
core.TYPES = { "tree", "plant" }

-- by_name[<any covered prototype name>] = { base=, ghost=, hidden= }
local by_name

function core.name_map()
  if not by_name then
    by_name = {}
    local md = prototypes.mod_data["ghosttrees"]
    local trees = md and md.data and md.data.trees
    if trees then
      for base, rec in pairs(trees) do
        local entry = { base = base, ghost = rec.g, hidden = rec.h }
        by_name[base] = entry
        if rec.g then by_name[rec.g] = entry end
        if rec.h then by_name[rec.h] = entry end
      end
    end
  end
  return by_name
end

function core.drop_info_cache()
  by_name = nil
end

function core.target_name(entry, mode)
  if mode == core.MODE_GHOST then
    return entry.ghost or entry.base
  elseif mode == core.MODE_HIDDEN then
    return entry.hidden or entry.base
  end
  return entry.base
end

-- Replace `entity` with prototype `target_name`, carrying visual and game
-- state across. Trees have no inventories or settings, so the carry list is
-- short; health needs no scaling because the clone shares max_health.
function core.swap(entity, target_name)
  local surface = entity.surface
  local position = entity.position
  local force = entity.force

  local variation = entity.graphics_variation
  local health = entity.health
  local destructible = entity.destructible
  local minable = entity.minable_flag
  local color_index, stage_index, gray_index
  if entity.tree_color_index_max > 0 then
    color_index = entity.tree_color_index
    stage_index = entity.tree_stage_index
  end
  if entity.tree_gray_stage_index_max > 0 then
    gray_index = entity.tree_gray_stage_index
  end
  local grown = entity.type == "plant" and entity.tick_grown or nil

  local decon_forces
  if entity.to_be_deconstructed() then
    decon_forces = {}
    for _, f in pairs(game.forces) do
      if entity.is_registered_for_deconstruction(f) then
        decon_forces[#decon_forces + 1] = f
      end
    end
  end

  local new = surface.create_entity({
    name = target_name,
    position = position,
    force = force,
    raise_built = false,
    create_build_effect_smoke = false,
  })
  if not new then return nil end

  if variation then new.graphics_variation = variation end
  if health then new.health = health end
  new.destructible = destructible
  new.minable_flag = minable
  if color_index and new.tree_color_index_max > 0 then
    new.tree_color_index = color_index
    new.tree_stage_index = stage_index
  end
  if gray_index and new.tree_gray_stage_index_max > 0 then
    new.tree_gray_stage_index = gray_index
  end
  if grown then new.tick_grown = grown end
  if decon_forces then
    for _, f in pairs(decon_forces) do
      new.order_deconstruction(f)
    end
  end

  entity.destroy({ raise_destroy = false })
  return new
end

-- Move one tree to the set for `mode`. Returns the (possibly new) entity.
function core.apply(entity, mode, map)
  local entry = map[entity.name]
  if not entry then return entity end
  local target = core.target_name(entry, mode)
  if entity.name == target then return entity end
  return core.swap(entity, target) or entity
end

function core.apply_area(surface, area, mode, map)
  local found = surface.find_entities_filtered({ area = area, type = core.TYPES })
  for i = 1, #found do
    local e = found[i]
    if e.valid then core.apply(e, mode, map) end
  end
  return #found
end

-- Whole surface in one call; the interactive path spreads this over ticks
-- instead (control.lua), this exists for tests and scripting.
function core.sweep_surface_sync(surface, mode, map)
  local total = 0
  for chunk in surface.get_chunks() do
    if surface.is_chunk_generated(chunk) then
      total = total + core.apply_area(surface, chunk.area, mode, map)
    end
  end
  return total
end

return core
