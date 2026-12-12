local root = debug.getinfo(1, "S").source:sub(2):match("^(.*[/])") or ""
package.path = root
  .. "../lua/?.lua;"
  .. root
  .. "../lua/?/init.lua;"
  .. root
  .. "?.lua;"
  .. package.path

local fixtures = root .. "fixtures/1.0"
local conformance = require("conformance")

local function standard_suites()
  local results = conformance.run(fixtures)
  results[#results + 1] = require("regressions").run(fixtures)
  if vim then
    local upstream = root .. "../../openui"
    if vim.uv.fs_stat(upstream .. "/spec/fixtures/1.0") then
      results[#results + 1] = conformance.fixture_integrity(fixtures, upstream)
    else
      print("Official fixture integrity: skipped (sibling OpenUI fixtures absent)")
    end
    results[#results + 1] = require("render").run(fixtures)
    if vim.fn.executable("luajit") == 1 then
      local result = vim.system({ "luajit", root .. "standalone.lua" }, { text = true }):wait()
      local passed = result.code == 0
      -- Forward diagnostics even when LuaJIT exits successfully.
      io.stderr:write(result.stderr, result.stdout)
      results[#results + 1] =
        { name = "Standalone LuaJIT core", passed = passed and 1 or 0, total = 1 }
    else
      print("Standalone LuaJIT core: skipped (luajit not found on PATH)")
    end
  end
  return results
end

local suites
if arg and arg[1] == "--fixture-integrity" then
  assert(vim, "Fixture integrity requires Neovim")
  local upstream = assert(arg[2], "Provide the pinned OpenUI checkout path")
  suites = { conformance.fixture_integrity(fixtures, upstream) }
else
  suites = standard_suites()
end

local failed = false
for _, suite in ipairs(suites) do
  print(("%s: %d/%d passed"):format(suite.name, suite.passed, suite.total))
  failed = failed or suite.passed ~= suite.total
end
if failed then
  os.exit(1)
end
