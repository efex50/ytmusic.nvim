-- YouTube Music arayüzü: nvgui uygulama kitiyle tek buffer'lı sekme.
-- Hiçbir normal kip eşlemesi kurmaz; bütün tuşlar yalnız uygulama kipinde işlenir.
local M = {}

local NARROW_COLS = 70
local BAR_TICK_MS = 500
local WHEEL_STEP = 3

local function clamp(v, lo, hi)
  if v < lo then
    return lo
  end
  if v > hi then
    return hi
  end
  return v
end

local function fit(text, width)
  if width <= 0 then
    return ""
  end
  text = tostring(text or ""):gsub("[%c]", " ")
  if vim.fn.strdisplaywidth(text) > width then
    if width == 1 then
      return "…"
    end
    while text ~= "" and vim.fn.strdisplaywidth(text) > width - 1 do
      text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
    end
    text = text .. "…"
  end
  local pad = width - vim.fn.strdisplaywidth(text)
  return pad > 0 and (text .. (" "):rep(pad)) or text
end

local function truncate(text, width)
  if width <= 0 then
    return ""
  end
  text = tostring(text or ""):gsub("[%c]", " ")
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  if width == 1 then
    return "…"
  end
  while text ~= "" and vim.fn.strdisplaywidth(text) > width - 1 do
    text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
  end
  return text .. "…"
end

local function split_clusters(s)
  if type(s) ~= "string" or s == "" then
    return {}
  end
  return vim.fn.split(s, "\\zs")
end

local function wrap_line(line, width)
  if width <= 0 then
    return { "" }
  end
  line = tostring(line or ""):gsub("[%c]", " ")
  if line == "" then
    return { "" }
  end
  if vim.fn.strdisplaywidth(line) <= width then
    return { line }
  end
  local out = {}
  local cur = ""
  local cur_w = 0
  local clusters = split_clusters(line)
  local i = 1
  local n = #clusters
  while i <= n do
    local ch = clusters[i]
    local w = vim.api.nvim_strwidth(ch)
    if cur_w + w <= width then
      cur = cur .. ch
      cur_w = cur_w + w
      i = i + 1
    elseif cur == "" then
      out[#out + 1] = ch
      i = i + 1
    else
      local break_at = nil
      local cur_c = split_clusters(cur)
      for j = #cur_c, 1, -1 do
        if cur_c[j] == " " then
          break_at = j
          break
        end
      end
      if break_at and break_at > 1 then
        out[#out + 1] = table.concat(cur_c, "", 1, break_at - 1)
        local tail = table.concat(cur_c, "", break_at + 1)
        cur = tail
        cur_w = vim.fn.strdisplaywidth(cur)
        if ch == " " and cur == "" then
          i = i + 1
        end
      else
        out[#out + 1] = cur
        cur = ""
        cur_w = 0
        if ch == " " then
          i = i + 1
        end
      end
    end
  end
  if cur ~= "" or #out == 0 then
    out[#out + 1] = cur
  end
  return out
end

local function wrap_lines(lines, width)
  local out = {}
  for _, line in ipairs(lines or {}) do
    local wrapped = wrap_line(line, width)
    for _, wl in ipairs(wrapped) do
      out[#out + 1] = wl
    end
  end
  return out
end

local function draw_centered(win, text, style)
  local ir, ic = win:size()
  if ir <= 0 or ic <= 0 or type(text) ~= "string" or text == "" then
    return
  end
  local lines = wrap_lines(vim.split(text, "\n", { plain = true }), math.max(1, ic - 2))
  local show = math.min(ir, #lines)
  local start_r = math.floor((ir - show) / 2)
  for i = 1, show do
    local line = truncate(lines[i], ic)
    local lw = vim.fn.strdisplaywidth(line)
    local col = math.max(0, math.floor((ic - lw) / 2))
    win:put(start_r + i - 1, col, line, style)
  end
end

local function new_keys(ui)
  local ctrl = ui._ctrl
  return {
    { "<CR>", "çal (sırada: o şarkıya geç)", function()
      local t, idx = ui:_selected_track()
      if not t then
        return
      end
      if ctrl.state().view == "queue" then
        ctrl.play_queue_index(idx)
      else
        ctrl.play(t)
      end
    end },
    { "a", "sıraya ekle", function()
      if ctrl.state().view ~= "queue" then
        local t = ui:_selected_track()
        if t then
          ctrl.add_to_queue(t)
        end
      end
    end },
    { "/", "ara", function() ui:_open_search() end },
    { "<Tab>", "sonuçlar → sıra → sözler", function() ui:_cycle_view(1) end },
    { "<S-Tab>", "ters yönde değiştir", function() ui:_cycle_view(-1) end },
    { "<Space>", "duraklat / sürdür", function() ctrl.pause() end },
    { "n", "sonraki", function() ctrl.next() end },
    { "p", "önceki", function() ctrl.prev() end },
    { "l", "10 sn ileri", function() ctrl.seek(10) end },
    { "h", "10 sn geri", function() ctrl.seek(-10) end },
    { "+", "sesi aç", function() ctrl.volume(5) end },
    { "-", "sesi kıs", function() ctrl.volume(-5) end },
    { "j", "aşağı", function() ui:_move(1) end },
    { "<Down>", "aşağı", function() ui:_move(1) end },
    { "k", "yukarı", function() ui:_move(-1) end },
    { "<Up>", "yukarı", function() ui:_move(-1) end },
    { "<C-d>", "yarım sayfa aşağı", function() ui:_move(ui:_half_page()) end },
    { "<C-u>", "yarım sayfa yukarı", function() ui:_move(-ui:_half_page()) end },
    { "gg", "başa git", function() ui:_goto_edge("top") end },
    { "G", "sona git", function() ui:_goto_edge("bottom") end },
    { "q", "arayüzü kapat, müzik sürsün", function() ctrl.close() end },
    { "Q", "durdur ve kapat", function()
      ctrl.stop()
      ctrl.close()
    end },
    { "?", "yardım", function() ui:_open_help() end },
  }
end

local HELP_ROWS = {
  { "<CR>", "çal (sırada: şarkıya geç)" },
  { "a", "sıraya ekle" },
  { "/", "ara" },
  { "<Tab>", "sonuçlar → sıra → sözler" },
  { "<S-Tab>", "ters yönde değiştir" },
  { "<Space>", "duraklat / sürdür" },
  { "n / p", "sonraki / önceki" },
  { "h / l", "10 sn geri / ileri" },
  { "+ / -", "sesi aç / kıs" },
  { "j/k, ↓/↑", "aşağı / yukarı" },
  { "<C-d/u>", "yarım sayfa aşağı / yukarı" },
  { "gg / G", "başa / sona git" },
  { "q", "arayüzü kapat, müzik sürsün" },
  { "Q", "durdur ve kapat" },
  { "?", "bu yardım" },
}

local UI = {}
UI.__index = UI

function M.new(ctrl)
  local self = setmetatable({
    _ctrl = ctrl,
    _app = nil,
    _layout = nil,
    _list_win = nil,
    _cover_win = nil,
    _cover_surface = nil,
    _cover_path = nil,
    _cover_alt = "",
    _cover_ready = false,
    _lyrics_win = nil,
    _bar_win = nil,
    _search_win = nil,
    _help_win = nil,
    _augroup = nil,
    _timer = nil,
    _timer_running = false,
    _last_bar_draw = 0,
    _bar_dirty = false,
    _render_count = 0,
    _bar_draw_count = 0,
    _focus = "list",
    _narrow = false,
    _sel = { results = 1, queue = 1 },
    _scroll = { results = 0, queue = 0 },
    _keep_list_scroll = false,
    _lyrics_scroll = 0,
    _lyrics_cache_lines = nil,
    _lyrics_cache_w = -1,
    _lyrics_wrapped = {},
    _bar_geom = { row = -1, col0 = 0, col1 = -1 },
    _search_open = false,
    _search_text = "",
    _help_open = false,
    _pending_g = false,
    _unsubs = {},
  }, UI)
  self._keys = new_keys(self)
  self._key_map = {}
  for _, entry in ipairs(self._keys) do
    if entry[1] ~= "gg" then
      self._key_map[entry[1]] = entry[3]
    end
  end
  return self
end

function UI:_view_key()
  return self._ctrl.state().view == "queue" and "queue" or "results"
end

function UI:_active_list()
  local S = self._ctrl.state()
  return S.view == "queue" and S.queue or S.results
end

function UI:_selected_track()
  local list = self:_active_list()
  local key = self:_view_key()
  if #list == 0 then
    return nil, 0
  end
  local idx = clamp(self._sel[key] or 1, 1, #list)
  self._sel[key] = idx
  return list[idx], idx
end

function UI:_half_page()
  local win = self._focus == "lyrics" and self._lyrics_win or self._list_win
  if not win then
    return 5
  end
  local ir = win:size()
  return math.max(1, math.floor(ir / 2))
end

function UI:_lyrics_visible()
  return not self._narrow and self._ctrl.config().lyrics == true and self._lyrics_win ~= nil
end

function UI:_move(delta)
  if self._focus == "lyrics" and self:_lyrics_visible() then
    local ir = self._lyrics_win:size()
    local max_scroll = math.max(0, #self._lyrics_wrapped - math.max(0, ir))
    self._lyrics_scroll = clamp(self._lyrics_scroll + delta, 0, max_scroll)
  else
    local list = self:_active_list()
    local key = self:_view_key()
    if #list == 0 then
      return
    end
    self._sel[key] = clamp((self._sel[key] or 1) + delta, 1, #list)
    self._keep_list_scroll = false
  end
  self:invalidate()
end

function UI:_goto_edge(which)
  if self._focus == "lyrics" and self:_lyrics_visible() then
    if which == "top" then
      self._lyrics_scroll = 0
    else
      local ir = self._lyrics_win:size()
      self._lyrics_scroll = math.max(0, #self._lyrics_wrapped - math.max(0, ir))
    end
  else
    local list = self:_active_list()
    local key = self:_view_key()
    if #list == 0 then
      return
    end
    self._sel[key] = which == "top" and 1 or #list
    self._keep_list_scroll = false
  end
  self:invalidate()
end

function UI:_cycle_view(dir)
  local S = self._ctrl.state()
  local states = self:_lyrics_visible() and { "results", "queue", "lyrics" } or { "results", "queue" }
  local cur
  if self._focus == "lyrics" and self:_lyrics_visible() then
    cur = "lyrics"
  else
    cur = S.view == "queue" and "queue" or "results"
  end
  local pos = 1
  for i, name in ipairs(states) do
    if name == cur then
      pos = i
      break
    end
  end
  local nxt = states[((pos - 1 + dir) % #states) + 1]
  if nxt == "lyrics" then
    self._focus = "lyrics"
  else
    self._focus = "list"
    S.view = nxt
    self._keep_list_scroll = false
    if nxt == "queue" and S.pos > 0 and #S.queue > 0 then
      self._sel.queue = clamp(S.pos, 1, #S.queue)
    elseif nxt == "results" and #S.results > 0 then
      self._sel.results = clamp(self._sel.results or 1, 1, #S.results)
    end
  end
  self:invalidate()
end

function UI:_open_help()
  self._pending_g = false
  self._search_open = false
  if self._search_win then
    self._search_win:cursor(nil)
    self._search_win:hide()
  end
  self._help_open = true
  if self._app then
    self._app:focus(self._help_win)
  end
  self:invalidate()
end

function UI:_close_help()
  if not self._help_open then
    return
  end
  self._help_open = false
  if self._help_win then
    self._help_win:hide()
  end
  if self._app then
    self._app:focus(self._focus == "lyrics" and self._lyrics_win or self._list_win)
  end
  self:invalidate()
end

function UI:_open_search()
  self._pending_g = false
  self._help_open = false
  if self._help_win then
    self._help_win:hide()
  end
  self._search_open = true
  self._search_text = ""
  if self._app then
    self._app:focus(self._search_win)
  end
  self:invalidate()
end

function UI:_close_search(submit)
  if not self._search_open then
    return
  end
  local query = self._search_text
  self._search_open = false
  self._search_text = ""
  if self._search_win then
    self._search_win:cursor(nil)
    self._search_win:hide()
  end
  if self._app then
    self._app:focus(self._focus == "lyrics" and self._lyrics_win or self._list_win)
  end
  self:invalidate()
  if submit then
    self._ctrl.search(query)
  end
end

function UI:_append_search_text(raw)
  if type(raw) ~= "string" or raw == "" then
    return
  end
  local cleaned = raw:gsub("[\r\n\t]+", " "):gsub("[%z\1-\31\127]", "")
  if cleaned ~= "" then
    self._search_text = self._search_text .. cleaned
    self:invalidate()
  end
end

function UI:_handle_search_key(ev)
  local key = ev.key
  if key == "<CR>" then
    self:_close_search(true)
  elseif key == "<Esc>" then
    self:_close_search(false)
  elseif key == "<BS>" then
    local clusters = split_clusters(self._search_text)
    if #clusters > 0 then
      table.remove(clusters)
      self._search_text = table.concat(clusters)
      self:invalidate()
    end
  elseif key == "<C-u>" then
    if self._search_text ~= "" then
      self._search_text = ""
      self:invalidate()
    end
  elseif key == "<Tab>" or key == "<S-Tab>" then
    return
  elseif ev.text and ev.text ~= "" then
    self:_append_search_text(ev.text)
  end
end

function UI:_handle_key(ev)
  if self._help_open then
    self:_close_help()
    return
  end
  if self._search_open then
    self:_handle_search_key(ev)
    return
  end
  local key = ev.key
  if key == "g" then
    if self._pending_g then
      self._pending_g = false
      self:_goto_edge("top")
    else
      self._pending_g = true
    end
    return
  end
  self._pending_g = false
  local fn = self._key_map[key]
  if fn then
    fn()
  end
end

function UI:_handle_paste(ev)
  if self._help_open then
    self:_close_help()
    return
  end
  if self._search_open and ev and ev.text then
    self:_append_search_text(ev.text)
  end
end

function UI:_handle_mouse(ev)
  if not ev then
    return
  end
  self._pending_g = false
  if ev.kind == "wheel" then
    if self._help_open or self._search_open then
      return
    end
    local dir = 0
    if ev.button == "up" or (ev.dy and ev.dy < 0) then
      dir = -WHEEL_STEP
    elseif ev.button == "down" or (ev.dy and ev.dy > 0) then
      dir = WHEEL_STEP
    end
    if dir == 0 then
      return
    end
    if ev.win == self._list_win then
      local key = self:_view_key()
      local list = self:_active_list()
      local ir = self._list_win:size()
      local max_scroll = math.max(0, #list - math.max(0, ir))
      self._scroll[key] = clamp((self._scroll[key] or 0) + dir, 0, max_scroll)
      self._keep_list_scroll = true
      self:invalidate()
    elseif ev.win == self._lyrics_win and self:_lyrics_visible() then
      local ir = self._lyrics_win:size()
      local max_scroll = math.max(0, #self._lyrics_wrapped - math.max(0, ir))
      self._lyrics_scroll = clamp(self._lyrics_scroll + dir, 0, max_scroll)
      self:invalidate()
    end
    return
  end

  if ev.kind ~= "press" or ev.button ~= "left" then
    return
  end
  if self._help_open then
    self:_close_help()
    return
  end
  if self._search_open then
    if ev.win ~= self._search_win then
      self:_close_search(false)
    end
    return
  end

  if ev.win == self._list_win then
    local ir, ic = self._list_win:size()
    if ev.local_row < 0 or ev.local_row >= ir or ev.local_col < 0 or ev.local_col >= ic then
      return
    end
    self._focus = "list"
    local key = self:_view_key()
    local list = self:_active_list()
    local idx = (self._scroll[key] or 0) + ev.local_row + 1
    if idx >= 1 and idx <= #list then
      if idx == self._sel[key] then
        if key == "queue" then
          self._ctrl.play_queue_index(idx)
        else
          self._ctrl.play(list[idx])
        end
      else
        self._sel[key] = idx
        self._keep_list_scroll = false
      end
    end
    self:invalidate()
  elseif ev.win == self._lyrics_win and self:_lyrics_visible() then
    if self._focus ~= "lyrics" then
      self._focus = "lyrics"
      self:invalidate()
    end
  elseif ev.win == self._bar_win then
    local g = self._bar_geom
    if ev.local_row == g.row and ev.local_col >= g.col0 and ev.local_col <= g.col1 then
      local S = self._ctrl.state()
      local cur = self._ctrl.current()
      local total = cur and (S.duration > 0 and S.duration or cur.length or 0) or 0
      if total > 0 then
        local span = math.max(1, g.col1 - g.col0)
        local frac = clamp((ev.local_col - g.col0) / span, 0, 1)
        self._ctrl.seek_to(frac * total)
      end
    end
  end
end

function UI:_is_visible()
  local app = self._app
  if not app or app:closed() or not vim.api.nvim_buf_is_valid(app.buf) then
    return false
  end
  return vim.fn.bufwinid(app.buf) ~= -1
end

function UI:_stop_timer()
  self._timer_running = false
  if self._timer then
    local t = self._timer
    pcall(function()
      t:stop()
    end)
  end
end

function UI:_close_timer()
  self._timer_running = false
  if self._timer then
    local t = self._timer
    self._timer = nil
    pcall(function()
      t:stop()
      if not t:is_closing() then
        t:close()
      end
    end)
  end
end

function UI:_should_tick()
  local S = self._ctrl.state()
  return self:_is_visible() and self._ctrl.current() ~= nil and not S.paused
end

function UI:sync_timer()
  if not self:_should_tick() then
    self:_stop_timer()
    return
  end
  if self._timer_running then
    return
  end
  if not self._timer then
    self._timer = vim.uv.new_timer()
  end
  self._timer_running = true
  self._timer:start(BAR_TICK_MS, BAR_TICK_MS, vim.schedule_wrap(function()
    if not self:_should_tick() then
      self:_stop_timer()
      return
    end
    if self._bar_dirty then
      self._bar_dirty = false
      self._last_bar_draw = vim.uv.now()
      self._bar_draw_count = self._bar_draw_count + 1
      self:invalidate()
    end
  end))
end

function UI:on_time()
  self:sync_timer()
  if not self:_is_visible() then
    return
  end
  local now = vim.uv.now()
  if now - self._last_bar_draw >= BAR_TICK_MS then
    self._last_bar_draw = now
    self._bar_dirty = false
    self._bar_draw_count = self._bar_draw_count + 1
    self:invalidate()
  else
    self._bar_dirty = true
  end
end

function UI:on_bar_change()
  self:sync_timer()
  if self._app and not self._app:closed() then
    self._last_bar_draw = vim.uv.now()
    self._bar_dirty = false
    self._bar_draw_count = self._bar_draw_count + 1
    self:invalidate()
  end
end

function UI:on_search_results()
  self._sel.results = 1
  self._scroll.results = 0
  self._keep_list_scroll = false
  self._focus = "list"
  self:invalidate()
end

function UI:on_cover_clear(alt)
  self._cover_path = nil
  self._cover_ready = false
  self._cover_alt = alt or ""
  if self._cover_surface then
    self._cover_surface.alt = self._cover_alt
    self._cover_surface:hide()
  end
  self:invalidate()
end

function UI:on_cover(path, alt)
  self._cover_alt = alt or self._cover_alt or ""
  if not path or path == "" then
    self._cover_path = nil
    self._cover_ready = false
    if self._cover_surface then
      self._cover_surface.alt = self._cover_alt
      self._cover_surface:hide()
    end
    self:invalidate()
    return
  end
  self._cover_path = path
  self._cover_ready = true
  if self._cover_win then
    if not self._cover_surface then
      self._cover_surface = self._cover_win:surface({
        image = path,
        alt = self._cover_alt,
        z = 0,
        hidden = self._narrow,
      })
    else
      self._cover_surface.alt = self._cover_alt
      self._cover_surface:set_image(path)
      if self._narrow then
        self._cover_surface:hide()
      else
        self._cover_surface:show()
      end
    end
  end
  self:invalidate()
end

function UI:on_lyrics(reset_scroll)
  if reset_scroll then
    self._lyrics_scroll = 0
  end
  self._lyrics_cache_lines = nil
  self:invalidate()
end

function UI:_relayout(app)
  local layout = self._layout
  local rows, cols = app:size()
  local bar_rows = rows <= 6 and 1 or 2
  local body_rect, bar_rect = layout.rows(app:root(), {
    { flex = 1, min = 1 },
    { size = bar_rows, min = 1, max = 2 },
  })
  self._bar_win:set_rect(bar_rect)

  local narrow = cols < NARROW_COLS
  self._narrow = narrow
  if narrow then
    if self._focus == "lyrics" then
      self._focus = "list"
    end
    self._list_win:set_rect(body_rect)
    self._cover_win:hide()
    self._lyrics_win:hide()
    if self._cover_surface then
      self._cover_surface:hide()
    end
  else
    local right_w = math.max(28, math.min(56, math.floor(cols * 0.36)))
    local left_rect, right_rect = layout.cols(body_rect, {
      { flex = 1, min = 20 },
      { size = right_w, min = 24, max = math.max(24, cols - 20) },
    })
    self._list_win:set_rect(left_rect)
    if self._ctrl.config().lyrics then
      local want_cover = math.floor(right_rect.cols / 2) + 2
      local max_cover = math.max(3, math.floor(right_rect.rows * 0.55))
      local cover_h = clamp(want_cover, 3, max_cover)
      if right_rect.rows < 6 then
        cover_h = math.max(1, math.floor(right_rect.rows / 2))
      end
      local cover_rect, lyrics_rect = layout.rows(right_rect, {
        { size = cover_h, min = 1 },
        { flex = 1, min = 1 },
      })
      self._cover_win:set_rect(cover_rect)
      self._cover_win:show()
      self._lyrics_win:set_rect(lyrics_rect)
      self._lyrics_win:show()
    else
      if self._focus == "lyrics" then
        self._focus = "list"
      end
      self._cover_win:set_rect(right_rect)
      self._cover_win:show()
      self._lyrics_win:hide()
    end
    local cir, cic = self._cover_win:size()
    if self._cover_surface then
      self._cover_surface:set_rect({ row = 0, col = 0, rows = cir, cols = cic })
      if self._cover_ready and self._cover_path then
        self._cover_surface:show()
      else
        self._cover_surface:hide()
      end
    end
  end

  local sw = clamp(cols - 4, 24, 62)
  local sh = rows >= 6 and 4 or 3
  self._search_win:set_rect(layout.center(app:root(), sh, sw))

  local hw = clamp(cols - 4, 28, 56)
  local hh = clamp(#HELP_ROWS + 4, 5, math.max(5, rows - 2))
  self._help_win:set_rect(layout.center(app:root(), hh, hw))
end

function UI:_draw_list()
  local S = self._ctrl.state()
  local cur = self._ctrl.current()
  local key = self:_view_key()
  local list = self:_active_list()
  local marker = self._focus == "list" and "● " or "  "
  local title
  if key == "queue" then
    title = ("Sıra (%d)"):format(#S.queue)
  else
    title = S.query and ("Sonuçlar: " .. S.query) or "Sonuçlar"
  end
  self._list_win.title = marker .. title

  self._list_win:clear()
  local ir, ic = self._list_win:size()
  if ir <= 0 or ic <= 0 then
    return
  end
  if #list == 0 then
    local empty = key == "queue" and "Sıra boş." or (S.query or "Aramak için / tuşuna basın")
    self._list_win:put(0, 0, truncate(empty, ic), "Comment")
    return
  end

  local sel = clamp(self._sel[key] or 1, 1, #list)
  self._sel[key] = sel
  local scroll = self._scroll[key] or 0
  if not self._keep_list_scroll then
    if sel - 1 < scroll then
      scroll = sel - 1
    elseif sel - 1 >= scroll + ir then
      scroll = sel - ir
    end
  end
  local max_scroll = math.max(0, #list - ir)
  scroll = clamp(scroll, 0, max_scroll)
  self._scroll[key] = scroll

  local fixed = 13
  local tw = math.max(8, math.floor((ic - fixed) * 0.52))
  local aw = math.max(6, ic - fixed - tw)
  local show_time = ic >= 28

  for row = 0, ir - 1 do
    local idx = scroll + row + 1
    local t = list[idx]
    if not t then
      break
    end
    local playing = cur ~= nil and (key == "queue" and idx == S.pos or key ~= "queue" and t.id == cur.id)
    local is_sel = idx == sel
    local prefix = (playing and "▶" or (is_sel and ">" or " ")) .. " "
    local line
    if show_time then
      local dur = t.length and self._ctrl.clock(t.length) or ""
      line = fit(prefix .. fit(t.title, tw) .. "  " .. fit(t.artist, aw) .. " " .. ("%7s"):format(dur), ic)
    else
      line = fit(prefix .. (t.title or ""), ic)
    end
    local style = nil
    if is_sel and playing then
      style = { bold = true, reverse = true, fg = "#7dcfff" }
    elseif is_sel then
      style = { bold = true, reverse = true }
    elseif playing then
      style = { bold = true, fg = "#7dcfff" }
    end
    self._list_win:put(row, 0, line, style)
  end
end

function UI:_draw_cover()
  if self._narrow or not self._cover_win then
    return
  end
  local cur = self._ctrl.current()
  self._cover_win:clear()
  if self._cover_surface and self._cover_ready and self._cover_path and not self._cover_surface.hidden then
    -- GUI bağlıyken yer tutucu, TUI'deyken yüzeyin alt metni çizilir.
    return
  end
  local text = self._cover_alt
  if (not text or text == "") and cur then
    text = cur.album or cur.title or ""
  end
  if not text or text == "" then
    text = "Kapak yok"
  end
  draw_centered(self._cover_win, text, "Comment")
end

function UI:_draw_lyrics()
  if self._narrow or not self._lyrics_win or not self._ctrl.config().lyrics then
    return
  end
  local marker = self._focus == "lyrics" and "● " or "  "
  self._lyrics_win.title = marker .. "Sözler"
  self._lyrics_win:clear()
  local ir, ic = self._lyrics_win:size()
  if ir <= 0 or ic <= 0 then
    return
  end
  local S = self._ctrl.state()
  local lines = S.lyrics
  if not lines or #lines == 0 then
    lines = { self._ctrl.current() and "Sözler bekleniyor…" or "Şarkı seçilmedi." }
  end
  if lines ~= self._lyrics_cache_lines or ic ~= self._lyrics_cache_w then
    self._lyrics_cache_lines = lines
    self._lyrics_cache_w = ic
    self._lyrics_wrapped = wrap_lines(lines, ic)
  end
  local max_scroll = math.max(0, #self._lyrics_wrapped - ir)
  self._lyrics_scroll = clamp(self._lyrics_scroll, 0, max_scroll)
  for row = 0, ir - 1 do
    local line = self._lyrics_wrapped[self._lyrics_scroll + row + 1]
    if not line then
      break
    end
    self._lyrics_win:put(row, 0, line)
  end
end

function UI:_draw_bar()
  local win = self._bar_win
  if not win then
    return
  end
  win:clear()
  local ir, ic = win:size()
  if ir <= 0 or ic <= 0 then
    self._bar_geom = { row = -1, col0 = 0, col1 = -1 }
    return
  end
  local S = self._ctrl.state()
  local cur = self._ctrl.current()
  if not cur then
    local hint = " YouTube Music   /: ara   Tab: sonuç/sıra/sözler   ?: yardım"
    win:put(0, 0, fit(hint, ic), { bold = true })
    if ir >= 2 then
      win:put(1, 0, ("─"):rep(ic), "Comment")
    end
    self._bar_geom = { row = -1, col0 = 0, col1 = -1 }
    return
  end

  local icon = S.loading and "…" or (S.paused and "⏸" or "▶")
  local total = S.duration > 0 and S.duration or (cur.length or 0)
  local time_str = ("%s/%s"):format(self._ctrl.clock(S.time), self._ctrl.clock(total))
  local vol_str = ("Ses %d%%"):format(S.volume or 100)
  local frac = total > 0 and clamp((S.time or 0) / total, 0, 1) or 0

  if ir >= 2 then
    local right = (" %s  %s "):format(time_str, vol_str)
    local right_w = vim.fn.strdisplaywidth(right)
    local left_w = math.max(1, ic - right_w)
    local left = truncate((" %s %s — %s"):format(icon, cur.title or "", cur.artist or ""), left_w)
    win:put(0, 0, fit(left, left_w) .. right, { bold = true })

    local bar_w = math.max(1, ic - 2)
    local col0 = ic >= 4 and 1 or 0
    local col1 = col0 + bar_w - 1
    local done = clamp(math.floor(frac * bar_w + 0.0001), 0, bar_w)
    win:put(1, col0, ("━"):rep(done), { bold = true, fg = "#7dcfff" })
    if bar_w > done then
      win:put(1, col0 + done, ("─"):rep(bar_w - done), "Comment")
    end
    self._bar_geom = { row = 1, col0 = col0, col1 = col1 }
  else
    local right = (" %s %d%%"):format(time_str, S.volume or 100)
    local bar_w = math.min(16, math.max(6, math.floor(ic * 0.25)))
    local right_w = vim.fn.strdisplaywidth(right)
    local left_w = math.max(1, ic - right_w - bar_w - 1)
    local left = fit(truncate(("%s %s"):format(icon, cur.title or ""), left_w), left_w)
    local col0 = left_w
    local done = clamp(math.floor(frac * bar_w + 0.0001), 0, bar_w)
    win:put(0, 0, left, { bold = true })
    win:put(0, col0, ("━"):rep(done), { bold = true, fg = "#7dcfff" })
    if bar_w > done then
      win:put(0, col0 + done, ("─"):rep(bar_w - done), "Comment")
    end
    win:put(0, col0 + bar_w + 1, right, { bold = true })
    self._bar_geom = { row = 0, col0 = col0, col1 = col0 + bar_w - 1 }
  end
end

function UI:_draw_search()
  local win = self._search_win
  if not win then
    return
  end
  win:clear()
  if not self._search_open then
    win:cursor(nil)
    win:hide()
    return
  end
  win:show()
  local ir, ic = win:size()
  if ir <= 0 or ic <= 0 then
    return
  end
  local prompt = "> "
  local prompt_w = 2
  local avail = math.max(1, ic - prompt_w - 1)
  local clusters = split_clusters(self._search_text)
  local total_w = 0
  local widths = {}
  for i = 1, #clusters do
    local w = vim.api.nvim_strwidth(clusters[i])
    widths[i] = w
    total_w = total_w + w
  end
  local start_i = 1
  local vis_w = total_w
  while vis_w > avail and start_i <= #clusters do
    vis_w = vis_w - widths[start_i]
    start_i = start_i + 1
  end
  local visible = start_i <= #clusters and table.concat(clusters, "", start_i) or ""
  win:put(0, 0, prompt, { bold = true, fg = "#7dcfff" })
  if visible ~= "" then
    win:put(0, prompt_w, visible)
  end
  if ir >= 2 then
    win:put(1, 0, truncate("Enter: ara  Esc: iptal  C-u: temizle", ic), "Comment")
  end
  win:cursor(0, math.min(ic - 1, prompt_w + vis_w))
end

function UI:_draw_help()
  local win = self._help_win
  if not win then
    return
  end
  win:clear()
  if not self._help_open then
    win:hide()
    return
  end
  win:show()
  local ir, ic = win:size()
  if ir <= 0 or ic <= 0 then
    return
  end
  local row = 0
  for _, entry in ipairs(HELP_ROWS) do
    if row >= ir - 1 then
      break
    end
    local line = fit(entry[1], 9) .. " " .. entry[2]
    win:put(row, 1, truncate(line, math.max(0, ic - 2)))
    row = row + 1
  end
  local footer = "Herhangi bir tuş kapatır (C-\\ C-n: normal, i: dön)"
  win:put(ir - 1, 1, truncate(footer, math.max(0, ic - 2)), "Comment")
end

function UI:invalidate()
  if self._app and not self._app:closed() then
    self._app:invalidate()
  end
end

function UI:is_open()
  return self._app ~= nil and not self._app:closed()
end

function UI:focus_app()
  if not self:is_open() then
    return false
  end
  local win = self._app:_find_host_win()
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_set_current_win(win)
  end
  self._app:enter()
  self:sync_timer()
  return true
end

function UI:open()
  if self:is_open() then
    self:focus_app()
    return true, false
  end
  local ok_app, app_kit = pcall(require, "nvgui.app")
  local ok_lay, layout = pcall(require, "nvgui.app.layout")
  if not ok_app or not ok_lay or type(app_kit) ~= "table" or type(app_kit.new) ~= "function" then
    return false, "nvgui 0.2.0 ya da yenisi gerekli"
  end

  self._layout = layout
  self._pending_g = false
  self._search_open = false
  self._help_open = false
  self._search_text = ""
  self._keep_list_scroll = false
  self._last_bar_draw = 0
  self._bar_dirty = false

  local app = app_kit.new({
    title = "YouTube Music",
    placement = "tab",
    on_error = function(msg)
      vim.notify("ytmusic: " .. tostring(msg), vim.log.levels.ERROR)
    end,
  })
  self._app = app
  self._list_win = app:window({ border = "rounded", title = "Sonuçlar", z = 1 })
  self._cover_win = app:window({ border = "rounded", title = "Kapak", z = 1 })
  self._lyrics_win = app:window({ border = "rounded", title = "Sözler", z = 1 })
  self._bar_win = app:window({ z = 2 })
  self._search_win = app:window({ border = "rounded", title = "YouTube Music — Ara", z = 30, hidden = true })
  self._help_win = app:window({ border = "rounded", title = "Yardım", z = 40, hidden = true })
  self._cover_surface = nil
  app:focus(self._list_win)

  self._unsubs = {
    app:on("key", function(ev) self:_handle_key(ev) end),
    app:on("paste", function(ev) self:_handle_paste(ev) end),
    app:on("mouse", function(ev) self:_handle_mouse(ev) end),
    app:on("close", function() self:_on_app_close() end),
  }

  local augroup = vim.api.nvim_create_augroup("ytmusic_ui_" .. app.buf, { clear = true })
  self._augroup = augroup
  vim.api.nvim_create_autocmd({ "TabEnter", "TabLeave", "WinEnter", "BufWinEnter", "BufEnter" }, {
    group = augroup,
    callback = function()
      self:sync_timer()
    end,
  })

  app:render(function(a)
    self._render_count = self._render_count + 1
    self:_relayout(a)
    self:_draw_list()
    self:_draw_cover()
    self:_draw_lyrics()
    self:_draw_bar()
    self:_draw_search()
    self:_draw_help()
  end)
  app:commit()
  self:sync_timer()
  return true, true
end

function UI:_on_app_close()
  self._ctrl.on_ui_closed()
  self:_close_timer()
  if self._augroup then
    pcall(vim.api.nvim_del_augroup_by_id, self._augroup)
    self._augroup = nil
  end
  for i = 1, #self._unsubs do
    pcall(self._unsubs[i])
  end
  self._unsubs = {}
  self._app = nil
  self._list_win = nil
  self._cover_win = nil
  self._cover_surface = nil
  self._lyrics_win = nil
  self._bar_win = nil
  self._search_win = nil
  self._help_win = nil
  self._search_open = false
  self._help_open = false
  self._pending_g = false
end

function UI:close()
  local app = self._app
  if app and not app:closed() then
    app:close()
  else
    self:_on_app_close()
  end
end

M._wrap_line = wrap_line
return M
