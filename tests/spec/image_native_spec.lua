---@diagnostic disable: missing-fields, need-check-nil
local MiniTest = require("mini.test")
local jove = require("jove")
local image = require("jove.ui.image")
local native = require("jove.ui.image.native")
local output = require("jove.output")
local state = require("jove.state")
local cell = require("jove.cell")

local defaults = vim.deepcopy(jove.config.output)
local ui_defaults = vim.deepcopy(jove.config.ui)
local original_impl = {
  api = native._impl.api,
  cell_pixels = native._impl.cell_pixels,
  screenpos = native._impl.screenpos,
}

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      jove.config.output = vim.deepcopy(defaults)
      jove.config.ui = vim.deepcopy(ui_defaults)
    end,
    post_case = function()
      native._impl.api = original_impl.api
      native._impl.cell_pixels = original_impl.cell_pixels
      native._impl.screenpos = original_impl.screenpos
      jove.config.output = vim.deepcopy(defaults)
      jove.config.ui = vim.deepcopy(ui_defaults)
      pcall(vim.cmd, "silent! only")
    end,
  },
})

---@param value integer
---@return string
local function uint32(value)
  local b1 = math.floor(value / 16777216) % 256
  local b2 = math.floor(value / 65536) % 256
  local b3 = math.floor(value / 256) % 256
  return string.char(b1, b2, b3, value % 256)
end

---@param width integer
---@param height integer
---@return string
local function png(width, height)
  return "\137PNG\r\n\26\n" .. string.rep("\0", 8) .. uint32(width) .. uint32(height) .. "\0"
end

---@param supported boolean?
---@return table
local function stub_native(supported)
  local stub = { calls = {}, deleted = {}, next_id = 0, row_offset = 0 }
  local api = {}
  function api._supported()
    return supported ~= false
  end
  function api.set(data_or_id, opts)
    local id = data_or_id
    if type(data_or_id) == "string" then
      stub.next_id = stub.next_id + 1
      id = stub.next_id
    end
    stub.calls[#stub.calls + 1] = { id = id, data = data_or_id, opts = vim.deepcopy(opts) }
    if stub.fail_create and type(data_or_id) == "string" then
      error("native display failed")
    end
    if stub.invalid_id and type(data_or_id) == "string" then
      return nil
    end
    return id
  end
  function api.del(id)
    stub.deleted[#stub.deleted + 1] = id
    return true
  end
  native._impl.api = function()
    return api
  end
  native._impl.cell_pixels = function()
    return 10, 20
  end
  native._impl.screenpos = function(_, lnum, col)
    return { row = lnum + stub.row_offset, col = col }
  end
  return stub
end

---@param lines string[]
---@return integer
local function make_buffer(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  state.get(buf).path = "fake.ipynb"
  vim.api.nvim_set_current_buf(buf)
  return buf
end

---@param buf integer
local function release_buffer(buf)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end

---@param buf integer
---@param hash string
---@return table
local function output_entry(buf, hash)
  return state.peek(buf).outputs[hash]
end

---@param line table
---@return string
local function line_text(line)
  local parts = {}
  for _, segment in ipairs(line) do
    parts[#parts + 1] = segment[1]
  end
  return table.concat(parts)
end

T["native PNG uses reserved virtual rows, updates its position, and closes"] = function()
  local stub = stub_native()
  jove.config.output.image_max_height = 4
  local buf = make_buffer({ "# %% a", "plt.plot()" })
  local hash = cell.all(buf)[1].hash
  local end_lnum = cell.all(buf)[1].end_lnum
  local data = png(100, 400)

  output.push(
    buf,
    hash,
    { kind = "display_data", mime = { ["image/png"] = vim.base64.encode(data) } }
  )

  MiniTest.expect.equality(
    vim.wait(1000, function()
      return #stub.calls == 1
    end, 10),
    true
  )
  MiniTest.expect.equality(stub.calls[1].data, data)
  MiniTest.expect.equality(stub.calls[1].opts, {
    row = end_lnum + 2,
    col = 1,
    width = 2,
    height = 4,
    zindex = 50,
  })
  local entry = output_entry(buf, hash)
  local ext =
    vim.api.nvim_buf_get_extmark_by_id(buf, output.ns, entry.extmark_id, { details = true })
  MiniTest.expect.equality(#ext[3].virt_lines, 6)
  for index = 2, 5 do
    MiniTest.expect.equality(ext[3].virt_lines[index], { { "" } })
  end

  stub.row_offset = 3
  image.schedule_refresh()
  MiniTest.expect.equality(
    vim.wait(1000, function()
      return #stub.calls == 2
    end, 10),
    true
  )
  MiniTest.expect.equality(stub.calls[2].id, stub.calls[1].id)
  MiniTest.expect.equality(stub.calls[2].opts.row, end_lnum + 5)

  image.clear(buf, hash)
  MiniTest.expect.equality(stub.deleted, { stub.calls[1].id })
  release_buffer(buf)
end

T["native output viewer reserves real buffer rows"] = function()
  stub_native()
  jove.config.output.image_max_height = 3
  local buf = make_buffer({ "# %% a", "plt.plot()" })
  local hash = cell.all(buf)[1].hash
  output.push(buf, hash, {
    kind = "display_data",
    mime = { ["image/png"] = vim.base64.encode(png(100, 400)) },
  })
  output.push(buf, hash, { kind = "stream", mime = { ["text/plain"] = "note" } })

  local win = output.open_float(buf, 1)
  MiniTest.expect.equality(win ~= nil, true)
  local fbuf = vim.api.nvim_win_get_buf(win)
  MiniTest.expect.equality(vim.api.nvim_buf_get_lines(fbuf, 0, -1, false), { "", "", "", "note" })

  vim.api.nvim_win_close(win, true)
  release_buffer(buf)
end

T["JPEG without a text representation keeps its placeholder"] = function()
  local stub = stub_native()
  local buf = make_buffer({ "# %% a", "plt.plot()" })
  local hash = cell.all(buf)[1].hash

  output.push(buf, hash, { kind = "display_data", mime = { ["image/jpeg"] = "AAAA" } })

  local entry = output_entry(buf, hash)
  local ext =
    vim.api.nvim_buf_get_extmark_by_id(buf, output.ns, entry.extmark_id, { details = true })
  MiniTest.expect.equality(ext[3].virt_lines[2][2][1], "[image: image/jpeg]")
  MiniTest.expect.equality(#stub.calls, 0)
  release_buffer(buf)
end

T["unsupported terminal restores bundled PNG text"] = function()
  local native_stub = stub_native(false)
  local buf = make_buffer({ "# %% b", "plt.plot()" })
  local hash = cell.all(buf)[1].hash
  output.push(buf, hash, {
    kind = "display_data",
    mime = { ["image/png"] = vim.base64.encode(png(1, 1)), ["text/plain"] = "plot" },
  })
  MiniTest.expect.equality(#native_stub.calls, 0)
  local ext = vim.api.nvim_buf_get_extmark_by_id(
    buf,
    output.ns,
    output_entry(buf, hash).extmark_id,
    { details = true }
  )
  MiniTest.expect.equality(line_text(ext[3].virt_lines[2]):find("plot", 1, true) ~= nil, true)
  release_buffer(buf)
end

T["native placement follows the last wrapped row across chrome layouts"] = function()
  local cases = {
    { inside = false, borders = true, header = true, row_delta = 3 },
    { inside = true, borders = true, header = true, row_delta = 2 },
    { inside = false, borders = false, header = true, row_delta = 2 },
    { inside = false, borders = true, header = false, row_delta = 2 },
  }
  for _, case in ipairs(cases) do
    local stub = stub_native()
    native._impl.screenpos = original_impl.screenpos
    jove.config.output.inside_border = case.inside
    jove.config.output.header = case.header
    jove.config.output.image_max_height = 2
    jove.config.ui.borders = case.borders
    local anchor_line = string.rep("x", vim.api.nvim_win_get_width(0) + 10)
    local buf = make_buffer({ "# %% a", anchor_line, "# %% b", "print(1)" })
    vim.wo.wrap = true
    require("jove.ui.chrome").attach(buf)
    local hash = cell.all(buf)[1].hash
    output.push(buf, hash, {
      kind = "display_data",
      mime = { ["image/png"] = vim.base64.encode(png(100, 400)) },
    })

    MiniTest.expect.equality(
      vim.wait(1000, function()
        return #stub.calls >= 1
      end, 10),
      true
    )
    local anchor = vim.fn.screenpos(vim.api.nvim_get_current_win(), 2, #anchor_line)
    MiniTest.expect.equality(anchor.row > vim.fn.screenpos(0, 2, 1).row, true)
    MiniTest.expect.equality(stub.calls[1].opts.row, anchor.row + case.row_delta)
    release_buffer(buf)
  end
end

T["multiple native viewer images keep non-overlapping adjusted rows"] = function()
  local stub = stub_native()
  jove.config.output.image_max_height = 2
  local fbuf = make_buffer({ "first", "second" })
  local images = {
    { index = 1, chunk = { mime = "image/png", data = vim.base64.encode(png(100, 400)) } },
    { index = 2, chunk = { mime = "image/png", data = vim.base64.encode(png(101, 400)) } },
  }

  local handles = image.render(fbuf, "two", images, {
    base_row = 0,
    buffer_lines = true,
    win = vim.api.nvim_get_current_win(),
  })

  MiniTest.expect.equality(handles[1].actual_lnum, 1)
  MiniTest.expect.equality(handles[2].actual_lnum, 3)
  MiniTest.expect.equality(vim.api.nvim_buf_line_count(fbuf), 4)
  MiniTest.expect.equality(
    vim.wait(1000, function()
      return #stub.calls >= 2
    end, 10),
    true
  )
  local rows = { stub.calls[1].opts.row, stub.calls[2].opts.row }
  table.sort(rows)
  MiniTest.expect.equality(rows, { 1, 3 })
  image.clear(fbuf, "two")
  release_buffer(fbuf)
end

T["native-only display failure restores the bundled text representation"] = function()
  local stub = stub_native()
  stub.invalid_id = true
  jove.config.output.image_max_height = 2
  local buf = make_buffer({ "# %% a", "plt.plot()" })
  local hash = cell.all(buf)[1].hash

  output.push(buf, hash, {
    kind = "display_data",
    mime = {
      ["image/png"] = vim.base64.encode(png(100, 400)),
      ["text/plain"] = "<Figure size 100x100>",
    },
  })

  MiniTest.expect.equality(
    vim.wait(1000, function()
      local entry = output_entry(buf, hash)
      if not entry.extmark_id then
        return false
      end
      local ext =
        vim.api.nvim_buf_get_extmark_by_id(buf, output.ns, entry.extmark_id, { details = true })
      for _, line in ipairs(ext[3].virt_lines) do
        if line_text(line):find("<Figure size 100x100>", 1, true) then
          return true
        end
      end
      return false
    end, 10),
    true
  )
  release_buffer(buf)
end

T["native viewer display failure restores its placeholder"] = function()
  local stub = stub_native()
  stub.invalid_id = true
  jove.config.output.image_max_height = 3
  local fbuf = make_buffer({ "first" })
  image.render(fbuf, "viewer-failure", {
    { index = 1, chunk = { mime = "image/png", data = vim.base64.encode(png(100, 400)) } },
  }, { base_row = 0, buffer_lines = true, win = vim.api.nvim_get_current_win() })

  MiniTest.expect.equality(
    vim.wait(1000, function()
      return vim.api.nvim_buf_get_lines(fbuf, 0, 1, false)[1] == "[image: image/png]"
    end, 10),
    true
  )
  MiniTest.expect.equality(vim.api.nvim_buf_line_count(fbuf), 1)
  release_buffer(fbuf)
end

T["a second notebook window restores the placeholder"] = function()
  local native_stub = stub_native()
  local buf = make_buffer({ "# %% a", "plt.plot()" })
  local hash = cell.all(buf)[1].hash
  output.push(buf, hash, {
    kind = "display_data",
    mime = { ["image/png"] = vim.base64.encode(png(1, 1)) },
  })
  MiniTest.expect.equality(
    vim.wait(1000, function()
      return #native_stub.calls == 1
    end, 10),
    true
  )

  vim.cmd("vsplit")
  image.schedule_refresh()
  MiniTest.expect.equality(
    vim.wait(1000, function()
      local ext = vim.api.nvim_buf_get_extmark_by_id(
        buf,
        output.ns,
        output_entry(buf, hash).extmark_id,
        { details = true }
      )
      return line_text(ext[3].virt_lines[2]):find("[image: image/png]", 1, true) ~= nil
    end, 10),
    true
  )
  MiniTest.expect.equality(#native_stub.deleted, 1)
  vim.api.nvim_win_close(0, true)
  MiniTest.expect.equality(
    vim.wait(1000, function()
      return native_stub.next_id == 2
    end, 10),
    true
  )
  release_buffer(buf)
end

T["disabled images do not invoke the native API"] = function()
  local native_stub = stub_native()
  jove.config.output.images = false
  local buf = make_buffer({ "# %% a", "plt.plot()" })
  local hash = cell.all(buf)[1].hash

  output.push(buf, hash, {
    kind = "display_data",
    mime = { ["image/png"] = vim.base64.encode(png(1, 1)) },
  })
  vim.wait(20)

  MiniTest.expect.equality(#native_stub.calls, 0)
  release_buffer(buf)
end

return T
