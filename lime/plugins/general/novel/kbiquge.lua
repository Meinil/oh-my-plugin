-- =====================================================================
-- 配置
-- =====================================================================
local BASE = "https://www.kbiquge.cc"
local SEARCH_URL = BASE .. "/modules/article/search.php"
local LOGIN_URL = BASE .. "/Login.php"
local REGISTER_URL = BASE .. "/register.php"

local USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
local GET_HEADERS = { ["User-Agent"] = USER_AGENT }
local SEARCH_HEADERS = {
    ["User-Agent"] = USER_AGENT,
    ["Content-Type"] = "application/x-www-form-urlencoded",
    ["Origin"] = BASE,
    ["Referer"] = SEARCH_URL,
}

-- 站点返回的时间视为北京时间。
local TZ_OFFSET = 8 * 60 * 60

-- 探索页分类；普通分类第 1 页是 /<field>/，分页从第 2 页起使用
-- /list/<listId>_<page>.html；path 对应无分页的聚合榜单页。
local CATEGORIES = {
    { field = "xuanhuanxiaoshuo", listId = 1, label = "玄幻奇幻" },
    { field = "xiuzhenxiaoshuo",  listId = 2, label = "武侠仙侠" },
    { field = "dushixiaoshuo",    listId = 3, label = "都市言情" },
    { field = "lishixiaoshuo",    listId = 4, label = "历史军事" },
    { field = "kehuanxiaoshuo",   listId = 5, label = "科幻灵异" },
    { field = "wangyouxiaoshuo",  listId = 6, label = "网游竞技" },
    { field = "nvshengxiaoshuo",  listId = 7, label = "女生频道" },
    { field = "paihangbang",      path = "/paihangbang/",    singlePage = true, label = "排行榜单" },
    { field = "collect",          path = "/collect/",        singlePage = true, label = "收藏榜单" },
    { field = "wanbenxiaoshuo",   path = "/wanbenxiaoshuo/", singlePage = true, label = "完本小说" },
}

-- 筛选选项只向宿主暴露 field/label，内部路由不进入契约。
local CATEGORY_OPTIONS = {}
local CATEGORY_BY_FIELD = {}
for _, category in ipairs(CATEGORIES) do
    CATEGORY_OPTIONS[#CATEGORY_OPTIONS + 1] = { field = category.field, label = category.label }
    CATEGORY_BY_FIELD[category.field] = category
end

-- 章节正文中的固定格式推广文案。
local CONTENT_NOISE_PATTERNS = {
    "记住网站域名www\\S+com",
    "天才一秒记住\\S+最快更新",
    "本章未开[^\\n]*",
    "本章未完[^\\n]*",
    "请收藏[^\\n]*",
    "章节报错[^\\n]*",
}

-- =====================================================================
-- 工具
-- =====================================================================

local function trim(value)
    return lime.text.trim(tostring(value or ""))
end

--- 把相对 URL 解析为绝对 URL；base 用于章节相对链接。
local function absolutize(url, base)
    url = url or ""
    if url == "" or url:match("^https?://") then return url end
    if url:sub(1, 2) == "//" then return "https:" .. url end
    if url:sub(1, 1) == "/" then return BASE .. url end
    local b = base or BASE
    local lastSlash = b:find("/[^/]*$")
    if not lastSlash or lastSlash <= 8 then return b .. "/" .. url end
    return b:sub(1, lastSlash) .. url
end

--- 站点的冷会话会先返回 403 + JS 跳转页并下发 Cookie；宿主 CookieJar 已保存，
--- 同一请求重试至多两次即可通过。搜索 POST 与普通 GET 共用这一处理。
local function isChallenge(response)
    return response.status == 403
        and response:text()
        and response:text():find("window.location.href", 1, true) ~= nil
end

local function request(method, url, body, headers)
    local function send()
        if method == "POST" then
            return lime.http.post(url, body, headers)
        end
        return lime.http.get(url, headers)
    end

    local response = send()
    local attempts = 0
    while isChallenge(response) and attempts < 2 do
        attempts = attempts + 1
        response = send()
    end
    if response.status < 200 or response.status >= 300 then
        error({
            code = 2006,
            message = "lime.http." .. string.lower(method) .. ": HTTP " .. tostring(response.status),
        })
    end
    return response:text()
end

local function get(url)
    return request("GET", url, nil, GET_HEADERS)
end

local function post(url, body, headers)
    return request("POST", url, body, headers)
end

--- 章节链接：相对 .html 链接，或本站绝对 .html 链接。
local function isChapterLink(href)
    if not href or href == "" or not href:find(".html", 1, true) then return false end
    if not href:find("//", 1, true) then return true end
    return href:find(BASE, 1, true) == 1
end

--- 清理章节正文里的固定格式噪声。
local function stripContentNoise(text)
    for _, pattern in ipairs(CONTENT_NOISE_PATTERNS) do
        text = lime.text.regexReplace(text, pattern, "")
    end
    return text
end

--- 章节正文 HTML 片段转为纯文本；通过元素方法提取文本。
local function cleanChapterContent(html)
    if not html or html == "" then return "" end
    local text = lime.text.regexReplace(html, "<br ?/?>", "\n")
    text = lime.text.regexReplace(text, "<[^>]+>", "")
    text = lime.text.replace(text, "&emsp;", "    ")
    text = lime.text.replace(text, "&nbsp;", " ")
    text = lime.text.replace(text, "&amp;", "&")
    text = lime.text.replace(text, "&lt;", "<")
    text = lime.text.replace(text, "&gt;", ">")
    text = lime.text.replace(text, "&quot;", '"')
    text = lime.text.replace(text, "&#39;", "'")
    return lime.text.regexReplace(stripContentNoise(text), "\n{3,}", "\n\n")
end

--- 按段拆分纯文本；lime.text.trim 会移除 CR 与全角空白。
local function splitParagraphs(text)
    local out = {}
    for _, paragraph in ipairs(lime.text.split(text or "", "\n")) do
        paragraph = trim(paragraph)
        if paragraph ~= "" then
            out[#out + 1] = paragraph
        end
    end
    return out
end

--- og:novel:status 发行状态（实测取值 连载/完本）：2 连载中、4 已完结，其余未识别不声明。
local function publicationStatusOf(statusText)
    local text = trim(statusText)
    if text == "连载" or text == "连载中" or text == "更新中" then return 2 end
    if text == "完本" or text == "完结" or text == "已完结" then return 4 end
    return nil
end

--- 构造 ResourceDetailVO；id 与 url 同为规范书籍地址。
local function buildBookItem(name, author, bookUrl, coverUrl, lastChapter, opts)
    opts = opts or {}
    return {
        id = bookUrl,
        name = trim(name),
        author = trim(author),
        url = bookUrl,
        cover = coverUrl ~= nil and coverUrl ~= "" and { url = coverUrl } or nil,
        intro = opts.intro or "",
        latestChapter = trim(lastChapter),
        latestChapterUrl = opts.latestChapterUrl or "",
        kind = opts.kind or "",
        chapterCount = opts.chapterCount or 0,
        contentCount = opts.contentCount or 0,
        publicationStatus = opts.publicationStatus,
        latestUpdateTime = opts.latestUpdateTime,
    }
end

--- 读取首个非空 og: meta 内容。
local function metaContent(html, names)
    for _, name in ipairs(names) do
        local value = html:match('<meta property="og:' .. name .. '" content="([^"]*)"')
        if value and value ~= "" then return value end
    end
    return ""
end

local function parseBookInfoHtml(html)
    if not html or html == "" then return nil end
    local info = {
        name = metaContent(html, { "novel:book_name", "title" }),
        author = metaContent(html, { "novel:author" }),
        coverImageUrl = metaContent(html, { "image" }),
        intro = metaContent(html, { "description" }),
        kind = metaContent(html, { "novel:category" }),
        status = metaContent(html, { "novel:status" }),
        lastChapter = metaContent(html, { "novel:latest_chapter_name" }),
    }
    local updateTime = metaContent(html, { "novel:update_time" })
    if updateTime ~= "" then
        info.latestUpdateTime = lime.time.parse_offset("YYYY-MM-dd HH:mm", updateTime, TZ_OFFSET)
    end
    return info
end

--- 规范书籍 URL：站点书籍地址形如 /<id>_<id>/，作为去重与 id 身份。
local function canonicalBookUrl(url)
    local id = tostring(url or ""):match("/(%d+_%d+)/?$")
    if id then return BASE .. "/" .. id .. "/" end
    return url
end

local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function isLeapYear(year)
    return year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
end

local function daysInMonth(year, month)
    if month == 2 and isLeapYear(year) then return 29 end
    return MONTH_DAYS[month] or 0
end

--- 以北京时间拆分 UTC 时间戳，避免依赖沙箱中不可用的 os.date。
local function beijingDate(timestamp)
    local days = math.floor((timestamp + TZ_OFFSET) / 86400)
    local year = 1970
    while true do
        local yearDays = isLeapYear(year) and 366 or 365
        if days < yearDays then break end
        days = days - yearDays
        year = year + 1
    end
    local month = 1
    while month <= 12 do
        local monthDays = daysInMonth(year, month)
        if days < monthDays then break end
        days = days - monthDays
        month = month + 1
    end
    return year, month, days + 1
end

--- 列表只提供 MM-DD；按当前北京时间年份推断，晚于今天的日期归为上一年。
local function parseMonthDay(value, now)
    local month, day = tostring(value or ""):match("^(%d%d?)%-(%d%d?)$")
    if not month then return nil end
    month, day = tonumber(month), tonumber(day)
    if not month or month < 1 or month > 12 or day < 1 then return nil end
    local year, currentMonth, currentDay = beijingDate(now or lime.time.unix())
    if month > currentMonth or (month == currentMonth and day > currentDay) then
        year = year - 1
    end
    if day > daysInMonth(year, month) then return nil end
    return lime.time.parse_offset(
        "YYYY-MM-DD",
        string.format("%04d-%02d-%02d", year, month, day),
        TZ_OFFSET
    )
end

local function parseBookRow(liEl, opts, now)
    opts = opts or {}
    local titleEl = liEl:select("span.s2 a")
    if not titleEl then return nil end
    local name = trim(titleEl:text())
    local href = titleEl:attr("href") or ""
    if name == "" or href == "" then return nil end
    local url = canonicalBookUrl(absolutize(href))

    local kind = opts.kind or ""
    local author = ""
    local latestChapter = ""
    local latestChapterUrl = ""
    if opts.row5 then
        local kindEl = liEl:select("span.s1")
        if kindEl then
            kind = trim(kindEl:text()):gsub("^%[", ""):gsub("%]$", "")
        end
        local authorEl = liEl:select("span.s4")
        if authorEl then author = authorEl:text() or "" end
        local chapterEl = liEl:select("span.s3 a")
        if chapterEl then
            latestChapter = trim(chapterEl:text())
            local chapterHref = chapterEl:attr("href") or ""
            if chapterHref ~= "" then latestChapterUrl = absolutize(chapterHref, url) end
        end
    end

    local latestUpdateTime = nil
    if opts.withDate then
        local dateEl = liEl:select("span.s5")
        if dateEl then latestUpdateTime = parseMonthDay(trim(dateEl:text()), now) end
    end

    return buildBookItem(name, author, url, "", latestChapter, {
        kind = kind,
        latestChapterUrl = latestChapterUrl,
        latestUpdateTime = latestUpdateTime,
    })
end

--- 搜索页、分类页与榜单页共用 ul.txt-list-row5 / row3 及 span.s1..s5 结构。
local function parseBooks(rootEl, selector, opts)
    opts = opts or {}
    local items = rootEl:selectAll(selector or "ul.txt-list-row5 > li")
    if not items or #items == 0 then return {} end
    local now = opts.now or lime.time.unix()
    local books, seen = {}, {}
    for _, liEl in ipairs(items) do
        local record = parseBookRow(liEl, opts, now)
        if record and not seen[record.url] then
            seen[record.url] = true
            books[#books + 1] = record
        end
    end
    return books
end

local function cleanBlockKind(title)
    local kind = trim(title or "")
    kind = kind:gsub("收藏排行$", ""):gsub("完结排行$", ""):gsub("排行$", "")
    return trim(kind)
end

--- 榜单页按分区合并：排行榜单每个分区只取首个“周”列表；
--- 收藏榜单/完本小说每分区只有一个列表。去重后按日期倒序排列。
local function parseSpecialPage(html)
    local doc = lime.dom.parse(html)
    local blocks = doc:selectAll("div.layout-col1")
    if not blocks or #blocks == 0 then return {} end

    local now = lime.time.unix()
    local entries = {}
    local byUrl = {}
    local sequence = 0
    for _, block in ipairs(blocks) do
        local listEl = block:select("ul.txt-list-row3")
        if listEl then
            local titleEl = block:select(".layout-tit strong")
            local kind = cleanBlockKind(titleEl and titleEl:text() or "")
            local items = listEl:selectAll("li") or {}
            for _, liEl in ipairs(items) do
                local record = parseBookRow(liEl, { kind = kind, withDate = true }, now)
                if record then
                    local timestamp = record.latestUpdateTime or 0
                    local existing = byUrl[record.url]
                    if not existing then
                        sequence = sequence + 1
                        local entry = { record = record, timestamp = timestamp, order = sequence }
                        byUrl[record.url] = entry
                        entries[#entries + 1] = entry
                    elseif timestamp > existing.timestamp then
                        existing.record = record
                        existing.timestamp = timestamp
                    end
                end
            end
        end
    end

    table.sort(entries, function(left, right)
        if left.timestamp ~= right.timestamp then return left.timestamp > right.timestamp end
        return left.order < right.order
    end)

    local records = {}
    for index, entry in ipairs(entries) do
        records[index] = entry.record
    end
    return records
end

local function extractSiteError(html)
    html = tostring(html or "")
    local reason = html:match("错误原因：([^<]+)") or html:match("错误原因:%s*([^<]+)")
    if reason then
        reason = trim(reason)
        if reason ~= "" then return reason end
    end
    return nil
end

--- 空列表重试：站点列表页为静态生成，偶尔会返回空的“最近更新”列表；
--- 同一页带毫秒级参数再取一次，不跨页、不替换列表来源。
local function getParsed(url, parse)
    local records = parse(get(url))
    if #records > 0 then return records end
    lime.time.sleep(300)
    local bustUrl = url .. (url:find("?", 1, true) and "&" or "?") .. "_=" .. tostring(lime.time.unix() * 1000)
    return parse(get(bustUrl))
end

--- 普通搜索表单使用 GBK 百分号编码；UTF-8 编码会被站点当作不同关键词。
local function searchKeyword(keyword)
    local encodedKeyword, encodeError = lime.crypto.urlEncodeWithCharset(keyword, "gbk")
    if not encodedKeyword then
        error("搜索词编码失败: " .. tostring(encodeError))
    end

    local html = post(SEARCH_URL, "searchkey=" .. encodedKeyword, SEARCH_HEADERS)
    local reason = extractSiteError(html)
    if reason then
        local seconds = html:match("两次搜索的间隔时间不得少于%s*(%d+)%s*秒")
        if seconds then
            local wait = tonumber(seconds) or 30
            if wait < 1 then wait = 30 end
            error({
                code = 2003,
                message = "搜索过于频繁，请至少间隔 " .. tostring(wait) .. " 秒后重试",
                retryAfterMs = wait * 1000,
            })
        end
        error({ code = 2001, message = reason })
    end
    return parseBooks(lime.dom.parse(html), nil, { row5 = true })
end

-- =====================================================================
-- 能力
-- =====================================================================

local function resourceInfo(bookUrl)
    local fullUrl = absolutize(bookUrl)
    local info = parseBookInfoHtml(get(fullUrl))
    if not info or trim(info.name) == "" then
        error("未找到资源详情")
    end
    return buildBookItem(
        info.name,
        info.author,
        fullUrl,
        absolutize(info.coverImageUrl),
        info.lastChapter,
        {
            intro = info.intro,
            kind = info.kind ~= "" and info.kind or "小说",
            publicationStatus = publicationStatusOf(info.status),
            latestUpdateTime = info.latestUpdateTime,
        }
    )
end

local function chapterList(bookUrl)
    local fullUrl = absolutize(bookUrl)
    local doc = lime.dom.parse(get(fullUrl))
    local anchors = doc:selectAll("#section-list a")
    if not anchors or #anchors == 0 then
        anchors = doc:selectAll("a")
    end
    if not anchors or #anchors == 0 then
        error("未找到章节列表")
    end

    local chapters, seen = {}, {}
    for _, aEl in ipairs(anchors) do
        local href = aEl:attr("href") or ""
        if isChapterLink(href) then
            local chapterUrl = absolutize(href, fullUrl)
            if not seen[chapterUrl] then
                seen[chapterUrl] = true
                chapters[#chapters + 1] = {
                    id = chapterUrl,
                    name = trim(aEl:text()),
                    url = chapterUrl,
                    index = #chapters + 1,
                }
            end
        end
    end
    if #chapters == 0 then
        error("未找到章节列表")
    end
    return { chapters = chapters }
end

local function chapterContent(request)
    local fullUrl = absolutize(request.chapter.url)
    local doc = lime.dom.parse(get(fullUrl))
    local contentEl = doc:select("#content") or doc:select(".content")
    if not contentEl then
        error("正文节点不存在")
    end

    local paragraphs = splitParagraphs(cleanChapterContent(contentEl:html()))
    if #paragraphs == 0 then
        error("章节内容为空")
    end
    -- 首段通常是重复的章节标题。
    if #paragraphs > 1 then
        table.remove(paragraphs, 1)
    end

    local blocks = {}
    for index, text in ipairs(paragraphs) do
        blocks[#blocks + 1] = {
            id = "text-" .. index,
            type = "text",
            text = text,
        }
    end
    return { blocks = blocks }
end

local function selectedCategory(filters)
    local field = type(filters) == "table" and filters.category or nil
    return CATEGORY_BY_FIELD[field] or CATEGORIES[1]
end

local function exploreSchema(request)
    local category = selectedCategory(type(request) == "table" and request.filters or nil)
    return {
        paginationMode = category.singlePage and "none" or "page",
        filters = {
            {
                field = "category",
                label = "分类",
                type = "single",
                default = CATEGORIES[1].field,
                reloadOnChange = true,
                options = CATEGORY_OPTIONS,
            },
        },
    }
end

local function search(query)
    query = query or {}
    if (tonumber(query.page) or 1) > 1 then return { records = {} } end
    local keyword = trim(query.keyword or "")
    if keyword == "" then return { records = {} } end
    return { records = searchKeyword(keyword) }
end

local function browse(query)
    query = query or {}
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    local category = selectedCategory(query.filters)
    if category.singlePage then
        if page > 1 then return { records = {} } end
        return { records = getParsed(BASE .. category.path, parseSpecialPage) }
    end
    local url
    if page == 1 then
        url = BASE .. "/" .. category.field .. "/"
    else
        url = BASE .. "/list/" .. category.listId .. "_" .. page .. ".html"
    end
    local records = getParsed(url, function(html)
        return parseBooks(lime.dom.parse(html), "ul.txt-list-row5 > li", { row5 = true, withDate = true })
    end)
    return { records = records }
end

local function describeResource(request)
    local record = resourceInfo(request.resource.url)
    record.id = request.resource.id
    return record
end

local function listResourceChapters(request)
    return chapterList(request.resource.url)
end

-- =====================================================================
-- 账号设置
-- =====================================================================

local LOGIN_COOKIE_OPTIONS = {
    { value = "0", label = "浏览器进程" },
    { value = "1440", label = "保存一天" },
    { value = "43200", label = "保存一月" },
    { value = "525600", label = "保存一年" },
}

local function postForm(url, path, fields)
    local parts = {}
    for index, pair in ipairs(fields) do
        local encoded, encodeError = lime.crypto.urlEncodeWithCharset(tostring(pair[2] or ""), "gbk")
        if not encoded then
            error("表单编码失败: " .. tostring(encodeError))
        end
        parts[index] = pair[1] .. "=" .. encoded
    end
    return post(url, table.concat(parts, "&"), {
        ["User-Agent"] = USER_AGENT,
        ["Content-Type"] = "application/x-www-form-urlencoded",
        ["Origin"] = BASE,
        ["Referer"] = BASE .. path,
    })
end

local function loginAccount(data)
    local username = trim(data.username or "")
    local password = tostring(data.password or "")
    if username == "" then error({ code = 2005, message = "请输入账号" }) end
    if password == "" then error({ code = 2005, message = "请输入密码" }) end
    local usecookie = tostring(data.usecookie or "1440")
    if usecookie ~= "0" and usecookie ~= "1440" and usecookie ~= "43200" and usecookie ~= "525600" then
        usecookie = "1440"
    end
    local html = postForm(LOGIN_URL, "/Login.php", {
        { "action", "login" },
        { "username", username },
        { "password", password },
        { "usecookie", usecookie },
    })
    local reason = extractSiteError(html)
    if reason then error({ code = 2001, message = reason }) end
end

local function registerAccount(data)
    local username = trim(data.username or "")
    local password = tostring(data.password or "")
    local repassword = tostring(data.repassword or "")
    local email = trim(data.email or "")
    if username == "" then error({ code = 2005, message = "请输入账号" }) end
    if password == "" then error({ code = 2005, message = "请输入密码" }) end
    if repassword == "" then error({ code = 2005, message = "请再次输入密码" }) end
    if email == "" then error({ code = 2005, message = "请输入邮箱" }) end
    if password ~= repassword then
        error({ code = 2005, message = "两次输入的密码不一致" })
    end
    local html = postForm(REGISTER_URL, "/register.php", {
        { "action", "newuser" },
        { "username", username },
        { "password", password },
        { "repassword", repassword },
        { "email", email },
    })
    local reason = extractSiteError(html)
    if reason then error({ code = 2001, message = reason }) end
end

local function settingsList()
    return {
        {
            key = "login",
            label = "登录账号",
            type = "dialog",
            icon = "LogIn",
            persist = false,
            description = "登录笔趣阁账号；密码仅用于本次提交，不会保存。",
            fields = {
                { field = "username", label = "账号", type = "input", inputType = "text", required = true },
                { field = "password", label = "密码", type = "input", inputType = "password", required = true },
                {
                    field = "usecookie",
                    label = "登录有效期",
                    type = "select",
                    required = true,
                    options = LOGIN_COOKIE_OPTIONS,
                    default = "1440",
                },
            },
            actions = {
                { field = "loginBtn", label = "登录", action = "loginBtn" },
            },
        },
        {
            key = "register",
            label = "注册账号",
            type = "dialog",
            icon = "UserPlus",
            persist = false,
            description = "在笔趣阁注册新账号；密码仅用于本次提交，不会保存。",
            fields = {
                { field = "username", label = "账号", type = "input", inputType = "text", required = true },
                { field = "password", label = "密码", type = "input", inputType = "password", required = true },
                { field = "repassword", label = "确认密码", type = "input", inputType = "password", required = true },
                { field = "email", label = "邮箱", type = "input", inputType = "text", required = true },
            },
            actions = {
                { field = "registerBtn", label = "注册", action = "registerBtn" },
            },
        },
    }
end

local function settingsAction(request)
    local action = type(request) == "table" and request.action or nil
    local data = type(request) == "table" and type(request.data) == "table" and request.data or {}
    if action == "loginBtn" then
        loginAccount(data)
        return { ok = true, message = "登录成功" }
    end
    if action == "registerBtn" then
        registerAccount(data)
        return { ok = true, message = "注册成功" }
    end
    error({ code = 2005, message = "不支持的设置操作" })
end

-- =====================================================================
-- 冒烟检测
-- =====================================================================

local function test()
    local results = {}
    local function run(entry, fn)
        local value = fn()
        results[#results + 1] = { entry = entry, status = "passed", message = "可用" }
        return value
    end

    local records = run("search", function()
        local value = search({ keyword = "小说", page = 1 }).records
        if #value == 0 then error("搜索无结果") end
        return value
    end)
    local info = run("resourceInfo", function() return resourceInfo(records[1].url) end)
    local catalog = run("chapterList", function() return chapterList(info.url) end)
    if not catalog.chapters or not catalog.chapters[1] then
        error("目录没有可检测的章节")
    end
    run("chapterContent", function()
        return chapterContent({ resource = { url = info.url }, chapter = catalog.chapters[1] })
    end)
    run("exploreSchema", function()
        local schema = exploreSchema({ filters = { category = "paihangbang" } })
        if schema.paginationMode ~= "none" then error("单页分类未关闭分页") end
        if #schema.filters ~= 1 or #schema.filters[1].options ~= #CATEGORIES then
            error("分类筛选选项数量不正确")
        end
        return schema
    end)
    run("explore", function()
        local categoryPage = browse({ filters = { category = "xiuzhenxiaoshuo" }, page = 1 })
        if #categoryPage.records == 0 then error("分类发现无结果") end
        local page = browse({ filters = { category = "paihangbang" }, page = 1 })
        if #page.records == 0 then error("发现无结果") end
        return page
    end)
    return results
end

return {
    kind = "Novel",
    apiVersion = 1,
    manifest = {
        name = "笔趣阁",
        package = "com.lime.ai.kbiquge",
        version = "0.1.1",
        author = "ai",
        description = "笔趣阁 - 无弹窗书友最值得收藏的网络小说阅读网",
        homepage = "https://www.kbiquge.cc",
        logo = "https://www.kbiquge.cc/favicon.ico",
    },
    requires = { "crypto", "dom", "http", "text", "time" },

    capabilities = {
        searchPaginationMode = "none",
        search = search,
        resourceInfo = describeResource,
        chapterList = listResourceChapters,
        chapterContent = chapterContent,
        explore = browse,
        exploreSchema = exploreSchema,
    },
    actions = {
        list = settingsList,
        run = settingsAction,
    },
    test = test,
}
