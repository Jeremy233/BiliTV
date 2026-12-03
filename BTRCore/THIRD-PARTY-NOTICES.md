# Third-party notices

## Bilibili-thread-ripper

Source: https://github.com/MrTangLuyao/Bilibili-thread-ripper
Version: 2026.12.1.1, commit 8e7e7e6244e24076f4b50d8a699f7e8444010acb (2026-12-01)

Portions of `RangeCore.swift`, `SIDXParser.swift`, `CDNResolver.swift`, `AutoConcurrency.swift`, `Downloader.swift`, `BTRSettings.swift`, the bundled `cdn-hosts.json` host list, and the test cases marked "Ported from BTR" are Swift ports of that project's `src/range-core.js`, `src/sidx.js`, `src/cdn-resolver.js`, `src/idm-downloader.js`, `src/bridge.js` (defaults) and `dev/shared-core-test.js`.

```
MIT License

Copyright (c) 2026 Bilibili-thread-ripper contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## BiliFast

Source: https://github.com/KaiC5504/BiliFast (GPL-3.0), commit 9a0e086 (2026-12-03)

`NodeMemory.swift` and parts of `CDNResolver.swift` (ban probation), `LocalProxy.swift` (jump detection), `Downloader.swift` and `PlaybackSession.swift` (priming, audio first) are derived from its engine (`packages/bili_core/lib/src/engine/`). BiliTV is GPL-3.0 too; see the repository's `THIRD_PARTY_NOTICES.md` and `LICENSE`.

