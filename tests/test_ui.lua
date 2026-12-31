-- Headless arayüz testleri (ağ ve mpv olmadan, gerçek nvim_input ile):
-- nvim --clean -n --headless -u NONE --cmd "set rtp+=$PWD,<nvgui deposu>" -l tests/test_ui.lua

-- `-l` script modunda ana girdi döngüsü çalışmadığından gerçek `nvim_input` ve kip
-- geçişleri için `nvim --embed` + `nvim_ui_attach` kullanılır.
local repo_dir = vim.fn.getcwd()
local kit = assert(vim.api.nvim_get_runtime_file("lua/nvgui/app/init.lua", false)[1], "nvgui 0.2.0+ runtimepath'te olmalı")
local kit_dir = vim.fn.fnamemodify(kit, ":p:h:h:h:h")

local chan = vim.fn.jobstart({
  "nvim", "--clean", "-n", "--embed", "-u", "NONE",
  "--cmd", "set rtp+=" .. repo_dir .. "," .. kit_dir,
}, { rpc = true })
assert(chan and chan > 0, "alt nvim başlatılamadı")

local function cleanup()
  pcall(vim.fn.jobstop, chan)
end

local function run()
  vim.rpcrequest(chan, "nvim_ui_attach", 120, 36, {})

  local function lua(code, args)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, args or {})
  end

  local function input(keys)
    vim.rpcrequest(chan, "nvim_input", keys)
  end

  local function settle(ms)
    vim.wait(ms or 30, function() return false end, 10)
  end

  local function wait_for(code, timeout_ms, desc)
    local ok = vim.wait(timeout_ms or 800, function()
      local good, val = pcall(lua, code)
      return good and val == true
    end, 10)
    if not ok then
      local extra = ""
      pcall(function()
        local snap = lua([[
          local ui = _G.T.ui
          local mode = vim.api.nvim_get_mode().mode
          local txt = ""
          if ui._app and vim.api.nvim_buf_is_valid(ui._app.buf) then
            txt = table.concat(vim.api.nvim_buf_get_lines(ui._app.buf, 0, -1, false), "\n")
          end
          return ("mode=%s open=%s sel=%s view=%s focus=%s search=%s(%s) help=%s\n%s"):format(
            mode, tostring(ui:is_open()), tostring(ui._sel.results), tostring(_G.T.yt._state.view),
            tostring(ui._focus), tostring(ui._search_open), tostring(ui._search_text), tostring(ui._help_open), txt)
        ]])
        extra = "\n" .. tostring(snap)
      end)
      error("zaman aşımı: " .. (desc or "koşul") .. extra, 2)
    end
  end

  -- Alt Neovim içinde sahte mpv, sahte api ve test yardımcıları kur.
  lua([[
    vim.o.timeoutlen = 500
    vim.g.mapleader = " "

    local T = {
      notifications = {},
      leader_hits = 0,
      mpv_instances = {},
      last_mpv = nil,
      pending_covers = {},
      last_search_query = nil,
      search_count = 0,
      set_image_calls = {},
    }
    _G.T = T

    vim.notify = function(msg, level)
      T.notifications[#T.notifications + 1] = { msg = tostring(msg), level = level }
    end

    vim.keymap.set("n", "<leader>x", function()
      T.leader_hits = T.leader_hits + 1
    end, { desc = "test leader" })

    -- nvgui eklentisi gerçek modülü baştan yüklemiş olabilir.
    package.loaded["nvgui.mpv"] = nil
    package.preload["nvgui.mpv"] = function()
      return {
        new = function(opts)
          local observers = {}
          local events = {}
          local p = {
            opts = opts,
            state = "acik",
            commands = {},
            props = {
              pause = false,
              volume = opts and opts.volume or 100,
              ["time-pos"] = 0,
              duration = 180,
              ["playlist-pos"] = 0,
            },
            closed = false,
          }
          function p:observe(name, fn)
            observers[name] = observers[name] or {}
            observers[name][#observers[name] + 1] = fn
          end
          function p:on(name, fn)
            events[name] = events[name] or {}
            events[name][#events[name] + 1] = fn
          end
          function p:emit_prop(name, val)
            p.props[name] = val
            for _, fn in ipairs(observers[name] or {}) do
              fn(val)
            end
          end
          function p:emit_ev(name, payload)
            for _, fn in ipairs(events[name] or {}) do
              fn(payload or {})
            end
          end
          function p:set(name, val)
            p:emit_prop(name, val)
          end
          function p:command(cmd)
            p.commands[#p.commands + 1] = cmd
            local op = cmd[1]
            if op == "cycle" and cmd[2] == "pause" then
              p:emit_prop("pause", not p.props.pause)
            elseif op == "add" and cmd[2] == "volume" then
              p:emit_prop("volume", p.props.volume + cmd[3])
            elseif op == "playlist-play-index" then
              p:emit_prop("playlist-pos", cmd[2])
            end
          end
          function p:close()
            p.closed = true
            p.state = "kapali"
          end
          T.mpv_instances[#T.mpv_instances + 1] = p
          T.last_mpv = p
          return p
        end,
      }
    end

    local tracks = {}
    for i = 1, 45 do
      tracks[i] = {
        id = ("id%09d"):format(i),
        title = ("Şarkı %02d"):format(i),
        artist = ("Sanatçı %02d"):format(i),
        album = ("Albüm %02d"):format(i),
        length = 120 + i * 5,
        cover = ("https://lh3.googleusercontent.com/cover%d=w544-h544"):format(i),
      }
    end
    T.tracks = tracks

    local sample_lyrics = {}
    for i = 1, 40 do
      sample_lyrics[i] = ("Söz satırı %02d burada"):format(i)
    end
    T.sample_lyrics = sample_lyrics

    package.preload["ytmusic.api"] = function()
      return {
        lang = "tr",
        region = "TR",
        search = function(query, cb)
          T.last_search_query = query
          T.search_count = T.search_count + 1
          cb(nil, tracks)
        end,
        radio = function(id, cb)
          cb(nil, { tracks[1], tracks[2], tracks[3], tracks[4] }, "MPLYt_" .. tostring(id))
        end,
        lyrics = function(_, cb)
          cb(nil, sample_lyrics)
        end,
        cover = function(track, cb)
          T.pending_covers[#T.pending_covers + 1] = { track = track, cb = cb }
        end,
      }
    end

    function T.screen_text()
      local app = T.ui._app
      assert(app and vim.api.nvim_buf_is_valid(app.buf), "app buffer geçerli değil")
      return table.concat(vim.api.nvim_buf_get_lines(app.buf, 0, -1, false), "\n")
    end

    function T.count_cmd(p, op)
      local n = 0
      for _, c in ipairs(p and p.commands or {}) do
        if c[1] == op then
          n = n + 1
        end
      end
      return n
    end

    function T.assert_no_normal_maps(buf)
      local plugin_keys = {
        [" "] = true, ["<Space>"] = true, ["<CR>"] = true, ["<Tab>"] = true,
        a = true, ["/"] = true, ["?"] = true, n = true, p = true,
        h = true, l = true, ["+"] = true, ["-"] = true, q = true, Q = true,
        j = true, k = true, G = true, g = true,
      }
      for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
        local desc = tostring(m.desc or "")
        assert(not desc:lower():find("ytmusic"), "global normal map bulundu: " .. desc)
      end
      if buf and vim.api.nvim_buf_is_valid(buf) then
        for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
          local desc = tostring(m.desc or "")
          assert(not desc:lower():find("ytmusic"), "buffer normal map bulundu: " .. desc)
          assert(not plugin_keys[m.lhs], "buffer normal map çakışması: " .. tostring(m.lhs))
        end
      end
    end

    -- :YTMusic komutu ve alt komutlarının varlığı
    vim.cmd("source " .. vim.fn.fnameescape(vim.fn.getcwd() .. "/plugin/ytmusic.lua"))
    T.yt = require("ytmusic")
    T.ui = T.yt._ui
    T.yt.setup({ radio = true, lyrics = true, volume = 70, lang = "tr", region = "TR" })
  ]])

  -- 1) Açılış: pencere sayısı yalnız 1 artar (sekme), terminal kipine girer, normal kip eşlemesi yok.
  local wins_before = lua("return #vim.api.nvim_list_wins()")
  local tabs_before = lua("return #vim.api.nvim_list_tabpages()")
  lua([[ T.yt.open("barış") ]])
  wait_for([[ return T.ui:is_open() and #T.yt._state.results == 45 ]], 1000, "açılış ve arama")
  wait_for([[ return vim.api.nvim_get_mode().mode == "t" ]], 800, "terminal (uygulama) kipine giriş")
  settle(40)

  local info = lua([[
    T.assert_no_normal_maps(T.ui._app.buf)
    return {
      wins = #vim.api.nvim_list_wins(),
      tabs = #vim.api.nvim_list_tabpages(),
      txt = T.screen_text(),
    }
  ]])
  assert(info.wins == wins_before + 1, ("pencere sayısı 1 artmalı: önce=%d sonra=%d"):format(wins_before, info.wins))
  assert(info.tabs == tabs_before + 1, ("sekme sayısı 1 artmalı: önce=%d sonra=%d"):format(tabs_before, info.tabs))
  assert(info.txt:find("Şarkı 01", 1, true), "liste ekrana çizilmedi:\n" .. info.txt)
  assert(info.txt:find("Sonuçlar: barış", 1, true), "liste başlığı çizilmedi:\n" .. info.txt)
  assert(info.txt:find("Sözler", 1, true), "sözler paneli çizilmedi:\n" .. info.txt)

  -- 2) j / k / <CR> gerçek tuşlarla (nvim_input)
  input("j")
  wait_for([[ return T.ui._sel.results == 2 ]], 500, "j ile 2. satır")
  input("j")
  wait_for([[ return T.ui._sel.results == 3 ]], 500, "j ile 3. satır")
  input("k")
  wait_for([[ return T.ui._sel.results == 2 ]], 500, "k ile 2. satır")
  input("<CR>")
  wait_for([[ return T.last_mpv ~= nil and T.yt._state.pos == 1 and T.yt._state.queue[1].id == T.tracks[2].id ]], 800, "<CR> ile çalma")
  lua([[
    T.last_mpv:emit_ev("file-loaded")
    T.last_mpv:emit_prop("duration", 180)
  ]])
  settle(50)

  local play_txt = lua("return T.screen_text()")
  assert(play_txt:find("▶", 1, true), "çalan şarkı işareti görünmedi:\n" .. play_txt)
  assert(play_txt:find("Şarkı 02", 1, true), "çalan şarkı bar'da görünmedi:\n" .. play_txt)

  -- 3) Kapak: yeni kapak hazır olmadan eskisi yeni şarkının yanında görünmez, sonra set_image çağrılır.
  assert(play_txt:find("Albüm 02", 1, true), "düz TUI'de kapak yerine alt metni görünmeli:\n" .. play_txt)
  lua([[
    local cov1 = T.pending_covers[#T.pending_covers]
    assert(cov1 and cov1.track.id == T.tracks[2].id, "kapak isteği şarkı 2 için olmalı")
    cov1.cb("/tmp/ytmusic-fake-cover-2.jpg")
  ]])
  settle(50)
  lua([[
    assert(T.ui._cover_surface ~= nil, "cover_surface oluşturulmalı")
    assert(T.ui._cover_surface.hidden == false, "kapak 1 hazır olunca görünür olmalı")
    local orig = T.ui._cover_surface.set_image
    T.ui._cover_surface.set_image = function(self, path)
      T.set_image_calls[#T.set_image_calls + 1] = path
      return orig(self, path)
    end
  ]])

  -- Şarkı 3'e geç; kapak callback henüz çağrılmadı!
  input("j<CR>")
  wait_for([[ return T.yt._state.queue[1] and T.yt._state.queue[1].id == T.tracks[3].id ]], 800, "şarkı 3'e geçiş")
  settle(50)
  local cov_wait = lua([[
    return {
      hidden = T.ui._cover_surface.hidden,
      alt = T.ui._cover_alt,
      txt = T.screen_text(),
    }
  ]])
  assert(cov_wait.hidden == true, "yeni kapak hazır değilken eski kapak gizli olmalı")
  assert(cov_wait.alt == "Albüm 03", "yeni kapak beklenirken alt yeni şarkının olmalı: " .. tostring(cov_wait.alt))
  assert(cov_wait.txt:find("Albüm 03", 1, true), "beklerken yeni şarkının alt metni çizilmeli:\n" .. cov_wait.txt)

  -- Kapak 3 hazır olunca set_image çağrılmalı ve surface açılmalı.
  lua([[
    local cov2 = T.pending_covers[#T.pending_covers]
    assert(cov2 and cov2.track.id == T.tracks[3].id, "kapak isteği şarkı 3 için olmalı")
    cov2.cb("/tmp/ytmusic-fake-cover-3.jpg")
    T.last_mpv:emit_ev("file-loaded")
    T.last_mpv:emit_prop("duration", 180)
  ]])
  settle(50)
  local cov_done = lua([[
    return {
      calls = T.set_image_calls,
      hidden = T.ui._cover_surface.hidden,
      txt = T.screen_text(),
    }
  ]])
  assert(#cov_done.calls == 1 and cov_done.calls[1] == "/tmp/ytmusic-fake-cover-3.jpg",
    "şarkı değişince set_image çağrılmalı: " .. vim.inspect(cov_done.calls))
  assert(cov_done.hidden == false, "yeni kapak hazır olunca surface görünür olmalı")
  assert(cov_done.txt:find("Albüm 03", 1, true), "düz TUI'de surface alt metni görünmeli")

  -- 4) Gerçek tuşla <Space> duraklatır.
  local cycle_before = lua([[ return T.count_cmd(T.last_mpv, "cycle") ]])
  input("<Space>")
  wait_for([[ return T.last_mpv.props.pause == true ]], 600, "<Space> duraklatmalı")
  assert(lua([[ return T.count_cmd(T.last_mpv, "cycle") ]]) == cycle_before + 1, "cycle bir kez çağrılmalı")
  assert(lua([[ return not T.ui._timer_running ]]), "duraklatılmışken zamanlayıcı çalışmamalı")

  -- 5) <C-\><C-n> sonrası 90 ms arayla <Space>, x => leader eşlemesi çalışır, pause değişmez!
  input("<C-\\><C-n>")
  wait_for([[ return vim.api.nvim_get_mode().mode:sub(1, 1) == "n" ]], 600, "normal kipe çıkış")
  local cycle_normal = lua([[ return T.count_cmd(T.last_mpv, "cycle") ]])
  input("<Space>")
  settle(90)
  input("x")
  wait_for([[ return T.leader_hits == 1 ]], 600, "<leader>x çalışmalı")
  assert(lua([[ return T.count_cmd(T.last_mpv, "cycle") ]]) == cycle_normal, "normal kipteki <Space> eklentiye gitmemeli")
  assert(lua([[ return T.last_mpv.props.pause == true ]]), "normal kipteki <Space> duraklatmayı değiştirmemeli")

  -- `i` ile uygulama kipine geri dön.
  input("i")
  wait_for([[ return vim.api.nvim_get_mode().mode == "t" ]], 600, "i ile uygulama kipine dönüş")
  input("<Space>")
  wait_for([[ return T.last_mpv.props.pause == false ]], 600, "dönüş sonrası <Space> sürdürmeli")

  -- 6) Zamanlayıcı: çalarken ve görünürken çalışır; sık time-pos selinde saniyede en çok 2 çizim.
  assert(lua([[ return T.ui._timer_running == true ]]), "çalarken ve görünürken zamanlayıcı çalışmalı")
  settle(30)
  local bar_start = lua([[ return T.ui._bar_draw_count ]])
  local start_ms = vim.uv.now()
  local sim_t = 10
  while vim.uv.now() - start_ms < 1150 do
    sim_t = sim_t + 0.5
    lua("T.last_mpv:emit_prop('time-pos', ...)", { sim_t })
    settle(50)
  end
  local bar_delta = lua([[ return T.ui._bar_draw_count ]]) - bar_start
  assert(bar_delta >= 1 and bar_delta <= 3,
    ("1.15s içinde bar çizimi 1..3 arasında olmalı (en çok 2/sn): %d"):format(bar_delta))

  -- 7) G, gg, <C-d>, <C-u>, <Tab> (sonuçlar -> sıra -> sözler -> sonuçlar)
  input("G")
  wait_for([[ return T.ui._sel.results == 45 ]], 500, "G sona gitmeli")
  input("gg")
  wait_for([[ return T.ui._sel.results == 1 ]], 500, "gg başa gitmeli")
  input("<C-d>")
  wait_for([[ return T.ui._sel.results > 1 ]], 500, "<C-d> aşağı inmeli")
  local after_cd = lua("return T.ui._sel.results")
  input("<C-u>")
  wait_for(("return T.ui._sel.results < %d"):format(after_cd), 500, "<C-u> yukarı çıkmalı")

  input("<Tab>")
  wait_for([[ return T.yt._state.view == "queue" and T.ui._focus == "list" ]], 500, "1. <Tab> sıraya geçmeli")
  input("<Tab>")
  wait_for([[ return T.ui._focus == "lyrics" ]], 500, "2. <Tab> sözlere geçmeli")
  input("j")
  wait_for([[ return T.ui._lyrics_scroll == 1 ]], 500, "sözler odağında j kaydırmalı")
  input("<Tab>")
  wait_for([[ return T.yt._state.view == "results" and T.ui._focus == "list" ]], 500, "3. <Tab> sonuçlara dönmeli")

  -- 8) / arama penceresi: UTF-8, <BS>, <C-u>, yapıştırma, <Esc> iptal, <CR> arama
  local sc_before = lua("return T.search_count")
  input("/")
  wait_for([[ return T.ui._search_open == true ]], 500, "/ arama penceresini açmalı")
  input("barışğ")
  wait_for([[ return T.ui._search_text == "barışğ" ]], 500, "UTF-8 yazı girilmeli")
  input("<BS>")
  wait_for([[ return T.ui._search_text == "barış" ]], 500, "<BS> tek UTF-8 harf silmeli")
  input("<C-u>")
  wait_for([[ return T.ui._search_text == "" ]], 500, "<C-u> metni temizlemeli")
  lua([[ T.ui._app:_enqueue_input("\27[200~mavi şafak\27[201~") ]])
  wait_for([[ return T.ui._search_text == "mavi şafak" ]], 500, "yapıştırma çalışmalı")
  input("<Esc>")
  wait_for([[ return T.ui._search_open == false ]], 700, "<Esc> aramayı kapatmalı")
  assert(lua("return T.search_count") == sc_before, "<Esc> arama yapmamalı")

  input("/")
  wait_for([[ return T.ui._search_open == true ]], 500, "2. arama penceresi açılmalı")
  input("barış manço<CR>")
  wait_for(("return T.ui._search_open == false and T.search_count == %d"):format(sc_before + 1), 700, "<CR> arama göndermeli")
  assert(lua("return T.last_search_query") == "barış manço", "arama sorgusu UTF-8 korunmalı")

  -- 9) ? yardım penceresi: açılır, herhangi bir tuş kapatır ve alttaki tuşu tetiklemez.
  local pause_before_help = lua("return T.last_mpv.props.pause")
  input("?")
  wait_for([[ return T.ui._help_open == true ]], 500, "? yardım açmalı")
  settle(40)
  local help_txt = lua("return T.screen_text()")
  assert(help_txt:find("duraklat / sürdür", 1, true), "yardım içeriği çizilmeli:\n" .. help_txt)
  input("<Space>")
  wait_for([[ return T.ui._help_open == false ]], 500, "herhangi bir tuş yardımı kapatmalı")
  assert(lua("return T.last_mpv.props.pause") == pause_before_help, "yardımı kapatan tuş duraklatmayı tetiklememeli")

  -- 10) Fare: tekerlek üzerinde olduğu paneli kaydırır, tıklama seçer, seçili satıra tıklama çalar, çubuğa tıklama atlar.
  local target_idx = lua([[
    local lrect = T.ui._list_win:rect()
    local scroll_before = T.ui._scroll.results
    T.ui._app:_enqueue_input(("\27[<65;%d;%dM"):format(lrect.col + 3, lrect.row + 2))
    return scroll_before
  ]])
  wait_for(("return T.ui._scroll.results > %d"):format(target_idx), 500, "liste tekerlek kaydırmalı")

  local ly_before = lua([[
    local ly_rect = T.ui._lyrics_win:rect()
    local b = T.ui._lyrics_scroll
    T.ui._app:_enqueue_input(("\27[<65;%d;%dM"):format(ly_rect.col + 3, ly_rect.row + 2))
    return b
  ]])
  wait_for(("return T.ui._lyrics_scroll > %d"):format(ly_before), 500, "sözler tekerlek kaydırmalı")

  local clicked_idx = lua([[
    local lrect = T.ui._list_win:rect()
    local idx = T.ui._scroll.results + 3
    local r_sgr = (lrect.row + 1 + 2) + 1
    local c_sgr = (lrect.col + 2) + 1
    T.click_r, T.click_c = r_sgr, c_sgr
    T.ui._app:_enqueue_input(("\27[<0;%d;%dM\27[<0;%d;%dm"):format(c_sgr, r_sgr, c_sgr, r_sgr))
    return idx
  ]])
  wait_for(("return T.ui._sel.results == %d"):format(clicked_idx), 500, "tıklama satırı seçmeli")
  lua([[ T.ui._app:_enqueue_input(("\27[<0;%d;%dM\27[<0;%d;%dm"):format(T.click_c, T.click_r, T.click_c, T.click_r)) ]])
  wait_for(("return T.yt._state.queue[1] and T.yt._state.queue[1].id == T.tracks[%d].id"):format(clicked_idx), 600, "seçili satıra tıklama çalmalı")

  local seeks_before = lua([[
    local bar_rect = T.ui._bar_win:rect()
    local g = T.ui._bar_geom
    assert(g.row >= 0 and g.col1 > g.col0, "bar geometrisi geçerli olmalı")
    local mid = math.floor((g.col0 + g.col1) / 2)
    local r_sgr = (bar_rect.row + g.row) + 1
    local c_sgr = (bar_rect.col + mid) + 1
    local b = T.count_cmd(T.last_mpv, "seek")
    T.ui._app:_enqueue_input(("\27[<0;%d;%dM\27[<0;%d;%dm"):format(c_sgr, r_sgr, c_sgr, r_sgr))
    return b
  ]])
  wait_for(("return T.count_cmd(T.last_mpv, 'seek') == %d"):format(seeks_before + 1), 500, "çubuğa tıklama seek göndermeli")
  local last_seek = lua([[ return T.last_mpv.commands[#T.last_mpv.commands] ]])
  assert(last_seek[3] == "absolute" and last_seek[2] > 60 and last_seek[2] < 120,
    "mutlak seek orta civarı olmalı: " .. vim.inspect(last_seek))

  -- 11) Dar pencere (<70 sütun): sağ panel gizlenir, genişletince geri gelir.
  vim.rpcrequest(chan, "nvim_ui_try_resize", 60, 36)
  wait_for([[ return T.ui._narrow == true and T.ui._cover_win.hidden == true and T.ui._lyrics_win.hidden == true ]], 800, "dar pencerede sağ panel gizlenmeli")
  vim.rpcrequest(chan, "nvim_ui_try_resize", 120, 36)
  wait_for([[ return T.ui._narrow == false and T.ui._cover_win.hidden == false and T.ui._lyrics_win.hidden == false ]], 800, "geniş pencerede sağ panel görünmeli")

  -- 11.5) Başka sekmeye geçince zamanlayıcı durmalı, dönünce başlamalı.
  lua([[ vim.cmd("tabnew") ]])
  wait_for([[ return not T.ui._timer_running ]], 500, "başka sekmede zamanlayıcı durmalı")
  lua([[ vim.cmd("tabclose") ]])
  wait_for([[ return T.ui._timer_running == true ]], 500, "sekmeye dönünce zamanlayıcı başlamalı")
  input("i")
  wait_for([[ return vim.api.nvim_get_mode().mode == "t" ]], 500, "sekme dönüşünde terminal kipi")

  -- 12) q arayüzü kapatır, müzik sürer; yeniden açılışta çalan şarkı ve liste geri çizilir.
  input("q")
  wait_for([[ return not T.ui:is_open() ]], 600, "q arayüzü kapatmalı")
  assert(lua("return #vim.api.nvim_list_wins()") == wins_before, "kapanışta pencere sayısı geri dönmeli")
  assert(lua("return T.last_mpv.closed == false"), "q müziği durdurmamalı")
  assert(lua("return not T.ui._timer_running"), "kapalıyken zamanlayıcı durmalı")

  lua("T.yt.open()")
  wait_for([[ return T.ui:is_open() and vim.api.nvim_get_mode().mode == "t" ]], 800, "yeniden açılış")
  settle(50)
  assert(lua("return #vim.api.nvim_list_wins()") == wins_before + 1, "yeniden açılışta pencere sayısı yalnız 1 artmalı")
  local reopened_txt = lua("return T.screen_text()")
  local want_title = lua(("return T.tracks[%d].title"):format(clicked_idx))
  assert(reopened_txt:find(want_title, 1, true), "yeniden açılışta çalan şarkı görünmeli:\n" .. reopened_txt)
  assert(lua("return T.ui._timer_running == true"), "müzik çalarken yeniden açılınca zamanlayıcı başlamalı")

  -- 13) Q hem müziği durdurur hem arayüzü kapatır.
  input("Q")
  wait_for([[ return (not T.ui:is_open()) and T.last_mpv.closed ]], 600, "Q ikisini de kapatmalı")
  assert(lua("return T.yt._state.pos == 0 and #T.yt._state.queue == 0"), "Q sonrası sıra temizlenmeli")

  -- 14) nvgui.app yüklenemezse anlaşılır hata verilir.
  local msg = lua([[
    local sl, sp = package.loaded["nvgui.app"], package.preload["nvgui.app"]
    package.loaded["nvgui.app"] = nil
    package.preload["nvgui.app"] = function() error("modül yok") end
    local before = #T.notifications
    T.yt.open()
    package.loaded["nvgui.app"] = sl
    package.preload["nvgui.app"] = sp
    assert(#T.notifications == before + 1, "bildirim gelmeli")
    return T.notifications[#T.notifications].msg
  ]])
  assert(msg:find("nvgui 0.2.0 ya da yenisi gerekli", 1, true), "beklenen hata mesajı yok: " .. tostring(msg))

  -- 15) :YTMusic komutu ve alt komutları
  lua([[
    T.yt.open("barış")
  ]])
  wait_for([[ return T.ui:is_open() and vim.api.nvim_get_mode().mode == "t" ]], 800, ":YTMusic yeniden açılış")
  -- Kalan kısayollar: a, n, p, h, l, +, -
  input("a")
  wait_for([[ return #T.yt._state.queue == 1 ]], 500, "a sıraya eklemeli")
  local cmds_before = lua([[ return #T.last_mpv.commands ]])
  input("nphl+-")
  wait_for(("return #T.last_mpv.commands >= %d"):format(cmds_before + 6), 600, "n/p/h/l/+/- komutları gitmeli")
  lua([[ vim.cmd("YTMusic stop") ]])
  assert(lua("return #T.yt._state.queue == 0"), ":YTMusic stop çalışmalı")
  input("q")
  wait_for([[ return not T.ui:is_open() ]], 600, "son kapanış")

  -- 16) lyrics = false iken sözler gizlenir ve <Tab> sonuçlar <-> sıra döner.
  lua([[
    T.yt.setup({ lyrics = false })
    T.yt.open("barış")
  ]])
  wait_for([[ return T.ui:is_open() and vim.api.nvim_get_mode().mode == "t" ]], 800, "lyrics=false açılış")
  assert(lua([[ return T.ui._lyrics_win.hidden == true ]]), "lyrics=false iken sözler gizli olmalı")
  input("<Tab>")
  wait_for([[ return T.yt._state.view == "queue" and T.ui._focus == "list" ]], 500, "lyrics=false 1. <Tab> sıra")
  input("<Tab>")
  wait_for([[ return T.yt._state.view == "results" and T.ui._focus == "list" ]], 500, "lyrics=false 2. <Tab> sonuçlar")
  input("q")
  wait_for([[ return not T.ui:is_open() ]], 600, "lyrics=false kapanış")
end

-- Satır sarma kelime arasındaki boşluğu yutmaz.
for w = 4, 30 do
  local line = "That's all we need because it's all we can take"
  local joined = table.concat(require("ytmusic.ui")._wrap_line(line, w), " ")
  if w >= 7 then
    assert(joined == line, ("sarma %d: %s"):format(w, joined))
  end
end

local ok, err = pcall(run)
cleanup()
if not ok then
  error(err, 0)
end
print("test_ui: tamam")
