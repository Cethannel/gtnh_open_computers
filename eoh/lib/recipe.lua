-- Eye of Harmony numbers, from GT5-Unofficial 5.09.50.119 (GTNH 2.7.4):
-- MTEEyeOfHarmony, EyeOfHarmonyRecipeStorage and ItemDimensionDisplayRenderer.
local recipe = {}

local BILLION = 1000000000
local ASTRAL_ARRAY_LIMIT = 8637

local planetsByTier = {
  [0] = {Ow = "Overworld", Ne = "Nether", TF = "Twilight Forest", ED = "The End", EA = "End Asteroids"},
  {Mo = "Moon"},
  {De = "Deimos", Ma = "Mars", Ph = "Phobos"},
  {As = "Asteroids", Ca = "Callisto", Ce = "Ceres", Eu = "Europa", Ga = "Ganymede", Rb = "Ross128b"},
  {Io = "Io", Me = "Mercury", Ve = "Venus"},
  {En = "Enceladus", Mi = "Miranda", Ob = "Oberon", Ti = "Titan", Ra = "Ross128ba"},
  {Pr = "Proteus", Tr = "Triton"},
  {Ha = "Haumea", KB = "Kuiper Belt", MM = "Makemake", Pl = "Pluto"},
  {BC = "Barnarda C", BE = "Barnarda E", BF = "Barnarda F", CB = "Centauri Bb", TE = "T Ceti E", VB = "Vega B"},
  {An = "Anubis", Ho = "Horus", Mh = "Maahes", MB = "Mehen Belt", Np = "Neper", Se = "Seth"},
  {DD = "Deep Dark"},
}

---Recipe of a planet block, or nil for an unknown abbreviation.
function recipe.forPlanet(abbreviation)
  for tier = 0, 10 do
    local name = planetsByTier[tier][abbreviation]
    if name then
      -- The Deep Dark is shown as T10 but its recipe is computed with tier 9.
      local recipeTier = math.min(tier, 9)
      return {
        planet = abbreviation,
        name = name,
        hydrogen = BILLION * (recipeTier + 1),
        helium = BILLION * (recipeTier + 1),
        baseChance = 1 - 0.05 * recipeTier,
        -- Block metadata, 0-8. The scanner prints this plus one.
        compressionRequired = math.min(8, math.max(tier, 1) - 1),
      }
    end
  end
end

---Parallels for a number of stored Astral Array Fabricators.
function recipe.parallels(astralArrays)
  if astralArrays <= 0 then return 1 end
  local arrays = math.min(astralArrays, ASTRAL_ARRAY_LIMIT)
  return math.floor(2 ^ math.floor(math.log(8 * arrays) / math.log(1.7)))
end

---Exact litres needed, by fluid. Parallel recipes use stellar plasma instead of hydrogen and helium.
function recipe.requirements(planetRecipe, astralArrays)
  local parallels = recipe.parallels(astralArrays)
  if parallels > 1 then
    return {{fluid = "rawstarmatter", amount = math.ceil(planetRecipe.helium * (12.4 / 1000000) * parallels)}}
  end
  return {
    {fluid = "hydrogen", amount = planetRecipe.hydrogen},
    {fluid = "helium", amount = planetRecipe.helium},
  }
end

---Amount subtracted from both yield and success chance when a fluid is overfilled.
function recipe.overfillPenalty(stored, required)
  if stored <= required then return 0 end
  return 1 - math.exp(-(30 * (stored / required - 1)) ^ 2)
end

function recipe.successChance(planetRecipe, dilation, stabilisation)
  local chance = planetRecipe.baseChance - dilation * 0.0925 + stabilisation * 0.05
  return math.max(0, math.min(1, chance))
end

local function stripFormatting(line)
  return (line:gsub("\194?\167.", ""))
end

---Parse getSensorInformation() of the EOH.
---@param lines string[]
---@param fluidLabels table<string, string> fluid name -> label in the scanner output
---@return table|nil info
---@return string|nil problem
function recipe.parseSensor(lines, fluidLabels)
  local info = {stored = {}}

  for _, raw in ipairs(lines) do
    local line = stripFormatting(raw)
    local label, value = line:match("^%s*(.-)%s*:%s*(.-)%s*$")

    if label then
      for fluid, fluidLabel in pairs(fluidLabels) do
        if label == fluidLabel then
          info.stored[fluid] = tonumber((value:gsub("%D", "")))
        end
      end

      -- "Crude (1)" -> 0, "None" -> nil
      local grade = tonumber(value:match("%((%d+)%)$"))
      if label == "Spacetime Compression Field Grade" then
        info.compression = grade and grade - 1
      elseif label == "Time Dilation Field Grade" then
        info.dilation = grade and grade - 1
      elseif label == "Stabilisation Field Grade" then
        info.stabilisation = grade and grade - 1
      elseif label == "Astral Array Fabricators" then
        info.astralArrays = tonumber((value:gsub("%D", "")))
      elseif label == "Recipe Success Chance" then
        info.chanceText = value
      elseif label == "Recipe Yield" then
        info.yieldText = value
      elseif label == "Estimated EU/t" then
        info.euText = value
      end
    end
  end

  if not info.astralArrays then
    return nil, "the gt_machine is not an Eye of Harmony"
  end
  for fluid, fluidLabel in pairs(fluidLabels) do
    if not info.stored[fluid] then
      return nil, "scanner output has no \"" .. fluidLabel .. "\" line, check fluidLabels." .. fluid
    end
  end

  info.formed = info.compression ~= nil and info.dilation ~= nil and info.stabilisation ~= nil
  return info
end

return recipe
