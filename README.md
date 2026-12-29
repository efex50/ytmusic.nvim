# ytmusic.nvim

[nvgui](https://github.com/efex50/nvgui) için YouTube Music çalar: arama, benzer şarkılardan radyo, albüm kapağı, şarkı sözleri.
Kapak nvgui'nin resim tuvaliyle, ses `mpv` ile gelir. Düz Neovim'de (nvgui eklentisi `runtimepath`'teyken) kapaksız çalışır.

Gerekenler: Neovim 0.11+, `mpv` 0.38+, `yt-dlp`, `curl`.

lazy.nvim ile:

    { "efex50/ytmusic.nvim", cmd = "YTMusic", opts = {} },

Kullanım:

    :YTMusic barış manço       ara
    :YTMusic                   pencereyi aç
    :YTMusic pause|next|prev|stop

Tuşlar: `Enter` çal, `a` sıraya ekle, `/` ara, `Tab` sonuçlar/sıra, `Space` duraklat, `n`/`p` sonraki/önceki,
`h`/`l` 10 sn sar, `+`/`-` ses, `q` kapat (müzik sürer), `Q` durdur, `?` yardım.

    require("ytmusic").setup({ radio = true, lyrics = true, volume = 70, lang = "tr", region = "TR" })

Durum satırı: `require("ytmusic").status()`

YouTube'un resmî bir müzik API'si yok; eklenti web sayfasının uçlarını kullanır. Google bunları değiştirirse bozulabilir ve
kullanım YouTube'un hizmet şartlarına tabidir. Hesaba girmez, çerez okumaz, şarkı indirmez.

Lisans: GPL-3.0
