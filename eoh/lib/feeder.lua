-- Delivers exact amounts of fluid by rewriting a fluid pattern in an ME Dual Interface and ordering it.
-- The pattern's output is a renamed paper that never arrives, so the job is cancelled once the fluid is in.
local feeder = {}
feeder.__index = feeder

local OUTPUT_SLOT = 1
local PATTERN_SLOT = 1

---@param interface table me_interface proxy
---@param database table database proxy
---@param fluids string[] fluid registry names
function feeder.new(interface, database, fluids)
  local self = setmetatable({}, feeder)
  self.interface = interface
  self.database = database
  self.orderName = "EOH feed " .. database.address:sub(1, 8)
  self.slots = {}
  self.status = nil

  assert(database.set(OUTPUT_SLOT, "minecraft:paper", 0, '{display:{Name:"' .. self.orderName .. '"}}'))
  for index, fluid in ipairs(fluids) do
    local slot = OUTPUT_SLOT + index
    local ok, reason = database.set(slot, "ae2fc:fluid_drop", 0, '{Fluid:"' .. fluid .. '"}')
    assert(ok, "cannot store " .. fluid .. " in the database: " .. tostring(reason))
    self.slots[fluid] = slot
  end

  return self
end

---Split deficits into one crafting job: the same amount of every missing fluid per craft.
---Whatever does not divide evenly is left for the next job.
---@param deficits {fluid: string, amount: number}[] amounts above zero
function feeder.split(deficits, batchSize, maxPerRequest)
  local smallest = math.huge
  for _, deficit in ipairs(deficits) do
    smallest = math.min(smallest, deficit.amount)
  end

  local perCraft = math.min(batchSize, smallest)
  local crafts = math.floor(math.min(smallest, math.max(maxPerRequest, perCraft)) / perCraft)
  return perCraft, crafts
end

---@param fluids string[]
function feeder:writePattern(fluids, perCraft)
  local pattern = self.interface.getInterfacePattern(PATTERN_SLOT)
  if not pattern or not pattern.inputs or not pattern.outputs then
    error("put an encoded fluid pattern into the first slot of the ME Dual Interface", 0)
  end

  -- Overwrite in place and trim from the end, so the pattern is never left without inputs.
  for index, fluid in ipairs(fluids) do
    self.interface.setInterfacePatternInput(PATTERN_SLOT, self.database.address, self.slots[fluid], perCraft, index)
  end
  for index = #pattern.inputs, #fluids + 1, -1 do
    self.interface.clearInterfacePatternInput(PATTERN_SLOT, index)
  end
  self.interface.setInterfacePatternOutput(PATTERN_SLOT, self.database.address, OUTPUT_SLOT, 1, 1)
  for index = #pattern.outputs, 2, -1 do
    self.interface.clearInterfacePatternOutput(PATTERN_SLOT, index)
  end
end

---Order the pattern written last. Returns false while AE2 does not offer it yet.
function feeder:request(crafts)
  local craftable = self.interface.getCraftables({label = self.orderName})[1]
  if not craftable then return false end
  self.status = craftable.request(crafts)
  return true
end

---@return "computing"|"failed"|"running"
function feeder:requestState()
  if self.status.isComputing() then return "computing" end
  local failed, reason = self.status.hasFailed()
  if failed then return "failed", reason end
  return "running"
end

---Cancel every job ordering our pattern, including ones left over from before a restart.
---@return boolean found whether there was one
function feeder:cancel()
  local found = false
  for _, entry in ipairs(self.interface.getCpus()) do
    if entry.busy and self:isOurs(entry.cpu) then
      entry.cpu.cancel()
      found = true
    end
  end
  return found
end

---Works without a Crafting Monitor: our output is always among the awaited or pending items.
function feeder:isOurs(cpu)
  for _, list in ipairs({cpu.activeItems(), cpu.pendingItems()}) do
    for _, item in ipairs(list) do
      if item.label == self.orderName then return true end
    end
  end
  return false
end

function feeder:hasFreeCpu()
  for _, entry in ipairs(self.interface.getCpus()) do
    if not entry.busy then return true end
  end
  return false
end

---Fluid amounts in the network, by registry name and by label.
function feeder:fluidStock()
  local stock = {}
  for _, fluid in ipairs(self.interface.getFluidsInNetwork()) do
    if fluid.name then stock[fluid.name] = fluid.amount end
    if fluid.label and fluid.label ~= fluid.name then stock[fluid.label] = fluid.amount end
  end
  return stock
end

function feeder:itemStock(label)
  local total = 0
  for _, item in ipairs(self.interface.getItemsInNetwork({label = label})) do
    total = total + item.size
  end
  return total
end

return feeder
