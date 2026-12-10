local native = require("jove.ui.image.native")

local M = {}

-- Retry temporarily ambiguous placements once the split closes.
local split_cells = {}

---@type table<integer, table<string, table<string, table>>>
local placed = {}

---@type table<integer, table<table, boolean>>
local native_failed = {}

local group = nil
local refresh_pending = false

local function native_failure(buf, cell_hash, handle, reason)
  if reason ~= "multiple_windows" then
    native_failed[buf] = native_failed[buf] or setmetatable({}, { __mode = "k" })
    native_failed[buf][handle.chunk] = true
  end
  local for_cell = placed[buf] and placed[buf][cell_hash]
  if for_cell then
    for key, value in pairs(for_cell) do
      if value == handle then
        for_cell[key] = nil
        break
      end
    end
  end
  handle:close()
  if handle.buffer_lines and handle.actual_lnum and vim.api.nvim_buf_is_valid(buf) then
    local row = handle.actual_lnum
    local delta = handle.height - 1
    pcall(vim.api.nvim_buf_set_lines, buf, row - 1, row + delta, false, {
      handle.fallback,
    })
    if for_cell then
      for _, other in pairs(for_cell) do
        if other.native and other.actual_lnum and other.actual_lnum > row then
          other.actual_lnum = other.actual_lnum - delta
        end
      end
    end
    M.schedule_refresh()
    return
  end
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(buf) then
      require("jove.output").refresh_cell(buf, cell_hash)
    end
  end)
end

local function refresh()
  refresh_pending = false
  for buf, cells in pairs(split_cells) do
    if #vim.fn.win_findbuf(buf) == 1 then
      split_cells[buf] = nil
      for hash in pairs(cells) do
        require("jove.output").refresh_cell(buf, hash)
      end
    end
  end
  local targets = {}
  for buf, for_buf in pairs(placed) do
    if vim.api.nvim_buf_is_valid(buf) then
      for cell_hash, for_cell in pairs(for_buf) do
        for _, handle in pairs(for_cell) do
          if type(handle) == "table" and handle.native then
            targets[#targets + 1] = { buf = buf, cell_hash = cell_hash, handle = handle }
          end
        end
      end
    end
  end
  for _, target in ipairs(targets) do
    local result = native.refresh(target.handle)
    if result == false or type(result) == "string" then
      native_failure(target.buf, target.cell_hash, target.handle, result)
    end
  end
end

function M.schedule_refresh()
  if refresh_pending then
    return
  end
  refresh_pending = true
  vim.schedule(refresh)
end

local function ensure_wipeout_cleanup()
  if group then
    return
  end
  group = vim.api.nvim_create_augroup("jove_image", { clear = true })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    pattern = "*",
    callback = function(ev)
      M.clear(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd({
    "BufWinEnter",
    "BufWinLeave",
    "TextChanged",
    "TextChangedI",
    "TabEnter",
    "VimResized",
    "WinClosed",
    "WinEnter",
    "WinResized",
    "WinScrolled",
  }, {
    group = group,
    callback = M.schedule_refresh,
  })
end

---@return table?
function M.native_available()
  return native.available()
end

---@return boolean
function M.native_supported()
  return native.supported()
end

---@return boolean
function M.available()
  return native.supported()
end

---@return boolean
function M.enabled()
  local cfg = require("jove").config
  if not (cfg.output and cfg.output.images) then
    return false
  end
  return M.available()
end

---@param chunk table
---@return string?
local function image_bytes(chunk)
  if type(chunk) ~= "table" or type(chunk.data) ~= "string" then
    return nil
  end
  if type(chunk.image_bytes) == "string" then
    return chunk.image_bytes
  end
  local ok, decoded = pcall(vim.base64.decode, chunk.data)
  if not ok or type(decoded) ~= "string" then
    return nil
  end
  chunk.image_bytes = decoded
  return decoded
end

---@param handle table
---@param anchor_lnum integer
---@param virt_row integer
---@param anchor_offset integer
function M.layout_virtual(handle, anchor_lnum, virt_row, anchor_offset)
  if handle.native then
    native.layout_virtual(handle, anchor_lnum, virt_row, anchor_offset)
  end
end

---@param buf integer
---@param for_cell table<string, table>
---@param handle table
---@param row integer
---@return boolean
local function reserve_buffer_rows(buf, for_cell, handle, row)
  if row < 1 or row > vim.api.nvim_buf_line_count(buf) then
    return false
  end
  local blank = {}
  for _ = 1, handle.height do
    blank[#blank + 1] = ""
  end
  local ok = pcall(vim.api.nvim_buf_set_lines, buf, row - 1, row, false, blank)
  if ok then
    for _, other in pairs(for_cell) do
      if other.native and other.actual_lnum and other.actual_lnum > row then
        other.actual_lnum = other.actual_lnum + handle.height - 1
      end
    end
    native.layout_buffer(handle, row)
  end
  return ok
end

---@param buf integer
---@param opts table
---@return integer?
local function native_window(buf, opts)
  if
    opts.win
    and vim.api.nvim_win_is_valid(opts.win)
    and vim.api.nvim_win_get_buf(opts.win) == buf
  then
    return opts.win
  end
  local wins = vim.fn.win_findbuf(buf)
  if #wins == 1 then
    return wins[1]
  end
  return nil
end

---@param buf integer        Target buffer (cell buffer or output float).
---@param cell_hash string   Identity used for placement bookkeeping.
---@param image_chunks table List of { chunk = <image chunk>, index = <int>, row = <int>?, col = <int>? };
---@param opts table?        { base_row = <int, 1-based buffer row for index 0; default 1>, buffer_lines = <boolean> }
---@return table<integer, table> placed  placement handles by output index
function M.render(buf, cell_hash, image_chunks, opts)
  ensure_wipeout_cleanup()
  local placed_idx = {}
  opts = opts or {}
  if type(buf) ~= "number" or not vim.api.nvim_buf_is_valid(buf) then
    return placed_idx
  end
  local cfg = require("jove").config
  if not (cfg.output and cfg.output.images) then
    return placed_idx
  end

  local chunks = image_chunks or {}
  if not native.supported() then
    return placed_idx
  end
  if not opts.buffer_lines and #vim.fn.win_findbuf(buf) > 1 then
    split_cells[buf] = split_cells[buf] or {}
    split_cells[buf][cell_hash] = true
    return placed_idx
  end
  local base_row = opts.base_row or 1
  local win = native_window(buf, opts)
  local for_buf = placed[buf] or {}
  local for_cell = for_buf[cell_hash] or {}
  for i = #chunks, 1, -1 do
    local entry = chunks[i]
    local row = entry.row or (base_row + entry.index)
    local key = ("%d:%s"):format(entry.index, entry.chunk.data or "")
    ---@type table?
    local handle = for_cell[key]
    if
      not handle
      and entry.chunk.mime == "image/png"
      and not (native_failed[buf] and native_failed[buf][entry.chunk])
    then
      local data = image_bytes(entry.chunk)
      handle = data and native.new(buf, entry.col, data, cfg.output, win) or nil
      if handle then
        handle.chunk = entry.chunk
        handle.fallback = type(entry.chunk.fallback) == "string"
            and entry.chunk.fallback:match("^[^\n]*")
          or ("[image: %s]"):format(entry.chunk.mime)
        if not opts.buffer_lines then
          handle.win = nil
        end
        handle.buffer_lines = opts.buffer_lines == true
        if opts.buffer_lines and not reserve_buffer_rows(buf, for_cell, handle, row) then
          handle = nil
        end
      end
      if handle then
        for_cell[key] = handle
      end
    end
    if handle then
      placed_idx[entry.index] = handle
    end
  end
  placed[buf] = for_buf
  for_buf[cell_hash] = for_cell
  M.schedule_refresh()
  return placed_idx
end

---@param buf integer
---@param cell_hash string?
function M.clear(buf, cell_hash)
  if cell_hash and split_cells[buf] then
    split_cells[buf][cell_hash] = nil
  elseif not cell_hash then
    split_cells[buf] = nil
    native_failed[buf] = nil
  end
  local for_buf = placed[buf]
  if not for_buf then
    return
  end
  local function close_cell(for_cell)
    for _, handle in pairs(for_cell) do
      if type(handle) == "table" and type(handle.close) == "function" then
        pcall(handle.close, handle)
      end
    end
  end
  if cell_hash then
    if for_buf[cell_hash] then
      close_cell(for_buf[cell_hash])
      for_buf[cell_hash] = nil
    end
  else
    for _, for_cell in pairs(for_buf) do
      close_cell(for_cell)
    end
    placed[buf] = nil
    native_failed[buf] = nil
  end
end

return M
