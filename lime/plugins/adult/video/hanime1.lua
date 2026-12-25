local BASE = "https://hanime1.me"
local UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
local HEADERS = {
    ["User-Agent"] = UA,
    ["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    ["Accept-Language"] = "zh-CN,zh;q=0.9,en;q=0.8",
    ["Referer"] = BASE .. "/",
}

local GENRES = {
    { id = "裏番", name = "里番" },
    { id = "泡麵番", name = "泡面番" },
    { id = "Motion Anime", name = "Motion Anime" },
    { id = "3DCG", name = "3DCG" },
    { id = "2.5D", name = "2.5D" },
    { id = "2D動畫", name = "2D动画" },
    { id = "AI生成", name = "AI生成" },
    { id = "MMD", name = "MMD" },
    { id = "Cosplay", name = "Cosplay" },
}

local SORTS = {
    { id = "最新上市", name = "最新上市" },
    { id = "最新上傳", name = "最新上传" },
    { id = "本日排行", name = "本日排行" },
    { id = "本週排行", name = "本周排行" },
    { id = "本月排行", name = "本月排行" },
    { id = "觀看次數", name = "观看次数" },
    { id = "讚好比例", name = "点赞比例" },
    { id = "時長最長", name = "时长最长" },
    { id = "他們在看", name = "他们在看" },
}

local DATES = {
    { id = "", name = "不限" },
    { id = "過去 24 小時", name = "过去 24 小时" },
    { id = "過去 2 天", name = "过去 2 天" },
    { id = "過去 1 週", name = "过去 1 周" },
    { id = "過去 1 個月", name = "过去 1 个月" },
    { id = "過去 3 個月", name = "过去 3 个月" },
    { id = "過去 1 年", name = "过去 1 年" },
}

local DURATIONS = {
    { id = "", name = "不限" },
    { id = "1 分鐘 +", name = "1 分钟以上" },
    { id = "5 分鐘 +", name = "5 分钟以上" },
    { id = "10 分鐘 +", name = "10 分钟以上" },
    { id = "20 分鐘 +", name = "20 分钟以上" },
    { id = "30 分鐘 +", name = "30 分钟以上" },
    { id = "60 分鐘 +", name = "60 分钟以上" },
    { id = "0 - 10 分鐘", name = "0–10 分钟" },
    { id = "0 - 20 分鐘", name = "0–20 分钟" },
}

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function encode(value)
    return lime.crypto.urlEncode(tostring(value or "")) or ""
end

local function cleanText(value)
    local text = tostring(value or "")
        :gsub("<script.-</script>", " ")
        :gsub("<style.-</style>", " ")
        :gsub("<[^>]+>", " ")
        :gsub("&nbsp;", " ")
        :gsub("&amp;", "&")
        :gsub("&quot;", '"')
        :gsub("&#39;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
        :gsub("&#(%d+);", function(number) return utf8.char(tonumber(number)) end)
        :gsub("&#x([%da-fA-F]+);", function(number) return utf8.char(tonumber(number, 16)) end)
        :gsub("%s+", " ")
    return trim(text)
end

local function absoluteUrl(value)
    local url = trim(value)
    if url == "" or url:match("^https?://") then return url end
    if url:match("^//") then return "https:" .. url end
    if url:sub(1, 1) == "/" then return BASE .. url end
    return BASE .. "/" .. url
end

local function getPage(url)
    local response = lime.http.get(url, HEADERS)
    local status = tonumber(response and response.status) or 0
    if (status == 403 or status == 503) then
        local body = tostring(response and response:text() or ""):lower()
        local cloudflareChallenge = body:find("attention required! | cloudflare", 1, true)
            or body:find("/cdn%-cgi/")
            or body:find("just a moment", 1, true)
        if cloudflareChallenge then
            response = lime.browser.open({
                profile = "default",
                url = url,
                reason = "challenge",
                scopes = { { scheme = "https", host = "hanime1.me", includeSubdomains = false } },
                completion = { mode = "any", cookieNames = { "cf_clearance" } },
                request = {
                    method = "GET",
                    url = url,
                    headers = { ["Accept"] = HEADERS.Accept, ["User-Agent"] = UA },
                },
            })
            status = tonumber(response and response.status) or 0
        end
    end
    if status < 200 or status >= 300 then
        error({ code = 2006, message = "Hanime1 请求失败，请稍后重试（HTTP " .. tostring(status) .. "）" })
    end
    return response:text() or ""
end

local function queryValue(value, options, defaultValue)
    local candidate = trim(value)
    for _, option in ipairs(options) do
        if option.id == candidate then return candidate end
    end
    return defaultValue
end

local function cascadeOptions(groups)
    local options = {}
    for groupName, tags in pairs(groups) do
        local children = {}
        for _, tag in ipairs(tags) do children[#children + 1] = tag end
        table.sort(children, function(left, right) return left.name < right.name end)
        options[#options + 1] = { id = groupName, name = groupName, children = children }
    end
    table.sort(options, function(left, right) return left.name < right.name end)
    return options
end

local function parseTagGroups(doc)
    local groups = {}
    local currentGroup = ""
    for _, node in ipairs(doc:selectAll("#tags .modal-body > h5, #tags .modal-body > label")) do
        local input = node:select("input[name='tags[]']")
        if node:tag() == "label" and input then
            local value = trim(input:attr("value"))
            local label = trim(cleanText(node:text()))
            if currentGroup ~= "" and value ~= "" and label ~= "" then
                groups[currentGroup] = groups[currentGroup] or {}
                groups[currentGroup][#groups[currentGroup] + 1] = { id = value, name = label }
            end
        elseif node:tag() == "h5" then
            currentGroup = trim(cleanText(node:text()))
        end
    end
    return groups
end

local function urlWithQuery(values)
    local params = {}
    for _, pair in ipairs(values) do
        if pair[2] ~= nil and pair[2] ~= "" then
            params[#params + 1] = encode(pair[1]) .. "=" .. encode(pair[2])
        end
    end
    if #params == 0 then return BASE .. "/search" end
    return BASE .. "/search?" .. table.concat(params, "&")
end

local function appendTags(params, tags)
    if type(tags) == "string" then tags = { tags } end
    if type(tags) ~= "table" then return end
    for _, tag in ipairs(tags) do
        if trim(tag) ~= "" then
            params[#params + 1] = "tags%5B%5D=" .. encode(tag)
        end
    end
end

local function parsePage(html)
    local doc = lime.dom.parse(html)
    local records, seen = {}, {}
    local totalPages = 0
    for _, link in ipairs(doc:selectAll(".home-rows-videos-wrapper a[href*='/watch?v=']")) do
        local href = absoluteUrl(link:attr("href"))
        local id = href:match("[?&]v=(%d+)")
        local title = link:select(".home-rows-videos-title")
        local name = title and cleanText(title:text()) or trim(link:attr("title"))
        if id and name ~= "" and not seen[id] then
            seen[id] = true
            local img = link:select("img")
            local coverUrl = img and (img:attr("data-src") or img:attr("src")) or ""
            records[#records + 1] = {
                id = id,
                name = name,
                author = "",
                url = href,
                cover = coverUrl ~= "" and { url = absoluteUrl(coverUrl), headers = HEADERS } or nil,
                count = 1, -- 总集数
                latest = "正片",
            }
        end
    end
    for _, link in ipairs(doc:selectAll("a[href*='page=']")) do
        local pageNumber = tonumber((link:attr("href") or ""):match("[?&]page=(%d+)")) or 0
        if pageNumber > totalPages then totalPages = pageNumber end
    end
    return records, totalPages
end

local function requestList(query)
    query = query or {}
    local filters = query.filters or {}
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    local genre = queryValue(filters.genre or query.genre, GENRES, "")
    local sort = queryValue(filters.sort or query.sort, SORTS, "")
    local date = queryValue(filters.date or query.date, DATES, "")
    local duration = queryValue(filters.duration or query.duration, DURATIONS, "")
    local tagPath = filters.tagFilter or query.tagFilter
    local tags = {}
    if type(tagPath) == "table" and #tagPath == 2 then
        local selectedGroup = trim(tagPath[1])
        local selectedTag = trim(tagPath[2])
        local tagGroups = parseTagGroups(lime.dom.parse(getPage(BASE .. "/search")))
        for groupName, groupTags in pairs(tagGroups) do
            if groupName == selectedGroup then
                for _, candidate in ipairs(groupTags) do
                    if candidate.id == selectedTag then tags[1] = selectedTag end
                end
                break
            end
        end
    end
    -- Keep direct plugin callers compatible with the site's existing tag query shape.
    if #tags == 0 then
        local tag = trim(filters.tag or query.tag or "")
        tags = filters.tags or query.tags or (tag ~= "" and { tag } or {})
    end
    if type(tags) == "table" and #tags > 0 then
        local tagGroups = parseTagGroups(lime.dom.parse(getPage(BASE .. "/search")))
        local selectedGroup = trim(filters.tagCategory or query.tagCategory or "")
        local validTags = {}
        for groupName, groupTags in pairs(tagGroups) do
            if selectedGroup == "" or groupName == selectedGroup then
                for _, candidate in ipairs(groupTags) do validTags[candidate.id] = true end
            end
        end
        local checked = {}
        for _, candidate in ipairs(type(tags) == "table" and tags or { tags }) do
            if validTags[candidate] then checked[#checked + 1] = candidate end
        end
        tags = checked
    end
    local params = {
        { "query", trim(query.keyword or query.query or "") },
        { "type", "video" },
        { "genre", genre },
        { "sort", sort },
        { "date", date },
        { "duration", duration },
        { "page", tostring(page) },
    }
    appendTags(params, tags)
    local broad = filters.broad or query.broad
    if broad == true or broad == "true" or broad == "on" then
        params[#params + 1] = "broad=on"
    end
    local html = getPage(urlWithQuery(params))
    local records, totalPages = parsePage(html)
    if totalPages > 0 and page > totalPages then records = {} end
    return { records = records, totalPages = totalPages > 0 and totalPages or nil }
end

local function resourceInfo(url)
    local target = absoluteUrl(url)
    local html = getPage(target)
    local doc = lime.dom.parse(html)
    local title = cleanText((doc:select("#shareBtn-title") or doc:select("h3.video-details-wrapper")):text())
    if title == "" then error({ code = 2007, message = "Hanime1 未返回影片标题" }) end
    local image = doc:select("meta[property='og:image']")
    local coverUrl = image and image:attr("content") or ""
    local authorLink = doc:select("a[href^='/user/']")
    local author = authorLink and cleanText(authorLink:text()) or ""
    local description = doc:select("meta[property='og:description']")
    local duration = doc:select("meta[property='og:video:duration']")
    local tags, tagSeen = {}, {}
    for _, link in ipairs(doc:selectAll("a[href*='search?genre=']")) do
        local label = cleanText(link:text())
        if label ~= "" and label ~= "新番预告" and not tagSeen[label] then
            tagSeen[label] = true
            tags[#tags + 1] = label
        end
    end
    return {
        id = target:match("[?&]v=(%d+)") or target,
        name = title,
        author = author,
        url = target,
        cover = coverUrl ~= "" and { url = absoluteUrl(coverUrl), headers = HEADERS } or nil,
        intro = description and cleanText(description:attr("content")) or "",
        tags = #tags > 0 and tags or nil,
        count = 1, -- 总集数
        latest = "正片",
        meta = duration and { { name = "时长（秒）", value = duration:attr("content") or "" } } or nil,
    }
end

local function chapterList(url)
    local info = resourceInfo(url)
    return {
        chapters = {
            { id = "video-main", name = info.name, url = info.url, index = 0 },
        },
    }
end

local function parseSources(html)
    local sources, seen = {}, {}
    for sourceTag in tostring(html or ""):gmatch("<source%f[%s>][^>]*>") do
        local url = sourceTag:match("src%s*=%s*['\"]([^'\"]+)['\"]") or ""
        local quality = sourceTag:match("size%s*=%s*['\"]?(%d+)['\"]?") or ""
        if url ~= "" and quality ~= "" and not seen[quality] then
            seen[quality] = true
            sources[#sources + 1] = { quality = tonumber(quality), url = url }
        end
    end
    table.sort(sources, function(left, right) return left.quality > right.quality end)
    return sources
end

local function chapterContent(request)
    local chapter = request and request.chapter
    if not chapter or not chapter.url then error({ code = 2007, message = "播放章节地址为空，请刷新目录" }) end
    local html = getPage(chapter.url)
    local sources = parseSources(html)
    if #sources == 0 then error({ code = 2007, message = "Hanime1 未返回可播放画质，请稍后刷新" }) end
    local playable = {}
    for _, source in ipairs(sources) do
        playable[#playable + 1] = {
            id = "hanime-" .. tostring(source.quality) .. "p",
            format = "file",
            mime = "video/mp4",
            url = source.url,
            headers = { ["User-Agent"] = UA, ["Referer"] = chapter.url },
        }
    end
    return {
        blocks = {
            { id = "video-main", type = "video", title = chapter.name, sources = playable },
        },
    }
end

local function exploreFilters(query)
    local doc = lime.dom.parse(getPage(BASE .. "/search"))
    local groups = parseTagGroups(doc)
    local tagOptions = cascadeOptions(groups)
    local years = { { id = "", name = "不限年份" } }
    local year = math.floor(lime.time.unix() / 31556952) + 1970
    for value = year, year - 20, -1 do
        years[#years + 1] = { id = tostring(value), name = tostring(value) }
    end
    local dates = {}
    for _, option in ipairs(DATES) do dates[#dates + 1] = option end
    for _, yearOption in ipairs(years) do
        if yearOption.id ~= "" then
            for month = 1, 12 do
                local id = yearOption.id .. " " .. tostring(month) .. " 月"
                dates[#dates + 1] = { id = id, name = yearOption.name .. "年" .. tostring(month) .. "月" }
            end
        end
    end
    return {
        pagination = "page",
        filters = {
            { id = "genre", name = "分类", type = "single", default = "", options = GENRES },
            { id = "tagFilter", name = "标签", type = "cascade", default = {}, options = tagOptions },
            { id = "broad", name = "标签匹配", type = "single", default = "", options = {
                { id = "", name = "全部所选标签匹配" },
                { id = "on", name = "任一所选标签匹配" },
            } },
            { id = "sort", name = "排序方式", type = "single", default = "", options = SORTS },
            { id = "date", name = "发布日期", type = "single", default = "", options = dates },
            { id = "duration", name = "时长", type = "single", default = "", options = DURATIONS },
        },
    }
end

local function resourceRecord(record)
    record.id = record.id or record.url
    return record
end

local function searchResources(query)
    local page = requestList(query)
    for _, record in ipairs(page.records) do resourceRecord(record) end
    return page
end

local function browseResources(query)
    local page = requestList(query)
    for _, record in ipairs(page.records) do resourceRecord(record) end
    return page
end

local function describeResource(request)
    local record = resourceRecord(resourceInfo(request.resource.url))
    record.id = request.resource.id
    return record
end

local function listResourceChapters(request)
    return chapterList(request.resource.url, { routeId = request.routeId })
end

return {
    kind = "Video",
    apiVersion = 1,
    manifest = {
        name = "Hanime1",
        package = "com.lime.ai.hanime1",
        version = "1.0.0",
        author = "Lime",
        description = "Hanime1 动画视频源，支持分类、标签、排序与画质切换。",
        homepage = BASE,
        icon = "https://vdownload.hembed.com/image/icon/nav_logo.png?secure=HxkFdqiVxMMXXjau9riwGg==,4855471889",
    },
    requires = { "browser", "crypto", "dom", "http", "time" },
    capabilities = {
        search = searchResources,
        resource = describeResource,
        chapters = listResourceChapters,
        content = chapterContent,
        explore = {
            filters = exploreFilters,
            run = browseResources,
        },
    },
    test = {
        search = { keyword = "莉莉" },
        explore = { filters = { genre = GENRES[1].id } },
    },
}
