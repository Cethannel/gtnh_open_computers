-- Simulates the EOH, its input hatch and the AE2 side. Run from the repository root: lua tests/run.lua
package.path = "eoh/?.lua;" .. package.path
local recipe = require("lib.recipe")
local feeder = require("lib.feeder")
local controllerLib = require("lib.controller")

local LABELS = {hydrogen = "Hydrogen", helium = "Helium", rawstarmatter = "Condensed Raw Stellar Plasma Mixture"}

local function grouped(number)
  local text = string.format("%.0f", number):reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (text:gsub("^,", ""))
end

local function newWorld(options)
  local w = {
    now = 0, planet = "Ow", arrays = 0, formed = true, power = true, allowed = false, progress = 0, maximum = 0,
    stored = {hydrogen = 0, helium = 0, rawstarmatter = 0}, hatch = nil, hatchSize = 2e7, duration = 40,
    stock = {hydrogen = 1e13, helium = 1e13, rawstarmatter = 1e13}, backlog = {}, runs = {}, logs = {},
    connected = true, refuse = false, failRate = 0, db = {}, pattern = {inputs = {{}, {}, {}}, outputs = {{}, {}}},
    job = nil, computing = nil, requests = 0,
  }
  for key, value in pairs(options or {}) do w[key] = value end

  local function call(fn)
    return function(...)
      if w.failRate > 0 and math.random() < w.failRate then error("component lost") end
      return fn(...)
    end
  end
  local function proxy(methods)
    for name, fn in pairs(methods) do methods[name] = call(fn) end
    return methods
  end

  function w.tryStart()
    if not w.allowed or w.maximum > 0 or not w.formed or not w.power then return end
    local needs = recipe.requirements(recipe.forPlanet(w.planet), w.arrays)
    for _, need in ipairs(needs) do
      if w.stored[need.fluid] < need.amount then return end
    end
    local run = {planet = w.planet}
    for _, need in ipairs(needs) do
      run[need.fluid] = w.stored[need.fluid]
      run.excess = math.max(run.excess or 0, w.stored[need.fluid] - need.amount)
      w.stored[need.fluid] = 0
    end
    table.insert(w.runs, run)
    w.maximum, w.progress = w.duration, 0
  end

  function w.step()
    w.now = w.now + 1
    if w.computing and w.now >= w.computing.ready then
      local request = w.computing
      w.computing = nil
      local short = w.refuse
      for _, input in ipairs(request.inputs) do
        short = short or w.stock[input.fluid] < input.size * request.crafts
      end
      request.status.done = true
      request.status.failed = short
      if not short then
        for _, input in ipairs(request.inputs) do
          w.stock[input.fluid] = w.stock[input.fluid] - input.size * request.crafts
        end
        w.job = {inputs = request.inputs, left = request.crafts}
      end
    end
    for _ = 1, 3 do -- a few AE pushes per second
      if w.connected and w.job and w.job.left > 0 and #w.backlog == 0 then
        w.job.left = w.job.left - 1
        for _, input in ipairs(w.job.inputs) do
          table.insert(w.backlog, {fluid = input.fluid, size = input.size})
        end
      end
      for index = #w.backlog, 1, -1 do
        local part = w.backlog[index]
        if not w.hatch or w.hatch.fluid == part.fluid then
          w.hatch = w.hatch or {fluid = part.fluid, size = 0}
          local moved = math.min(part.size, w.hatchSize - w.hatch.size)
          w.hatch.size = w.hatch.size + moved
          part.size = part.size - moved
          if part.size == 0 then table.remove(w.backlog, index) end
        end
      end
    end
    if w.maximum == 0 and w.formed and w.hatch then
      w.stored[w.hatch.fluid] = w.stored[w.hatch.fluid] + w.hatch.size
      w.hatch = nil
    end
    if w.maximum > 0 then
      w.progress = w.progress + 1
      if w.progress >= w.maximum then w.maximum, w.progress = 0, 0 end
    end
    w.tryStart()
  end

  w.machine = proxy({
    isMachineActive = function() return w.maximum > 0 end,
    getWorkMaxProgress = function() return w.maximum * 20 end,
    getWorkProgress = function() return w.progress * 20 end,
    isWorkAllowed = function() return w.allowed end,
    setWorkAllowed = function(value) w.allowed = value end,
    getSensorInformation = function()
      local function grade(name, tier)
        return name .. " Field Grade: " .. (w.formed and ("Crude§r (§e" .. tier .. "§r)") or "None")
      end
      local lines = {
        "§aProgress: 0 s", grade("Spacetime Compression", w.compression or 9), grade("Time Dilation", 1),
        grade("Stabilisation", 9), "§6§m-----------------§r§6 Internal Storage §m----------------",
      }
      for fluid, label in pairs(LABELS) do
        table.insert(lines, "§9" .. label .. "§r : §c" .. grouped(w.stored[fluid]))
      end
      table.insert(lines, "§9Astral Array Fabricators§r : §c" .. grouped(w.arrays))
      return lines
    end,
  })

  w.database = proxy({set = function(slot, item, _, nbt)
    w.db[slot] = {item = item, fluid = nbt:match('Fluid:"(.-)"'), label = nbt:match('Name:"(.-)"')}
    return true
  end})
  w.database.address = "01234567-89ab"

  local function paper() return {{label = w.db[1].label}} end
  w.interface = proxy({
    getInterfacePattern = function() return w.pattern end,
    setInterfacePatternInput = function(_, _, entry, size, index)
      assert(size >= 1 and size < 2 ^ 31 and size % 1 == 0, "bad pattern size")
      w.pattern.inputs[index] = {fluid = w.db[entry].fluid, size = size}
    end,
    clearInterfacePatternInput = function(_, index) assert(table.remove(w.pattern.inputs, index)) end,
    setInterfacePatternOutput = function(_, _, entry) w.pattern.outputs[1] = w.db[entry] end,
    clearInterfacePatternOutput = function(_, index) assert(table.remove(w.pattern.outputs, index)) end,
    getFluidsInNetwork = function()
      local list = {}
      for fluid, amount in pairs(w.stock) do
        table.insert(list, {name = fluid, label = LABELS[fluid], amount = amount})
      end
      return list
    end,
    getItemsInNetwork = function(filter) return {{label = filter.label, size = w.items or 0}} end,
    getCpus = function()
      return {{busy = w.job ~= nil, cpu = {
        activeItems = function() return w.job and paper() or {} end,
        pendingItems = function() return {} end,
        cancel = function()
          for _, input in ipairs(w.job.inputs) do
            w.stock[input.fluid] = w.stock[input.fluid] + input.size * w.job.left
          end
          w.job = nil
          return true
        end,
      }}}
    end,
    getCraftables = function()
      return {{request = function(crafts)
        w.requests = w.requests + 1
        assert(crafts >= 1 and crafts % 1 == 0 and crafts < 2 ^ 31, "bad craft count")
        local status = {}
        local inputs = {}
        for index, input in ipairs(w.pattern.inputs) do inputs[index] = {fluid = input.fluid, size = input.size} end
        w.computing = {inputs = inputs, crafts = crafts, status = status, ready = w.now + 2}
        return {
          isComputing = function() return not status.done end,
          hasFailed = function() return status.failed or false, "missing resources?" end,
        }
      end}}
    end,
  })
  w.inventory = proxy({getStackInSlot = function(side)
    if side == 0 then error("invalid slot") end
    if side == 3 and w.planet then return {name = "gregtech:blockDimensionDisplay_" .. w.planet} end
  end})

  w.config = {
    batchSize = 16384000, maxPerRequest = 4e9, targets = {}, maxOverfillPenalty = 0.01, feedStallTimeout = 90,
    startTimeout = 30, fluidLabels = LABELS,
  }
  function w.boot()
    local rate = w.failRate
    w.failRate = 0
    w.control = controllerLib.new(w, w.config, {
      uptime = function() return w.now end,
      log = function(level, message) table.insert(w.logs, level .. ": " .. message) end,
    })
    w.failRate = rate
  end
  function w.run(seconds, stop)
    for _ = 1, seconds do
      w.step()
      w.control:update()
      if stop and stop() then return true end
    end
    return not stop
  end
  function w.runUntil(count, limit)
    assert(w.run(limit or 20000, function() return #w.runs >= count end),
      "only " .. #w.runs .. " runs, state " .. w.control.state .. ": " .. w.control.detail)
  end
  function w.logged(text) return table.concat(w.logs, "\n"):find(text, 1, true) ~= nil end
  w.boot()
  return w
end

local function same(actual, expected, what)
  assert(actual == expected, (what or "value") .. ": got " .. tostring(actual) .. ", expected " .. tostring(expected))
end

local function exactRuns(w)
  for _, run in ipairs(w.runs) do same(run.excess, 0, "excess fluid") end
end

local tests = {
  {"recipe numbers match the GT5U formulas", function()
    same(recipe.forPlanet("Ow").hydrogen, 1e9); same(recipe.forPlanet("DD").helium, 1e10)
    same(recipe.forPlanet("DD").compressionRequired, 8); same(recipe.forPlanet("Mo").compressionRequired, 0)
    same(recipe.forPlanet("Se").compressionRequired, 8); same(recipe.forPlanet("??"), nil)
    same(recipe.parallels(0), 1); same(recipe.parallels(1), 8); same(recipe.parallels(8637), 2097152)
    same(recipe.parallels(99999), 2097152)
    local need = recipe.requirements(recipe.forPlanet("Ow"), 1)
    same(#need, 1); assert(need[1].amount >= 99200 and need[1].amount <= 99201)
    same(recipe.overfillPenalty(1e9, 1e9), 0)
    assert(math.abs(recipe.overfillPenalty(1.01e9, 1e9) - 0.0861) < 0.001)
  end},
  {"sensor parsing handles both section sign encodings", function()
    for _, sign in ipairs({"\194\167", "\167"}) do
      local info = assert(recipe.parseSensor({
        "Time Dilation Field Grade: Crude" .. sign .. "r (" .. sign .. "e3" .. sign .. "r)",
        "Spacetime Compression Field Grade: " .. sign .. "lGallifreyan (9)", "Stabilisation Field Grade: None",
        sign .. "9Hydrogen" .. sign .. "r : " .. sign .. "c1,234,567,890",
        sign .. "9Helium" .. sign .. "r : " .. sign .. "c0",
        sign .. "9Condensed Raw Stellar Plasma Mixture" .. sign .. "r : " .. sign .. "c12",
        sign .. "9Astral Array Fabricators" .. sign .. "r : " .. sign .. "c8,637"}, LABELS))
      same(info.stored.hydrogen, 1234567890); same(info.stored.helium, 0); same(info.stored.rawstarmatter, 12)
      same(info.astralArrays, 8637); same(info.dilation, 2); same(info.compression, 8); same(info.formed, false)
    end
    assert(not recipe.parseSensor({"Progress: 1"}, LABELS))
  end},
  {"splitting never exceeds a deficit", function()
    for _ = 1, 5000 do
      local a, b = math.random(1, 10 ^ 10), math.random(1, 10 ^ 10)
      local size, crafts = feeder.split({{amount = a}, {amount = b}}, math.random(1, 2 ^ 31 - 1), math.random(1, 10 ^ 10))
      assert(size >= 1 and crafts >= 1 and size * crafts <= math.min(a, b))
    end
  end},
  {"hydrogen and helium runs are filled exactly", function()
    local w = newWorld(); w.runUntil(3); exactRuns(w); same(w.runs[1].hydrogen, 1e9); same(w.runs[1].helium, 1e9)
  end},
  {"Deep Dark needs several jobs and is exact", function()
    local w = newWorld({planet = "DD"}); w.runUntil(2); exactRuns(w); same(w.runs[1].hydrogen, 1e10)
  end},
  {"uneven leftovers are topped up, not overfilled", function()
    local w = newWorld({stored = {hydrogen = 123456789, helium = 3, rawstarmatter = 5}})
    w.runUntil(1); exactRuns(w)
  end},
  {"astral arrays switch to stellar plasma", function()
    local w = newWorld({arrays = 500, planet = "Ha"}); w.runUntil(2); exactRuns(w)
    same(w.stock.hydrogen, 1e13); assert(w.runs[1].rawstarmatter > 0)
  end},
  {"batch larger than the hatch still fills exactly", function()
    local w = newWorld({hatchSize = 5e6}); w.runUntil(2); exactRuns(w)
  end},
  {"restarts at random moments never overfill", function()
    for seed = 1, 60 do
      math.randomseed(seed)
      local w = newWorld({hatchSize = math.random(2e6, 6e7), arrays = seed % 3 == 0 and seed or 0})
      for _ = 1, 15 do w.run(math.random(1, 60)); w.boot() end
      w.runUntil(#w.runs + 2); exactRuns(w)
    end
  end},
  {"failing component calls never overfill", function()
    for seed = 1, 40 do
      math.randomseed(seed)
      local w = newWorld({failRate = 0.02})
      w.run(3000)
      w.failRate = 0; w.control:acknowledge()
      w.runUntil(#w.runs + 2); exactRuns(w)
    end
  end},
  {"blocked interface reports an error and recovers", function()
    local w = newWorld({connected = false}); w.run(300)
    same(w.control.state, "error"); same(w.requests, 1); assert(w.logged("Fluid stopped arriving"))
    w.connected = true; w.control:acknowledge(); w.runUntil(1); exactRuns(w)
  end},
  {"refused crafting jobs end in an error", function()
    local w = newWorld({refuse = true}); w.run(300); same(w.control.state, "error"); same(w.requests, 3)
  end},
  {"missing fluid waits without ordering", function()
    local w = newWorld({stock = {hydrogen = 1e13, helium = 5, rawstarmatter = 0}}); w.run(200)
    same(w.requests, 0); assert(w.control.detail:find("Not enough Helium"))
    w.stock.helium = 1e10; w.runUntil(1)
  end},
  {"missing power warns once and starts when it returns", function()
    local w = newWorld({power = false}); w.run(1000); same(w.control.state, "start")
    local _, count = table.concat(w.logs, "\n"):gsub("too little EU", ""); same(count, 1)
    w.power = true; w.runUntil(1); exactRuns(w)
  end},
  {"planet swapped for a bigger one while waiting for power", function()
    local w = newWorld({power = false}); w.run(1000); w.planet = "DD"; w.power = true; w.runUntil(1)
    same(w.runs[1].hydrogen, 1e10); exactRuns(w)
  end},
  {"overfilled EOH is not started", function()
    local w = newWorld({stored = {hydrogen = 2e9, helium = 0, rawstarmatter = 0}}); w.run(200)
    same(w.control.state, "error"); same(#w.runs, 0); same(w.requests, 0)
  end},
  {"missing planet, structure or casing tier waits", function()
    local w = newWorld(); w.planet = nil; w.run(60); assert(w.control.detail:find("No planet"))
    w.planet = "DD"; w.compression = 8; w.run(60); assert(w.control.detail:find("tier 9, EOH has 8"))
    w.formed = false; w.run(60); assert(w.control.detail:find("not formed")); same(w.requests, 0)
  end},
  {"targets stop and start production", function()
    local w = newWorld({items = 100})
    w.config.targets = {{type = "item", name = "Naquadah Dust", below = 50}, {type = "fluid", name = "helium", below = 1}}
    w.run(200); same(w.requests, 0); w.items = 10; w.runUntil(1)
  end},
  {"pause and redstone hold the next run", function()
    local w = newWorld(); w.runUntil(1); w.control:togglePause(); w.run(1000); same(#w.runs, 1)
    w.control:togglePause(); w.runUntil(2)
    w.hasSignal = function() return false end; w.boot(); w.run(1000); same(#w.runs, 2)
  end},
  {"power button during a run stops afterwards", function()
    local w = newWorld(); w.runUntil(1); w.run(5); w.allowed = false; w.run(500)
    same(#w.runs, 1); same(w.control.state, "error"); w.control:acknowledge(); w.runUntil(2)
  end},
  {"starting the program during a run waits for its end", function()
    local w = newWorld({maximum = 40}); w.run(30); same(w.control.state, "running"); same(w.requests, 0); w.runUntil(1)
  end},
}

local only, failures = arg[1], 0
for _, test in ipairs(tests) do
  if not only or test[1]:find(only, 1, true) then
    local ok, problem = xpcall(test[2], debug.traceback)
    print((ok and "ok    " or "FAIL  ") .. test[1])
    if not ok then failures = failures + 1; print(problem) end
  end
end
print(failures == 0 and "all passed" or failures .. " failed")
os.exit(failures == 0 and 0 or 1)
