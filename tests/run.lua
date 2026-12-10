local root = debug.getinfo(1, "S").source:sub(2):match("^(.*[/])") or ""
package.path = root
  .. "../lua/?.lua;"
  .. root
  .. "../lua/?/init.lua;"
  .. root
  .. "?.lua;"
  .. package.path

local fixtures = root .. "fixtures/1.0"
local suites = require("conformance").run(fixtures)
suites[#suites + 1] = require("regressions").run(fixtures)
if vim then
  local integrity =
    require("conformance").fixture_integrity(fixtures, root .. "../../openui/spec/fixtures/1.0")
  if integrity then
    suites[#suites + 1] = integrity
  end
  suites[#suites + 1] = require("render").run(fixtures)
  if vim.fn.executable("luajit") == 1 then
    local result = vim.system({ "luajit", root .. "standalone.lua" }, { text = true }):wait()
    local passed = result.code == 0
    if not passed then
      io.stderr:write(result.stderr, result.stdout)
    end
    suites[#suites + 1] = { name = "Standalone LuaJIT core", passed = passed and 1 or 0, total = 1 }
  else
    print("Standalone LuaJIT core: skipped (luajit not found on PATH)")
  end
end

local failed = false
for _, suite in ipairs(suites) do
  print(("%s: %d/%d passed"):format(suite.name, suite.passed, suite.total))
  failed = failed or suite.passed ~= suite.total
end
if failed then
  os.exit(1)
end
