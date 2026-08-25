-- Shoter Ghost Trees: control-stage aggregator. All events are wired up here;
-- the clone-swap machinery lives in scripts/core.lua.
--
-- storage.mode   0 normal | 1 ghost | 2 hidden   (one value for the whole map)
-- storage.job    resumable background sweep swapping every tree to storage.mode

local core = require("scripts.core")

local MODE_NORMAL, MODE_GHOST, MODE_HIDDEN = core.MODE_NORMAL, core.MODE_GHOST, core.MODE_HIDDEN
local SHORTCUT = "ghosttrees-toggle"
local PLAYER_RADIUS = 96     -- tiles swapped synchronously around each player on toggle
local MAX_CHUNKS_PER_TICK = 256

---------------------------------------------------------------------------
-- the sweep job
---------------------------------------------------------------------------

local run_job -- forward declaration

local function set_tick_handler(on)
  script.on_event(defines.events.on_tick, on and run_job or nil)
end

local function finish_job()
  local job = storage.job
  storage.job = nil
  set_tick_handler(false)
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
  local info = core.name_map()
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
        local n = core.apply_area(surface, chunk.area, job.mode, info)
        done = done + n + 1
        job.trees = job.trees + n
      else
        done = done + 1
      end
    end
  end
end

local function start_job(mode, announce)
  local indices = {}
  for _, surface in pairs(game.surfaces) do indices[#indices + 1] = surface.index end
  storage.job = {
    mode = mode,
    surface_indices = indices,
    surface_pos = 0,
    iter = nil,
    trees = 0,
    announce = announce or false,
  }
  set_tick_handler(true)
end

---------------------------------------------------------------------------
-- mode changes
---------------------------------------------------------------------------

local function refresh_shortcuts()
  local toggled = (storage.mode or MODE_NORMAL) ~= MODE_NORMAL
  for _, player in pairs(game.players) do
    player.set_shortcut_toggled(SHORTCUT, toggled)
  end
end

local function mode_message(mode)
  if mode == MODE_GHOST then
    return { "ghosttrees.mode-ghost", settings.startup["ghosttrees-opacity"].value }
  elseif mode == MODE_HIDDEN then
    return { "ghosttrees.mode-hidden" }
  end
  return { "ghosttrees.mode-normal" }
end

local function set_mode(mode, by_player)
  storage.mode = mode
  refresh_shortcuts()
  local info = core.name_map()

  -- what players are looking at changes this tick; the rest follows in the background
  for _, player in pairs(game.connected_players) do
    local surface = player.surface
    local p = player.position
    if surface and surface.valid then
      core.apply_area(surface, {
        { p.x - PLAYER_RADIUS, p.y - PLAYER_RADIUS },
        { p.x + PLAYER_RADIUS, p.y + PLAYER_RADIUS },
      }, mode, info)
    end
  end
  start_job(mode, false)

  local msg = mode_message(mode)
  if by_player then
    msg = { "ghosttrees.by-player", by_player.name, msg }
  end
  game.print(msg)
end

local function next_mode(mode)
  local cycle = settings.global["ghosttrees-cycle"].value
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
  set_mode(next_mode(storage.mode or MODE_NORMAL), player)
end

script.on_event({ defines.events.on_lua_shortcut, SHORTCUT }, on_toggle)

---------------------------------------------------------------------------
-- keeping new trees in step with the current mode
---------------------------------------------------------------------------

local type_filters = { { filter = "type", type = "tree" }, { filter = "type", type = "plant" } }

-- Runs in every mode: in ghost/hidden a newly created tree must be swapped to
-- the current look; in normal mode apply() is a table lookup and a no-op.
local function on_new_entity(event)
  local entity = event.entity or event.destination or event.plant
  if entity and entity.valid then
    core.apply(entity, storage.mode or MODE_NORMAL, core.name_map())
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
  local mode = storage.mode or MODE_NORMAL
  if mode == MODE_NORMAL then return end
  if event.surface and event.surface.valid then
    core.apply_area(event.surface, event.area, mode, core.name_map())
  end
end)

-- Optional safety net for trees spawned by scripts that raise no event.
script.on_nth_tick(3600, function(event)
  local minutes = settings.global["ghosttrees-recheck-minutes"].value
  if minutes == 0 or (storage.mode or MODE_NORMAL) == MODE_NORMAL or storage.job then return end
  if (event.tick / 3600) % minutes == 0 then start_job(storage.mode, false) end
end)

---------------------------------------------------------------------------
-- command: a way back to normal without clicking, e.g. before removing the mod
---------------------------------------------------------------------------

commands.add_command("ghosttrees", { "ghosttrees.command-help" }, function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  local arg = cmd.parameter and cmd.parameter:lower() or ""
  local mode
  if arg == "normal" or arg == "off" or arg == "0" then mode = MODE_NORMAL
  elseif arg == "ghost" or arg == "1" then mode = MODE_GHOST
  elseif arg == "hidden" or arg == "2" then mode = MODE_HIDDEN
  elseif arg == "resweep" then
    start_job(storage.mode or MODE_NORMAL, true)
    return
  else
    if player then player.print({ "ghosttrees.command-help" }) end
    return
  end
  set_mode(mode, player or nil)
end)

---------------------------------------------------------------------------
-- lifecycle
---------------------------------------------------------------------------

local function init_storage()
  storage.mode = storage.mode or MODE_NORMAL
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
  refresh_shortcuts()
  -- prototypes (and therefore variation counts) may have changed: re-point everything
  if storage.mode ~= MODE_NORMAL then start_job(storage.mode, false) end
end)

script.on_event(defines.events.on_player_created, function(event)
  local player = game.get_player(event.player_index)
  if player then
    player.set_shortcut_toggled(SHORTCUT, (storage.mode or MODE_NORMAL) ~= MODE_NORMAL)
  end
end)

script.on_event(defines.events.on_player_toggled_map_editor, refresh_shortcuts)

---------------------------------------------------------------------------
-- remote interface for other mods / console scripting
---------------------------------------------------------------------------

remote.add_interface("ghosttrees", {
  get_mode = function() return storage.mode or MODE_NORMAL end,
  set_mode = function(mode)
    if mode == MODE_NORMAL or mode == MODE_GHOST or mode == MODE_HIDDEN then set_mode(mode) end
  end,
})
