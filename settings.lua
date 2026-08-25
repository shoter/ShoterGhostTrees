data:extend({
  -- startup: these shape the clone prototypes, so they need a game restart
  {
    type = "int-setting",
    name = "ghosttrees-opacity",
    setting_type = "startup",
    default_value = 45,
    minimum_value = 5,
    maximum_value = 95,
    order = "a",
  },
  {
    type = "bool-setting",
    name = "ghosttrees-keep-shadows",
    setting_type = "startup",
    default_value = true,
    order = "b",
  },
  {
    type = "string-setting",
    name = "ghosttrees-dead-trees",
    setting_type = "startup",
    default_value = "translucent",
    allowed_values = { "translucent", "hidden", "unchanged" },
    order = "c",
  },
  {
    type = "string-setting",
    name = "ghosttrees-trunk",
    setting_type = "startup",
    default_value = "translucent",
    allowed_values = { "translucent", "opaque" },
    order = "d",
  },
  {
    type = "string-setting",
    name = "ghosttrees-leaf-colour",
    setting_type = "startup",
    default_value = "average",
    allowed_values = { "average", "per-tree" },
    order = "e",
  },

  -- per player: each player's own view bubble
  {
    type = "int-setting",
    name = "ghosttrees-radius",
    setting_type = "runtime-per-user",
    default_value = 64,
    minimum_value = 16,
    maximum_value = 300,
    order = "a",
  },
  {
    type = "string-setting",
    name = "ghosttrees-cycle",
    setting_type = "runtime-per-user",
    default_value = "normal-ghost-hidden",
    allowed_values = { "normal-ghost-hidden", "normal-ghost", "normal-hidden" },
    order = "b",
  },

  -- global: pacing of the restore-everything repair sweep
  {
    type = "int-setting",
    name = "ghosttrees-trees-per-tick",
    setting_type = "runtime-global",
    default_value = 600,
    minimum_value = 50,
    maximum_value = 100000,
    order = "a",
  },
})
