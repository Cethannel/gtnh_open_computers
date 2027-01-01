-- Eye of Harmony control for GTNH 2.7.4. Run it from its own folder, see README.md.
local component = require("component")
local computer = require("computer")
local event = require("event")
local filesystem = require("filesystem")
local keyboard = require("keyboard")
local sides = require("sides")
local term = require("term")
local unicode = require("unicode")

-- OpenOS caches modules, so edits would otherwise only apply after a reboot.
for _, name in ipairs({"config", "lib.recipe", "lib.feeder", "lib.controller"}) do
  package.loaded[name] = nil
end
local config = require("config")
local controllerLib = require("lib.controller")

local gpu = component.gpu
local LOG_LINES = 10
local logLines = {}

local COLORS = {info = 0xFFFFFF, warning = 0xFFCC00, error = 0xFF4040}
local STATE_NAMES = {
  settle = "Checking stored fluids", plan = "Waiting", request = "Ordering fluids", feed = "Filling",
  start = "Starting", running = "Running", error = "ERROR - press Enter to retry",
}

---Real time, which OpenComputers only exposes through file timestamps.
local function timestamp()
  local path = "/tmp/eoh-clock"
  local file = io.open(path, "w")
  if not file then return "" end
  file:write(" ")
  file:close()
  return os.date("%Y-%m-%d %H:%M:%S", math.floor(filesystem.lastModified(path) / 1000)) .. " UTC"
end

local function log(level, message)
  table.insert(logLines, {level = level, text = timestamp():sub(12, 19) .. " " .. message})
  if #logLines > LOG_LINES then table.remove(logLines, 1) end
  if level == "error" then computer.beep(1000, 0.5) end

  if config.logFile then
    local file = io.open(config.logFile, "a")
    if file then
      file:write(timestamp(), " [", level, "] ", message, "\n")
      file:close()
    end
  end
end

---Proxy of a component by address prefix, or the only one of its type.
local function connect(kind, address, setting)
  if address then
    local full = component.get(address, kind)
    return component.proxy(assert(full, "No " .. kind .. " with address " .. address))
  end

  local found
  for candidate in component.list(kind, true) do
    assert(not found, "Several " .. kind .. " components connected, set " .. setting .. " in config.lua")
    found = candidate
  end
  return component.proxy(assert(found, "No " .. kind .. " connected, see README.md"))
end

local function optional(kind)
  return component.isAvailable(kind) and component[kind] or nil
end

local function formatDuration(ticks)
  local seconds = math.floor(ticks / 20)
  return string.format("%d:%02d:%02d", math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
end

local function bar(fraction, width)
  local filled = math.floor(math.max(0, math.min(1, fraction)) * width)
  return "[" .. ("#"):rep(filled) .. ("-"):rep(width - filled) .. "]"
end

local function draw(control)
  local width, height = gpu.getResolution()
  local row = 0
  local function line(text, color)
    row = row + 1
    if row > height then return end
    gpu.setForeground(color or COLORS.info)
    gpu.set(1, row, unicode.sub(text .. (" "):rep(width), 1, width))
  end

  local plan, info = control.plan, control.info
  line("Eye of Harmony Control" .. (control.paused and "   [PAUSED]" or ""), 0x66CCFF)
  line("")
  line("Status:  " .. STATE_NAMES[control.state], control.state == "error" and COLORS.error or 0x66FF66)
  line("         " .. control.detail)

  if plan then
    line(string.format("Recipe:  %s (%s), %d parallel, %.0f%% success chance",
      plan.recipe.name, plan.recipe.planet, plan.parallels, plan.chance * 100))
  else
    line("Recipe:  -")
  end
  line("Runs:    " .. control.cycles .. " finished since start")
  line("")

  if control.state == "running" then
    local progress, maximum = control.progress or 0, math.max(control.maxProgress or 1, 1)
    line(string.format("%s %5.1f%%   %s left", bar(progress / maximum, 40), progress / maximum * 100,
      formatDuration(maximum - progress)))
    line(string.format("Chance %s   Yield %s   %s",
      info and info.chanceText or "-", info and info.yieldText or "-", info and info.euText or ""))
  else
    for index = 1, 2 do
      local need = plan and info and plan.requirements[index]
      if need then
        local stored = info.stored[need.fluid]
        line(string.format("%s %5.1f%%   %s", bar(stored / need.amount, 40), stored / need.amount * 100,
          config.fluidLabels[need.fluid]))
      else
        line("")
      end
    end
  end

  line("")
  for index = 1, LOG_LINES do
    local entry = logLines[index]
    line(entry and entry.text or "", entry and COLORS[entry.level])
  end
  line("")
  line("[Q] Quit   [P] Pause after this run   [Enter] Retry after an error", 0x999999)
end

---Function telling whether the configured side has a redstone signal, or nil if not configured.
local function redstoneSwitch()
  if not config.redstoneSide then return nil end
  local side = assert(sides[config.redstoneSide], "Unknown redstoneSide " .. tostring(config.redstoneSide))
  local redstone = connect("redstone", config.redstoneAddress, "redstoneAddress")
  return function() return redstone.getInput(side) > 0 end
end

local function run()
  local control = controllerLib.new({
    machine = connect("gt_machine", config.machineAddress, "machineAddress"),
    interface = connect("me_interface", config.interfaceAddress, "interfaceAddress"),
    database = connect("database", config.databaseAddress, "databaseAddress"),
    hasSignal = redstoneSwitch(),
    inventory = optional("inventory_controller"),
  }, config, {uptime = computer.uptime, log = log})

  term.clear()
  local ok, problem = xpcall(function()
    while true do
      control:update()
      draw(control)

      local name, _, _, key = event.pull(1)
      if name == "interrupted" then return end
      if name == "key_down" then
        if key == keyboard.keys.q then return end
        if key == keyboard.keys.p then control:togglePause() end
        if key == keyboard.keys.enter then control:acknowledge() end
      end
    end
  end, debug.traceback)

  control:shutdown()
  gpu.setForeground(COLORS.info)
  term.clear()
  if not ok and not tostring(problem):find("interrupted") then error(problem, 0) end
end

run()
