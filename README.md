# UnlockCheck

检测出口 IP 能不能用 Netflix、Disney+、YouTube Premium、Prime Video、ChatGPT、Gemini、Claude 和 Muse。

和常见的流媒体检测脚本不同，这个脚本只做这 8 个，每个服务至少两个探针互相印证。探针不一致、页面改版找不到标记时，结果是「无法判定」，不会硬报一个 Yes/No。

Check whether an exit IP can use Netflix, Disney+, YouTube Premium, Prime Video, ChatGPT, Gemini, Claude and Muse. Eight services only, each cross-checked by more than one probe. When probes disagree, the result is "unknown" instead of a guess.

## 快速开始 / Quick start

只需要 `curl`，在 Linux 上运行。默认 IPv4、IPv6 分开测，哪个通测哪个。脚本直接在内存里运行，不会在机器上留文件。

```bash
# 默认检测（语言跟随系统）
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh)

# 中文输出
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --lang zh

# English output
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --lang en
```

输出示例：

```text
UnlockCheck 1.0.6  流媒体与 AI 解锁检测

IPv4  出口 203.0.113.10 (US)
  Netflix          已解锁 (US)
  Disney+          已解锁 (US)
  YouTube Premium  已解锁 (US)
  Prime Video      已解锁 (US)
  ChatGPT          已解锁 (US)
  Gemini           已解锁 (US)
  Claude           需过验证 (US)
  Muse             网页可达 (US，实验性)
```

## 全部命令 / All commands

参数都加在同一条命令后面，可以组合：

```bash
# 只测 IPv4
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) -4

# 只测 IPv6
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) -6

# 只测指定服务（netflix disney youtube prime chatgpt gemini claude muse，逗号分隔）
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --only netflix,chatgpt

# 显示判定证据（每项多一行，不含链接）
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --verbose

# 中文 + 证据
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --lang zh --verbose

# 测代理节点出口（端口换成你本地代理的，支持 socks5h/http）
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --proxy socks5h://127.0.0.1:1080

# JSON 输出，方便脚本调用
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --json

# 单个请求超时秒数（3-60，默认 10，网络差时调大）
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --timeout 20

# 关闭颜色
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --no-color

# 查看帮助 / 版本
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --help
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh) --version
```

想下载到本地反复用：

```bash
curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh -o check.sh
bash check.sh --lang zh
```

测机场/自建节点时用 `--proxy` 指向本地代理端口，测的就是节点出口。也可以开 TUN 或全局代理后直接跑。环境变量里的 `http_proxy`/`https_proxy` 会被忽略，避免测错出口；要用代理就明确写 `--proxy`。

## 结果怎么读 / Reading the results

| 状态 | 意思 |
|---|---|
| 已解锁 | 多个探针一致确认可用，括号里是服务识别的地区 |
| 受限 | 能用但不完整，如 Netflix 仅自制剧、ChatGPT 仅网页 |
| 地区不支持 | 服务明确表示该地区没有这项服务 |
| IP 被封 | 服务明确拒绝了这个 IP |
| 需过验证 | 被风控拦在验证页，脚本无法确认；浏览器里过验证后可能能用 |
| 网络失败 | 连不上服务，和解锁无关，先查网络 |
| 无法判定 | 探针互相矛盾或页面结构变了，这次结果不要信 |
| 网页可达 | 仅 Muse：出口地区已上线且网页能打开，实验性 |

## 判定方法 / How it decides

- **Netflix**：两个非自制剧页面加一个自制剧页面。非自制剧能打开才是全解锁；两个都打不开、自制剧能打开是仅自制剧；自制剧也打不开是地区不支持。
- **Disney+**：设备接口换令牌，令牌接口返回 `forbidden-location` 就是 Disney 自己的封锁判定；再用首页跳转和 session 地区复核。
- **YouTube Premium**：Premium 页面里的地区代码和「该地区不可用」标记。
- **Prime Video**：首页分配的 `currentTerritory` 和 `isServiceRestricted` 标记。
- **ChatGPT**：网页入口、iOS 入口的地区/ISP 判定、Cloudflare trace 地区，三者对照。
- **Gemini**：页面内嵌的可用标记和国家代码。标记缺失时再查 /app 入口，并按 Google 识别的国家判定：不在支持名单的国家报地区不支持，正常首页加支持地区报已解锁。
- **Claude**：不支持地区会跳到 Anthropic 的 unavailable 页面。Claude 不返回地区，显示的是出口 IP 地区。
- **Muse**（实验性）：muse.ai 几乎任何地区都能打开，真正的门槛是登录时账号的地区。所以这里只报告出口地区是否在已上线名单（2026-12-22 核对）以及网页是否可达，不能代替登录验证。

## 边界 / Limits

- 检测的是**出口 IP 的地区和目录可用性**。账号所属地区、同户验证、DRM、设备限制不在检测范围内，登录后能不能播放/使用以账号为准。
- 不做「原生 / DNS 解锁」猜测。靠 DNS 解析结果猜解锁方式误报太多，这里不报。
- 服务改版可能让某个探针失效。失效时结果会变成「无法判定」，欢迎提 issue 附 `--json` 输出（里面有出口 IP，发之前可以打码）。

## 隐私 / Privacy

- 不统计运行次数，不上传结果，不下载远程数据文件，不自动安装软件。
- 请求只发给被检测的服务本身，以及 Cloudflare trace（查出口 IP 和地区，失败时回退 ipify）。
- `--proxy` 里的账号密码不会出现在输出里。

## 测试 / Tests

```bash
bash tests/test.sh
```

测试用假 curl 喂预置响应，不需要网络，覆盖每个服务的主要判定分支。

## License

MIT
