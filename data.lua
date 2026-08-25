-- The button (toolbar shortcut) and its hotkey. The tree rewrite itself lives
-- in data-final-fixes.lua so it sees every mod's trees.
local icon = "__base__/graphics/icons/tree-01.png"

-- a plain tree icon drawn at 55% opacity reads as "ghost tree" without custom art
local icons = {
  { icon = icon, icon_size = 64, tint = { r = 0.55, g = 0.55, b = 0.55, a = 0.55 } },
}

data:extend({
  {
    type = "custom-input",
    name = "ghosttrees-toggle",
    key_sequence = "CONTROL + SHIFT + T",
    consuming = "none",
    order = "a",
  },
  {
    type = "shortcut",
    name = "ghosttrees-toggle",
    action = "lua",
    toggleable = true,
    associated_control_input = "ghosttrees-toggle",
    icons = icons,
    small_icons = icons,
    order = "z[ghosttrees]",
  },
})
