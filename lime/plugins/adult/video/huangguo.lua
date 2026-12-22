-- 黄果短剧（huangguoai.com）视频插件。
-- 列表/搜索/详情为服务端渲染页面；播放地址由站点的 dx150-edge-v1 加密通道
-- （ECDH P-256 + HKDF-SHA256 + AES-256-GCM/AAD）协商下发 m3u8。
local DEFAULT_BASE = "https://huangguoai.com"
local BASE_KEY = "site:base_url"
local LANGUAGE_KEY = "site:language"
local SESSION_KEY = "__edge_persistent_session_v1__"
local UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
local TZ_OFFSET = 8 * 60 * 60
-- 站点线路：官网主域 + 官方发布页「国内可用地址（直连无需代理）」01-05
-- （huangguotv.github.io，旧 .cc 批次已轮换下线，故不再列入）。
local SITES = {
    "https://huangguoai.com",
    "https://sidm49.haogbbbwrsa.cc",
    "https://dz0i.rrnmegwguz.cc",
    "https://xbso5.haogbbbwrsa.cc",
    "https://qmrx.rrnmegwguz.cc",
    "https://d2f1636icqru0f.cloudfront.net",
}
local SECTIONS = {
    { field = "home", label = "首页" },
    { field = "tag", label = "标签" },
    { field = "original", label = "黄果原创" },
    { field = "ai-duanju", label = "AI短剧" },
    { field = "ai-manju", label = "AI漫剧" },
    { field = "rank", label = "排行榜" },
}
local HOME_SUBS = {
    { field = "original", label = "黄果原创" },
    { field = "recommend", label = "精选推荐" },
    { field = "newest", label = "最近上新" },
    { field = "hot", label = "热播短剧" },
}
local ORIGINAL_SUBS = {
    { field = "all", label = "全部" },
    { field = "manju", label = "漫剧" },
    { field = "duanju", label = "短剧" },
}
local AI_SUBS = {
    { field = "latest", label = "最近更新" },
    { field = "hot", label = "当前热播" },
    { field = "recommend", label = "精选推荐" },
}
local RANK_SUBS = {
    { field = "hot", label = "热播榜" },
    { field = "recommend", label = "推荐榜" },
    { field = "rising", label = "飙升榜" },
}
-- 热门标签以首页提取为准（可能变化），此处仅为首页不可达时的兜底。
local FALLBACK_TAGS = {
    { field = "dushi", label = "都市" },
    { field = "xiandai", label = "现代" },
    { field = "luanlun", label = "乱伦" },
    { field = "shunv", label = "熟女" },
    { field = "dananzhu", label = "大男主" },
    { field = "lvmao", label = "绿帽" },
    { field = "hougong", label = "后宫" },
    { field = "muzi", label = "母子" },
    { field = "xiaoyuan", label = "校园" },
    { field = "xitong", label = "系统" },
    { field = "gufeng", label = "古风" },
    { field = "qihuan", label = "奇幻" },
    { field = "naodong", label = "脑洞" },
    { field = "tianchong", label = "甜宠" },
    { field = "zhichang", label = "职场" },
    { field = "ntr", label = "ntr" },
    { field = "youxi", label = "游戏" },
    { field = "nixi", label = "逆袭" },
    { field = "danvzhu", label = "大女主" },
    { field = "nianxia", label = "年下" },
    { field = "nvtong", label = "女同" },
    { field = "maoxian", label = "冒险" },
    { field = "mori", label = "末日" },
    { field = "xianxia", label = "仙侠" },
    { field = "lingyi", label = "灵异" },
    { field = "chaonengli", label = "超能力" },
    { field = "huangdao", label = "荒岛" },
    { field = "qingchun", label = "清纯" },
    { field = "funv", label = "父女" },
    { field = "gaoxiao", label = "搞笑" },
    { field = "jiedi", label = "姐弟" },
    { field = "wuxia", label = "武侠" },
    { field = "chuanyue", label = "穿越" },
    { field = "xiuxian", label = "修仙" },
    { field = "quanmou", label = "权谋" },
    { field = "nantong", label = "男同" },
    { field = "nuelian", label = "虐恋" },
    { field = "xuanhuan", label = "玄幻" },
    { field = "xingzhuan", label = "性转" },
    { field = "kehuan", label = "科幻" },
    { field = "xuanyi", label = "悬疑" },
    { field = "tongshi", label = "同事" },
    { field = "haomen", label = "豪门" },
    { field = "duanfa", label = "短发" },
    { field = "sangshi", label = "丧尸" },
    { field = "yiyuan", label = "医院" },
    { field = "tongxue", label = "同学" },
}

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function baseUrl()
    local saved = trim(lime.storage.get(BASE_KEY))
    if saved:match("^https://[^/]+$") then return saved end
    return DEFAULT_BASE
end

-- 站点语言由 URL 前缀驱动（/zh-hant/、/en/）；Accept-Language 头与 hg_lang cookie 不改变服务端渲染。
local LANGUAGES = {
    { value = "zh-CN", label = "简体中文", prefix = "" },
    { value = "zh-TW", label = "繁體中文", prefix = "/zh-hant" },
    { value = "en", label = "English", prefix = "/en" },
}
local ACCEPT_LANGUAGE = {
    ["zh-CN"] = "zh-CN,zh;q=0.9",
    ["zh-TW"] = "zh-TW,zh;q=0.9",
    ["en"] = "en,en-US;q=0.9",
}

local function language()
    local saved = trim(lime.storage.get(LANGUAGE_KEY))
    for _, option in ipairs(LANGUAGES) do
        if saved == option.value then return option.value end
    end
    return "zh-CN"
end

local function langPrefix()
    local current = language()
    for _, option in ipairs(LANGUAGES) do
        if current == option.value then return option.prefix end
    end
    return ""
end

-- 去掉站点语言前缀，把多语言页面的链接还原成站内标准路径。
local function stripLangPrefix(href)
    local path = trim(tostring(href or "")):gsub("^https?://[^/]+", "")
    for _, prefix in ipairs({ "/zh-hant", "/en" }) do
        if path == prefix then return "/" end
        if path:sub(1, #prefix + 1) == prefix .. "/" then return path:sub(#prefix + 1) end
    end
    return path
end

local function pageHeaders()
    return {
        ["User-Agent"] = UA,
        ["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
        ["Accept-Language"] = ACCEPT_LANGUAGE[language()] or ACCEPT_LANGUAGE["zh-CN"],
        ["Referer"] = baseUrl() .. "/",
    }
end

local function urlEncode(value)
    local encoded = lime.crypto.urlEncode(tostring(value or ""))
    return encoded or ""
end

local function htmlDecode(value)
    return tostring(value or "")
        :gsub("&#x([%da-fA-F]+);", function(hex) return utf8.char(tonumber(hex, 16)) end)
        :gsub("&#(%d+);", function(decimal) return utf8.char(tonumber(decimal, 10)) end)
        :gsub("&nbsp;", " ")
        :gsub("&amp;", "&")
        :gsub("&quot;", '"')
        :gsub("&#39;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
end

local function cleanText(value)
    local text = tostring(value or "")
        :gsub("<script.-</script>", " ")
        :gsub("<style.-</style>", " ")
        :gsub("<[^>]+>", " ")
        :gsub("%s+", " ")
    return trim(htmlDecode(text))
end

local function absoluteUrl(value)
    local url = trim(value)
    if url == "" then return "" end
    if url:match("^https?://") then return url end
    if url:match("^//") then return "https:" .. url end
    local base = baseUrl()
    if url:sub(1, 1) == "/" then return base .. url end
    return base .. "/" .. url
end

local function fromPage(page)
    return math.max(1, math.floor(tonumber(page) or 1))
end

-- 只给站内页面地址加语言前缀；API 与外部地址保持原样。
local function localizedUrl(url)
    local prefix = langPrefix()
    local base = baseUrl()
    if prefix == "" or url:sub(1, #base) ~= base then return url end
    local rest = url:sub(#base + 1)
    if rest == prefix or rest:sub(1, #prefix + 1) == prefix .. "/" then return url end
    return base .. prefix .. rest
end

local function getPage(url)
    local target = localizedUrl(url)
    local response = lime.http.get(target, pageHeaders())
    -- 繁體页面只覆盖部分路径；带前缀 404 时回退默认语言页面。
    if target ~= url and response and tonumber(response.status) == 404 then
        response = lime.http.get(url, pageHeaders())
    end
    if not response or (tonumber(response.status) or 0) < 200 or (tonumber(response.status) or 0) >= 300 then
        error({ code = 2006, message = "黄果短剧请求失败: HTTP " .. tostring(response and response.status) })
    end
    return response:text() or ""
end

local function postJson(url, payload)
    local headers = pageHeaders()
    headers["Content-Type"] = "application/json"
    local response = lime.http.post(url, lime.json.encode(payload), headers)
    if not response or (tonumber(response.status) or 0) < 200 or (tonumber(response.status) or 0) >= 300 then
        error({ code = 2006, message = "黄果短剧请求失败: HTTP " .. tostring(response and response.status) })
    end
    local data = lime.json.decode(response:text() or "")
    if type(data) ~= "table" then
        error({ code = 2007, message = "黄果短剧响应格式无效" })
    end
    return data
end

-- 仅在宿主消费资源封面时解析处理参数。
local function transformCover(ctx)
    -- 站点 key/IV 为 ASCII 字符串 "f5d965df75336270" / "97b60394abc2fbe1"（各 16 字节），
    -- Host 按 hex 解码，故返回其 ASCII 字节的 hex 编码（32 字符），不能直接填原字符串。
    return {
        algorithm = "aes-cbc",
        keyHex = "66356439363564663735333336323730",
        ivHex = "39376236303339346162633266626531",
    }
end

local function coverImage(img)
    if not img then return nil end
    local src = trim(img:attr("data-src") or "")
    if src == "" then src = trim(img:attr("src") or "") end
    if src == "" or src:find("/static/", 1, true) or src:find("placeholder", 1, true) then return nil end
    return { url = absoluteUrl(src), headers = pageHeaders() }
end

-- 资源状态编码在集数标签前缀里（站点内嵌 i18n：更新至=连载中、全=已完结；
-- 英文卡片为 Ep. N / N Eps，详情页更新状态直出 已完结/已完結/Completed）。
-- 契约取值：2 连载中、4 已完结，其余未识别不声明（nil）。
local function publicationStatusOf(label)
    local text = cleanText(label)
    if text == "" then return nil end
    if text == "已完结" or text == "已完結" or text == "Completed" then return 4 end
    if text:match("^全%d+集$") or text:match("^%d+%s+Eps$") then return 4 end
    if text:match("^更新至%d+集$") or text:match("^Ep%.%s*%d+$") then return 2 end
    return nil
end

-- 解析列表卡片为资源记录。页眉搜索建议面板里同类卡片（猜你喜欢）不在正文
-- 容器内，限定正文容器可避免它们混入搜索/浏览结果；无正文容器时回退全页面。
local function parseVideoList(html)
    local doc = lime.dom.parse(html)
    local records = {}
    local seen = {}
    local cards = doc:selectAll(".hg-list-page .hg-drama-card")
    if #cards == 0 then cards = doc:selectAll(".hg-drama-card") end
    for _, card in ipairs(cards) do
        local link = card:select(".hg-drama-card__title a")
            or card:select("a.hg-drama-card__cover-link")
        local href = link and link:attr("href") or ""
        local id = href:match("/video/(%d+)/") or ""
        local name = link and cleanText(link:text()) or ""
        if id ~= "" and name ~= "" and not seen[id] then
            seen[id] = true
            local epEl = card:select(".hg-drama-card__episode")
            local epLabel = epEl and cleanText(epEl:text()) or ""
            local scoreEl = card:select(".hg-drama-card__score")
            local score = scoreEl and cleanText(scoreEl:text()) or ""
            local tags = {}
            for _, tagLink in ipairs(card:selectAll(".hg-drama-card__tags a")) do
                local tag = cleanText(tagLink:text())
                if tag ~= "" then tags[#tags + 1] = tag end
            end
            records[#records + 1] = {
                id = id,
                name = name,
                url = baseUrl() .. "/video/" .. id .. "/",
                cover = coverImage(card:select("img")),
                chapterCount = tonumber(epLabel:match("(%d+)")) or nil,
                latestChapter = epLabel ~= "" and epLabel or nil,
                publicationStatus = publicationStatusOf(epLabel),
                tags = #tags > 0 and tags or nil,
                meta = score ~= "" and { { label = "评分", field = score } } or nil,
            }
        end
    end
    return records
end

local function searchRaw(query)
    query = query or {}
    local keyword = trim(query.keyword or "")
    local page = fromPage(query.page)
    local path = "/search/video/" .. urlEncode(keyword) .. "/"
    if page > 1 then path = path .. page .. "/" end
    return { records = parseVideoList(getPage(baseUrl() .. path)) }
end

local function queryValue(value, options, default)
    local candidate = trim(tostring(value or ""))
    for _, option in ipairs(options) do
        if option.field == candidate then return candidate end
    end
    return default
end

local function pagedPath(path, page)
    if page <= 1 then return path end
    if path:sub(-1) == "/" then return path .. page .. "/" end
    return path .. "/" .. page .. "/"
end

local function hotTagOptions()
    local options, seen = {}, {}
    local function add(slug, label)
        slug = trim(tostring(slug or ""))
        label = cleanText(label)
        if slug:match("^[a-z0-9_%-]+$") and label ~= "" and not seen[slug] then
            seen[slug] = true
            options[#options + 1] = { field = slug, label = label }
        end
    end

    local ok, html = pcall(getPage, baseUrl() .. "/")
    if ok then
        local doc = lime.dom.parse(html)
        local links = doc:selectAll(".hg-home-popular-tags a")
        if #links == 0 then links = doc:selectAll("a") end
        for _, link in ipairs(links) do
            local href = stripLangPrefix(link:attr("href") or "")
            add(href:match("^/tag/([^/]+)/?$"), link:text())
        end
        if #options == 0 then
            for href, label in html:gmatch("href=\"([^\"]*)\"[^>]*>([^<]+)<") do
                add(stripLangPrefix(href):match("^/tag/([^/]+)/?$"), label)
            end
        end
    end

    for _, tag in ipairs(FALLBACK_TAGS) do
        add(tag.field, tag.label)
    end
    return options
end

local function subOptions(section)
    if section == "home" then return HOME_SUBS, "original", "分区" end
    if section == "tag" then
        local tags = hotTagOptions()
        return tags, tags[1].field, "标签"
    end
    if section == "original" then return ORIGINAL_SUBS, "all", "分类" end
    if section == "ai-duanju" or section == "ai-manju" then return AI_SUBS, "latest", "排序" end
    if section == "rank" then return RANK_SUBS, "hot", "榜单" end
    return HOME_SUBS, "original", "分区"
end

local function hasPagination(section, sub)
    if section == "rank" or section == "tag" then return false end
    if section == "home" and sub == "hot" then return false end
    return true
end

-- 排行榜使用独立的 hg-rank-item 结构，与普通卡片页分开解析。
local function parseRankList(html)
    local doc = lime.dom.parse(html)
    local records, seen = {}, {}
    for _, item in ipairs(doc:selectAll(".hg-rank-item")) do
        local link = item:select(".hg-rank-item__title a") or item:select("a")
        local href = link and link:attr("href") or ""
        local id = href:match("/video/(%d+)/") or ""
        local name = link and cleanText(link:text()) or ""
        if id ~= "" and name ~= "" and not seen[id] then
            seen[id] = true
            local function fieldText(selector)
                local el = item:select(selector)
                return el and cleanText(el:text()) or ""
            end
            local epLabel = fieldText(".hg-rank-item__ep")
            local score = fieldText(".hg-rank-item__score")
            local heat = fieldText(".hg-rank-item__heat-value")
            local tags = {}
            for _, tagLink in ipairs(item:selectAll(".hg-rank-item__tags a")) do
                local tag = cleanText(tagLink:text())
                if tag ~= "" then tags[#tags + 1] = tag end
            end
            local meta = {}
            if score ~= "" then meta[#meta + 1] = { label = "评分", field = score } end
            if heat ~= "" then meta[#meta + 1] = { label = "热度", field = heat } end
            local desc = fieldText(".hg-rank-item__desc")
            records[#records + 1] = {
                id = id,
                name = name,
                url = baseUrl() .. "/video/" .. id .. "/",
                cover = coverImage(item:select(".hg-rank-item__cover img") or item:select("img")),
                intro = desc ~= "" and desc or nil,
                chapterCount = tonumber(epLabel:match("(%d+)")) or nil,
                latestChapter = epLabel ~= "" and epLabel or nil,
                publicationStatus = publicationStatusOf(epLabel),
                tags = #tags > 0 and tags or nil,
                meta = #meta > 0 and meta or nil,
            }
        end
    end
    return records
end

local function browseRaw(query)
    query = query or {}
    local filters = query.filters or {}
    local page = fromPage(query.page)
    local section = queryValue(filters.section, SECTIONS, "home")
    if section == "tag" then
        -- 标签 slug 只需做格式校验，避免 browse 时重复请求首页提取。
        local slug = trim(tostring(filters.sub or ""))
        if not slug:match("^[a-z0-9_%-]+$") then slug = hotTagOptions()[1].field end
        if page > 1 then return { records = {} } end
        return { records = parseVideoList(getPage(baseUrl() .. "/tag/" .. slug .. "/")) }
    end
    local subs, defaultSub = subOptions(section)
    local sub = queryValue(filters.sub, subs, defaultSub)
    if not hasPagination(section, sub) and page > 1 then return { records = {} } end

    local path, rankParser
    if section == "home" then
        if sub == "recommend" then path = pagedPath("/recommend", page)
        elseif sub == "newest" then path = pagedPath("/newest", page)
        elseif sub == "hot" then path, rankParser = "/ranks/hot/", true
        else path = pagedPath("/original/", page) end
    elseif section == "original" then
        if sub == "manju" then path = pagedPath("/original/manju/", page)
        elseif sub == "duanju" then path = pagedPath("/original/duanju/", page)
        else path = pagedPath("/original/", page) end
    elseif section == "ai-duanju" or section == "ai-manju" then
        if sub == "hot" then path = pagedPath("/" .. section .. "/hot/", page)
        elseif sub == "recommend" then path = pagedPath("/" .. section .. "/random/", page)
        else path = pagedPath("/" .. section .. "/", page) end
    elseif section == "rank" then
        rankParser = true
        if sub == "recommend" then path = "/ranks/recommend/"
        elseif sub == "rising" then path = "/ranks/potential/"
        else path = "/ranks/hot/" end
    end

    local html = getPage(baseUrl() .. path)
    local records = rankParser and parseRankList(html) or parseVideoList(html)
    return { records = records }
end

local function dramaIdOf(url)
    return tostring(url or ""):match("/video/(%d+)/") or ""
end

local function resourceInfo(url)
    local html = getPage(url)
    local doc = lime.dom.parse(html)
    local id = dramaIdOf(url)

    local titleEl = doc:select(".hg-web-play__title") or doc:select("h1")
    local name = titleEl and cleanText(titleEl:text()) or ""

    local synopsisEl = doc:select(".hg-web-play__synopsis-text")
    local intro = synopsisEl and cleanText(synopsisEl:text()) or ""

    local tags = {}
    for _, tagLink in ipairs(doc:selectAll(".hg-web-play__tags a")) do
        local tag = cleanText(tagLink:text())
        if tag ~= "" then tags[#tags + 1] = tag end
    end

    local pageText = cleanText(html)
    local section = doc:select(".hg-web-play")
    local total = section and tonumber(section:attr("data-track-total-episode")) or nil
    if not total or total <= 0 then
        total = tonumber(pageText:match("更新至(%d+)集")) or tonumber(pageText:match("全(%d+)集"))
            or tonumber(pageText:match("(%d+)%s+Episodes?%s+Available")) or nil
    end

    -- 状态优先取详情区「更新状态」事实项直出值，缺失时回退集数标签前缀推断。
    local statusLabel = ""
    for _, fact in ipairs(doc:selectAll(".hg-web-play__fact")) do
        local factText = cleanText(fact:text())
        local value = factText:match("^更新状态%s*(.+)$")
            or factText:match("^更新狀態%s*(.+)$")
            or factText:match("^Update%s+Status%s*(.+)$")
        if value then statusLabel = value; break end
    end
    local publicationStatus = publicationStatusOf(statusLabel)
    if not publicationStatus then
        if pageText:match("更新至%d+集") then publicationStatus = 2
        elseif pageText:match("全%d+集") then publicationStatus = 4 end
    end

    -- 作者优先取 <meta name="author" content="...">，缺失时退回「出品」事实项的作者链接。
    local author = ""
    local authorMeta = doc:select('meta[name="author"]')
    if authorMeta then author = trim(authorMeta:attr("content") or "") end
    if author == "" then
        for _, link in ipairs(doc:selectAll(".hg-web-play__fact a")) do
            local href = stripLangPrefix(link:attr("href") or "")
            if href:match("^/author/%d+/?$") then
                author = cleanText(link:text())
                if author ~= "" then break end
            end
        end
    end
    if author == "" then
        author = trim((html:match("出品.-<a[^>]+>([^<]+)</a>") or ""))
    end
    local latestUpdateTime = nil
    local releaseDate = html:match("上线日期.-(%d%d%d%d%-%d%d%-%d%d)")
        or html:match("上線日期.-(%d%d%d%d%-%d%d%-%d%d)")
        or html:match("Release Date.-(%d%d%d%d%-%d%d%-%d%d)")
    if releaseDate then
        local timestamp, parseError = lime.time.parse_offset("YYYY-MM-dd", releaseDate, TZ_OFFSET)
        if not parseError then latestUpdateTime = timestamp end
    end

    -- 播放区首张上传图即剧集封面；点赞/收藏取操作按钮内的计数文本。
    local cover = nil
    for _, img in ipairs(doc:selectAll(".hg-web-play img[data-src]")) do
        cover = coverImage(img)
        if cover then break end
    end
    if not cover then
        for _, img in ipairs(doc:selectAll("img[data-src]")) do
            local src = img:attr("data-src") or ""
            if src:find("/upload_01/", 1, true) then
                cover = coverImage(img)
                if cover then break end
            end
        end
    end

    local meta = {}
    local duration = pageText:match("单集片长%s*([%d:：]+)")
        or pageText:match("單集片長%s*([%d:：]+)")
        or pageText:match("Episode%s+[Ll]ength%s*([%d:：]+)")
        or pageText:match("Episode%s+[Dd]uration%s*([%d:：]+)")
    if duration and duration ~= "" then
        meta[#meta + 1] = { label = "单集片长", field = duration:gsub("：", ":") }
    end
    for _, action in ipairs({ { "like", "点赞" }, { "collect", "收藏" } }) do
        local btn = doc:select('.hg-web-play__action[data-action="' .. action[1] .. '"]')
        local numEl = btn and btn:select(".num") or nil
        local value = numEl and cleanText(numEl:text()) or ""
        if value == "" and btn then value = cleanText(btn:text()) end
        if value ~= "" then meta[#meta + 1] = { label = action[2], field = value } end
    end

    -- 与卡片标签同形：完结剧目显示「全X集」，连载显示「更新至X集」；无总数时保留更新状态直出文案。
    local latestChapter = nil
    if total then
        latestChapter = (publicationStatus == 4 and "全" or "更新至") .. total .. "集"
    elseif statusLabel ~= "" then
        latestChapter = statusLabel
    end

    return {
        id = id,
        name = name,
        author = author ~= "" and author or nil,
        url = url,
        cover = cover,
        intro = intro ~= "" and intro or nil,
        tags = #tags > 0 and tags or nil,
        meta = #meta > 0 and meta or nil,
        chapterCount = total,
        latestChapter = latestChapter,
        publicationStatus = publicationStatus,
        latestUpdateTime = latestUpdateTime,
    }
end

local function chapterList(url)
    local html = getPage(url)
    local doc = lime.dom.parse(html)
    local id = dramaIdOf(url)

    local episodes = {}
    local seen = {}
    local function addEpisode(n)
        n = tonumber(n)
        if n and n >= 2 and not seen[n] then
            seen[n] = true
            episodes[#episodes + 1] = n
        end
    end
    for _, link in ipairs(doc:selectAll("a")) do
        local href = stripLangPrefix(link:attr("href") or "")
        local epId, ep = href:match("^/video/(%d+)/ep%-(%d+)/?$")
        if epId == id then addEpisode(ep) end
    end
    if #episodes == 0 then
        for ep in html:gmatch("href=\"[^\"]*/video/" .. id .. "/ep%-(%d+)/\"") do
            addEpisode(ep)
        end
    end
    table.sort(episodes)

    local base = baseUrl()
    local chapters = {
        { id = "ep-1", name = "第01集", url = base .. "/video/" .. id .. "/", index = 0 },
    }
    for _, ep in ipairs(episodes) do
        chapters[#chapters + 1] = {
            id = "ep-" .. ep,
            name = string.format("第%02d集", ep),
            url = base .. "/video/" .. id .. "/ep-" .. ep .. "/",
            index = #chapters,
        }
    end
    return { chapters = chapters }
end

-- lime.crypto 函数返回 (value, err)；必须经闭包传入，否则嵌套调用会截断多返回值，
-- 说明字符串会被误当作 err（恒真）、描述参数变 nil。
local function cryptoMust(fn, what)
    local value, err = fn()
    if err then
        error({ code = 2007, message = "黄果短剧加密通道失败（" .. what .. "）：" .. tostring(err) })
    end
    if value == nil or value == "" then
        error({ code = 2007, message = "黄果短剧加密通道失败（" .. what .. "）" })
    end
    return value
end

-- dx150-edge-v1：ECDH P-256 握手 + HKDF 双密钥 + AES-256-GCM（AAD）调用内层播放接口。
local function edgePlayback(path)
    local endpoint = baseUrl() .. "/api/playback/request"
    local privateHex = cryptoMust(function() return lime.crypto.ecdhP256GeneratePrivate() end, "生成私钥")
    local publicHex = cryptoMust(function() return lime.crypto.ecdhP256PublicKey(privateHex) end, "导出公钥")
    local clientPub = cryptoMust(function() return lime.crypto.base64UrlEncode(publicHex) end, "编码客户端公钥")

    local hello = postJson(endpoint, { v = 1, type = "hello", client_pub = clientPub })
    if hello.v ~= 1 or hello.type ~= "hello"
        or type(hello.kid) ~= "string" or type(hello.sid) ~= "string"
        or type(hello.site) ~= "string" or type(hello.server_pub) ~= "string"
        or type(hello.salt) ~= "string" or type(hello.server_time) ~= "number"
        or type(hello.expires_at) ~= "number" then
        error({ code = 2007, message = "黄果短剧加密握手响应无效" })
    end

    local serverPubHex = cryptoMust(function() return lime.crypto.base64UrlDecode(hello.server_pub) end, "解码服务端公钥")
    local saltHex = cryptoMust(function() return lime.crypto.base64UrlDecode(hello.salt) end, "解码盐")
    local sharedHex = cryptoMust(function() return lime.crypto.ecdhP256Derive(privateHex, serverPubHex) end, "密钥协商")
    local infoBase = "dx150-edge-v1\nplayback\n" .. hello.site .. "\n" .. hello.kid .. "\n" .. hello.sid
    local reqKey = cryptoMust(function() return lime.crypto.hkdfSha256(sharedHex, saltHex, infoBase .. "\nreq", 32) end, "派生请求密钥")
    local resKey = cryptoMust(function() return lime.crypto.hkdfSha256(sharedHex, saltHex, infoBase .. "\nres", 32) end, "派生响应密钥")

    local seq = 1
    local offset = math.floor(hello.server_time) - lime.time.unix()
    local ts = lime.time.unix() + offset
    local ivHex = string.format("%016x%08x", 0, seq)
    local packet = {
        request = {
            method = "POST",
            path = path,
            body = cryptoMust(function() return lime.crypto.base64Encode("{}") end, "编码请求体"),
            content_type = "application/json",
        },
    }
    local plain = lime.json.encode(packet)
    local aadReq = infoBase .. "\nreq\n" .. seq .. "\n" .. ts
    local cipherHex = cryptoMust(function() return lime.crypto.aesGcmEncrypt(reqKey, ivHex, aadReq, plain) end, "请求加密")
    local result = postJson(endpoint, {
        v = 1, type = "call", kid = hello.kid, sid = hello.sid, seq = seq, ts = ts,
        ciphertext = cryptoMust(function() return lime.crypto.base64UrlEncode(cipherHex) end, "编码密文"),
    })
    if result.type ~= "result" or result.sid ~= hello.sid or result.kid ~= hello.kid
        or tonumber(result.seq) ~= seq or tonumber(result.ts) ~= ts
        or type(result.ciphertext) ~= "string" then
        error({ code = 2007, message = "黄果短剧加密响应不匹配" })
    end

    local resultHex = cryptoMust(function() return lime.crypto.base64UrlDecode(result.ciphertext) end, "解码响应密文")
    local aadRes = infoBase .. "\nres\n" .. seq .. "\n" .. ts
    local innerText = cryptoMust(function() return lime.crypto.aesGcmDecrypt(resKey, ivHex, aadRes, resultHex) end, "响应解密")
    local inner = lime.json.decode(innerText)
    if type(inner) ~= "table" or tonumber(inner.status) ~= 200 or type(inner.body) ~= "string" then
        error({ code = 2007, message = "黄果短剧播放接口返回异常" })
    end
    local bodyText, bodyErr = lime.crypto.base64Decode(inner.body)
    if bodyErr or type(bodyText) ~= "string" then
        error({ code = 2007, message = "黄果短剧播放响应解码失败" })
    end
    local payload = lime.json.decode(bodyText)
    if type(payload) ~= "table" or tonumber(payload.status) ~= 1 or type(payload.data) ~= "table" then
        error({ code = 2007, message = trim(tostring(payload and payload.msg or "")) ~= "" and tostring(payload.msg) or "黄果短剧播放参数无效" })
    end
    return payload.data
end

local function chapterContent(request)
    if not request or not request.chapter then error("chapterContent: missing request.chapter") end
    local url = tostring(request.chapter.url or "")
    local id = dramaIdOf(url)
    if id == "" then error({ code = 2007, message = "黄果短剧章节地址无效" }) end
    local epText = url:match("/video/%d+/ep%-(%d+)/?$")
    local ep = tonumber(epText) or 1

    local path = "/api/videos/" .. id .. "/playback"
    if ep > 1 then path = "/api/videos/" .. id .. "/episodes/" .. ep .. "/playback" end
    local data = edgePlayback(path)

    local streams = type(data.streams) == "table" and data.streams or {}
    local playUrl = trim(tostring(streams.main or ""))
    if playUrl == "" then playUrl = trim(tostring(streams.preview or "")) end
    if playUrl == "" then error({ code = 2007, message = "黄果短剧未返回可播放的视频源" }) end

    local headers = pageHeaders()
    local cdn = type(data.cdn) == "table" and data.cdn or {}
    if trim(tostring(cdn.authKey or "")) ~= "" and trim(tostring(cdn.authValue or "")) ~= "" then
        headers[tostring(cdn.authKey)] = tostring(cdn.authValue)
    end
    if trim(tostring(cdn.app or "")) ~= "" then
        headers["x-cdn-app"] = tostring(cdn.app)
    end

    local expiresAt = tonumber(data.timestamp)
    if expiresAt and expiresAt <= 0 then expiresAt = nil end

    return {
        blocks = {
            {
                id = "video-main",
                type = "video",
                title = request.chapter.name,
                sources = {
                    {
                        id = "main",
                        format = "hls",
                        mimeType = "application/vnd.apple.mpegurl",
                        url = playUrl,
                        headers = headers,
                        expiresAt = expiresAt,
                    },
                },
            },
        },
    }
end

local function exploreSchema(query)
    query = query or {}
    local filters = query.filters or {}
    local section = queryValue(filters.section, SECTIONS, "home")
    local subs, defaultSub, subLabel = subOptions(section)
    local sub = queryValue(filters.sub, subs, defaultSub)
    local schema = {
        {
            field = "section", label = "栏目", type = "single",
            default = "home", options = SECTIONS, reloadOnChange = true,
        },
        {
            field = "sub", label = subLabel, type = "single",
            default = defaultSub, options = subs,
        },
    }
    return {
        paginationMode = hasPagination(section, sub) and "page" or "none",
        filters = schema,
        resolvedFilters = { section = section, sub = sub },
    }
end

local function siteScope(origin)
    return { scheme = "https", host = origin:sub(9), includeSubdomains = false }
end

local function authProfile(origin)
    return "auth-v1-" .. siteScope(origin).host:gsub("%.", "-")
end

local function manualLogin()
    local origin = baseUrl()
    local scope = siteScope(origin)
    lime.browser.open({
        profile = authProfile(origin), url = origin .. "/", reason = "login",
        scopes = { scope },
        captures = { { origin = origin .. "/", keys = { SESSION_KEY } } },
        completion = {
            mode = "any",
            cookieNames = { "_LOGIN_" },
            localStorageKeys = { SESSION_KEY },
        },
    })
    return { ok = true, message = "已登录黄果短剧" }
end

local function settings()
    local options = {}
    for _, site in ipairs(SITES) do
        options[#options + 1] = { value = site, label = site:sub(9) }
    end
    return {
        {
            label = "站点线路",
            key = "site",
            type = "dialog",
            icon = "Route",
            fields = {
                {
                    field = "baseUrl",
                    label = "当前域名",
                    required = true,
                    type = "select",
                    options = options,
                    default = baseUrl(),
                },
            },
            actions = {
                { field = "saveBaseUrl", label = "保存", action = "saveBaseUrl" },
            },
        },
        {
            label = "语言",
            key = "language",
            type = "dialog",
            icon = "Languages",
            fields = {
                { field = "language", label = "语言", type = "select", required = true, options = LANGUAGES, default = language() },
            },
            actions = {
                { field = "saveLanguage", label = "保存", action = "saveLanguage" },
            },
        },
        {
            key = "login", label = "登录", type = "click", icon = "LogIn", persist = false,
            actions = { { field = "open", label = "登录", action = "openLogin" } },
        },
    }
end

local function settingsAction(action, data)
    if action == "openLogin" then return manualLogin() end
    if action == "saveLanguage" then
        local selected = trim(tostring(data and data.language or ""))
        for _, option in ipairs(LANGUAGES) do
            if selected == option.value then
                lime.storage.set(LANGUAGE_KEY, selected)
                return { ok = true, message = "语言已保存，请刷新列表" }
            end
        end
        error("不支持的语言")
    end
    if action ~= "saveBaseUrl" then
        error("黄果短剧不支持该设置操作")
    end
    local value = trim(tostring(data and data.baseUrl or ""))
    for _, site in ipairs(SITES) do
        if value == site then
            lime.storage.set(BASE_KEY, value)
            return { ok = true, message = "线路已保存，请刷新列表" }
        end
    end
    error("不支持的站点地址")
end

local function test()
    local results, records, info, catalog = {}, nil, nil, nil
    local function run(entry, fn)
        local value = fn()
        results[#results + 1] = { entry = entry, status = "passed", message = "可用" }
        return value
    end
    records = run("search", function()
        local value = searchRaw({ keyword = "姐姐", page = 1 }).records
        if #value == 0 then error("搜索无结果") end
        if not value[1].name:find("姐姐", 1, true) then error("搜索首条结果与关键词不符") end
        return value
    end)
    info = run("resourceInfo", function() return resourceInfo(records[1].url) end)
    catalog = run("chapterList", function() return chapterList(info.url) end)
    if not catalog.chapters or not catalog.chapters[1] then error("目录没有可检测的章节") end
    run("chapterContent", function() return chapterContent({ resource = { url = info.url }, chapter = catalog.chapters[1] }) end)
    run("explore", exploreSchema)
    return results
end

local function searchResources(query)
    return searchRaw(query)
end

local function browseResources(query)
    return browseRaw(query)
end

local function describeResource(request)
    local record = resourceInfo(request.resource.url)
    local requestedId = request.resource.id
    if requestedId and requestedId ~= "" then record.id = requestedId end
    return record
end

local function listResourceChapters(request)
    return chapterList(request.resource.url)
end

local function invokeSettings(request)
    return settingsAction(request.action, request.data)
end

return {
    kind = "Video",
    apiVersion = 1,
    manifest = {
        name = "黄果短剧",
        package = "com.lime.ai.huangguo",
        version = "0.1.6",
        author = "ai",
        description = "黄果短剧 最新站点发布页 https://huangguotv.github.io/",
        homepage = "https://huangguoai.com",
        logo = "https://huangguoai.com/static/web/images/logo-huangguo.png",
    },
    requires = { "browser", "crypto", "dom", "http", "json", "storage", "time" },

    images = { appliesTo = { "resourceCover" }, transform = transformCover },
    capabilities = {
        search = searchResources,
        resourceInfo = describeResource,
        chapterList = listResourceChapters,
        chapterContent = chapterContent,
        explore = browseResources,
        exploreSchema = exploreSchema,
    },
    actions = {
        list = settings,
        run = invokeSettings,
    },
    test = test,
}
