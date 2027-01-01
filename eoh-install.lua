-- Installs or updates the Eye of Harmony control program from its public GitHub repository.
-- Usage: eoh-install [USER/REPO [BRANCH]]
local component = require("component")
local filesystem = require("filesystem")
local internet = require("internet")

local REPOSITORY = "Cethannel/gtnh_open_computers"
local BRANCH = "master"
local TARGET = "/home/eoh/"
local FILES = {"main.lua", "config.lua", "lib/recipe.lua", "lib/feeder.lua", "lib/controller.lua"}

local function fail(message)
  io.stderr:write(message .. "\n")
  os.exit(1)
end

local function download(url)
  local chunks = {}
  for chunk in internet.request(url) do table.insert(chunks, chunk) end
  return table.concat(chunks)
end

local function save(path, content)
  local file = assert(io.open(path, "w"))
  local ok, reason = file:write(content)
  if ok then ok, reason = file:flush() end
  file:close()
  assert(ok, reason)
end

local repository, branch = ...
repository, branch = repository or REPOSITORY, branch or BRANCH
if not repository:match("^[%w_.-]+/[%w_.-]+$") then
  fail("Usage: eoh-install [USER/REPO [BRANCH]]")
end
if not component.isAvailable("internet") then
  fail("This computer needs an Internet Card")
end

-- Download and check everything first, so a lost connection cannot leave a half updated program.
local base = "https://raw.githubusercontent.com/" .. repository .. "/" .. branch .. "/eoh/"
local contents = {}
for _, name in ipairs(FILES) do
  print("Downloading " .. name)
  local ok, result = pcall(download, base .. name)
  if not ok then
    fail("Could not download " .. base .. name .. "\n" .. tostring(result) .. "\nNothing was changed.")
  end
  local valid, problem = load(result, "=" .. name)
  if result == "" or not valid then
    fail(name .. " is empty or damaged: " .. tostring(problem) .. "\nNothing was changed.")
  end
  contents[name] = result
end

local hadConfig = filesystem.exists(TARGET .. "config.lua")
filesystem.makeDirectory(TARGET .. "lib")
for _, name in ipairs(FILES) do
  -- Never touch the user's settings. The new defaults go next to them.
  local path = TARGET .. (name == "config.lua" and hadConfig and "config.default.lua" or name)
  local ok, problem = pcall(save, path, contents[name])
  if not ok then fail("Could not write " .. path .. ": " .. tostring(problem) .. "\nRun the installer again.") end
end

if hadConfig then
  print("Updated. Your config.lua was kept, the current defaults are in config.default.lua.")
else
  print("Installed. Next:\n  cd /home/eoh\n  edit config.lua\n  main")
end
