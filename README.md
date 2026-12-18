# oh-my-plugin

统一存放 Lime 支持的四种批量导入 / 订阅格式的插件与主题资产：`lime`（原生 Lua 插件与语义主题目录）、`legado`（书源）、`musicfree`（音乐插件）、`venera-next`（漫画源，格式见下）。

在 Lime 中进入「订阅 → 添加订阅」，选择对应协议，粘贴下方链接即可批量导入。每组链接提供两版：**原版**为 GitHub raw 直连，**加速**为 gh-proxy.org 转发（国内网络优先用加速版）。

## Lime 原生插件

| 目录 | 原版链接（raw） | 加速链接（gh-proxy.org） |
| --- | --- | --- |
| 通用插件 | https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/lime/plugins/general/index.json | https://gh-proxy.org/https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/lime/plugins/general/index-gh-proxy.org.json |
| 成人插件 | https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/lime/plugins/adult/index.json | https://gh-proxy.org/https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/lime/plugins/adult/index-gh-proxy.org.json |

加速版使用独立文件 `index-gh-proxy.org.json`，其中的条目地址同样带加速前缀；两版除地址前缀外内容一致。

## Lime 主题

| 目录 | 原版链接（raw） | 加速链接（gh-proxy.org） |
| --- | --- | --- |
| 主题目录 | https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/lime/themes/index.json | https://gh-proxy.org/https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/lime/themes/index-gh-proxy.org.json |

## Legado 书源

Legado 官方批量导入格式为书源对象数组，仓库中的 `legado/index.json` 即按此格式合并全部书源生成（条目为各书源原版文件内容的合并，`bookSourceUrl` 保持原样），也可直接在 Legado 官方客户端通过网络导入该链接。

| 目录 | 原版链接（raw） | 加速链接（gh-proxy.org） |
| --- | --- | --- |
| 书源集合 | https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/legado/index.json | https://gh-proxy.org/https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/legado/index.json |

`legado/` 下另有四个单书源文件（`69书吧.json`、`幻梦轻说.json`、`阅友小说.json`、`阅读助手.json`），与集合文件内容同源，可单独导入。

## MusicFree 插件

MusicFree 官方订阅格式为 `{ desc, plugins: [{ name, url, version }] }`，仓库中的 `musicfree/index.json` 按此格式生成，条目指向原版插件脚本（当前为酷我音乐源 `kuwo.js`），也可直接在 MusicFree 官方客户端通过插件订阅导入该链接。

| 目录 | 原版链接（raw） | 加速链接（gh-proxy.org） |
| --- | --- | --- |
| 插件目录 | https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/musicfree/index.json | https://gh-proxy.org/https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/musicfree/index.json |

## Venera-Next 漫画源

Venera-Next 官方批量订阅格式为 `[{ name, fileName?, key, version, url? }]`（`url` 为空时按 `fileName` 相对订阅地址解析）。仓库中的 `venera-next/index.json` 按此格式生成，含 5 个自托管脚本（拷贝漫画、包子漫画、漫蛙吧、Komiic、禁漫天堂）与 2 个钉住上游版本的外部条目（ehentai、漫画柜）；脚本自更新地址已同步指向本仓库原版链接。也可在 Venera-Next 官方客户端通过源仓库方式导入同一索引。

| 目录 | 原版链接（raw） | 加速链接（gh-proxy.org） |
| --- | --- | --- |
| 漫画源索引 | https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/venera-next/index.json | https://gh-proxy.org/https://raw.githubusercontent.com/Meinil/oh-my-plugin/refs/heads/main/venera-next/index.json |

来源：[moonskycake/venera-next](https://github.com/moonskycake/venera-next)（迁入时脚本内容不变，仅自更新 `url` 改指本仓库）。
