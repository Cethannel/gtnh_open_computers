-- State machine that keeps the Eye of Harmony running.
--
-- Every decision starts from the fluid amounts the EOH itself reports, never from a count kept here,
-- so a crash, reboot or chunk unload at any point cannot lead to a double fill.
local recipe = require("lib.recipe")
local feeder = require("lib.feeder")

local controller = {}
controller.__index = controller

local SETTLE_READS = 4     -- equal consecutive readings before the stored amounts count as final
local SETTLE_INTERVAL = 2  -- the EOH empties its hatches once per second
local PLAN_INTERVAL = 5
local REQUEST_ATTEMPTS = 3

---@param parts table machine, interface, database and optional inventory proxies, optional hasSignal()
---@param config table
---@param env table uptime(): number, log(level, message)
function controller.new(parts, config, env)
  local self = setmetatable({}, controller)
  self.machine = parts.machine
  self.hasSignal = parts.hasSignal
  self.inventory = parts.inventory
  self.config = config
  self.env = env
  self.feeder = feeder.new(parts.interface, parts.database, {"hydrogen", "helium", "rawstarmatter"})
  self.paused = false
  self.cycles = 0
  self.detail = ""
  self.attempts = 0
  self:enter("settle")
  return self
end

function controller:enter(state, detail)
  self.state = state
  self.since = self.env.uptime()
  self.nextUpdate = 0
  self.detail = detail or ""
  self.stable = 0
  self.lastStored = nil
  self.warned = false
  self.allowed = nil
end

function controller:fail(message)
  self.env.log("error", message)
  self:enter("error", message)
end

---Show why nothing is happening; log it only when the reason changes.
function controller:wait(message)
  if self.detail ~= message then self.env.log("info", message) end
  self.detail = message
  self.nextUpdate = self.env.uptime() + PLAN_INTERVAL
end

function controller:togglePause()
  self.paused = not self.paused
  self.env.log("info", self.paused and "Paused, the current step will finish" or "Resumed")
  self.nextUpdate = 0
end

---The user confirmed an error.
function controller:acknowledge()
  if self.state == "error" then self:enter("settle") end
end

function controller:isActive()
  return self.machine.isMachineActive() or self.machine.getWorkMaxProgress() > 0
end

function controller:read()
  local info, problem = recipe.parseSensor(self.machine.getSensorInformation(), self.config.fluidLabels)
  if not info then error(problem, 0) end
  self.info = info
  return info
end

---Abbreviation of the planet block in the controller, or nil and the reason.
function controller:readPlanet()
  local expected = self.config.planet
  if not self.inventory then
    if expected then return expected end
    return nil, "Set planet in config.lua or add an Inventory Controller Upgrade"
  end

  local found
  for side = 0, 5 do
    -- Controllers keep their item in the second slot. Sides without an inventory return nil,
    -- inventories without a second slot raise an error.
    local ok, stack = pcall(self.inventory.getStackInSlot, side, 2)
    found = ok and stack and stack.name and stack.name:match("blockDimensionDisplay_(%w+)$") or found
  end

  if not found then return nil, "No planet block found in the EOH controller" end
  if expected and expected ~= found then
    return nil, "Controller holds planet " .. found .. ", config.lua expects " .. expected
  end
  return found
end

---Reason not to start another run, or nil.
function controller:holdReason(stock)
  if self.paused then return "Paused" end

  if self.hasSignal and not self.hasSignal() then
    return "No redstone signal"
  end

  if #self.config.targets == 0 then return nil end
  for _, target in ipairs(self.config.targets) do
    local amount
    if target.type == "fluid" then
      amount = stock[target.name] or 0
    else
      amount = self.feeder:itemStock(target.name)
    end
    if amount < target.below then return nil end
  end
  return "All targets are stocked"
end

---Work out the recipe and what is missing. Returns nil and a reason if nothing can run.
function controller:computePlan(info)
  if not info.formed then return nil, "EOH structure is not formed" end

  local planet, problem = self:readPlanet()
  if not planet then return nil, problem end

  local planetRecipe = recipe.forPlanet(planet)
  if not planetRecipe then return nil, "Unknown planet block: " .. planet end

  if info.compression < planetRecipe.compressionRequired then
    return nil, string.format("%s needs spacetime compression tier %d, EOH has %d",
      planetRecipe.name, planetRecipe.compressionRequired + 1, info.compression + 1)
  end

  local plan = {
    recipe = planetRecipe,
    parallels = recipe.parallels(info.astralArrays),
    chance = recipe.successChance(planetRecipe, info.dilation, info.stabilisation),
    requirements = recipe.requirements(planetRecipe, info.astralArrays),
    deficits = {},
    penalty = 0,
  }
  for _, need in ipairs(plan.requirements) do
    local stored = info.stored[need.fluid]
    plan.penalty = plan.penalty + recipe.overfillPenalty(stored, need.amount)
    if stored < need.amount then
      table.insert(plan.deficits, {fluid = need.fluid, amount = need.amount - stored})
    end
  end
  self.plan = plan
  return plan
end

local states = {}

---Wait until nothing is in flight any more, then decide what to do.
function states.settle(self, now)
  if self:isActive() then return self:enter("running") end

  if not self.lastStored then self.machine.setWorkAllowed(false) end
  -- Repeated, as AE may still submit a job that was being calculated when the last step broke off.
  if self.feeder:cancel() then self.stable = 0 end

  local stored = self:read().stored
  local same = self.lastStored ~= nil
  for fluid, amount in pairs(stored) do
    same = same and self.lastStored[fluid] == amount
  end
  self.lastStored = stored
  self.stable = same and self.stable + 1 or 1

  if self.stable >= SETTLE_READS then
    self:enter("plan")
  else
    self.nextUpdate = now + SETTLE_INTERVAL
  end
end

function states.plan(self)
  if self:isActive() then return self:enter("running") end

  local plan, problem = self:computePlan(self:read())
  if not plan then return self:wait(problem) end

  local stock = self.feeder:fluidStock()
  local hold = self:holdReason(stock)
  if hold then return self:wait(hold) end

  if plan.penalty > self.config.maxOverfillPenalty then
    return self:fail(string.format(
      "EOH is overfilled, a run would lose %.1f%% yield and chance. Use a higher tier planet or accept the loss "
      .. "by raising maxOverfillPenalty", plan.penalty * 100))
  end

  if #plan.deficits == 0 then return self:enter("start") end

  for _, deficit in ipairs(plan.deficits) do
    local available = stock[deficit.fluid] or 0
    if available < deficit.amount then
      return self:wait(string.format("Not enough %s in AE: %.4g of %.4g L",
        self.config.fluidLabels[deficit.fluid], available, deficit.amount))
    end
  end

  if not self.feeder:hasFreeCpu() then return self:wait("No free crafting CPU") end

  local fluids = {}
  for _, deficit in ipairs(plan.deficits) do table.insert(fluids, deficit.fluid) end

  local perCraft, crafts = feeder.split(plan.deficits, self.config.batchSize, self.config.maxPerRequest)
  self.feeder:writePattern(fluids, perCraft)

  local expected = {}
  for _, fluid in ipairs(fluids) do
    expected[fluid] = self.info.stored[fluid] + perCraft * crafts
  end
  self:enter("request")
  self.crafts = crafts
  self.expected = expected
end

function states.request(self, now)
  if not self.requested then
    if self.feeder:request(self.crafts) then
      self.requested = true
    elseif now - self.since > 15 then
      self:fail("AE does not offer the feed pattern, check the ME Dual Interface and its pattern")
    end
    return
  end

  local state, reason = self.feeder:requestState()
  if state == "running" then
    self.requested = false
    self.attempts = 0
    self.lastTotal = nil
    self:enter("feed")
  elseif state == "failed" then
    self.requested = false
    self.attempts = self.attempts + 1
    if self.attempts >= REQUEST_ATTEMPTS then
      self.attempts = 0
      self:fail("AE refused the feed job, is a CPU large enough? (" .. tostring(reason) .. ")")
    else
      self:enter("settle")
    end
  end
end

function states.feed(self, now)
  local stored = self:read().stored
  local total, done, exact = 0, true, true
  for fluid, amount in pairs(self.expected) do
    total = total + stored[fluid]
    done = done and stored[fluid] >= amount
    exact = exact and stored[fluid] == amount
  end

  if done then
    self.feeder:cancel()
    -- An exact match means nothing is left in flight.
    return self:enter(exact and "plan" or "settle")
  end

  if total ~= self.lastTotal then
    self.lastTotal = total
    self.lastProgress = now
  elseif now - self.lastProgress > self.config.feedStallTimeout then
    self.feeder:cancel()
    self:fail("Fluid stopped arriving. Check that the ME Dual Interface touches the input hatch, that "
      .. "batchSize fits into it, and that the EOH is formed")
  end
end

function states.start(self, now)
  if self:isActive() then
    self.env.log("info", string.format("Started %s, %d parallel, %.0f%% chance",
      self.plan.recipe.name, self.plan.parallels, self.plan.chance * 100))
    return self:enter("running")
  end

  -- Planet block or astral arrays may have been changed while waiting for power.
  local plan = self:computePlan(self:read())
  if not plan or #plan.deficits > 0 or self.paused then return self:enter("settle") end

  if not self.machine.isWorkAllowed() then self.machine.setWorkAllowed(true) end

  if not self.warned and now - self.since > self.config.startTimeout then
    self.warned = true
    self.detail = "Filled but not starting, most likely too little EU in the wireless network"
    self.env.log("warning", self.detail)
  end
end

function states.running(self)
  if self:isActive() then
    self:read()
    self.progress = self.machine.getWorkProgress()
    self.maxProgress = self.machine.getWorkMaxProgress()
    if self.allowed == nil then self.allowed = self.machine.isWorkAllowed() end
    return
  end

  self.cycles = self.cycles + 1
  self.env.log("info", "Run finished")
  -- The EOH switches itself off when a run is aborted, and a player may have used the power button.
  if self.allowed and not self.machine.isWorkAllowed() then
    self:fail("EOH was switched off during the run, by a player or by an aborted recipe")
  else
    self:enter("settle")
  end
end

function states.error() end

function controller:update()
  local now = self.env.uptime()
  if now < self.nextUpdate then return end

  local ok, problem = pcall(states[self.state], self, now)
  if not ok then
    -- Whatever step this was may have half happened: cancel, let the amounts settle and plan anew.
    problem = tostring(problem)
    if problem ~= self.lastProblem then self.env.log("warning", problem) end
    self.lastProblem = problem
    self.requested = false
    self:enter("settle", problem)
    self.nextUpdate = now + PLAN_INTERVAL
  elseif self.state ~= "settle" then
    self.lastProblem = nil
  end
end

---Stop ordering fluid. Whatever already arrived is picked up again on the next start.
function controller:shutdown()
  if self.state == "request" or self.state == "feed" then
    self.feeder:cancel()
  end
end

return controller
