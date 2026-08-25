-- Per-player view bubbles.
--
-- Entity appearance is shared, deterministic game state in Factorio, so a
-- truly per-client tree look is impossible. The closest honest approximation:
-- each player who enables the effect carries a rectangular bubble matching
-- their current view (camera centre + on-screen extent, capped by a setting),
-- and every covered tree shows the STRONGEST look requested by the bubbles
-- covering it (hidden > translucent > normal). Trees outside every bubble
-- are normal.
--
-- This module is the player-independent half - it works on explicit bubble
-- lists so the headless selftest can drive it without any LuaPlayer.
-- control.lua derives the lists from connected players' views and decides
-- when to refresh.

local core = require("scripts.core")

local bubbles = {}

-- A bubble: { surface_index=, x=, y=, hw=, hh=, mode= }
-- x/y is the view centre, hw/hh the half-extents in tiles,
-- mode 1 = translucent, 2 = hidden.

-- The look the bubble list wants at one position.
function bubbles.desired(list, surface_index, x, y)
  local best = 0
  for i = 1, #list do
    local b = list[i]
    if b.mode > best and b.surface_index == surface_index then
      local dx = x - b.x
      if dx < 0 then dx = -dx end
      local dy = y - b.y
      if dy < 0 then dy = -dy end
      if dx <= b.hw and dy <= b.hh then best = b.mode end
    end
  end
  return best
end

-- Re-point every covered tree in `area` at whatever the bubble list wants
-- there. apply() is a no-op for trees already in the right look, so calling
-- this over overlapping areas is safe and cheap.
function bubbles.refresh_area(surface, area, list, map)
  local found = surface.find_entities_filtered({ area = area, type = core.TYPES })
  local si = surface.index
  for i = 1, #found do
    local e = found[i]
    if e.valid and map[e.name] then
      local p = e.position
      core.apply(e, bubbles.desired(list, si, p.x, p.y), map)
    end
  end
  return #found
end

-- Box that encloses a bubble record, with a small margin so trees on the rim
-- are re-evaluated when the bubble moves or shrinks.
function bubbles.box(b)
  return {
    { b.x - b.hw - 2, b.y - b.hh - 2 },
    { b.x + b.hw + 2, b.y + b.hh + 2 },
  }
end

-- Does a bubble's box intersect an engine BoundingBox ({left_top, right_bottom})?
function bubbles.intersects(b, area)
  local lt = area.left_top or area[1]
  local rb = area.right_bottom or area[2]
  local ltx = lt.x or lt[1]
  local lty = lt.y or lt[2]
  local rbx = rb.x or rb[1]
  local rby = rb.y or rb[2]
  return (b.x - b.hw) <= rbx and (b.x + b.hw) >= ltx
    and (b.y - b.hh) <= rby and (b.y + b.hh) >= lty
end

return bubbles
