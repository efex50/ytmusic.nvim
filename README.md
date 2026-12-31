# ytmusic.nvim

[nvgui](https://github.com/efex50/nvgui) için YouTube Music çalar: arama, benzer şarkılardan radyo, albüm kapağı, şarkı sözleri.
Arayüz tek buffer'lı `nvgui.app` sekmesinde açılır; kapak `nvgui` bağlıyken resim yüzeyiyle, düz TUI'de metin (`alt`) olarak gösterilir. Ses `mpv` ile çalar.

## Gerekenler

- Neovim 0.11+
- `nvgui` 0.2.0 ya da yenisi (`nvgui.app` kiti `runtimepath`'te olmalı)
- `mpv` 0.38+, `yt-dlp`, `curl`

## Kurulum (lazy.nvim)

```lua
{ "efex50/ytmusic.nvim", cmd = "YTMusic", opts = {} }
```

## Kullanım

```vim
:YTMusic barış manço       " ara ve aç
:YTMusic                   " arayüzü aç
:YTMusic pause|next|prev|stop
```

```lua
require("ytmusic").setup({ radio = true, lyrics = true, volume = 70, lang = "tr", region = "TR" })
```

Durum satırı: `require("ytmusic").status()`

## Kipler

Eklenti **hiçbir normal kip eşlemesi kurmaz**; `<leader>` ve `<C-w>` çakışmaz.

- **Uygulama kipi** (terminal kipi): açılışta aktiftir, bütün tuşlar eklentiye gider.
- **Normal kip**: `<C-\><C-n>` ile çıkılır; `<leader>` (örn. `<Space>`) ve `<C-w>` Neovim'e aittir.
- **Geri dönüş**: `i` ile uygulama kipine dönülür.

## Tuşlar

| Tuş | İşlev |
| --- | --- |
| `<CR>` | Seçili şarkıyı çal (sırada: o şarkıya geç) |
| `a` | Sıraya ekle |
| `/` | Uygulama içi arama penceresi (UTF-8, `<BS>`, `<C-u>`, yapıştırma, `<CR>`, `<Esc>`) |
| `<Tab>` / `<S-Tab>` | `sonuçlar → sıra → sözler` döngüsü (dar pencerede / sözler kapalıysa `sonuçlar ↔ sıra`) |
| `j` / `k`, `<Down>` / `<Up>` | Odaktaki panelde aşağı / yukarı |
| `<C-d>` / `<C-u>` | Yarım sayfa aşağı / yukarı |
| `gg` / `G` | Başa / sona git |
| `<Space>` | Duraklat / sürdür |
| `n` / `p` | Sonraki / önceki |
| `h` / `l` | 10 sn geri / ileri |
| `+` / `-` | Sesi aç / kıs |
| `?` | Yardım penceresi (herhangi bir tuş kapatır) |
| `q` | Arayüzü kapat (müzik sürer) |
| `Q` | Müziği durdur ve arayüzü kapat |

Fare: tekerlek üzerinde olduğu paneli kaydırır, tıklama seçer, seçili satıra tıklama çalar, ilerleme çubuğuna tıklama ilgili konuma atlar. Dar pencerede (`<70` sütun) sağ panel gizlenir.

YouTube'un resmî bir müzik API'si yok; eklenti web sayfasının uçlarını kullanır. Google bunları değiştirirse bozulabilir ve kullanım YouTube'un hizmet şartlarına tabidir. Hesaba girmez, çerez okumaz, şarkı indirmez.

Lisans: GPL-3.0
