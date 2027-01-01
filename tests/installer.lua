-- Runs eoh-install.lua with a fake disk and fake downloads. From the repository root: lua tests/installer.lua
local installer = assert(loadfile("eoh-install.lua"))
local realOpen = io.open

local function readLocal(path)
  local file = realOpen(path)
  if not file then return nil end
  local content = file:read("*a")
  file:close()
  return content
end

---@return boolean success, string output
local function install(disk, options, ...)
  options = options or {}
  local output = {}
  local env = setmetatable({
    print = function(text) table.insert(output, text) end,
    os = {exit = function(code) error({code = code}) end},
    io = {
      stderr = {write = function(_, text) table.insert(output, text) end},
      open = function(path)
        if options.full == path then return nil, "not enough space" end
        return {
          write = function(_, text) disk[path] = text; return true end,
          flush = function() return true end, close = function() end,
        }
      end,
    },
    require = function(name)
      return ({
        component = {isAvailable = function() return not options.noCard end},
        filesystem = {
          exists = function(path) return disk[path] ~= nil end,
          makeDirectory = function(path) disk.directory = path end,
        },
        internet = {request = function(url)
          local path = url:match("^https://raw%.githubusercontent%.com/me/my%-repo/main/(.+)$")
            or url:match("^https://raw%.githubusercontent%.com/Cethannel/gtnh_open_computers/master/(.+)$")
          local content = path and readLocal(path)
          if options.replace and url:find(options.replace, 1, true) then content = options.with end
          local position = 1
          return function()
            if not content then error(url) end
            if position > #content then return nil end
            local chunk = content:sub(position, position + 999)
            position = position + 1000
            return chunk
          end
        end},
      })[name]
    end,
  }, {__index = _G})

  debug.setupvalue(installer, 1, env)
  local ok, problem = pcall(installer, ...)
  assert(ok or type(problem) == "table", problem)
  return ok, table.concat(output, "\n")
end

local function count(disk)
  local total = 0
  for _ in pairs(disk) do total = total + 1 end
  return total
end

-- Fresh install: byte-identical files, and main.lua finds every module it needs
local disk = {}
assert(install(disk))
assert(disk.directory == "/home/eoh/lib")
for _, name in ipairs({"main.lua", "config.lua", "lib/recipe.lua", "lib/feeder.lua", "lib/controller.lua"}) do
  assert(disk["/home/eoh/" .. name] == readLocal("eoh/" .. name), name)
  for module in disk["/home/eoh/" .. name]:gmatch('require%("(lib%.[%w_]+)"%)') do
    assert(disk["/home/eoh/" .. module:gsub("%.", "/") .. ".lua"], "not installed: " .. module)
  end
end
assert(count(disk) == 6)

-- Update: program replaced, settings kept
disk["/home/eoh/config.lua"], disk["/home/eoh/main.lua"] = "my settings", "old"
assert(install(disk, nil, "me/my-repo", "main"))
assert(disk["/home/eoh/config.lua"] == "my settings")
assert(disk["/home/eoh/config.default.lua"] == readLocal("eoh/config.lua"))
assert(disk["/home/eoh/main.lua"] == readLocal("eoh/main.lua"))

-- Failures before writing leave the disk alone
for _, case in ipairs({
  {{}, "someone/else", "Could not download"},
  {{}, "me/my-repo", "Could not download", "no-such-branch"},
  {{replace = "controller.lua", with = "<html>"}, nil, "damaged"},
  {{replace = "controller.lua", with = ""}, nil, "empty"},
  {{noCard = true}, nil, "Internet Card"},
  {{}, "https://github.com/me/my-repo", "Usage"},
}) do
  local untouched = {}
  local ok, output = install(untouched, case[1], case[2], case[4])
  assert(not ok and output:find(case[3], 1, true), output)
  assert(count(untouched) == 0, case[3])
end

-- A full disk is reported
local ok, output = install({}, {full = "/home/eoh/lib/feeder.lua"})
assert(not ok and output:find("not enough space", 1, true), output)

print("installer: all passed")
