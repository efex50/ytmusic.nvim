-- YouTube Music çalar: arama, kuyruk/radyo, kapak ve şarkı sözü.
-- Ses mpv ile (nvgui.mpv), kapak nvgui'nin resim tuvaliyle gösterilir. GUI yoksa kapaksız çalışır.
local api = require("ytmusic.api")

local M = {}
local NS = vim.api.nvim_create_namespace("ytmusic")
local BAR = 24

local config = {
  radio = true,
  lyrics = true,
  volume = nil,
  -- HLS önce: yt-dlp'nin JS çözücüsü kurulu değilken doğrudan adresler 403 verebiliyor.
  format = "234/233/140/bestaudio/best",
  mpv_args = {},
}

local S = {
  view = "results",
  results = {},
  queue = {},
  pos = 0,
  time = 0,
  duration = 0,
  paused = false,
  volume = 100,
  gen = 0,
  search_gen = 0,
}

local function notify(msg, level)
  vim.notify("ytmusic: " .. msg, level or vim.log.levels.ERROR)
end

local function clock(sec)
  sec = math.max(0, math.floor(tonumber(sec) or 0))
  if sec >= 3600 then
    return ("%d:%02d:%02d"):format(sec / 3600, sec % 3600 / 60, sec % 60)
  end
  return ("%d:%02d"):format(sec / 60, sec % 60)
end

local function valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function valid_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function current()
  return S.queue[S.pos]
end

local function fit(text, width)
  if vim.fn.strdisplaywidth(text) > width then
    while text ~= "" and vim.fn.strdisplaywidth(text) > width - 1 do
      text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
    end
    text = text .. "…"
  end
  return text .. (" "):rep(width - vim.fn.strdisplaywidth(text))
end

--- Durum satırı için: `%{%v:lua.require'ytmusic'.status()%}` değil, düz `status()` metni.
function M.status()
  local t = current()
  if not t then
    return ""
  end
  local icon = S.loading and "…" or (S.paused and "⏸" or "▶")
  return ("%s %s — %s %s/%s"):format(icon, t.title, t.artist, clock(S.time), clock(S.duration > 0 and S.duration or t.length))
end

local function render_bar()
  if not valid_win(S.win) or vim.api.nvim_win_get_buf(S.win) ~= S.buf then
    return
  end
  local text = " YouTube Music  /:ara  ?:tuşlar"
  if current() then
    local total = S.duration > 0 and S.duration or current().length or 0
    local done = total > 0 and math.min(BAR, math.floor(S.time / total * BAR)) or 0
    text = (" %s  %s%s  %%=%d%%%% "):format(
      M.status():gsub("%%", "%%%%"), ("━"):rep(done), ("─"):rep(BAR - done), S.volume)
  end
  if text ~= S.bar then
    S.bar = text
    vim.wo[S.win].winbar = text
  end
end

local function render()
  if not valid_buf(S.buf) then
    return
  end
  local list = S.view == "queue" and S.queue or S.results
  local width = valid_win(S.win) and vim.api.nvim_win_get_width(S.win) - 2 or 80
  local tw = math.max(12, math.floor((width - 12) * 0.5))
  local aw = math.max(10, width - 12 - tw)
  local head = S.view == "queue" and ("Sıra (%d)"):format(#S.queue)
    or (S.query and ("Sonuçlar: %s"):format(S.query) or "Aramak için / tuşuna basın")
  local lines, marks = { head }, { { 0, "Title" } }
  for i, t in ipairs(list) do
    local playing = current() and (S.view == "queue" and i == S.pos or S.view ~= "queue" and t.id == current().id)
    lines[#lines + 1] = ("%s %s  %s %7s"):format(playing and "▶" or " ", fit(t.title, tw), fit(t.artist, aw),
      t.length and clock(t.length) or "")
    if playing then
      marks[#marks + 1] = { #lines - 1, "String" }
    end
  end
  vim.bo[S.buf].modifiable = true
  vim.api.nvim_buf_set_lines(S.buf, 0, -1, false, lines)
  vim.bo[S.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(S.buf, NS, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(S.buf, NS, m[1], 0, { line_hl_group = m[2] })
  end
  render_bar()
end

local function set_lyrics(lines)
  if not valid_buf(S.lyrics_buf) then
    return
  end
  vim.bo[S.lyrics_buf].modifiable = true
  vim.api.nvim_buf_set_lines(S.lyrics_buf, 0, -1, false, lines)
  vim.bo[S.lyrics_buf].modifiable = false
  if valid_win(S.lyrics_win) then
    vim.api.nvim_win_set_cursor(S.lyrics_win, { 1, 0 })
  end
end

local function show_details()
  local t = current()
  S.gen = S.gen + 1
  local gen = S.gen
  if not t or not valid_win(S.win) then
    return
  end
  if valid_win(S.cover_win) then
    api.cover(t, function(path)
      if path and gen == S.gen and valid_win(S.cover_win) then
        require("nvgui.image").attach(S.cover_win, path, { label = t.album or t.title })
      end
    end)
  end
  if not valid_win(S.lyrics_win) then
    return
  end
  if t.lyrics then
    return set_lyrics(t.lyrics)
  end
  set_lyrics({ "Sözler yükleniyor…" })
  local function done(lines)
    t.lyrics = lines or t.lyrics
    if gen == S.gen then
      set_lyrics(lines or { "Bu şarkının sözü bulunamadı." })
    end
  end
  api.radio(t.id, function(err, _, id)
    if err or not id then
      return done(nil)
    end
    api.lyrics(id, function(_, lines)
      done(lines)
    end)
  end)
end

local function url(t)
  return "https://music.youtube.com/watch?v=" .. t.id
end

--- Sıradaki şarkının ses adresini çalan şarkı bitmeden çözer; mpv de önden yükler, arada boşluk kalmaz.
local function prepare_next()
  local pos, t = S.pos, S.queue[S.pos + 1]
  if not t or t.ready or t.resolving then
    return
  end
  t.resolving = true
  vim.system({
    "yt-dlp", "--ignore-config", "--no-warnings", "--no-playlist", "--get-url", "--format", config.format, "--", url(t),
  }, { text = true, timeout = 30000 }, vim.schedule_wrap(function(res)
    t.resolving = false
    local direct = res.code == 0 and vim.trim(res.stdout)
    -- Bu arada başka şarkıya geçildiyse listeye dokunulmaz; mpv şarkıyı kendisi çözer.
    if not direct or not direct:match("^https://%S+$") or not S.player or S.pos ~= pos or S.queue[pos + 1] ~= t then
      return
    end
    t.ready = true
    S.player:command({ "loadfile", direct, "insert-at", pos })
    S.player:command({ "playlist-remove", pos + 1 })
  end))
end

local function player()
  if S.player and S.player.state ~= "kapali" then
    return S.player
  end
  for _, bin in ipairs({ "mpv", "yt-dlp", "curl" }) do
    if vim.fn.executable(bin) ~= 1 then
      notify(bin .. " kurulu değil (Fedora: sudo dnf install mpv yt-dlp curl)")
      return nil
    end
  end
  local args = { "--ytdl=yes", "--ytdl-format=" .. config.format, "--prefetch-playlist=yes" }
  local ok, p = pcall(require("nvgui.mpv").new, {
    kind = "audio",
    volume = config.volume,
    extra_args = vim.list_extend(args, config.mpv_args),
  })
  if not ok then
    notify(tostring(p))
    return nil
  end
  S.player = p
  p:observe("playlist-pos", function(v)
    local pos = type(v) == "number" and v + 1 or 0
    if pos ~= S.pos and S.queue[pos] then
      S.pos, S.time, S.duration = pos, 0, 0
      render()
      show_details()
      prepare_next()
    end
  end)
  p:observe("time-pos", function(v)
    if type(v) == "number" and math.floor(v) ~= math.floor(S.time) then
      S.time = v
      render_bar()
    end
  end)
  p:observe("duration", function(v)
    S.duration = type(v) == "number" and v or 0
    render_bar()
  end)
  p:observe("pause", function(v)
    S.paused = v == true
    render_bar()
  end)
  p:observe("volume", function(v)
    S.volume = type(v) == "number" and math.floor(v + 0.5) or S.volume
    render_bar()
  end)
  p:on("start-file", function()
    S.loading = true
    render_bar()
  end)
  p:on("file-loaded", function()
    S.loading = false
    render_bar()
    prepare_next()
  end)
  p:on("end-file", function(msg)
    if msg.reason == "error" then
      S.loading = false
      local t = current()
      notify(("çalınamadı: %s (%s)"):format(t and t.title or "?", tostring(msg.file_error or "bilinmeyen hata")))
    end
  end)
  return p
end

local function append(tracks)
  local p = player()
  if not p then
    return false
  end
  for _, t in ipairs(tracks) do
    S.queue[#S.queue + 1] = vim.deepcopy(t)
    p:command({ "loadfile", url(t), "append" })
  end
  if not S.loading then
    prepare_next()
  end
  return true
end

--- Şarkıyı çalar; `radio` açıksa benzer şarkılar arkasına eklenir.
function M.play(track)
  local p = player()
  if not p then
    return
  end
  S.play_gen = (S.play_gen or 0) + 1
  local gen = S.play_gen
  S.queue, S.pos, S.time, S.duration, S.loading = { vim.deepcopy(track) }, 1, 0, 0, true
  p:command({ "loadfile", url(track), "replace" })
  p:set("pause", false)
  render()
  show_details()
  if not config.radio then
    return
  end
  api.radio(track.id, function(err, list)
    if gen ~= S.play_gen then
      return
    end
    if err then
      return notify("radyo alınamadı: " .. err, vim.log.levels.WARN)
    end
    append(vim.tbl_filter(function(t)
      return t.id ~= track.id
    end, list))
    render()
  end)
end

function M.search(query)
  query = vim.trim(query or "")
  if query == "" then
    return
  end
  S.search_gen = S.search_gen + 1
  local gen = S.search_gen
  S.query, S.view, S.results = query .. " …", "results", {}
  render()
  api.search(query, function(err, list)
    if gen ~= S.search_gen then
      return
    end
    S.query, S.results = query, list or {}
    if err then
      notify("arama başarısız: " .. err)
    elseif #S.results == 0 then
      S.query = query .. " (sonuç yok)"
    end
    render()
    if #S.results > 0 and valid_win(S.win) then
      vim.api.nvim_win_set_cursor(S.win, { 2, 0 })
    end
  end)
end

local function selected()
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  return (S.view == "queue" and S.queue or S.results)[row], row
end

local function active(fn)
  return function()
    if S.player and current() then
      fn(S.player)
    end
  end
end

M.pause = active(function(p) p:command({ "cycle", "pause" }) end)
M.next = active(function(p) p:command({ "playlist-next" }) end)
M.prev = active(function(p) p:command({ "playlist-prev" }) end)

function M.seek(sec)
  active(function(p) p:command({ "seek", sec, "relative" }) end)()
end

function M.volume(delta)
  active(function(p) p:command({ "add", "volume", delta }) end)()
end

function M.stop()
  S.play_gen = (S.play_gen or 0) + 1
  if S.player then
    S.player:close()
    S.player = nil
  end
  S.queue, S.pos, S.time, S.duration, S.paused, S.loading = {}, 0, 0, 0, false, false
  render()
end

local KEYS = {
  { "<CR>", "çal (sırada: o şarkıya geç)", function()
    local t, row = selected()
    if not t then
      return
    end
    if S.view == "queue" then
      S.player:command({ "playlist-play-index", row - 1 })
      S.player:set("pause", false)
    else
      M.play(t)
    end
  end },
  { "a", "sıraya ekle", function()
    local t = S.view ~= "queue" and selected()
    if t and append({ t }) then
      if #S.queue == 1 then
        S.player:command({ "playlist-play-index", 0 })
      end
      notify("sıraya eklendi: " .. t.title, vim.log.levels.INFO)
      render()
    end
  end },
  { "/", "ara", function()
    vim.ui.input({ prompt = "YouTube Music: " }, function(q)
      M.search(q)
    end)
  end },
  { "<Tab>", "sonuçlar / sıra", function()
    S.view = S.view == "queue" and "results" or "queue"
    render()
    pcall(vim.api.nvim_win_set_cursor, 0, { math.max(2, S.view == "queue" and S.pos + 1 or 2), 0 })
  end },
  { "<Space>", "duraklat / sürdür", function() M.pause() end },
  { "n", "sonraki", function() M.next() end },
  { "p", "önceki", function() M.prev() end },
  { "l", "10 sn ileri", function() M.seek(10) end },
  { "h", "10 sn geri", function() M.seek(-10) end },
  { "+", "sesi aç", function() M.volume(5) end },
  { "-", "sesi kıs", function() M.volume(-5) end },
  { "q", "pencereyi kapat, müzik sürsün", function() M.close() end },
  { "Q", "durdur ve kapat", function()
    M.stop()
    M.close()
  end },
}

local function scratch(name)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "ytmusic://" .. name)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].modifiable = false
  return buf
end

local function plain(win, wrap)
  for name, value in pairs({
    number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", list = false, spell = false,
    wrap = wrap, linebreak = wrap, cursorline = not wrap,
  }) do
    vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
  end
end

local function build()
  if not valid_buf(S.buf) then
    S.buf = scratch("liste")
    vim.bo[S.buf].filetype = "ytmusic"
    for _, k in ipairs(KEYS) do
      vim.keymap.set("n", k[1], k[3], { buffer = S.buf, nowait = true, silent = true, desc = "ytmusic: " .. k[2] })
    end
    vim.keymap.set("n", "?", function()
      local out = {}
      for _, k in ipairs(KEYS) do
        out[#out + 1] = ("%-8s %s"):format(k[1], k[2])
      end
      vim.api.nvim_echo({ { table.concat(out, "\n") } }, false, {})
    end, { buffer = S.buf, nowait = true, desc = "ytmusic: tuşlar" })
  end
  vim.cmd("tab split")
  S.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(S.win, S.buf)
  plain(S.win, false)
  S.bar = nil

  local ok, image = pcall(require, "nvgui.image")
  local cover = ok and image.available()
  if cover or config.lyrics then
    vim.cmd("rightbelow vsplit")
    local side = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_width(side, math.max(30, math.floor(vim.o.columns * 0.36)))
    if config.lyrics then
      S.lyrics_buf = valid_buf(S.lyrics_buf) and S.lyrics_buf or scratch("sözler")
      vim.api.nvim_win_set_buf(side, S.lyrics_buf)
      S.lyrics_win = side
      vim.wo[side].winbar = ""
      plain(side, true)
      if cover then
        vim.cmd("aboveleft split")
        S.cover_win = vim.api.nvim_get_current_win()
      end
    else
      S.cover_win = side
    end
    if S.cover_win and valid_win(S.cover_win) then
      local empty = vim.api.nvim_create_buf(false, true)
      vim.bo[empty].bufhidden = "wipe"
      vim.api.nvim_win_set_buf(S.cover_win, empty)
      vim.wo[S.cover_win].winbar = ""
      plain(S.cover_win, false)
    end
  end
  vim.api.nvim_set_current_win(S.win)
end

function M.open(query)
  if valid_win(S.win) and vim.api.nvim_win_get_buf(S.win) == S.buf then
    vim.api.nvim_set_current_win(S.win)
  else
    build()
    render()
    show_details()
  end
  if query and vim.trim(query) ~= "" then
    M.search(query)
  end
end

--- Pencereleri kapatır; müzik çalmayı sürdürür.
function M.close()
  S.gen = S.gen + 1
  local wins = { S.cover_win or false, S.lyrics_win or false, S.win or false }
  S.cover_win, S.lyrics_win, S.win = nil, nil, nil
  for _, win in ipairs(wins) do
    if win and valid_win(win) then
      if #vim.api.nvim_list_wins() == 1 then
        vim.cmd("enew")
      else
        vim.api.nvim_win_close(win, true)
      end
    end
  end
end

function M.setup(opts)
  opts = opts or {}
  vim.validate("radio", opts.radio, "boolean", true)
  vim.validate("lyrics", opts.lyrics, "boolean", true)
  vim.validate("volume", opts.volume, "number", true)
  vim.validate("format", opts.format, "string", true)
  vim.validate("mpv_args", opts.mpv_args, "table", true)
  config = vim.tbl_extend("force", config, opts)
  api.lang, api.region = opts.lang or api.lang, opts.region or api.region
end

M._state = S
return M
