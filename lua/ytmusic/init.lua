-- YouTube Music çalar: arama, kuyruk/radyo, kapak ve şarkı sözü.
-- Ses mpv ile (nvgui.mpv), arayüz nvgui uygulama kitiyle (ytmusic.ui) sunulur.
local api = require("ytmusic.api")
local ui_mod = require("ytmusic.ui")

local M = {}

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
  lyrics = nil,
}

local ui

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

local function current()
  return S.queue[S.pos]
end

local function render()
  ui:invalidate()
end

local function render_bar()
  ui:on_bar_change()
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

local function show_details()
  local t = current()
  S.gen = S.gen + 1
  local gen = S.gen
  if not t then
    S.lyrics = nil
    ui:on_cover_clear("")
    ui:on_lyrics(true)
    return
  end
  ui:on_cover_clear(t.album or t.title)
  if not ui:is_open() then
    return
  end
  api.cover(t, function(path)
    if gen == S.gen and ui:is_open() then
      ui:on_cover(path, t.album or t.title)
    end
  end)
  if not config.lyrics then
    return
  end
  if t.lyrics then
    S.lyrics = t.lyrics
    ui:on_lyrics(true)
    return
  end
  S.lyrics = { "Sözler yükleniyor…" }
  ui:on_lyrics(true)
  local function done(lines)
    t.lyrics = lines or t.lyrics
    if gen == S.gen then
      S.lyrics = lines or { "Bu şarkının sözü bulunamadı." }
      ui:on_lyrics(true)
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
      render_bar()
      show_details()
      prepare_next()
    end
  end)
  p:observe("time-pos", function(v)
    if type(v) == "number" then
      S.time = v
      ui:on_time()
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
      render_bar()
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
  render_bar()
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
    if #S.results > 0 then
      ui:on_search_results()
    else
      render()
    end
  end)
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
  S.gen = S.gen + 1
  if S.player then
    S.player:close()
    S.player = nil
  end
  S.queue, S.pos, S.time, S.duration, S.paused, S.loading, S.lyrics = {}, 0, 0, 0, false, false, nil
  ui:on_cover_clear("")
  ui:on_lyrics(true)
  render_bar()
end

local function play_queue_index(idx)
  if S.player and S.queue[idx] then
    S.player:command({ "playlist-play-index", idx - 1 })
    S.player:set("pause", false)
  end
end

local function add_to_queue(track)
  if track and append({ track }) then
    if #S.queue == 1 then
      S.player:command({ "playlist-play-index", 0 })
    end
    notify("sıraya eklendi: " .. track.title, vim.log.levels.INFO)
    render()
  end
end

ui = ui_mod.new({
  state = function() return S end,
  config = function() return config end,
  current = current,
  clock = clock,
  play = M.play,
  play_queue_index = play_queue_index,
  add_to_queue = add_to_queue,
  search = M.search,
  pause = M.pause,
  next = M.next,
  prev = M.prev,
  seek = M.seek,
  seek_to = function(sec)
    if S.player and current() then
      S.player:command({ "seek", math.max(0, sec), "absolute" })
    end
  end,
  volume = M.volume,
  stop = M.stop,
  close = function() M.close() end,
  on_ui_closed = function()
    S.gen = S.gen + 1
  end,
})

function M.open(query)
  local ok, err_or_created = ui:open()
  if not ok then
    notify(err_or_created)
    return
  end
  if err_or_created then
    render()
    show_details()
  end
  if query and vim.trim(query) ~= "" then
    M.search(query)
  end
end

--- Arayüzü kapatır; müzik çalmayı sürdürür.
function M.close()
  S.gen = S.gen + 1
  ui:close()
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
M._ui = ui
return M
