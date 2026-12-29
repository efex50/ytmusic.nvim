-- nvim --clean -n --headless -u NONE --cmd "set rtp+=$PWD" -l tests/test_api.lua
local api = require("ytmusic.api")
local eq = function(a, b) assert(vim.deep_equal(a, b), vim.inspect(a) .. " ~= " .. vim.inspect(b)) end
local function link(text, kind)
  return { text = text, navigationEndpoint = { browseEndpoint = { browseEndpointContextSupportedConfigs = {
    browseEndpointContextMusicConfig = { pageType = kind } } } } }
end
local BY = { link("Sanatçı", "MUSIC_PAGE_TYPE_ARTIST"), { text = " • " }, link("Albüm", "MUSIC_PAGE_TYPE_ALBUM"), { text = " • " }, { text = "3:07" } }
local function item(id, title, thumb)
  local function col(runs) return { musicResponsiveListItemFlexColumnRenderer = { text = { runs = runs } } } end
  return { musicResponsiveListItemRenderer = {
    flexColumns = { col({ { text = title, navigationEndpoint = { watchEndpoint = { videoId = id } } } }), col(BY) },
    thumbnail = { musicThumbnailRenderer = { thumbnail = { thumbnails = { { url = thumb } } } } },
  } }
end
local function search(items)
  return { contents = { tabbedSearchResultsRenderer = { tabs = { { tabRenderer = { content = { sectionListRenderer = {
    contents = { { musicShelfRenderer = { contents = items } } } } } } } } } } }
end
eq(api.parse_search(search({
  item("y8YU0ytA_X0", "Ad\nı", "https://yt3.googleusercontent.com/a=w60-h60-l90-rj"),
  item("../../etc/x", "kimlik geçersiz", "https://yt3.googleusercontent.com/a"),
  item("aaaaaaaaaaa", "yabancı kapak", "https://ornek.com/yt3.googleusercontent.com/a"),
})), {
  { id = "y8YU0ytA_X0", title = "Ad ı", artist = "Sanatçı", album = "Albüm", length = 187,
    cover = "https://yt3.googleusercontent.com/a=w544-h544-l90-rj" },
  { id = "aaaaaaaaaaa", title = "yabancı kapak", artist = "Sanatçı", album = "Albüm", length = 187 },
})
eq(api.parse_search({}), {})
eq(api.parse_search(search({ { musicResponsiveListItemRenderer = {} } })), {})
eq({ api.seconds("1:02:03"), api.seconds("0:59"), api.seconds("44 Mn") }, { 3723, 59 })

local tracks, lyrics = api.parse_radio({ contents = { singleColumnMusicWatchNextResultsRenderer = { tabbedRenderer = {
  watchNextTabbedResultsRenderer = { tabs = {
    { tabRenderer = { content = { x = { { playlistPanelVideoRenderer = { videoId = "y8YU0ytA_X0",
      title = { runs = { { text = "Ad" } } }, longBylineText = { runs = BY }, lengthText = { runs = { { text = "2:11" } } } } } } } } },
    { tabRenderer = { endpoint = { browseEndpoint = { browseId = "MPLYt_1" } } } },
  } } } } } })
eq({ tracks[1].id, tracks[1].length, lyrics }, { "y8YU0ytA_X0", 131, "MPLYt_1" })
eq(api.parse_radio({}), {})
eq(api.parse_lyrics({ a = { musicDescriptionShelfRenderer = { description = { runs = { { text = "bir\r\niki" } } },
  footer = { runs = { { text = "Kaynak" } } } } } }), { "bir", "iki", "", "Kaynak" })
eq(api.parse_lyrics({}), nil)
print("test_api: tamam")
