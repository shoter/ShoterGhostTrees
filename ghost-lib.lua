-- Ghost Trees: data-stage helpers.
--
-- Every tree/plant prototype gets two hidden clone prototypes with the same
-- variation count: a translucent one ("ghost") and an invisible one
-- ("hidden"). The control stage swaps entities between the three looks,
-- carrying variation, health, colour/stage indices, growth and orders.
-- (Appending extra variation *sets* to the original prototype cannot work:
-- a tree entity stores its variation in 4 bits - see make_clones below.)
--
-- Why the translucent set is built the way it is: Factorio draws `trunk` and
-- `leaves` through a dedicated tree shader in which the ALPHA of a tint means
-- "desaturation", not transparency (posila, forums.factorio.com p=547758).
-- The `overlay` layer of a TreeVariation, however, is drawn as a regular sprite,
-- where a premultiplied tint with alpha < 1 really is translucency. So the ghost
-- set moves the trunk + leaves art into `overlay` (tinted), and leaves `trunk`
-- and `leaves` as 1x1 empty sprites of the right animation length.

local M = {}

local collision_mask_util = require("__core__.lualib.collision-mask-util")

local EMPTY_PNG = "__core__/graphics/empty.png"
local WHITE = { r = 1, g = 1, b = 1, a = 1 }

---------------------------------------------------------------------------
-- colours
---------------------------------------------------------------------------

-- Any Color spelling ({r,g,b[,a]} named or positional, 0-1 or 0-255) -> named 0-1.
-- A Color with ANY component > 1 is read by the engine as 0-255 for the whole
-- table, so the conversion has to be all-or-nothing too.
function M.normalize_color(c)
  local r = c.r or c[1] or 0
  local g = c.g or c[2] or 0
  local b = c.b or c[3] or 0
  local a = c.a or c[4]
  if r > 1 or g > 1 or b > 1 or (a and a > 1) then
    r, g, b = r / 255, g / 255, b / 255
    if a then a = a / 255 end
  end
  return { r = r, g = g, b = b, a = a or 1 }
end

-- Premultiplied tint: colour scaled by alpha, alpha = alpha.
function M.alpha_tint(color, alpha)
  return { r = color.r * alpha, g = color.g * alpha, b = color.b * alpha, a = alpha }
end

function M.average_color(colors)
  if type(colors) ~= "table" or #colors == 0 then return WHITE end
  local r, g, b, n = 0, 0, 0, 0
  for _, c in ipairs(colors) do
    if type(c) == "table" then
      local k = M.normalize_color(c)
      r, g, b, n = r + k.r, g + k.g, b + k.b, n + 1
    end
  end
  if n == 0 then return WHITE end
  return { r = r / n, g = g / n, b = b / n, a = 1 }
end

local function multiply_tints(existing, tint)
  if not existing then return tint end
  local e = M.normalize_color(existing)
  return { r = e.r * tint.r, g = e.g * tint.g, b = e.b * tint.b, a = e.a * tint.a }
end

---------------------------------------------------------------------------
-- animation length bookkeeping
---------------------------------------------------------------------------

-- The list of sheet frames an animation actually plays, in order.
local function frame_list(a)
  local base = {}
  if a.frame_sequence then
    for i, f in ipairs(a.frame_sequence) do base[i] = f end
  else
    for i = 1, (a.frame_count or 1) do base[i] = i end
  end
  if a.run_mode == "backward" then
    local rev = {}
    for i = #base, 1, -1 do rev[#rev + 1] = base[i] end
    base = rev
  end
  local eff = {}
  for _ = 1, (a.repeat_count or 1) do
    for _, f in ipairs(base) do eff[#eff + 1] = f end
  end
  if a.run_mode == "forward-then-backward" then
    for i = #eff - 1, 2, -1 do eff[#eff + 1] = eff[i] end
  end
  if #eff == 0 then eff[1] = 1 end
  return eff
end

function M.anim_length(a)
  if a.layers then return M.anim_length(a.layers[1]) end
  return #frame_list(a)
end

-- Deep copy of `a` whose effective length is exactly L (extra frames repeat
-- the last one, surplus frames are dropped). Works on layered animations.
function M.fit_length(a, L)
  local c = table.deepcopy(a)
  if c.layers then
    for i, layer in ipairs(c.layers) do c.layers[i] = M.fit_length(layer, L) end
    return c
  end
  local eff = frame_list(c)
  local seq = {}
  for i = 1, L do seq[i] = eff[math.min(i, #eff)] end
  c.frame_sequence = seq
  c.repeat_count = nil
  c.run_mode = nil
  return c
end

-- A 1x1 invisible animation of length L (frame_sequence is how a 1-frame
-- sprite is stretched; the engine counts the sequence as the length).
function M.empty_anim(L)
  local seq = {}
  for i = 1, math.max(L, 1) do seq[i] = 1 end
  return {
    filename = EMPTY_PNG,
    priority = "extra-high",
    width = 1,
    height = 1,
    frame_count = 1,
    frame_sequence = seq,
  }
end

function M.empty_sprite()
  return { filename = EMPTY_PNG, priority = "extra-high", width = 1, height = 1 }
end

---------------------------------------------------------------------------
-- tinting a regular (non-tree-shader) sprite
---------------------------------------------------------------------------

local function apply_tint(a, tint)
  if a.layers then
    for _, layer in ipairs(a.layers) do apply_tint(layer, tint) end
    return
  end
  a.tint = multiply_tints(a.tint, tint)
  -- these would route the sprite through a pipeline where alpha is not opacity
  a.draw_as_shadow = nil
  a.draw_as_glow = nil
  a.draw_as_light = nil
  a.apply_runtime_tint = nil
  a.tint_as_overlay = nil
  a.blend_mode = nil
end

---------------------------------------------------------------------------
-- TreeVariation builders
---------------------------------------------------------------------------

-- opts: alpha (0-1), keep_shadow, translucent_trunk, per_tree_colour
function M.ghost_variation(v, opts, leaf_color)
  local L = M.anim_length(v.leaves)
  local g = table.deepcopy(v)
  g.normal = nil
  if not opts.keep_shadow then
    g.shadow = nil
    g.disable_shadow_distortion_beginning_at_frame = nil
  end
  g.leaves = M.empty_anim(L)

  -- Without a shadow the engine insists on trunk == leaves + 1 frames
  -- (lengths counted through frame_sequence); with one, the original length
  -- already passed validation.
  local trunk_len = g.shadow and M.anim_length(v.trunk) or (L + 1)

  local layers = {}
  if opts.translucent_trunk then
    local trunk = M.fit_length(v.trunk, L)
    apply_tint(trunk, M.alpha_tint(WHITE, opts.alpha))
    layers[#layers + 1] = trunk
    g.trunk = M.empty_anim(trunk_len)
  elseif not g.shadow then
    g.trunk = M.fit_length(v.trunk, trunk_len)
  end

  local leaves = M.fit_length(v.leaves, L)
  if opts.per_tree_colour then
    apply_tint(leaves, M.alpha_tint(WHITE, opts.alpha))
    leaves.apply_runtime_tint = true -- engine multiplies in the tree colour (2.1); replaces it on 2.0
  else
    apply_tint(leaves, M.alpha_tint(leaf_color, opts.alpha))
  end
  layers[#layers + 1] = leaves

  if v.overlay then -- a mod's own overlay (glow etc.) fades with the rest
    local ov = M.fit_length(v.overlay, L)
    apply_tint(ov, M.alpha_tint(WHITE, opts.alpha))
    layers[#layers + 1] = ov
  end

  if #layers == 1 then
    g.overlay = layers[1]
  else
    g.overlay = { layers = layers }
  end
  return g
end

function M.hidden_variation(v)
  local h = table.deepcopy(v)
  local L = M.anim_length(v.leaves)
  -- shadowless variations must satisfy trunk == leaves + 1 (see ghost_variation)
  h.trunk = M.empty_anim(L + 1)
  h.leaves = M.empty_anim(L)
  h.shadow = nil
  h.disable_shadow_distortion_beginning_at_frame = nil
  h.normal = nil
  h.overlay = nil
  h.water_reflection = nil
  h.underwater = nil
  return h
end

---------------------------------------------------------------------------
-- `pictures` trees (dead/dry trees): SpriteVariations -> array of Sprite
---------------------------------------------------------------------------

local function sprite_size(p)
  local w, h = p.width, p.height
  if p.size then
    if type(p.size) == "table" then
      w, h = p.size[1], p.size[2]
    else
      w, h = p.size, p.size
    end
  end
  return w, h
end

-- Returns a fresh array of Sprite, or nil when the spelling is one this mod
-- does not rewrite (multi-file sheets, layered sheets, ambiguous repeats).
function M.pictures_array(p)
  if type(p) ~= "table" then return nil end
  if p.sheet then p = p.sheet end
  if p[1] then
    local out = {}
    for i, s in ipairs(p) do out[i] = table.deepcopy(s) end
    return out
  end
  if p.layers or p.filenames or not p.filename then return nil end
  local vc = p.variation_count or 1
  local rc = p.repeat_count or 1
  if vc > 1 and rc > 1 then return nil end -- frame order of the repeat is not documented
  local w, h = sprite_size(p)
  if not (w and h) then return nil end
  local ll = p.line_length or vc
  if ll == 0 then ll = vc end
  local out = {}
  for i = 0, vc - 1 do
    local s = table.deepcopy(p)
    s.variation_count = nil
    s.repeat_count = nil
    s.line_length = nil
    s.x = (p.x or 0) + (i % ll) * w
    s.y = (p.y or 0) + math.floor(i / ll) * h
    s.position = nil
    out[#out + 1] = s
  end
  if rc > 1 then -- vc == 1 here: identical copies
    for _ = 2, rc do out[#out + 1] = table.deepcopy(out[1]) end
  end
  return out
end

function M.ghost_picture(s, opts)
  local g = table.deepcopy(s)
  apply_tint(g, M.alpha_tint(WHITE, opts.alpha))
  return g
end

---------------------------------------------------------------------------
-- clone prototypes
--
-- A tree entity stores its graphics variation in 4 bits (writes above 16 wrap
-- modulo 16 - measured on 2.0.77), so extra variation *sets* cannot be
-- appended to a prototype. Instead every tree gets two hidden clone
-- prototypes with the SAME variation count - one translucent, one invisible -
-- and the control stage swaps entities between the three, carrying state.
---------------------------------------------------------------------------

-- The prefixes must not contain the substring "tree": mods sweep data.raw.tree
-- with `string.find(name, "tree")` guards (Alien Biomes stamps collision_mask
-- like that, Space Exploration then reads it unguarded), and a prefix that
-- matches would make a clone of e.g. "dead-grey-trunk" take a different code
-- path than its base. With a neutral prefix the clone matches exactly the
-- heuristics its base name matches.
M.GHOST_PREFIX = "sgt-ghost-"
M.HIDDEN_PREFIX = "sgt-hidden-"

local function base_clone(proto, new_name)
  local clone = table.deepcopy(proto)
  clone.name = new_name
  clone.autoplace = nil -- never map-generated
  clone.localised_name = proto.localised_name or { "entity-name." .. proto.name }
  clone.hidden_in_factoriopedia = true
  clone.factoriopedia_alternative = proto.factoriopedia_alternative or proto.name
  clone.ghosttrees_skip = nil
  -- Make the implicit type-default mask explicit, so a later mod's unguarded
  -- `proto.collision_mask.layers` read can never hit nil on a clone.
  clone.collision_mask = table.deepcopy(collision_mask_util.get_mask(proto))
  return clone
end

-- opts: alpha, keep_shadow, translucent_trunk, per_tree_colour, dead_mode
-- Returns ghost_proto, hidden_proto - or nil, reason.
function M.make_clones(proto, opts)
  if proto.ghosttrees_skip then return nil, "opted out" end -- other mods may set this
  if proto.name:sub(1, 4) == "sgt-" then return nil, "own clone" end

  if proto.variations then
    local n = #proto.variations
    if n == 0 then return nil, "no variations" end
    local leaf_color = M.average_color(proto.colors)

    local ghost = base_clone(proto, M.GHOST_PREFIX .. proto.name)
    local hidden = base_clone(proto, M.HIDDEN_PREFIX .. proto.name)
    for i = 1, n do
      ghost.variations[i] = M.ghost_variation(proto.variations[i], opts, leaf_color)
      hidden.variations[i] = M.hidden_variation(proto.variations[i])
    end
    -- ambient one-off puffs/particles cannot be faded; drop them from both looks
    ghost.stateless_visualisation_variations = nil
    hidden.stateless_visualisation_variations = nil
    hidden.ambient_sounds = nil
    hidden.ambient_sounds_group = nil
    hidden.water_reflection = nil
    return ghost, hidden
  end

  if proto.pictures then
    local arr = M.pictures_array(proto.pictures)
    if not arr then return nil, "unsupported pictures spelling" end
    local n = #arr
    if n == 0 then return nil, "no pictures" end
    if opts.dead_mode == "unchanged" then return nil, "dead trees unchanged" end

    local ghost = base_clone(proto, M.GHOST_PREFIX .. proto.name)
    local hidden = base_clone(proto, M.HIDDEN_PREFIX .. proto.name)
    ghost.pictures = {}
    hidden.pictures = {}
    for i = 1, n do
      if opts.dead_mode == "hidden" then
        ghost.pictures[i] = M.empty_sprite()
      else
        ghost.pictures[i] = M.ghost_picture(arr[i], opts)
      end
      hidden.pictures[i] = M.empty_sprite()
    end
    hidden.ambient_sounds = nil
    hidden.ambient_sounds_group = nil
    hidden.water_reflection = nil
    return ghost, hidden
  end

  return nil, "neither variations nor pictures"
end

return M
