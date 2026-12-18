-- =====================================================================
-- 配置
-- =====================================================================
local BASE = "https://www.baozimh.com"
local USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

-- Gatekeeper 按 UA 与客户端提示头校验访客绑定；所有请求必须携带一致的头集合，
-- 否则验证提交会以 binding_mismatch 被拒绝。
local HEADERS = {
    ["User-Agent"] = USER_AGENT,
    ["Accept-Language"] = "zh-CN,zh;q=0.9,en;q=0.8",
    ["sec-ch-ua"] = '"Chromium";v="130", "Google Chrome";v="130", "Not?A_Brand";v="99"',
    ["sec-ch-ua-mobile"] = "?0",
    ["sec-ch-ua-platform"] = '"macOS"',
}

local IMAGE_HEADERS = {
    ["User-Agent"] = USER_AGENT,
    ["Accept"] = "image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8",
}

-- 分类页筛选的站点取值；空字符串表示「全部」，不拼入查询。
local REGION_OPTIONS = {
    { field = "", label = "全部" },
    { field = "cn", label = "國漫" },
    { field = "jp", label = "日本" },
    { field = "kr", label = "韓國" },
    { field = "en", label = "歐美" },
}
local STATE_OPTIONS = {
    { field = "", label = "全部" },
    { field = "serial", label = "連載中" },
    { field = "pub", label = "已完結" },
}
local TYPE_OPTIONS = {
    { field = "", label = "全部" },
    { field = "lianai", label = "戀愛" },
    { field = "chunai", label = "純愛" },
    { field = "gufeng", label = "古風" },
    { field = "yineng", label = "異能" },
    { field = "xuanyi", label = "懸疑" },
    { field = "juqing", label = "劇情" },
    { field = "kehuan", label = "科幻" },
    { field = "qihuan", label = "奇幻" },
    { field = "xuanhuan", label = "玄幻" },
    { field = "chuanyue", label = "穿越" },
    { field = "mouxian", label = "冒險" },
    { field = "tuili", label = "推理" },
    { field = "wuxia", label = "武俠" },
    { field = "gedou", label = "格鬥" },
    { field = "zhanzheng", label = "戰爭" },
    { field = "rexie", label = "熱血" },
    { field = "gaoxiao", label = "搞笑" },
    { field = "danuzhu", label = "大女主" },
    { field = "dushi", label = "都市" },
    { field = "zongcai", label = "總裁" },
    { field = "hougong", label = "後宮" },
    { field = "richang", label = "日常" },
    { field = "hanman", label = "韓漫" },
    { field = "shaonian", label = "少年" },
    { field = "qita", label = "其它" },
}

-- =====================================================================
-- 工具
-- =====================================================================

local function trim(value)
    return lime.text.trim(tostring(value or ""))
end

--- 把相对 URL 解析为绝对 URL。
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

--- 读取 meta 标签的 content；属性顺序在两方向上都尝试。
local function metaContent(html, property)
    if not html then return "" end
    local value = html:match('property="' .. property .. '" content="([^"]*)"')
    if value and value ~= "" then return value end
    value = html:match('content="([^"]*)"[^>]*property="' .. property .. '"')
    return value or ""
end

local function httpError(status)
    return {
        code = 2006,
        message = "lime.http.get: HTTP " .. tostring(status),
    }
end

-- =====================================================================
-- Gatekeeper 验证（SHA-256 工作量证明）
-- 冷会话请求包子漫画会返回 403 JSON 或验证页 HTML；按挑战页配置计算
-- 满足前导零位要求的工作量证明 nonce 并提交，宿主 CookieJar 保存
-- clearance Cookie 后重试原请求即可。验证只对本域请求生效。
-- =====================================================================

--- 十六进制摘要的前导零位数。
local function leadingZeroBits(hex)
    local bits = 0
    for i = 1, #hex do
        local nibble = tonumber(hex:sub(i, i), 16)
        if not nibble then return bits end
        if nibble == 0 then
            bits = bits + 4
        else
            local bit = 8
            while bit > 0 and (nibble & bit) == 0 do
                bits = bits + 1
                bit = math.floor(bit / 2)
            end
            return bits
        end
    end
    return bits
end

local function mergedHeaders(extra)
    local headers = {}
    for key, value in pairs(HEADERS) do headers[key] = value end
    if extra then
        for key, value in pairs(extra) do headers[key] = value end
    end
    return headers
end

--- 按挑战页 HTML 完成一次验证；成功返回 true。
local function solveChallenge(html)
    local challengeId = html:match('challengeId:"([^"]+)"')
    local ticket = html:match('ticket:"([^"]+)"')
    local verifyPath = html:match('verifyUrl:"([^"]+)"') or "/__gatekeeper_challenge/verify"
    local bits = tonumber(html:match('difficultyBits:(%d+)')) or 16
    if not challengeId or not ticket then
        error({ code = 2007, message = "包子漫畫验证页缺少挑战参数" })
    end

    local nonce = nil
    for candidate = 0, 4000000 do
        local digest = lime.crypto.sha256("gatekeeper-pow-v1:" .. challengeId .. ":" .. candidate)
        if digest and leadingZeroBits(digest) >= bits then
            nonce = candidate
            break
        end
    end
    if not nonce then
        error({ code = 2007, message = "包子漫畫验证计算超出上限" })
    end

    local body = lime.json.encode({
        challenge_id = challengeId,
        ticket = ticket,
        nonce = tostring(nonce),
    })
    local response = lime.http.post(absolutize(verifyPath), body, mergedHeaders({
        ["Content-Type"] = "application/json",
        ["Origin"] = BASE,
    }))
    if response.status < 200 or response.status >= 300 or not response:text() or not response:text():find('"passed"', 1, true) then
        error({ code = 2007, message = "包子漫畫验证未通过（HTTP " .. tostring(response.status) .. "）" })
    end
    return true
end

local function isChallengeJson(response)
    return response.status == 403
        and response:text()
        and response:text():find("challenge_required", 1, true) ~= nil
end

local function isChallengePage(response)
    return response:text()
        and response:text():find("gatekeeperChallenge", 1, true) ~= nil
        and response:text():find('challengeId:"', 1, true) ~= nil
end

--- GET 一个 URL；命中 Gatekeeper 挑战时验证后重试一次。
local function get(url)
    local response = lime.http.get(url, HEADERS)
    if isChallengeJson(response) then
        local challengeUrl = response:text():match('"challenge_url":"([^"]+)"')
        if not challengeUrl then
            error({ code = 2007, message = "包子漫畫验证响应缺少挑战地址" })
        end
        local challengeResponse = lime.http.get(absolutize(challengeUrl), HEADERS)
        if challengeResponse.status < 200 or challengeResponse.status >= 300 then
            error(httpError(challengeResponse.status))
        end
        solveChallenge(challengeResponse:text() or "")
        response = lime.http.get(url, HEADERS)
    elseif isChallengePage(response) then
        solveChallenge(response:text())
        response = lime.http.get(url, HEADERS)
    end
    if response.status < 200 or response.status >= 300 then
        error(httpError(response.status))
    end
    return response:text() or ""
end

-- =====================================================================
-- 列表解析（搜索页、分类页共用 .comics-card 结构）
-- =====================================================================

local function buildItem(name, author, url, coverUrl, tags)
    return {
        id = url,
        name = trim(name),
        author = trim(author),
        url = url,
        cover = coverUrl ~= nil and coverUrl ~= "" and { url = coverUrl } or nil,
        intro = "",
        latestChapter = "",
        chapterCount = 0,
        contentCount = 0,
        tags = tags or {},
    }
end

local function selectText(scope, selector)
    local el = scope:select(selector)
    if not el then return "" end
    return trim(el:text())
end

local function parseCards(doc)
    local cards = doc:selectAll(".comics-card")
    if not cards then return {} end

    local items, seen = {}, {}
    for _, cardEl in ipairs(cards) do
        local sub = cardEl
        local poster = sub:select("a.comics-card__poster")
        local href = poster and poster:attr("href") or ""
        local url = absolutize(href)
        if url ~= "" and url:find("/comic/", 1, true) and not seen[url] then
            seen[url] = true
            local name = trim(poster and poster:attr("title") or "")
            if name == "" then name = selectText(sub, "h3") end

            local coverUrl = ""
            local img = sub:select("amp-img") or sub:select("img")
            if img then
                coverUrl = absolutize(img:attr("src") or img:attr("data-src") or "")
            end

            local tags = {}
            for _, tabEl in ipairs(sub:selectAll(".tab") or {}) do
                local tag = trim(tabEl:text())
                if tag ~= "" then tags[#tags + 1] = tag end
            end

            items[#items + 1] = buildItem(
                name,
                selectText(sub, ".comics-card__info small") ~= "" and selectText(sub, ".comics-card__info small") or selectText(sub, "small"),
                url,
                coverUrl,
                tags
            )
        end
    end
    return items
end

-- =====================================================================
-- 能力
-- =====================================================================

local function resourceInfo(resourceUrl)
    local fullUrl = absolutize(resourceUrl)
    local html = get(fullUrl)
    local doc = lime.dom.parse(html)

    local name = selectText(doc, ".comics-detail__title")
    if name == "" then name = metaContent(html, "og:novel:book_name") end
    if name == "" then
        error({ code = 2007, message = "未找到资源详情" })
    end

    local tags = {}
    for _, tagEl in ipairs(doc:selectAll(".tag-list .tag") or {}) do
        local tag = trim(tagEl:text())
        if tag ~= "" then tags[#tags + 1] = tag end
    end

    local latestChapter = metaContent(html, "og:novel:latest_chapter_name")
    if latestChapter == "" then
        latestChapter = selectText(doc, "a.comics-chapters__item")
    end

    local latestUpdateTime = nil
    local dateText = selectText(doc, ".comics-detail__info em")
    local year, month, day = dateText:match("(%d+)年(%d+)月(%d+)日")
    if year then
        latestUpdateTime = lime.time.parse("YYYY-MM-dd", string.format("%04d-%02d-%02d", tonumber(year), tonumber(month), tonumber(day)))
    end

    local item = buildItem(
        name,
        selectText(doc, ".comics-detail__author"),
        fullUrl,
        absolutize(metaContent(html, "og:image")),
        tags
    )
    item.intro = selectText(doc, ".comics-detail__desc")
    item.latestChapter = trim(latestChapter)
    if latestUpdateTime then item.latestUpdateTime = latestUpdateTime end
    local chapterAnchors = doc:selectAll("a.comics-chapters__item")
    item.chapterCount = chapterAnchors and #chapterAnchors or 0
    local status = metaContent(html, "og:novel:status")
    if status ~= "" then
        item.meta = { { label = "状态", field = status } }
    end
    return item
end

--- 页面含「最新章節」倒序预览区（仅最新约 24 章）与「章節目錄」完整正序目录，
--- 两区同处一个容器无法按作用域切分；从目录标题处切片 HTML 只解析目录区
---（目录在页尾，其后没有章节链接），避免两区合并去重后顺序错乱。
local function chapterList(resourceUrl)
    local fullUrl = absolutize(resourceUrl)
    local html = get(fullUrl)
    local catalogStart = html:find("章節目錄", 1, true)
    if not catalogStart then
        error({ code = 2007, message = "未找到章节目录" })
    end
    local doc = lime.dom.parse(html:sub(catalogStart))
    local anchors = doc:selectAll("a.comics-chapters__item")
    if not anchors or #anchors == 0 then
        error({ code = 2007, message = "未找到章节目录" })
    end

    local chapters, seen = {}, {}
    for _, anchorEl in ipairs(anchors) do
        local href = anchorEl:attr("href") or ""
        local url = absolutize(href)
        local name = trim(anchorEl:text())
        if url ~= "" and url:find("page_direct", 1, true) and name ~= "" and not seen[url] then
            seen[url] = true
            chapters[#chapters + 1] = { id = url, name = name, url = url, index = #chapters }
        end
    end
    if #chapters == 0 then
        error({ code = 2007, message = "未找到章节目录" })
    end
    return { chapters = chapters }
end

local function chapterContent(request)
    local chapterUrl = request and request.chapter and request.chapter.url or ""
    if chapterUrl == "" then
        error({ code = 2007, message = "章节地址为空" })
    end
    -- page_direct 会 302 到章节页所在镜像域名（GET 遵循重定向）。
    local doc = lime.dom.parse(get(absolutize(chapterUrl)))

    local images = doc:selectAll("amp-img.comic-contain__item")
    if not images or #images == 0 then
        images = doc:selectAll(".comic-contain amp-img")
    end

    local blocks, seen = {}, {}
    for _, imgEl in ipairs(images or {}) do
        local url = absolutize(imgEl:attr("data-src") or imgEl:attr("src") or "")
        if url ~= "" and not url:find("default_cover", 1, true) and not seen[url] then
            seen[url] = true
            blocks[#blocks + 1] = {
                id = "image-" .. tostring(#blocks + 1),
                type = "image",
                source = {
                    id = "image-source-" .. tostring(#blocks + 1),
                    url = url,
                    headers = IMAGE_HEADERS,
                },
            }
        end
    end
    if #blocks == 0 then
        error({ code = 2007, message = "章节内容为空" })
    end
    return { blocks = blocks }
end

local function exploreSchema()
    return {
        paginationMode = "page",
        filters = {
            { field = "region", label = "地區", type = "single", default = "", options = REGION_OPTIONS },
            { field = "state", label = "狀態", type = "single", default = "", options = STATE_OPTIONS },
            { field = "category", label = "分類", type = "single", default = "", options = TYPE_OPTIONS },
        },
    }
end

--- 站点搜索一次返回全部结果，不支持分页；第 2 页起返回空。
local function search(query)
    query = query or {}
    if (tonumber(query.page) or 1) > 1 then return { records = {} } end
    local keyword = trim(query.keyword or "")
    if keyword == "" then return { records = {} } end
    local encoded = lime.crypto.urlEncode(keyword)
    local doc = lime.dom.parse(get(BASE .. "/search?q=" .. encoded))
    return { records = parseCards(doc) }
end

local function browse(query)
    query = query or {}
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    local filters = query.filters or {}
    local params = {}
    local function appendParam(field, value)
        if value and value ~= "" then
            params[#params + 1] = field .. "=" .. lime.crypto.urlEncode(tostring(value))
        end
    end
    appendParam("region", filters.region)
    appendParam("state", filters.state)
    appendParam("type", filters.category)
    params[#params + 1] = "page=" .. page
    local doc = lime.dom.parse(get(BASE .. "/classify?" .. table.concat(params, "&")))
    return { records = parseCards(doc) }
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
        local value = search({ keyword = "妖神記", page = 1 }).records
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
    run("explore", exploreSchema)
    return results
end

return {
    kind = "Comic",
    apiVersion = 1,
    manifest = {
        name = "包子漫畫",
        package = "com.lime.ai.baozimh",
        version = "0.1.0",
        author = "ai",
        description = "包子漫畫（BAOZIMH）漫画源，支持搜索、分类发现、详情、章节与图片阅读。",
        homepage = "https://www.baozimh.com",
        logo = "https://static-tw.baozimh.com/static/bzmh/img/apple-icon-57x57.png",
    },
    requires = { "crypto", "dom", "http", "json", "text", "time" },

    capabilities = {
        searchPaginationMode = "none",
        search = search,
        resourceInfo = describeResource,
        chapterList = listResourceChapters,
        chapterContent = chapterContent,
        explore = browse,
        exploreSchema = exploreSchema,
    },
    test = test,
}
