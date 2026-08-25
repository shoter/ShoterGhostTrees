-- Runs last so that trees added by any mod (Alien Biomes, planet mods, ...)
-- are covered. Originals are never modified; every covered tree/plant gets a
-- translucent and an invisible clone prototype, and the base->clone name map
-- goes to control.lua through a mod-data prototype.
local lib = require("ghost-lib")

local S = settings.startup
local opts = {
  alpha = S["ghosttrees-opacity"].value / 100,
  keep_shadow = S["ghosttrees-keep-shadows"].value,
  translucent_trunk = S["ghosttrees-trunk"].value == "translucent",
  per_tree_colour = S["ghosttrees-leaf-colour"].value == "per-tree",
  dead_mode = S["ghosttrees-dead-trees"].value,
}

local info = {}
local clones = {}
local skipped = {}

for _, bucket in ipairs({ "tree", "plant" }) do
  local names = {}
  for name in pairs(data.raw[bucket] or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local proto = data.raw[bucket][name]
    local ok, ghost, hidden = pcall(lib.make_clones, proto, opts)
    if ok and ghost then
      clones[#clones + 1] = ghost
      clones[#clones + 1] = hidden
      info[name] = { g = ghost.name, h = hidden.name }
    else
      -- on ok, `hidden` is make_clones' reason; on error, `ghost` is the message
      skipped[#skipped + 1] = name .. " (" .. tostring(ok and hidden or ghost) .. ")"
    end
  end
end

if #clones > 0 then
  data:extend(clones)
end

-- Hand the base->clone name map to control.lua.
data:extend({
  {
    type = "mod-data",
    name = "ghosttrees",
    data_type = "ghosttrees-clone-map",
    data = { version = 2, trees = info },
  },
})

local covered = 0
for _ in pairs(info) do covered = covered + 1 end
log(string.format("[ghosttrees] cloned %d tree/plant prototypes (%d%% ghost opacity); skipped %d%s",
  covered, S["ghosttrees-opacity"].value, #skipped,
  #skipped > 0 and (": " .. table.concat(skipped, ", ")) or ""))
