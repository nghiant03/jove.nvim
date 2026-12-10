local MiniTest = require("mini.test")
local health = require("jove.health")

local T = MiniTest.new_set()

---@param fn fun()
---@return table calls  -- {start = {...}, ok = {...}, ...} lists of messages
local function capture_health(fn)
  local calls = { start = {}, ok = {}, info = {}, warn = {}, error = {} }
  local orig = {}
  for k in pairs(calls) do
    orig[k] = vim.health[k]
    vim.health[k] = function(msg)
      calls[k][#calls[k] + 1] = msg
    end
  end
  local _, err = pcall(fn)
  for k, f in pairs(orig) do
    vim.health[k] = f
  end
  MiniTest.expect.equality(err == nil, true)
  return calls
end

T["check"] = MiniTest.new_set()

T["check"]["runs headless without error and emits a jove section"] = function()
  local calls = capture_health(function()
    health.check()
  end)
  MiniTest.expect.equality(calls.start, { "jove" })
  MiniTest.expect.equality(#calls.ok >= 3, true)
end

T["check"]["reports image backend availability without WARN or ERROR"] = function()
  local calls = capture_health(function()
    health.check()
  end)
  for _, msg in ipairs(calls.ok) do
    if msg:find("vim.ui.img", 1, true) then
      return
    end
  end
  for _, msg in ipairs(calls.info) do
    if msg:find("vim.ui.img", 1, true) then
      return
    end
  end
  error("no native image status emitted")
end

T["check_import_result"] = MiniTest.new_set()

T["check_import_result"]["code 0 then ok"] = function()
  local status, detail = health.check_import_result(0, "")
  MiniTest.expect.equality(status, "ok")
  MiniTest.expect.equality(detail, "jupyter_client + ipykernel importable")
end

T["check_import_result"]["failure then missing with stderr detail"] = function()
  local status, detail = health.check_import_result(1, "ModuleNotFoundError: no module named x")
  MiniTest.expect.equality(status, "missing")
  MiniTest.expect.equality(detail, "ModuleNotFoundError: no module named x")

  local status2, detail2 = health.check_import_result(1, "")
  MiniTest.expect.equality(status2, "missing")
  MiniTest.expect.equality(detail2, "import failed")

  local status3 = health.check_import_result(nil, "")
  MiniTest.expect.equality(status3, "missing")
end

return T
