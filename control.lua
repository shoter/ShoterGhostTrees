-- Shoter Ghost Trees: control-stage aggregator. All events are wired up here;
-- the clone-swap machinery lives in scripts/core.lua and the per-player view
-- bubbles in scripts/bubbles.lua.
--
-- storage.player_modes[player_index]  1 ghost | 2 hidden (absent = normal)
-- storage.applied[player_index]       the bubble last painted for that player
-- storage.job                         resumable restore-everything sweep

local core = require("scripts.core")
local bubbles = require("scripts.bubbles")

local MODE_NORMAL, MODE_GHOST, MODE_HIDDEN = core.MODE_NORMAL, core.MODE_GHOST, core.MODE_HIDDEN
local SHORTCUT = "ghosttrees-toggle"
local VIEW_MARGIN = 4        -- tiles beyond the visible screen edge
local POLL_TICKS = 10        -- how often views are compared against what was painted
local HEAL_TICKS = 600       -- forced repaint of active bubbles (script-made trees etc.)
local MAX_CHUNKS_PER_TICK = 256

---------------------------------------------------------------------------
-- player views
---------------------------------------------------------------------------

-- The rectangle this player is currently looking at, as a bubble record.
-- player.position follows the active controller, so in remote view this is
-- the camera, not the character. Screen extent comes from resolution / zoom,
-- capped by the per-player setting.
local function view_bubble(player, mode)
  if not mode or mode == MODE_NORMAL then return nil end
  local surface = player.surface
  if not (surface and surface.valid) then return nil end
  local cap = player.mod_settings["ghosttrees-radius"].value
  local hw, hh = cap, cap
  local zoom = player.zoom
  local res = player.display_resolution
  if zoom and zoom > 0 and res and res.width and res.width > 0 then
    -- zoom 1 = 32 px per tile; half extent = pixels / 2 / (32 * zoom)
    hw = math.min(cap, res.width / (64 * zoom) + VIEW_MARGIN)
    hh = math.min(cap, res.height / (64 * zoom) + VIEW_MARGIN)
  end
  local p = player.position
  return { surface_index = surface.index, x = p.x, y = p.y, hw = hw, hh = hh, mode = mode }
end

-- Every connected player's current bubble. exclude_index leaves one player
-- out - used while handling their own disconnect, when the engine may still
-- report them as connected.
local function live_bubbles(exclude_index)
  local list = {}
  for _, player in pairs(game.connected_players) do
    if player.index ~= exclude_index then
      local b = view_bubble(player, storage.player_modes[player.index])
      if b then list[#list + 1] = b end
    end
  end
  return list
end

local function same_box(a, b)
  return a and b and a.surface_index == b.surface_index
    and math.abs(a.x - b.x) <= 1 and math.abs(a.y - b.y) <= 1
    and math.abs(a.hw - b.hw) <= 1 and math.abs(a.hh - b.hh) <= 1
end

-- Repaint the areas of an old and a new bubble under the current bubble set.
local function refresh_boxes(list, old, new)
  local map = core.name_map()
  if same_box(old, new) then old = nil end -- one pass is enough
  for _, b in pairs({ old, new }) do
    local surface = game.get_surface(b.surface_index)
    if surface and surface.valid then
      bubbles.refresh_area(surface, bubbles.box(b), list, map)
    end
  end
end

-- Repaint one player's old and new view under the current bubble set.
-- force_off treats the player as having no bubble (their own disconnect).
local function refresh_player(player, force_off)
  local pi = player.index
  local mode = (not force_off) and player.connected and storage.player_modes[pi] or nil
  local target = view_bubble(player, mode)
  refresh_boxes(live_bubbles(force_off and pi or nil), storage.applied[pi], target)
  storage.applied[pi] = target
end

-- Has this player's view drifted from what was painted for them?
local function needs_refresh(player)
  local applied = storage.applied[player.index]
  local b = view_bubble(player, player.connected and storage.player_modes[player.index] or nil)
  if not b then return applied ~= nil end
  if not applied then return true end
  if applied.surface_index ~= b.surface_index then return true end
  local step = math.max(6, math.min(applied.hw, applied.hh) * 0.2)
  if math.abs(b.x - applied.x) > step or math.abs(b.y - applied.y) > step then return true end
  if math.abs(b.hw - applied.hw) > applied.hw * 0.2
    or math.abs(b.hh - applied.hh) > applied.hh * 0.2 then return true end
  return false
end

script.on_nth_tick(POLL_TICKS, function(event)
  if next(storage.player_modes) == nil and next(storage.applied) == nil then return end
  local heal = event.tick % HEAL_TICKS < POLL_TICKS
  for _, player in pairs(game.connected_players) do
    local pi = player.index
    if storage.player_modes[pi] or storage.applied[pi] then
      if heal or needs_refresh(player) then refresh_player(player) end
    end
  end
end)

---------------------------------------------------------------------------
-- toggling
---------------------------------------------------------------------------

local function mode_message(mode)
  if mode == MODE_GHOST then
    return { "ghosttrees.mode-ghost", settings.startup["ghosttrees-opacity"].value }
  elseif mode == MODE_HIDDEN then
    return { "ghosttrees.mode-hidden" }
  end
  return { "ghosttrees.mode-normal" }
end

local function set_player_mode(player, mode)
  storage.player_modes[player.index] = mode ~= MODE_NORMAL and mode or nil
  player.set_shortcut_toggled(SHORTCUT, mode ~= MODE_NORMAL)
  refresh_player(player)
  player.create_local_flying_text({ text = mode_message(mode), position = player.position })
end

local function next_mode(player)
  local mode = storage.player_modes[player.index] or MODE_NORMAL
  local cycle = player.mod_settings["ghosttrees-cycle"].value
  if cycle == "normal-ghost" then
    return mode == MODE_NORMAL and MODE_GHOST or MODE_NORMAL
  elseif cycle == "normal-hidden" then
    return mode == MODE_NORMAL and MODE_HIDDEN or MODE_NORMAL
  end
  return (mode + 1) % 3
end

local function on_toggle(event)
  if event.prototype_name and event.prototype_name ~= SHORTCUT then return end -- foreign shortcut
  local player = game.get_player(event.player_index)
  if not player then return end
  set_player_mode(player, next_mode(player))
end

script.on_event({ defines.events.on_lua_shortcut, SHORTCUT }, on_toggle)

---------------------------------------------------------------------------
-- keeping new trees in step with the bubbles
---------------------------------------------------------------------------

local type_filters = { { filter = "type", type = "tree" }, { filter = "type", type = "plant" } }

local function on_new_entity(event)
  if next(storage.player_modes) == nil then return end
  local entity = event.entity or event.destination or event.plant
  if entity and entity.valid then
    local p = entity.position
    local mode = bubbles.desired(live_bubbles(), entity.surface.index, p.x, p.y)
    core.apply(entity, mode, core.name_map())
  end
end

script.on_event(defines.events.on_built_entity, on_new_entity, type_filters)
script.on_event(defines.events.on_robot_built_entity, on_new_entity, type_filters)
script.on_event(defines.events.on_space_platform_built_entity, on_new_entity, type_filters)
script.on_event(defines.events.script_raised_built, on_new_entity, type_filters)
script.on_event(defines.events.script_raised_revive, on_new_entity, type_filters)
script.on_event(defines.events.on_entity_cloned, on_new_entity, type_filters)
script.on_event(defines.events.on_tower_planted_seed, on_new_entity)

script.on_event(defines.events.on_chunk_generated, function(event)
  if next(storage.player_modes) == nil then return end
  local surface = event.surface
  if not (surface and surface.valid) then return end
  local list = live_bubbles()
  for i = 1, #list do
    if list[i].surface_index == surface.index and bubbles.intersects(list[i], event.area) then
      bubbles.refresh_area(surface, event.area, list, core.name_map())
      return
    end
  end
end)

---------------------------------------------------------------------------
-- players coming and going
---------------------------------------------------------------------------

script.on_event(defines.events.on_player_joined_game, function(event)
  local player = game.get_player(event.player_index)
  if player then
    player.set_shortcut_toggled(SHORTCUT, storage.player_modes[player.index] ~= nil)
    refresh_player(player)
  end
end)

script.on_event(defines.events.on_player_left_game, function(event)
  local player = game.get_player(event.player_index)
  if player then refresh_player(player, true) end -- restore their bubble
end)

script.on_event(defines.events.on_player_removed, function(event)
  local pi = event.player_index
  local old = storage.applied[pi]
  storage.player_modes[pi] = nil
  storage.applied[pi] = nil
  if old then refresh_boxes(live_bubbles(), old, nil) end
end)

script.on_event(defines.events.on_player_created, function(event)
  local player = game.get_player(event.player_index)
  if player then player.set_shortcut_toggled(SHORTCUT, false) end
end)

local function refresh_shortcuts()
  for _, player in pairs(game.players) do
    player.set_shortcut_toggled(SHORTCUT, storage.player_modes[player.index] ~= nil)
  end
end

script.on_event(defines.events.on_player_toggled_map_editor, refresh_shortcuts)

---------------------------------------------------------------------------
-- the restore-everything sweep (repair command, upgrades from 1.0.x)
---------------------------------------------------------------------------

local run_job -- forward declaration

local function set_tick_handler(on)
  script.on_event(defines.events.on_tick, on and run_job or nil)
end

local function finish_job()
  local job = storage.job
  storage.job = nil
  set_tick_handler(false)
  storage.applied = {} -- bubbles repaint themselves on the next poll
  if job and job.announce then
    game.print({ "ghosttrees.sweep-done", job.trees })
  end
end

-- Advance to the next surface that has any tree on it; returns the LuaSurface or nil.
local function next_surface(job)
  while true do
    job.surface_pos = job.surface_pos + 1
    job.iter = nil
    local index = job.surface_indices[job.surface_pos]
    if not index then return nil end
    local surface = game.get_surface(index)
    if surface and surface.valid
      and surface.count_entities_filtered({ type = core.TYPES, limit = 1 }) > 0 then
      return surface
    end
  end
end

run_job = function()
  local job = storage.job
  if not job then
    set_tick_handler(false)
    return
  end
  local map = core.name_map()
  local budget = settings.global["ghosttrees-trees-per-tick"].value
  local done, chunks = 0, 0

  local surface = game.get_surface(job.surface_indices[job.surface_pos] or 0)
  if not (surface and surface.valid) then
    surface = next_surface(job)
    if not surface then return finish_job() end
  end

  while done < budget and chunks < MAX_CHUNKS_PER_TICK do
    if not (job.iter and job.iter.valid) then
      job.iter = surface.get_chunks()
    end
    local chunk = job.iter()
    if not chunk then
      surface = next_surface(job)
      if not surface then return finish_job() end
    else
      chunks = chunks + 1
      if surface.is_chunk_generated(chunk) then
        local n = core.apply_area(surface, chunk.area, MODE_NORMAL, map)
        done = done + n + 1
        job.trees = job.trees + n
      else
        done = done + 1
      end
    end
  end
end

local function start_restore_job(announce)
  local indices = {}
  for _, surface in pairs(game.surfaces) do indices[#indices + 1] = surface.index end
  storage.job = {
    surface_indices = indices,
    surface_pos = 0,
    iter = nil,
    trees = 0,
    announce = announce or false,
  }
  set_tick_handler(true)
end

---------------------------------------------------------------------------
-- command and remote interface
---------------------------------------------------------------------------

commands.add_command("ghosttrees", { "ghosttrees.command-help" }, function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  local arg = cmd.parameter and cmd.parameter:lower() or ""
  if arg == "resweep" then
    start_restore_job(true)
    return
  end
  if not player then return end
  local mode
  if arg == "normal" or arg == "off" or arg == "0" then mode = MODE_NORMAL
  elseif arg == "ghost" or arg == "1" then mode = MODE_GHOST
  elseif arg == "hidden" or arg == "2" then mode = MODE_HIDDEN
  else
    player.print({ "ghosttrees.command-help" })
    return
  end
  set_player_mode(player, mode)
end)

remote.add_interface("ghosttrees", {
  get_mode = function(player_index)
    return storage.player_modes[player_index] or MODE_NORMAL
  end,
  set_mode = function(player_index, mode)
    local player = game.get_player(player_index)
    if player and (mode == MODE_NORMAL or mode == MODE_GHOST or mode == MODE_HIDDEN) then
      set_player_mode(player, mode)
    end
  end,
})

---------------------------------------------------------------------------
-- lifecycle
---------------------------------------------------------------------------

local function init_storage()
  storage.player_modes = storage.player_modes or {}
  storage.applied = storage.applied or {}
end

script.on_init(function()
  init_storage()
  refresh_shortcuts()
end)

script.on_load(function()
  if storage.job then set_tick_handler(true) end
end)

script.on_configuration_changed(function()
  init_storage()
  core.drop_info_cache()
  -- 1.0.x had one global mode and possibly a whole-map sweep in flight; from
  -- 1.1.0 the effect is per player, so put every tree back and let the
  -- bubbles repaint. The job also heals any prototype changes.
  if storage.mode and storage.mode ~= 0 then
    start_restore_job(false)
  end
  storage.mode = nil
  storage.applied = {}
  refresh_shortcuts()
end)
