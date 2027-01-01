return {
  -- Component addresses. A unique prefix is enough; nil = use the only one connected.
  machineAddress = nil,   -- gt_machine: adapter touching the EOH controller
  interfaceAddress = nil, -- me_interface: adapter touching the ME Dual Interface that feeds the hatch
  databaseAddress = nil,  -- database: Database Upgrade (any tier) inside one of the adapters

  -- Planet block in the EOH controller, by the abbreviation in lib/recipe.lua ("DD" = Deep Dark).
  -- nil = read it with an Inventory Controller Upgrade in the adapter touching the controller.
  planet = nil,

  -- Litres of each fluid per pattern push. Must not exceed the input hatch capacity:
  -- UHV 4096000, UEV 8192000, UIV 16384000, UMV 32768000, UXV 65536000, MAX 131072000
  batchSize = 16384000,

  -- Litres of each fluid per crafting job. The CPU needs about 1 byte per 1000 L (of every fluid).
  maxPerRequest = 4000000000,

  -- Run only while at least one of these is below its amount in the AE network of the interface.
  -- Empty = run non-stop. Fluids match on registry name or label, items on label.
  targets = {
    -- { type = "fluid", name = "rawstarmatter", below = 1e9 },
    -- { type = "item", name = "Naquadah Dust", below = 1e8 },
  },

  -- Optional on/off switch: run only while this side of a Redstone I/O has a signal.
  redstoneSide = nil, -- e.g. "north"
  redstoneAddress = nil,

  -- Largest tolerated overfill penalty, subtracted from both yield and chance (0.01 = 1%).
  maxOverfillPenalty = 0.01,

  feedStallTimeout = 90, -- seconds without any fluid arriving before feeding counts as stuck
  startTimeout = 30,     -- seconds to wait for the recipe to start before warning

  -- Fluid names exactly as the EOH scanner output shows them. Change only for a non-English server.
  fluidLabels = {
    hydrogen = "Hydrogen",
    helium = "Helium",
    rawstarmatter = "Condensed Raw Stellar Plasma Mixture",
  },

  logFile = "/home/eoh.log", -- nil = no log file
}
