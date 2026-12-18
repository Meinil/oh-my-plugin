-- =====================================================================
-- 速读谷 Lime 书源
-- 站点结构（2026-12 实测）：
--   列表页  div.item > a > img + div.itemtxt(h3/a、p/span、p/a、ul/li/a)
--   详情页  div.item 内 h1/a、p/span、p/a，简介 div.des，目录 #list、#pages
--   正文页  div.con 内以 <br /> 分段；长章节通过 .prenext 的“下一页”分页
--   搜索    POST /modules/article/search.php（精确书名命中会 302 到详情页）
-- =====================================================================
local BASE = "https://www.sudugu.cc"
local TZ_OFFSET = 8 * 60 * 60
local REPLACEMENT_KEY = "chapter:replacement"

-- 本插件的替换净化规则；设置页关闭后全部停用。
local REPLACEMENT_RULES = {
    { from = "「", to = "“" },
    { from = "」", to = "”" },
}

-- 章节列表中的非正文入口（正常目录里不会出现，防御性过滤）。
local CHAPTER_BLACKLIST = {
    ["开始阅读"] = true,
    ["加入书架"] = true,
    ["TXT下载"] = true,
}

-- 发现页分类；field 同时用于 URL 构造。
local CATEGORIES = {
    { field = "recent", label = "最近更新" },
    { field = "top", label = "阅读排行" },
    { field = "quanben", label = "完结小说" },
    { field = "1", label = "玄幻小说" },
    { field = "2", label = "仙侠小说" },
    { field = "3", label = "都市小说" },
    { field = "4", label = "历史小说" },
    { field = "5", label = "军事小说" },
    { field = "6", label = "科幻小说" },
    { field = "7", label = "言情小说" },
    { field = "8", label = "轻小说" },
    { field = "9", label = "诸天无限" },
    { field = "10", label = "游戏小说" },
    { field = "11", label = "奇幻小说" },
    { field = "12", label = "悬疑小说" },
    { field = "13", label = "体育小说" },
    { field = "14", label = "官场小说" },
    { field = "15", label = "武侠小说" },
    { field = "16", label = "现实小说" },
}

-- 这些分类只有一页：服务端即使给出翻页链接，后续页也返回同一批内容。
local SINGLE_PAGE_CATEGORIES = {
    recent = true,
    top = true,
}

-- 章节正文中单独成段的站点提示，按整段精确匹配，避免误删正文。
local NOISE_PARAGRAPHS = {
    ["速读谷"] = true,
    ["速.读.谷"] = true,
    ["速 读 谷"] = true,
    ["速讀谷"] = true,
    ["shudugu.org"] = true,
    ["www.shudugu.org"] = true,
    ["看最新完整章節，就上速讀谷"] = true,
    ["谷内无错 可以速读"] = true,
    ["谷内无错  可以速读"] = true,
    ["最⊥新⊥小⊥说⊥在⊥⊥⊥首⊥发！"] = true,
    ["??.??m本最新内容"] = true,
    ["&qt;"] = true,
    ["最后一批邀请码1900人发放，官方反馈群1104270100"] = true,
    ["（本章完）"] = true,
    ["(本章完)"] = true,
    ["（本章未完，请翻页）"] = true,
    ["(本章未完，请翻页)"] = true,
    ["（本章未完,请翻页）"] = true,
    ["(本章未完,请翻页)"] = true,
    ["101??????.??????全手打无错站"] = true,
}

-- 站点提示和广告行统一用 Rust 正则匹配；只处理整段，正文中的普通引用保持原样。
local NOISE_LINE_PATTERN = "(?i)" .. table.concat({
    "^更新不易.*?看最新章节$",
    "^更新不易.*?看最新无错章节$",
    "^更新不易.*?最新小说章节$",
    "^本章节未完.*?请订阅$",
    -- 101??????.????? / ????????????.?????? / ①?①???.??? / 101kan.com
    "(?:[0-9]{2,}|[①-⑳]|[?？])[?？0-9A-Za-z①-⑳]{1,}\\.[?？A-Za-z]{2,}",
    "全\\s*手\\s*打\\s*无\\s*错\\s*站",
    "本\\s*书\\s*首\\s*发",
    "更\\s*新\\s*不\\s*易[，,\\s]*记\\s*得\\s*分\\s*享\\s*网",
    "全\\s*网\\s*最\\s*快\\s*小\\s*说\\s*站",
    "记\\s*住\\s*我\\s*们\\s*网",
    "读\\s*者\\s*记.{0,20}域\\s*名",
    "请\\s*记\\s*住.*网\\s*站.*观\\s*看\\s*最\\s*快\\s*的\\s*章\\s*节\\s*更\\s*新",
}, "|")

-- 101 推广语可能插在正文句间，按原文整体删除。
local INLINE_NOISE_TEXT = "（请记住101??????.??????网站，观看最快的章节更新）"

local NAV_HEADERS = {
    ["User-Agent"] = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36",
    ["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
    ["Accept-Language"] = "zh-CN,zh;q=0.9",
    ["Referer"] = BASE .. "/",
}

-- =====================================================================
-- 基础工具
-- =====================================================================

--- 去除首尾 Unicode 空白（含全角空格、nbsp、emsp 等实体的替换结果）。
local function trim(value)
    if not value or value == "" then return "" end
    return lime.text.trim(value)
end

--- 把相对地址拼成绝对地址。
local function absolutize(url, base)
    if not url or url == "" then return "" end
    if url:sub(1, 4) == "http" then return url end
    if url:sub(1, 1) == "/" then return BASE .. url end
    return base .. url
end

--- 去掉 URL 片段，避免把 #dir 之类的锚点带进资源身份。
local function stripFragment(url)
    return (url:gsub("#.*$", ""))
end

--- 站点用 href="javascript:void(0);" + data-enc 表示加密章节。
local function isUsableHref(href)
    return href ~= nil
        and href ~= ""
        and href ~= "#"
        and href:sub(1, 11):lower() ~= "javascript:"
end

--- 读取普通 href；加密链接回退到 base64 的 data-enc。
local function anchorUrl(anchor, base)
    if not anchor then return "" end
    local href = anchor:attr("href")
    if not isUsableHref(href) then
        local encoded = anchor:attr("data-enc")
        if encoded and encoded ~= "" then
            href = lime.crypto.base64Decode(encoded)
        end
    end
    if not isUsableHref(href) then return "" end
    return stripFragment(absolutize(href, base))
end

local function selectText(parent, selector)
    local element = parent:select(selector)
    if not element then return "" end
    return trim(element:text() or "")
end

local function selectAttr(parent, selector, key)
    local element = parent:select(selector)
    if not element then return nil end
    return element:attr(key)
end

--- 从书籍 URL 构造封面；站点规则：id 超过 3 位时取前缀，否则为 0。
local function coverFromBookUrl(bookUrl)
    local id = bookUrl and bookUrl:match("/(%d+)/?$")
    if not id then return nil end
    local prefix = #id > 3 and id:sub(1, #id - 3) or "0"
    return BASE .. "/files/article/image/" .. prefix .. "/" .. id .. "/" .. id .. "s.jpg"
end

--- 来源声明的发行状态（0未知、1预告、2连载、3暂停、4完结、5终止）。
local function publicationStatus(statusText)
    local text = trim(statusText)
    if text == "连载中" or text == "更新中" then return 2 end
    if text == "已完结" or text == "完结" or text == "已完成" then return 4 end
    if text == "暂停更新" or text == "暂停" then return 3 end
    if text == "太监" or text == "已断更" then return 5 end
    return 0
end

-- =====================================================================
-- HTML 实体与正文清理
-- =====================================================================

local NAMED_ENTITIES = {
    ["amp"] = "&",
    ["apos"] = "'",
    ["emsp"] = "    ",
    ["ensp"] = "  ",
    ["gt"] = ">",
    ["hellip"] = "…",
    ["ldquo"] = "“",
    ["lsquo"] = "‘",
    ["lt"] = "<",
    ["mdash"] = "—",
    ["middot"] = "·",
    ["nbsp"] = " ",
    ["ndash"] = "–",
    ["quot"] = '"',
    ["rdquo"] = "”",
    ["rsquo"] = "’",
    ["thinsp"] = " ",
}

--- 仅在当前映射表内解码；未知实体原样保留。
local function decodeEntities(value)
    return (value:gsub("&([#%w]+);", function(body)
        local decimal = body:match("^#(%d+)$")
        if decimal then
            local code = tonumber(decimal)
            if code and code > 0 and code <= 0x10FFFF
                and not (code >= 0xD800 and code <= 0xDFFF) then
                return utf8.char(code)
            end
            return nil
        end
        local hexadecimal = body:match("^#[xX]([%da-fA-F]+)$")
        if hexadecimal then
            local code = tonumber("0x" .. hexadecimal .. "p0")
            if code and code > 0 and code <= 0x10FFFF
                and not (code >= 0xD800 and code <= 0xDFFF) then
                return utf8.char(code)
            end
            return nil
        end
        return NAMED_ENTITIES[body]
    end))
end

-- =====================================================================
-- 替换净化
-- =====================================================================

--- 未保存过设置时默认启用替换净化。
local function isReplacementEnabled()
    return lime.storage.get(REPLACEMENT_KEY) ~= "false"
end

local function applyReplacementRules(text)
    for _, rule in ipairs(REPLACEMENT_RULES) do
        text = lime.text.replace(text, rule.from, rule.to)
    end
    return text
end

--- 整段站点提示：精确匹配，或按完整句式 / 广告正则匹配。
local function isNoiseParagraph(paragraph)
    if NOISE_PARAGRAPHS[paragraph] then return true end
    local hint = paragraph:gsub("[!%.]$", ""):gsub("！$", ""):gsub("。$", "")
    if NOISE_PARAGRAPHS[hint] then return true end
    return lime.text.regexFind(hint, NOISE_LINE_PATTERN) ~= nil
end

-- 标题比较忽略 Unicode 空白与零宽字符。
local TITLE_IGNORED_PATTERN = "[\\s\226\128\139\226\128\140\226\128\141\239\187\191]+"

--- 去掉标题中的空白、零宽字符后比较。
local function normalizeTitle(value)
    return lime.text.regexReplace(value, TITLE_IGNORED_PATTERN, "")
end

local CHAPTER_TITLE_PATTERN = "^第[零〇一二三四五六七八九十百千万亿两半0123456789]+章(.*)$"

--- 提取已归一化标题「第…章」后的文本；章节号可能使用中文数字或阿拉伯数字。
local function titleSuffix(normalizedTitle)
    local found = lime.text.regexFind(normalizedTitle, CHAPTER_TITLE_PATTERN)
    if not found then return nil end
    local suffix = lime.text.regexReplace(found.groups[1], "^[-:：]", "")
    return lime.text.regexReplace(suffix, "[（(][^（）()]*求月票[）)]$", "")
end

local function isDuplicateHeading(paragraph, chapterName)
    if not chapterName or chapterName == "" then return false end
    local title = normalizeTitle(chapterName)
    local first = normalizeTitle(paragraph)
    if first == title then return true end
    -- 目录与正文的章节号可能不一致，按「章」后的标题文本匹配。
    local suffix = titleSuffix(title)
    return suffix ~= nil and suffix ~= "" and titleSuffix(first) == suffix
end

--- 对单个正文段落执行替换净化；标题去重只检查首个有效段落。
local function purifyLine(line, chapterName, headingState)
    line = trim(lime.text.replace(line, INLINE_NOISE_TEXT, ""))
    line = trim(line:gsub("（本章完）$", ""):gsub("%(本章完%)$", ""))
    if line == "" or isNoiseParagraph(line) then return "" end
    if not headingState.checked then
        headingState.checked = true
        if isDuplicateHeading(line, chapterName) then return "" end
    end
    line = applyReplacementRules(line)
    if isNoiseParagraph(line) then return "" end
    return line
end

--- 把正文 HTML 片段转换为按段落拆分的纯文本。
local function htmlToParagraphs(raw, chapterName, headingState)
    if not raw or raw == "" then return {} end
    -- 去掉不会被 DOM 文本读取的脚本/样式内容。
    raw = raw:gsub("<script[^>]*>.-</script>", "")
    raw = raw:gsub("<style[^>]*>.-</style>", "")

    local text = raw
        :gsub("<br%s*/?>", "\n")
        :gsub("</p%s*>", "\n")
        :gsub("</div%s*>", "\n")
        :gsub("<[^>]*>", "")
    text = decodeEntities(text)
    text = lime.text.replace(lime.text.replace(text, "\r\n", "\n"), "\r", "\n")

    local purify = isReplacementEnabled()
    local paragraphs = {}
    for _, line in ipairs(lime.text.split(text, "\n")) do
        line = trim(line)
        if line ~= "" and purify then
            line = purifyLine(line, chapterName, headingState)
        end
        if line ~= "" then
            paragraphs[#paragraphs + 1] = line
        end
    end
    return paragraphs
end

-- =====================================================================
-- HTTP
-- =====================================================================

local function requestError(status)
    if status == 429 then
        error({ code = 2003, message = "速读谷请求过于频繁，请稍后重试" })
    end
    error({ code = 2006, message = "速读谷请求失败：HTTP " .. tostring(status) })
end

--- 识别 Jieqi 搜索软限流错误页（HTTP 200），按 2003 规范上报等待时长。
local function assertNotRateLimited(html)
    local sec = html and html:match("两次搜索的间隔时间不得少于%s*(%d+)%s*秒")
    if sec then
        local seconds = tonumber(sec) or 5
        if seconds < 1 then seconds = 5 end
        error({
            code = 2003,
            message = "速读谷搜索过于频繁，请至少间隔 " .. tostring(seconds) .. " 秒后重试",
            retryAfterMs = seconds * 1000,
        })
    end
end

local function httpGet(url, headers)
    local response = lime.http.get(url, headers or NAV_HEADERS)
    if response.status < 200 or response.status >= 300 then
        requestError(response.status)
    end
    return response:text()
end

local function httpPost(url, body, headers)
    local response = lime.http.post(url, body, headers or NAV_HEADERS)
    if response.status < 200 or response.status >= 300 then
        requestError(response.status)
    end
    return response:text()
end

-- =====================================================================
-- 记录解析
-- =====================================================================

--- 从 div.itemtxt 内提取作者（兼容详情页的 p/a 与搜索页的 ul/li）。
local function extractAuthor(itemElement)
    for _, anchor in ipairs(itemElement:selectAll("div.itemtxt p a") or {}) do
        local text = trim(anchor:text() or "")
        local name = text:match("^作者：%s*(.-)$") or text:match("^作者:%s*(.-)$")
        if name and trim(name) ~= "" then return trim(name) end
    end
    for _, item in ipairs(itemElement:selectAll("div.itemtxt ul li") or {}) do
        local text = trim(item:text() or "")
        local name = text:match("^作者：%s*(.-)$") or text:match("^作者:%s*(.-)$")
        if name and trim(name) ~= "" then return trim(name) end
    end
    return ""
end

--- 列表页/搜索页共用的条目解析；搜索页额外带简介，列表页没有简介。
local function parseItems(document, includeIntro)
    local records = {}
    for _, item in ipairs(document:selectAll("div.item") or {}) do
        local titleElement = item:select("div.itemtxt h3 a")
            or item:select("div.itemtxt h1 a")
        local url = anchorUrl(titleElement, BASE)
        if url ~= "" then
            local name = titleElement and trim(titleElement:text() or "") or ""
            if name == "" then
                name = selectAttr(item, "a img", "alt") or selectAttr(item, "img", "alt") or ""
            end

            local spans = item:selectAll("div.itemtxt p span") or {}
            local status = spans[1] and trim(spans[1]:text() or "") or ""
            local kind = spans[2] and trim(spans[2]:text() or "") or ""

            local latest = item:select("div.itemtxt ul li a")
            local latestChapter = latest and trim(latest:text() or "") or ""
            local latestChapterUrl = anchorUrl(latest, BASE)

            local intro = ""
            if includeIntro then
                intro = selectText(item, "div.itemtxt > p")
                intro = intro:gsub("^简介：%s*", ""):gsub("^简介:%s*", "")
            end

            local cover = selectAttr(item, "a img", "src") or selectAttr(item, "img", "src") or ""
            if cover == "" then cover = coverFromBookUrl(url) or "" end

            if name ~= "" then
                records[#records + 1] = {
                    id = url,
                    url = url,
                    name = name,
                    author = extractAuthor(item),
                    cover = cover ~= "" and { url = cover } or nil,
                    intro = intro,
                    latestChapter = latestChapter,
                    latestChapterUrl = latestChapterUrl,
                    tags = kind ~= "" and { kind } or {},
                    publicationStatus = publicationStatus(status),
                }
            end
        end
    end
    return records
end

--- 详情页解析；搜索精确命中时会直接 302 到详情页，也走这里。
local function parseDetail(document, html, fallbackUrl)
    local item = document:select("div.item")
    local titleElement = item and item:select("div.itemtxt h1 a") or nil
    local url = anchorUrl(titleElement, BASE)
    if url == "" and fallbackUrl and fallbackUrl ~= "" then
        url = stripFragment(absolutize(fallbackUrl, BASE))
    end

    local name = titleElement and trim(titleElement:text() or "") or ""
    if name == "" then name = selectAttr(document, "div.item img", "alt") or "" end
    if url == "" or name == "" then
        error({ code = 2004, message = "速读谷页面结构变化，无法解析书籍详情" })
    end

    local spans = item and item:selectAll("div.itemtxt p span") or {}
    local status = spans[1] and trim(spans[1]:text() or "") or ""
    local kind = spans[2] and trim(spans[2]:text() or "") or ""

    local latest = item and item:select("div.itemtxt ul li a") or nil
    local latestChapter = latest and trim(latest:text() or "") or ""
    local latestChapterUrl = anchorUrl(latest, BASE)

    local cover = (item and selectAttr(item, "a img", "src"))
        or selectAttr(document, "div.item img", "src")
        or coverFromBookUrl(url)
        or ""

    local intro = selectText(document, "div.des")

    local contentCount = 0
    local rawWords = html:match("towan%('(%d+)'%)")
    if rawWords then contentCount = tonumber(rawWords) or 0 end

    -- #pages 始终存在（单页也显示 1/1）；多页时详情页只有前 1000 章，
    -- 章节数交由 chapterList 回填。
    local chapterCount = 0
    local pagesText = selectText(document, "#pages")
    local totalPages = tonumber(pagesText:match("(%d+)%s*/%s*(%d+)"))
    if not totalPages or totalPages <= 1 then
        chapterCount = #(document:selectAll("#list a") or {})
    end

    local latestUpdateTime = nil
    local updateText = selectText(document, "#dir span")
    if updateText ~= "" then
        latestUpdateTime = lime.time.parse_offset(
            "更新时间：YYYY-MM-dd HH:mm", updateText, TZ_OFFSET
        )
    end

    local tags = {}
    if kind ~= "" then tags[#tags + 1] = kind end
    if status ~= "" then tags[#tags + 1] = status end

    return {
        id = url,
        url = url,
        name = name,
        author = extractAuthor(item or document),
        cover = cover ~= "" and { url = cover } or nil,
        intro = intro,
        contentCount = contentCount,
        latestChapter = latestChapter,
        latestChapterUrl = latestChapterUrl,
        latestUpdateTime = latestUpdateTime,
        chapterCount = chapterCount,
        tags = tags,
        kind = kind ~= "" and kind or "小说",
        publicationStatus = publicationStatus(status),
        tocUrl = url,
    }
end

-- =====================================================================
-- 能力实现
-- =====================================================================

local function search(query)
    query = query or {}
    local keyword = trim(query.keyword or "")
    local page = query.page or 1
    if page > 1 then return { records = {} } end

    local encoded = lime.crypto.urlEncode(keyword)
    local body = "searchkey=" .. (encoded or "") .. "&action=login&searchtype=all&submit="
    local headers = {
        ["User-Agent"] = NAV_HEADERS["User-Agent"],
        ["Accept"] = NAV_HEADERS["Accept"],
        ["Accept-Language"] = NAV_HEADERS["Accept-Language"],
        ["Content-Type"] = "application/x-www-form-urlencoded",
        ["Origin"] = BASE,
        ["Referer"] = BASE .. "/modules/article/search.php",
    }
    local html = httpPost(BASE .. "/modules/article/search.php", body, headers)
    assertNotRateLimited(html)
    local document = lime.dom.parse(html)

    -- 精确书名会 302 到书籍详情页。
    if document:select("#list") then
        return { records = { parseDetail(document, html, "") } }
    end
    return { records = parseItems(document, true) }
end

local function resourceInfo(request)
    local resource = request and request.resource or {}
    local url = resource.url or resource.id or ""
    if url == "" then error({ code = 2007, message = "缺少书籍地址" }) end

    local html = httpGet(url, NAV_HEADERS)
    local record = parseDetail(lime.dom.parse(html), html, url)
    if resource.id and resource.id ~= "" then record.id = resource.id end
    return record
end

local function chapterList(request)
    local resource = request and request.resource or {}
    local bookUrl = resource.url or resource.id or ""
    if bookUrl == "" then error({ code = 2007, message = "缺少书籍地址" }) end

    local chapters = {}
    local seenChapters = {}
    local seenPages = {}
    local pageUrl = bookUrl
    local pageCount = 0

    while pageUrl and pageUrl ~= "" and not seenPages[pageUrl] and pageCount < 50 do
        seenPages[pageUrl] = true
        pageCount = pageCount + 1

        local html = httpGet(pageUrl, NAV_HEADERS)
        local document = lime.dom.parse(html)
        for _, anchor in ipairs(document:selectAll("#list a") or {}) do
            local href = anchor:attr("href")
            if not isUsableHref(href) then
                -- 站点对部分章节使用 data-enc（base64 后的真实地址）。
                local encoded = anchor:attr("data-enc")
                if encoded and encoded ~= "" then
                    href = lime.crypto.base64Decode(encoded)
                end
            end

            if isUsableHref(href) then
                local chapterUrl = stripFragment(absolutize(href, pageUrl))
                local name = trim(anchor:text() or "")
                if name ~= "" and not CHAPTER_BLACKLIST[name] and not seenChapters[chapterUrl] then
                    seenChapters[chapterUrl] = true
                    chapters[#chapters + 1] = {
                        id = chapterUrl,
                        name = name,
                        url = chapterUrl,
                        index = #chapters,
                    }
                end
            end
        end

        local nextElement = document:select("#pages a.gr")
        local nextHref = nextElement and nextElement:attr("href") or nil
        if isUsableHref(nextHref) then
            pageUrl = absolutize(nextHref, pageUrl)
        else
            pageUrl = nil
        end
    end

    return { chapters = chapters }
end

local function chapterContent(request)
    local chapter = request and request.chapter or {}
    local chapterName = chapter.name or ""
    local pageUrl = chapter.url or ""
    if pageUrl == "" then error({ code = 2007, message = "缺少章节地址" }) end

    local blocks = {}
    local seenPages = {}
    local headingState = { checked = false }
    local pageCount = 0

    while pageUrl and pageUrl ~= "" and not seenPages[pageUrl] and pageCount < 50 do
        seenPages[pageUrl] = true
        pageCount = pageCount + 1

        local html = httpGet(pageUrl, NAV_HEADERS)
        local document = lime.dom.parse(html)
        local content = document:select("div.con")
        if content then
            for _, paragraph in ipairs(htmlToParagraphs(content:html(), chapterName, headingState)) do
                blocks[#blocks + 1] = {
                    id = "text-" .. tostring(#blocks + 1),
                    type = "text",
                    text = paragraph,
                }
            end
        end

        local nextElement = nil
        for _, anchor in ipairs(document:selectAll("div.prenext a") or {}) do
            if trim(anchor:text() or "") == "下一页" then
                nextElement = anchor
                break
            end
        end
        local nextHref = nextElement and nextElement:attr("href") or nil
        if isUsableHref(nextHref) then
            pageUrl = absolutize(nextHref, pageUrl)
        else
            pageUrl = nil
        end
    end

    if #blocks == 0 then error({ code = 2007, message = "章节正文为空" }) end
    return { blocks = blocks }
end

local function exploreSchema(request)
    local filters = request and request.filters or {}
    local category = tostring(filters.category or "recent")
    local options = {}
    for _, item in ipairs(CATEGORIES) do
        options[#options + 1] = { field = item.field, label = item.label }
    end
    return {
        paginationMode = SINGLE_PAGE_CATEGORIES[category] and "none" or "page",
        filters = {
            {
                field = "category",
                label = "分类",
                type = "single",
                default = "recent",
                -- 分类切换后重算 paginationMode。
                reloadOnChange = true,
                options = options,
            },
        },
    }
end

local function explore(query)
    query = query or {}
    local filters = query.filters or {}
    local category = tostring(filters.category or "recent")
    local page = query.page or 1

    local url
    if SINGLE_PAGE_CATEGORIES[category] and page > 1 then return { records = {} } end
    if category == "recent" then
        url = BASE .. "/top/lastupdate/1.html"
    elseif category == "top" then
        url = BASE .. "/top.html"
    elseif category == "quanben" then
        url = BASE .. "/quanben/" .. page .. ".html"
    else
        url = BASE .. "/fenlei/" .. category .. "/" .. page .. "/"
    end

    local html = httpGet(url, NAV_HEADERS)
    return { records = parseItems(lime.dom.parse(html), false) }
end

-- =====================================================================
-- 设置：替换净化开关
-- =====================================================================

--- 设置页回显当前替换净化状态。
local function settingsList()
    return {{
        key = "replacement",
        label = "替换净化",
        type = "dialog",
        icon = "Settings",
        persist = false,
        description = "剔除广告净化",
        fields = {{
            field = "enabled",
            label = "替换净化",
            type = "switch",
            required = true,
            default = isReplacementEnabled(),
        }},
        actions = {
            { field = "cancel", label = "取消", action = "cancelReplacement", role = "cancel" },
            { field = "confirm", label = "确认", action = "saveReplacement" },
        },
    }}
end

--- 保存替换净化开关；取消动作仅关闭弹窗，不写入存储。
local function settingsAction(request)
    if request.action == "cancelReplacement" then
        return { ok = true, close = true }
    end
    local enabled = nil
    if type(request.data) == "table" then enabled = request.data.enabled end
    if request.action ~= "saveReplacement"
        or (type(enabled) ~= "boolean" and enabled ~= "true" and enabled ~= "false") then
        error({ code = 2005, message = "无效的替换净化设置" })
    end
    lime.storage.set(REPLACEMENT_KEY, tostring(enabled == true or enabled == "true"))
    return { ok = true, close = true, message = "替换净化设置已保存" }
end

-- =====================================================================
-- 检测：逐项真实执行；任一入口抛错时整次检测失败，不伪造通过。
-- =====================================================================

local function test()
    local results = {}

    local page = search({ keyword = "剑来", page = 1 })
    if #page.records == 0 then error("搜索无结果") end
    results[#results + 1] = { entry = "search", status = "passed", message = "可用" }

    local info = resourceInfo({ resource = { id = page.records[1].id, url = page.records[1].url } })
    results[#results + 1] = { entry = "resourceInfo", status = "passed", message = "可用" }

    local catalog = chapterList({ resource = { id = info.id, url = info.url } })
    if #catalog.chapters == 0 then error("目录为空") end
    results[#results + 1] = { entry = "chapterList", status = "passed", message = "可用" }

    local content = chapterContent({
        resource = { id = info.id, url = info.url },
        chapter = catalog.chapters[1],
    })
    if #content.blocks == 0 then error("正文为空") end
    results[#results + 1] = { entry = "chapterContent", status = "passed", message = "可用" }

    exploreSchema()
    explore({ filters = { category = "recent" }, page = 1 })
    results[#results + 1] = { entry = "explore", status = "passed", message = "可用" }

    return results
end

return {
    apiVersion = 1,
    kind = "Novel",
    manifest = {
        name = "速读谷",
        package = "com.lime.ai.sudugu",
        version = "0.1.2",
        author = "Lime",
        description = "速读谷（www.sudugu.cc）小说书源",
        homepage = BASE,
        logo = BASE .. "/favicon.ico",
    },
    rateLimit = {
        api = {
            pace = { mode = "minInterval", intervalMs = 200 },
            maxConcurrency = 3,
            scope = "plugin",
            respectRetryAfter = true,
            fallbackCooldownMs = 5000,
            maxCooldownMs = 60000,
        },
        operations = {
            search = {
                pace = { mode = "minInterval", intervalMs = 5000 },
                maxConcurrency = 1,
            },
        },
    },
    requires = { "crypto", "dom", "http", "storage", "text", "time" },
    capabilities = {

        search = search,
        resourceInfo = resourceInfo,
        chapterList = chapterList,
        chapterContent = chapterContent,
        explore = explore,
        exploreSchema = exploreSchema,
    },
    actions = { list = settingsList, run = settingsAction },
    test = test,
}
