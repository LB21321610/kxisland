# Credits

- Claude 🤖 一起写代码的 AI 搭档

## CodexBar

The Usage tab's cost estimate follows [CodexBar](https://github.com/steipete/CodexBar) by Peter Steinberger (MIT): how Claude Code log lines are filtered and de-duplicated (including "incomplete" streaming rows and replies repeated in subagent files), the cost formula (1-hour cache writes at twice the input price, long-context tiers), model ID normalising, and the models.dev price cache (24-hour refresh, 15-minute retry, merging with the old cache). Codex cost follows the same idea for Codex rollouts: prefer per-response `token_usage_record` rows, otherwise `last_token_usage`, and treat cached input as part of input. No CodexBar code is copied; kxisland's Swift is written from those rules.

Codex session archives (`.jsonl.zst`) are unpacked with the official Zstandard single-file decompressor 1.5.7 (BSD), amalgamated into `ClaudeIsland/Zstd/zstddeclib.c`.

The other AI services in the Usage tab were chosen with CodexBar's provider list as a guide. Where a service does not document its balance, the answer is read the way CodexBar reads it: GLM Coding Plan, Grok CLI, Gemini CLI, Antigravity CLI, Kimi Code, GitHub Copilot, Mistral, Synthetic, DeepInfra, Venice, Poe, Vercel, ZenMux, ElevenLabs, LiteLLM. Again no code is copied.

用量标签页的费用估算参考了 CodexBar 的做法：日志去重、计价规则、模型 ID 规范化和 models.dev 价格缓存。Codex 费用同样按本地 rollout 估算：有逐条 `token_usage_record` 就用它，否则用 `last_token_usage`，缓存输入算在输入里面。
Codex 的压缩日志（`.jsonl.zst`）用官方 Zstandard 1.5.7 单文件解压器（BSD）解压，源码在 `ClaudeIsland/Zstd/zstddeclib.c`。
其他 AI 服务的选择参考了 CodexBar 的列表；没有公开余额文档的服务（智谱套餐、Grok CLI、Gemini CLI、Antigravity CLI、Kimi Code、GitHub Copilot 等），返回内容的读法也参考了它，没有复制代码。

CodexBar licence:

```text
MIT License

Copyright (c) 2026 Peter Steinberger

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

## Perch

Sending a message from the notch into a Claude desktop app session follows [Perch](https://github.com/asafofer/perch) by Asaf Ofer and Perch contributors (MIT): mapping Claude Code session ids to the desktop app's `local_` sessions through `claude-code-sessions/*.json`, and typing into the session's message box and pressing Send through the Accessibility API, keeping the user's draft. kxisland's `ClaudeDesktopComposer.swift` and `ClaudeDesktopSessionIndex.swift` are written from that approach and changed where the desktop app here behaves differently (sidebar rows are links, labels are localised, the sidebar may be collapsed).

从刘海给 Claude 桌面版会话发消息参考了 Perch 的做法：用 `claude-code-sessions` 对照会话 ID，用辅助功能接口写入输入框、按发送并保留草稿。

Perch licence:

```text
MIT License

Copyright (c) 2026 Asaf Ofer and Perch contributors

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

## Open-Meteo

The Weather tab uses [Weather data by Open-Meteo.com](https://open-meteo.com/) (forecast API and geocoding API), offered under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The free API is for non-commercial use (under 10,000 calls a day). kxisland shows the data as Open-Meteo returns it, except that numbers are rounded and the first hour shows the current conditions. City search results come from the GeoNames database (CC BY 4.0) through Open-Meteo. The tab and the Weather settings pane link to Open-Meteo next to the data.

天气标签页的数据来自 Open-Meteo（预报和城市搜索接口，CC BY 4.0 许可，免费版仅限非商业用途）。显示时数字做了四舍五入，第一个小时显示当前实况。城市搜索的数据来自 GeoNames（CC BY 4.0）。标签页和设置页在数据旁边放了 Open-Meteo 的链接。

## ESPN

The Scores tab reads scores, schedules and team lists from the interface that ESPN's own website uses (`site.api.espn.com` and `site.web.api.espn.com`). It is not a public or documented API: it can change or stop working at any time. kxisland is not affiliated with, endorsed by or sponsored by ESPN. The app ships no ESPN logos, team logos or saved scores; league and team names belong to their owners. The Scores settings page names the source, and a game's details link to its page on ESPN.

比分标签页的比分、赛程和球队名单来自 ESPN 网站自己使用的接口（`site.api.espn.com` 和 `site.web.api.espn.com`）。它不是公开接口，也没有正式文档，随时可能改动或停用。kxisland 与 ESPN 没有任何关联，也没有得到 ESPN 的认可或赞助。app 不附带 ESPN 或球队的标志，也不附带比分数据；联赛和球队名称归各自所有者所有。比分设置页写明了数据来源，比赛详情里有链接可以打开 ESPN 上的对应页面。

## Tencent Sports

The Scores tab can also read scores and schedules from the interface that Tencent Sports' website uses (`matchweb.sports.qq.com`): as the main source if chosen in Settings, else only while ESPN does not answer. It is not a public or documented API either. kxisland is not affiliated with, endorsed by or sponsored by Tencent. The app ships a list of which team number at Tencent is which team at ESPN (`sports-tencent.json`, made by `tools/dev/sports-teams.py`), and no logos or scores.

比分标签页也可以从腾讯体育网站使用的接口（`matchweb.sports.qq.com`）读取比分和赛程：在设置里选为主要来源时使用，否则只在 ESPN 连不上时使用。它同样不是公开接口，也没有正式文档。kxisland 与腾讯没有任何关联，也没有得到腾讯的认可或赞助。app 附带一份腾讯和 ESPN 球队编号的对照表（`sports-tencent.json`，由 `tools/dev/sports-teams.py` 生成），不附带标志或比分。

## noble-ciphers and noble-hashes

The phone second screen's page encrypts with [@noble/ciphers](https://github.com/paulmillr/noble-ciphers) 2.5.0 (ChaCha20-Poly1305) and [@noble/hashes](https://github.com/paulmillr/noble-hashes) 2.5.0 (SHA-256, HMAC, HKDF) by Paul Miller (MIT). The needed modules are bundled unchanged into `ClaudeIsland/PhoneCompanionWeb/phone-noble.js` by `tools/dev/bundle-noble.py` (from the npm tarballs).

手机副屏网页的加密用了 noble-ciphers 和 noble-hashes（原样打包进 `phone-noble.js`）。

@noble/ciphers licence:

```text
The MIT License (MIT)

Copyright (c) 2022 Paul Miller (https://paulmillr.com)
Copyright (c) 2016 Thomas Pornin <pornin@bolet.org>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the “Software”), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

@noble/hashes licence:

```text
The MIT License (MIT)

Copyright (c) 2022 Paul Miller (https://paulmillr.com)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the “Software”), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## AI service icons

The one-colour icons of the AI services (`Assets.xcassets/AIIcons`) come from [Lobe Icons](https://github.com/lobehub/lobe-icons) 1.107.0 by LobeHub (MIT); the Xiaomi logo, used for MiMo, comes from [Simple Icons](https://github.com/simple-icons/simple-icons) 16.41.0 (CC0 1.0). Their size was changed and their paths were written out in full, since macOS misreads the shortened ones; the shapes are the same. The logos are trademarks of their owners and only say which service a number belongs to. kxisland is not affiliated with or endorsed by any of them.

AI 服务的单色图标来自 Lobe Icons（MIT），MiMo 用的小米标志来自 Simple Icons（CC0）。只改了尺寸和路径的写法，形状没变。这些标志是各自所有者的商标，在这里只用来说明数字属于哪个服务；kxisland 与它们没有任何关联，也没有得到认可或赞助。

Lobe Icons licence:

```text
MIT License

Copyright (c) 2023 LobeHub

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
