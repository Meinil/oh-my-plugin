-- AGE动漫（agedongman.net）视频插件。
-- home.agemd.com.cn 仅是跳转页，真实站点为 agedongman.net（MacCMS）：
-- 分类 /h/{分类}/、详情 /p/{id}/、播放 /v/{id}-{线路}-{集}/，
-- 播放页 player_aaaa JSON 给出明文/编码 m3u8 地址。
local BASE = "https://agedongman.net"
local UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
local CATEGORIES = {
    { field = "1", label = "日漫" },
    { field = "2", label = "国漫" },
    { field = "3", label = "美漫" },
    { field = "20", label = "动漫剧场" },
}
local YEARS = { { field = "", label = "全部" } }
for year = 2026, 2010, -1 do
    YEARS[#YEARS + 1] = { field = tostring(year), label = tostring(year) }
end
local INFO_LABELS = { "主演", "类型", "国家/地区", "语言", "首播", "评分" }

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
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
    if url:sub(1, 1) == "/" then return BASE .. url end
    return BASE .. "/" .. url
end

local function fromPage(page)
    return math.max(1, math.floor(tonumber(page) or 1))
end

local function pageHeaders()
    return {
        ["User-Agent"] = UA,
        ["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
        ["Accept-Language"] = "zh-CN,zh;q=0.9",
        ["Referer"] = BASE .. "/",
    }
end

local function getPage(url)
    local response = lime.http.get(url, pageHeaders())
    if not response or (tonumber(response.status) or 0) < 200 or (tonumber(response.status) or 0) >= 300 then
        error({ code = 2006, message = "AGE动漫请求失败: HTTP " .. tostring(response and response.status) })
    end
    return response:text() or ""
end

local function elementText(element)
    if not element then return "" end
    return cleanText(element:text())
end

local function elementAttr(element, name)
    if not element then return "" end
    return trim(element:attr(name) or "")
end

local function coverImage(img)
    if not img then return nil end
    local src = elementAttr(img, "data-original")
    if src == "" then src = elementAttr(img, "src") end
    if src == "" or src:find("thumbnail", 1, true) or src:find("placeholder", 1, true) then return nil end
    return { url = absoluteUrl(src), headers = pageHeaders() }
end

-- .zhuangtai 状态位只有明确标记才映射：更新至/更新第/更新<数字>=连载中（2）；
-- 含「完结」或 全N集/N集全=已完结（4）。仅集数（第N集）与画质文案（正片/HD中字）不声明。
-- 注意详情页的 .zhuangtai 只出现在相关推荐卡片上，详情本身取不到状态，故仅列表路径采集。
local function publicationStatusOf(label)
    local text = trim(label)
    if text == "" then return nil end
    if text:find("完结", 1, true) then return 4 end
    if text:match("^全%d+集$") or text:match("^%d+集全$") then return 4 end
    if text:match("^更新至") or text:match("^更新第") or text:match("^更新%d") then return 2 end
    return nil
end

-- 解析列表卡片为资源记录，并从分页文案「共当前/总页数 页」取总页数。
local function parseVideoList(html)
    local doc = lime.dom.parse(html)
    local records, seen = {}, {}
    for _, card in ipairs(doc:selectAll(".u-movie")) do
        local link = card:select("a")
        local href = elementAttr(link, "href")
        local id = href:match("/p/(%d+)/") or ""
        local name = elementAttr(link, "title")
        if name == "" then name = elementText(card:select("h2")) end
        if id ~= "" and name ~= "" and not seen[id] then
            seen[id] = true
            local epLabel = elementText(card:select(".zhuangtai"))
            local score = elementText(card:select(".pingfen"))
            local tags = {}
            for _, tagLink in ipairs(card:selectAll(".meta a")) do
                local tag = elementText(tagLink)
                if tag ~= "" then tags[#tags + 1] = tag end
            end
            if #tags == 0 then
                local metaText = elementText(card:select(".meta"))
                if metaText ~= "" then tags[1] = metaText end
            end
            records[#records + 1] = {
                id = id,
                name = name,
                url = BASE .. "/p/" .. id .. "/",
                cover = coverImage(card:select("img")),
                chapterCount = tonumber(epLabel:match("(%d+)")) or nil,
                latestChapter = epLabel ~= "" and epLabel or nil,
                publicationStatus = publicationStatusOf(epLabel),
                tags = #tags > 0 and tags or nil,
                meta = score ~= "" and { { label = "评分", field = score } } or nil,
            }
        end
    end
    local totalPages = tonumber(html:match("共[^<]*?/(%d+)%s*页"))
    return records, totalPages
end

local function pagedResult(html, page)
    local records, totalPages = parseVideoList(html)
    if totalPages and page > totalPages then return { records = {} } end
    return { records = records }
end

local function search(query)
    query = query or {}
    local current = fromPage(query.page)
    local keyword = trim(query.keyword or "")
    local url = BASE .. "/u/?wd=" .. urlEncode(keyword) .. "&page=" .. current
    return pagedResult(getPage(url), current)
end

local function queryValue(value, options, default)
    local candidate = trim(tostring(value or ""))
    for _, option in ipairs(options) do
        if option.field == candidate then return candidate end
    end
    return default
end

local function browse(query)
    query = query or {}
    local current = fromPage(query.page)
    local filters = query.filters or {}
    local category = queryValue(filters.category, CATEGORIES, "1")
    local year = queryValue(filters.year, YEARS, "")
    local url
    if year ~= "" then
        url = BASE .. "/sxvodshow/" .. category .. "-" .. year .. "-/page/" .. current .. "/"
    elseif current == 1 then
        url = BASE .. "/h/" .. category .. "/"
    else
        url = BASE .. "/h/" .. category .. "-" .. current .. "/"
    end
    return pagedResult(getPage(url), current)
end

local function exploreSchema()
    return {
        paginationMode = "page",
        filters = {
            {
                field = "category",
                label = "分类",
                type = "single",
                default = "1",
                options = CATEGORIES,
            },
            {
                field = "year",
                label = "年份",
                type = "single",
                default = "",
                options = YEARS,
            },
        },
    }
end

-- 详情页 .video_info 以「标签：值」连续排布，按下一标签位置切分字段值。
local function infoField(text, label)
    local labelPos = text:find(label, 1, true)
    if not labelPos then return "" end
    local colon = text:find("：", labelPos, true) or text:find(":", labelPos, true)
    if not colon then return "" end
    local valueStart = colon + (text:sub(colon, colon) == ":" and 1 or 3)
    local rest = text:sub(valueStart)
    for _, nextLabel in ipairs(INFO_LABELS) do
        local pos = rest:find(nextLabel, 1, true)
        if pos and pos > 1 then rest = rest:sub(1, pos - 1) end
    end
    return trim(rest)
end

local function resourceIdOf(url)
    return tostring(url or ""):match("/p/(%d+)/") or ""
end

local function resourceInfo(url)
    local id = resourceIdOf(url)
    if id == "" then error({ code = 2007, message = "AGE动漫资源地址无效" }) end
    local html = getPage(absoluteUrl(url))
    local doc = lime.dom.parse(html)

    local infoText = elementText(doc:select(".video_info"))
    local name = infoText:match("【(.+)】") or ""
    if name == "" then
        name = elementText(doc:select("h1")):gsub("在线观看%s*$", "")
    end
    if name == "" then error({ code = 2007, message = "AGE动漫详情为空" }) end

    local tags = {}
    for _, link in ipairs(doc:selectAll(".article-meta a")) do
        local href = elementAttr(link, "href")
        if href:match("^/h/%d+/?$") or href:match("^https?://[^/]+/h/%d+/?$") then
            local tag = elementText(link)
            if tag ~= "" then tags[#tags + 1] = tag end
            break
        end
    end

    local meta = {}
    for _, label in ipairs({ "评分", "首播", "国家/地区", "语言", "类型", "主演" }) do
        local value = infoField(infoText, label)
        if value ~= "" then meta[#meta + 1] = { label = label, field = value } end
    end

    local latestUpdateTime = nil
    local dateText = infoField(infoText, "首播")
    if dateText == "" then dateText = elementText(doc:select(".article-meta")):match("(%d%d%d%d%-%d%d%-%d%d)") or "" end
    if dateText ~= "" then
        local timestamp = lime.time.parse("YYYY-MM-dd", dateText)
        if timestamp then latestUpdateTime = timestamp end
    end

    local intro = elementText(doc:select(".jianjie"))
    return {
        id = id,
        name = name,
        url = BASE .. "/p/" .. id .. "/",
        cover = coverImage(doc:select(".video_img img")),
        intro = intro ~= "" and intro or nil,
        tags = #tags > 0 and tags or nil,
        meta = #meta > 0 and meta or nil,
        latestUpdateTime = latestUpdateTime,
    }
end

local function chapterList(url, options)
    local id = resourceIdOf(url)
    if id == "" then error({ code = 2007, message = "AGE动漫资源地址无效" }) end
    local html = getPage(BASE .. "/v/" .. id .. "-1-1/")
    local doc = lime.dom.parse(html)

    local labels = {}
    for _, item in ipairs(doc:selectAll("#playnav li")) do
        labels[#labels + 1] = elementText(item)
    end
    local sections = doc:selectAll("#playcontainer section.tab")
    if #sections == 0 then
        error({ code = 2007, message = "AGE动漫暂无可播放剧集，可能是新导入资源" })
    end

    -- 每条线路对应一个 section.tab，sid 以链接实际值为准；无有效剧集的线路不暴露。
    local routes, routeChapters = {}, {}
    for position, section in ipairs(sections) do
        local chapters, seen, sectionSid = {}, {}, nil
        for _, link in ipairs(section:selectAll("a")) do
            local href = elementAttr(link, "href")
            local epId, sid, nid = href:match("/v/(%d+)-(%d+)-(%d+)/?")
            if epId == id and sid and nid and not seen[href] then
                seen[href] = true
                sectionSid = sectionSid or sid
                local name = elementText(link)
                if name == "" then name = "第" .. nid .. "集" end
                chapters[#chapters + 1] = {
                    id = "s" .. sid .. "e" .. nid,
                    name = name,
                    url = absoluteUrl(href),
                    index = #chapters,
                }
            end
        end
        if #chapters > 0 then
            local routeId = sectionSid or tostring(position)
            local label = labels[position] or ""
            routes[#routes + 1] = { id = routeId, label = label ~= "" and label or ("线路" .. routeId) }
            routeChapters[routeId] = chapters
        end
    end
    if #routes == 0 then
        error({ code = 2007, message = "AGE动漫暂无可播放剧集，可能是新导入资源" })
    end

    -- 宿主按资源记住当前线路并回传 routeId；线路已失效时明确报错，
    -- 静默回落其他线路会与宿主的「须采用请求线路」校验冲突。
    local requested = trim(tostring(options and options.routeId or ""))
    if requested ~= "" and not routeChapters[requested] then
        error({ code = 2007, message = "AGE动漫当前线路不存在，请切换线路后刷新目录" })
    end
    local selectedRouteId = requested ~= "" and requested or routes[1].id
    return {
        routes = routes,
        selectedRouteId = selectedRouteId,
        chapters = routeChapters[selectedRouteId],
    }
end

local function percentDecode(value)
    return tostring(value or ""):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end)
end

-- lime.crypto 函数返回 (value, err)，须经闭包调用以免多返回值被截断误判。
local function cryptoMust(fn, what)
    local value, err = fn()
    if err then
        error({ code = 2007, message = "AGE动漫播放地址解码失败（" .. what .. "）：" .. tostring(err) })
    end
    if value == nil then
        error({ code = 2007, message = "AGE动漫播放地址解码失败（" .. what .. "）" })
    end
    return value
end

local function decodePlayUrl(data)
    local raw = trim(tostring(data.url or ""))
    local encrypt = tonumber(data.encrypt) or 0
    if encrypt == 1 then
        raw = percentDecode(raw)
    elseif encrypt == 2 then
        local decoded = cryptoMust(function() return lime.crypto.base64Decode(raw) end, "Base64 解码")
        raw = percentDecode(decoded)
    end
    return trim(raw)
end

local function detectFormat(url)
    local path = (tostring(url or ""):match("^[^?]+") or ""):lower()
    if path:match("%.m3u8$") then return "hls", "application/vnd.apple.mpegurl" end
    if path:match("%.mpd$") then return "dash", "application/dash+xml" end
    return "file", nil
end

local function chapterContent(request)
    if not request or not request.chapter then error("chapterContent: missing request.chapter") end
    local url = trim(tostring(request.chapter.url or ""))
    if not url:match("/v/%d+-%d+-%d+/?$") then
        error({ code = 2007, message = "AGE动漫章节地址无效" })
    end
    local html = getPage(absoluteUrl(url))
    local jsonText = html:match("player_aaaa%s*=%s*(%b{})")
    if not jsonText then error({ code = 2007, message = "AGE动漫播放数据缺失" }) end
    local data = lime.json.decode(jsonText)
    if type(data) ~= "table" then error({ code = 2007, message = "AGE动漫播放数据无效" }) end

    local playUrl = decodePlayUrl(data)
    if playUrl == "" then
        error({ code = 2007, message = "AGE动漫未返回可播放地址，可能是新导入资源，请切换线路后重试" })
    end
    local format, mimeType = detectFormat(playUrl)
    return {
        blocks = {
            {
                id = "video-main",
                type = "video",
                title = request.chapter.name,
                sources = {
                    {
                        id = "main",
                        format = format,
                        mimeType = mimeType,
                        url = playUrl,
                        headers = pageHeaders(),
                    },
                },
            },
        },
    }
end

local function test()
    local results, records, info, catalog, catalogUrl = {}, nil, nil, nil, nil
    local function run(entry, fn)
        local value = fn()
        results[#results + 1] = { entry = entry, status = "passed", message = "可用" }
        return value
    end
    records = run("search", function() local value = search({ keyword = "仙逆", page = 1 }).records; if #value == 0 then error("搜索无结果") end; return value end)
    info = run("resourceInfo", function() return resourceInfo(records[1].url) end)
    catalog = run("chapterList", function()
        for index = 1, math.min(#records, 3) do
            local ok, value = pcall(chapterList, records[index].url)
            if ok and value.chapters and #value.chapters > 0 then
                catalogUrl = records[index].url
                return value
            end
        end
        error("目录没有可检测的章节")
    end)
    run("chapterContent", function()
        local value = chapterContent({ resource = { url = catalogUrl }, chapter = catalog.chapters[1] })
        -- 站点线路互为独立 CDN 且集数可不一致，存在第二条线路时一并验证切换可播放。
        if catalog.routes and #catalog.routes > 1 then
            local second = chapterList(catalogUrl, { routeId = catalog.routes[2].id })
            if not second.chapters or not second.chapters[1] then error("第二条线路没有可检测的章节") end
            chapterContent({ resource = { url = catalogUrl }, chapter = second.chapters[1] })
        end
        return value
    end)
    run("explore", function() local value = browse({ filters = { category = "1", year = "" }, page = 1 }).records; if #value == 0 then error("发现列表为空") end; return value end)
    return results
end

local function searchResources(query)
    return search(query)
end

local function browseResources(query)
    return browse(query)
end

local function describeResource(request)
    local record = resourceInfo(request.resource.url)
    local requestedId = request.resource.id
    if requestedId and requestedId ~= "" then record.id = requestedId end
    return record
end

local function listResourceChapters(request)
    return chapterList(request.resource.url, { routeId = request.routeId })
end

return {
    kind = "Video",
    apiVersion = 1,
    manifest = {
        name = "AGE动漫",
        package = "com.lime.ai.agemd",
        version = "0.1.1",
        author = "ai",
        description = "AGE动漫（agedongman.net）日漫/国漫/美漫/动漫剧场视频源",
        homepage = "https://agedongman.net",
        logo = "https://agedongman.net/template/fcdm/static/images/logo.jpg",
    },
    requires = { "crypto", "dom", "http", "json", "time" },

    capabilities = {
        search = searchResources,
        resourceInfo = describeResource,
        chapterList = listResourceChapters,
        chapterContent = chapterContent,
        explore = browseResources,
        exploreSchema = exploreSchema,
    },
    test = test,
}
