Real fMP4 init segments (moov only, no media samples, no account data) from public Bilibili videos,
fetched 2026-12-01, used to test header probing:

| File | Video | qn | Expected |
|---|---|---|---|
| `hdr125.mp4` | BV1G7sz6hE8t | 125 HDR真彩 | PQ, no Dolby Vision |
| `dv126.mp4` | BV19u8BzREBk | 126 杜比视界 | HLG base + Dolby Vision 8.4, level 7 |
| `sdr120.mp4` | BV19u8BzREBk | 120 4K HEVC | SDR |
