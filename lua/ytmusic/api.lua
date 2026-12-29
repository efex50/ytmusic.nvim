-- YouTube Music'in web istemcisinin kullandığı uçlar. Oturum açmaz, çerez göndermez.
-- Resmî API değildir: yanıt biçimi haber verilmeden değişebilir, her alan yoksa atlanır.
local M = {}

local BASE = "https://music.youtube.com/youtubei/v1/"
-- "Şarkılar" süzgeci.
local SONGS = "EgWKAQIIAWoMEA4QChADEAQQCRAF"
local TIMEOUT_MS = 15000

M.lang, M.region = "tr", "TR"

local function dig(t, ...)
  for i = 1, select("#", ...) do
    if type(t) ~= "table" then
      return nil
    end
    t = t[(select(i, ...))]
  end
  return t
end

local function clean(s)
  return vim.trim((tostring(s or ""):gsub("%c+", " ")))
end

local function run_text(runs)
  local out = {}
  for _, r in ipairs(type(runs) == "table" and runs or {}) do
    out[#out + 1] = type(r.text) == "string" and r.text or ""
  end
  return table.concat(out)
end

function M.seconds(text)
  if type(text) ~= "string" or not text:match("^%d+[%d:]*$") then
    return nil
  end
  local total = 0
  for part in text:gmatch("%d+") do
    total = total * 60 + tonumber(part)
  end
  return total
end

--- Kapak yalnız Google'ın resim sunucularından alınır; küçük resmin boyutu adresinde yazar.
local function cover_url(thumbs)
  local last = type(thumbs) == "table" and thumbs[#thumbs]
  local url = type(last) == "table" and last.url
  local host = type(url) == "string" and url:match("^https://([%w.-]+)/")
  if not host or not (host:match("%.googleusercontent%.com$") or host:match("%.ytimg%.com$") or host:match("%.ggpht%.com$")) then
    return nil
  end
  return (url:gsub("=w%d+%-h%d+", "=w544-h544"))
end

--- "Sanatçı • Albüm • 3:07" parçalarını bağlantı türüne göre ayırır.
local function byline(track, runs)
  local artists = {}
  for _, r in ipairs(type(runs) == "table" and runs or {}) do
    local kind = dig(r, "navigationEndpoint", "browseEndpoint", "browseEndpointContextSupportedConfigs",
      "browseEndpointContextMusicConfig", "pageType")
    if kind == "MUSIC_PAGE_TYPE_ARTIST" or kind == "MUSIC_PAGE_TYPE_USER_CHANNEL" then
      artists[#artists + 1] = clean(r.text)
    elseif kind == "MUSIC_PAGE_TYPE_ALBUM" then
      track.album = clean(r.text)
    elseif M.seconds(r.text) and tostring(r.text):find(":") then
      track.length = M.seconds(r.text)
    end
  end
  if #artists == 0 and type(runs) == "table" and runs[1] then
    artists[1] = clean(runs[1].text)
  end
  track.artist = table.concat(artists, ", ")
end

local function valid(track)
  return type(track.id) == "string" and track.id:match("^[%w_-]+$") and #track.id == 11 and track.title ~= ""
end

local function walk(node, key, fn)
  if type(node) ~= "table" then
    return
  end
  if type(node[key]) == "table" then
    fn(node[key])
    return
  end
  if vim.islist(node) then
    for _, child in ipairs(node) do
      walk(child, key, fn)
    end
  else
    for _, child in pairs(node) do
      walk(child, key, fn)
    end
  end
end

function M.parse_search(data)
  local out = {}
  local sections = dig(data, "contents", "tabbedSearchResultsRenderer", "tabs", 1, "tabRenderer", "content",
    "sectionListRenderer", "contents")
  walk(sections, "musicResponsiveListItemRenderer", function(item)
    local cols = item.flexColumns or {}
    local function runs(i)
      return dig(cols, i, "musicResponsiveListItemFlexColumnRenderer", "text", "runs")
    end
    local track = {
      title = clean(run_text(runs(1))),
      id = dig(runs(1), 1, "navigationEndpoint", "watchEndpoint", "videoId") or dig(item, "playlistItemData", "videoId"),
      cover = cover_url(dig(item, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails")),
    }
    byline(track, runs(2))
    if valid(track) then
      out[#out + 1] = track
    end
  end)
  return out
end

--- Radyo listesi ve ilk şarkının söz sayfasının kimliği.
function M.parse_radio(data)
  local tabs = dig(data, "contents", "singleColumnMusicWatchNextResultsRenderer", "tabbedRenderer",
    "watchNextTabbedResultsRenderer", "tabs")
  local out, lyrics = {}, nil
  walk(dig(tabs, 1), "playlistPanelVideoRenderer", function(item)
    local track = {
      title = clean(run_text(dig(item, "title", "runs"))),
      id = item.videoId,
      cover = cover_url(dig(item, "thumbnail", "thumbnails")),
    }
    byline(track, dig(item, "longBylineText", "runs"))
    track.length = M.seconds(run_text(dig(item, "lengthText", "runs"))) or track.length
    if valid(track) then
      out[#out + 1] = track
    end
  end)
  for _, tab in ipairs(type(tabs) == "table" and tabs or {}) do
    local id = dig(tab, "tabRenderer", "endpoint", "browseEndpoint", "browseId")
    if type(id) == "string" and id:sub(1, 4) == "MPLY" then
      lyrics = id
    end
  end
  return out, lyrics
end

function M.parse_lyrics(data)
  local text, source
  walk(data, "musicDescriptionShelfRenderer", function(shelf)
    text = run_text(dig(shelf, "description", "runs"))
    source = run_text(dig(shelf, "footer", "runs"))
  end)
  if not text or text == "" then
    return nil
  end
  local lines = vim.split((text:gsub("\r", "")), "\n")
  if source and source ~= "" then
    vim.list_extend(lines, { "", clean(source) })
  end
  return lines
end

local function request(endpoint, body, cb)
  body.context = {
    client = {
      clientName = "WEB_REMIX",
      clientVersion = "1." .. os.date("!%Y%m%d") .. ".01.00",
      hl = M.lang,
      gl = M.region,
    },
  }
  local ok, proc = pcall(vim.system, {
    "curl", "--silent", "--show-error", "--fail", "--proto", "=https", "--max-time", "12", "--compressed",
    "--header", "content-type: application/json", "--header", "origin: https://music.youtube.com",
    "--data-binary", "@-", "--", BASE .. endpoint .. "?prettyPrint=false",
  }, { stdin = vim.json.encode(body), text = true, timeout = TIMEOUT_MS }, vim.schedule_wrap(function(res)
    if res.code ~= 0 then
      return cb(clean(res.stderr) ~= "" and clean(res.stderr) or "bağlantı kurulamadı")
    end
    local decoded, data = pcall(vim.json.decode, res.stdout, { luanil = { object = true, array = true } })
    if not decoded or type(data) ~= "table" then
      return cb("YouTube Music beklenmeyen bir yanıt verdi")
    end
    cb(nil, data)
  end))
  if not ok then
    vim.schedule(function()
      cb("curl çalıştırılamadı")
    end)
    return nil
  end
  return proc
end
M._request = request

function M.search(query, cb)
  return M._request("search", { query = query, params = SONGS }, function(err, data)
    cb(err, data and M.parse_search(data))
  end)
end

--- `cb(err, şarkılar, söz_kimliği)`; ilk şarkı verilenin kendisidir.
function M.radio(id, cb)
  return M._request("next", { videoId = id, playlistId = "RDAMVM" .. id, isAudioOnly = true }, function(err, data)
    if err then
      return cb(err)
    end
    cb(nil, M.parse_radio(data))
  end)
end

function M.lyrics(browse_id, cb)
  return M._request("browse", { browseId = browse_id }, function(err, data)
    cb(err, data and M.parse_lyrics(data))
  end)
end

--- Kapağı önbelleğe indirir; `cb(yol | nil)`.
function M.cover(track, cb)
  if not track.cover then
    return cb(nil)
  end
  local dir = vim.fn.stdpath("cache") .. "/ytmusic"
  local path = dir .. "/" .. track.id .. ".jpg"
  if vim.uv.fs_stat(path) then
    return cb(path)
  end
  vim.fn.mkdir(dir, "p")
  local part = ("%s.%d.part"):format(path, vim.uv.hrtime())
  vim.system({
    "curl", "--silent", "--fail", "--proto", "=https", "--max-time", "12", "--max-filesize", "4000000",
    "--output", part, "--", track.cover,
  }, { timeout = TIMEOUT_MS }, vim.schedule_wrap(function(res)
    if res.code == 0 and vim.uv.fs_rename(part, path) then
      return cb(path)
    end
    vim.uv.fs_unlink(part)
    cb(nil)
  end))
end

return M
