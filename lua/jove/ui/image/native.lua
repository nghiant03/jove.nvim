local M = {}

local supported_by_api = setmetatable({}, { __mode = "k" })

M._impl = {
  api = function()
    return vim.ui.img
  end,
  cell_pixels = function()
    return require("jove.webview.impl").cell_pixels()
  end,
  screenpos = function(win, lnum, col)
    return vim.fn.screenpos(win, lnum, col)
  end,
}

---@return table?
function M.available()
  local api = M._impl.api()
  if type(api) ~= "table" or type(api.set) ~= "function" or type(api.del) ~= "function" then
    return nil
  end
  return api
end

---@return boolean
function M.supported()
  local api = M.available()
  if not api then
    return false
  end
  if supported_by_api[api] ~= nil then
    return supported_by_api[api]
  end
  local supported = true
  if type(api._supported) == "function" then
    local ok, result = pcall(api._supported, { timeout = 250 })
    supported = ok and result == true
  end
  supported_by_api[api] = supported
  return supported
end

---@param data string
---@param start integer
---@return integer
local function uint32(data, start)
  local a, b, c, d = data:byte(start, start + 3)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

---@param data string
---@return integer? width
---@return integer? height
local function png_size(data)
  if #data < 24 or data:sub(1, 8) ~= "\137PNG\r\n\26\n" then
    return nil, nil
  end
  local width, height = uint32(data, 17), uint32(data, 21)
  if width == 0 or height == 0 then
    return nil, nil
  end
  return width, height
end

---@param pixels integer
---@param cells integer
---@return integer
local function natural_cells(pixels, cells)
  return math.max(1, math.ceil(pixels / math.max(1, cells)))
end

---@param width integer
---@param height integer
---@param out_cfg table
---@return integer width
---@return integer height
local function fit_cells(width, height, out_cfg)
  local cell_width, cell_height = M._impl.cell_pixels()
  local natural_width = natural_cells(width, cell_width or 10)
  local natural_height = natural_cells(height, cell_height or 20)
  local scale = 1
  if type(out_cfg.image_max_width) == "number" and out_cfg.image_max_width > 0 then
    scale = math.min(scale, out_cfg.image_max_width / natural_width)
  end
  if type(out_cfg.image_max_height) == "number" and out_cfg.image_max_height > 0 then
    scale = math.min(scale, out_cfg.image_max_height / natural_height)
  end
  return math.max(1, math.floor(natural_width * scale + 0.5)),
    math.max(1, math.floor(natural_height * scale + 0.5))
end

---@param width integer
---@param height integer
---@param col integer
---@param win integer?
---@return integer? width
---@return integer? height
local function fit_window(width, height, col, win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return width, height
  end
  local info = vim.fn.getwininfo(win)[1]
  if not info then
    return width, height
  end
  local available_width = vim.api.nvim_win_get_width(win) - (info.textoff or 0) - col
  local available_height = math.max(1, vim.api.nvim_win_get_height(win) - 1)
  if available_width < 1 then
    return nil, nil
  end
  local scale = math.min(1, available_width / width, available_height / height)
  return math.max(1, math.floor(width * scale + 0.5)), math.max(1, math.floor(height * scale + 0.5))
end

---@param buf integer
---@param col integer?
---@param data string
---@param out_cfg table
---@param win integer?
---@return table? handle
function M.new(buf, col, data, out_cfg, win)
  local pixel_width, pixel_height = png_size(data)
  if not pixel_width or not pixel_height then
    return nil
  end
  local configured_width, configured_height = fit_cells(pixel_width, pixel_height, out_cfg)
  local width, height = fit_window(configured_width, configured_height, col or 0, win)
  if not width or not height then
    return nil
  end
  local handle = {
    native = true,
    buf = buf,
    win = win,
    layout_win = win,
    col = col or 0,
    data = data,
    width = width,
    height = height,
    id = nil,
    anchor_lnum = nil,
    anchor_offset = 0,
    actual_lnum = nil,
    virt_row = nil,
  }

  function handle.close(self)
    if self.id ~= nil then
      local api = M.available()
      if api then
        pcall(api.del, self.id)
      end
      self.id = nil
      self.last_opts = nil
    end
  end

  return handle
end

---@param handle table
---@param anchor_lnum integer
---@param virt_row integer
---@param anchor_offset integer
function M.layout_virtual(handle, anchor_lnum, virt_row, anchor_offset)
  local win = handle.layout_win
  if win and vim.api.nvim_win_is_valid(win) then
    local height = math.max(1, vim.api.nvim_win_get_height(win) - virt_row - anchor_offset - 1)
    if height < handle.height then
      handle.width = math.max(1, math.floor(handle.width * height / handle.height + 0.5))
      handle.height = height
    end
  end
  handle.anchor_lnum = anchor_lnum
  handle.anchor_offset = anchor_offset
  handle.actual_lnum = nil
  handle.virt_row = virt_row
end

---@param handle table
---@param actual_lnum integer
function M.layout_buffer(handle, actual_lnum)
  handle.actual_lnum = actual_lnum
  handle.anchor_lnum = nil
  handle.virt_row = nil
end

---@param handle table
---@return integer? row
---@return integer? col
---@return string? reason
local function screen_position(handle)
  local win = handle.win
  if
    win and (not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= handle.buf)
  then
    return nil, nil
  end
  if not win then
    local wins = vim.fn.win_findbuf(handle.buf)
    if #wins > 1 then
      return nil, nil, "multiple_windows"
    end
    win = wins[1]
  end
  if not win or not vim.api.nvim_win_is_valid(win) then
    return nil, nil
  end

  if vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then
    return nil, nil
  end
  local pos
  if handle.actual_lnum then
    pos = M._impl.screenpos(win, handle.actual_lnum, 1)
  elseif handle.anchor_lnum and handle.virt_row then
    pos = M._impl.screenpos(win, handle.anchor_lnum, 1)
    if pos and vim.wo[win].wrap then
      local line =
        vim.api.nvim_buf_get_lines(handle.buf, handle.anchor_lnum - 1, handle.anchor_lnum, false)[1]
      if not line then
        return nil, nil
      end
      local last = M._impl.screenpos(win, handle.anchor_lnum, math.max(1, #line))
      if not last or last.row == 0 then
        return nil, nil
      end
      pos.row = last.row
    end
    if pos and pos.row > 0 then
      pos.row = pos.row + handle.anchor_offset + handle.virt_row
    end
  else
    return nil, nil
  end
  if not pos or pos.row == 0 or pos.col == 0 then
    return nil, nil
  end

  local row, col = pos.row, pos.col + handle.col
  local win_pos = vim.fn.win_screenpos(win)
  local win_top, win_left = win_pos[1], win_pos[2]
  if row < win_top or row + handle.height - 1 >= win_top + vim.api.nvim_win_get_height(win) then
    return nil, nil
  end
  if col < win_left or col + handle.width - 1 >= win_left + vim.api.nvim_win_get_width(win) then
    return nil, nil
  end
  return row, col
end

---@param handle table
---@return boolean|string|nil result false on display failure, nil while hidden
function M.refresh(handle)
  local row, col, reason = screen_position(handle)
  local api = M.available()
  if row == nil and reason == "multiple_windows" then
    handle:close()
    return reason
  end
  if not api then
    return false
  end
  if not row or not col then
    handle:close()
    return nil
  end
  local opts = {
    row = row,
    col = col,
    width = handle.width,
    height = handle.height,
    zindex = 50,
  }
  if handle.id ~= nil then
    if vim.deep_equal(handle.last_opts, opts) then
      return true
    end
    local ok, result = pcall(api.set, handle.id, opts)
    if ok and result == handle.id then
      handle.last_opts = opts
      return true
    end
    handle:close()
  end
  local ok, id = pcall(api.set, handle.data, opts)
  if not ok or type(id) ~= "number" then
    handle:close()
    return false
  end
  handle.last_opts = opts
  handle.id = id
  return true
end

return M
