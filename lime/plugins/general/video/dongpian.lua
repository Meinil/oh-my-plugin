-- 懂片帝（dongpian12.com）视频插件，走站内「快速查找」的 JSON 接口，不使用智能搜索的 SSE 流。
-- /v1/* 接口要求请求签名：HMAC-SHA256(签名密钥, "METHOD\n路径\n毫秒时间戳\nnonce")，
-- 签名头由本站 JS 的签名逻辑给出，密钥硬编码在站点 JS bundle 中（站点轮换密钥后需同步更新）。
local BASE = "https://dongpian12.com"
local UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
local SIGN_KEY = "8b9a908a05eac640e1ee06f52acaa741bfe4ba9e004eeffdbeb635e532e06666"
local KINDS = {
    { field = "", label = "全部" },
    { field = "movie", label = "电影" },
    { field = "series", label = "电视剧" },
    { field = "short_drama", label = "短剧" },
    { field = "anime", label = "动漫" },
    { field = "variety", label = "综艺" },
    { field = "documentary", label = "纪录片" },
    { field = "sports", label = "体育" },
}
local KIND_LABELS = {
    movie = "电影", series = "电视剧", short_drama = "短剧", anime = "动漫",
    variety = "综艺", documentary = "纪录片", sports = "体育", adult = "成人",
}
local YEARS = { { field = "", label = "全部" } }
for year = 2026, 2015, -1 do
    YEARS[#YEARS + 1] = { field = tostring(year), label = tostring(year) }
end
local nonceSeq = 0

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function urlEncode(value)
    local encoded = lime.crypto.urlEncode(tostring(value or ""))
    return encoded or ""
end

local function urlDecode(value)
    local decoded = lime.crypto.urlDecode(tostring(value or ""))
    return decoded or tostring(value or "")
end

-- lime.crypto 函数返回 (value, err)，须经闭包调用以免多返回值被截断误判。
local function cryptoMust(fn, what)
    local value, err = fn()
    if err then
        error({ code = 2007, message = "懂片帝请求处理失败（" .. what .. "）:" .. tostring(err) })
    end
    if value == nil then
        error({ code = 2007, message = "懂片帝请求处理失败（" .. what .. "）" })
    end
    return value
end

local function jsonEncodeMust(value)
    local text, err = lime.json.encode(value)
    if err or not text then
        error({ code = 2007, message = "懂片帝请求数据编码失败:" .. tostring(err or "") })
    end
    return text
end

local function baseHeaders()
    return {
        ["User-Agent"] = UA,
        ["Accept"] = "application/json",
        ["Referer"] = BASE .. "/",
        ["X-AI-Movie-Site-Host"] = "dongpian12.com",
    }
end

local function signHeaders(method, path)
    nonceSeq = nonceSeq + 1
    local timestamp = tostring(lime.time.unix_ms())
    local randomHex = lime.crypto.ecdhP256GeneratePrivate()
    local seed = tostring(randomHex or "") .. ":" .. timestamp .. ":" .. tostring(nonceSeq)
    local nonce = cryptoMust(function() return lime.crypto.sha256(seed) end, "生成随机数"):sub(1, 32)
    local canonical = method .. "\n" .. path .. "\n" .. timestamp .. "\n" .. nonce
    local signature = cryptoMust(function() return lime.crypto.hmacSha256(SIGN_KEY, canonical) end, "请求签名")
    local headers = baseHeaders()
    headers["x-ai-movie-timestamp"] = timestamp
    headers["x-ai-movie-nonce"] = nonce
    headers["x-ai-movie-signature"] = signature
    return headers
end

local function signedRequest(method, path, bodyTable)
    local headers = signHeaders(method, path)
    local response
    if method == "POST" then
        headers["Content-Type"] = "application/json"
        response = lime.http.post(BASE .. path, jsonEncodeMust(bodyTable or {}), headers)
    else
        response = lime.http.get(BASE .. path, headers)
    end
    local status = tonumber(response and response.status) or 0
    local bodyText = tostring(response and response:text() or "")
    if status < 200 or status >= 300 then
        if status == 401 or bodyText:find("invalid_request_signature", 1, true) then
            error({ code = 2007, message = "懂片帝请求签名校验失败（站点签名密钥可能已更新），请等待插件更新后重试" })
        end
        if status == 429 then
            error({ code = 2003, message = "懂片帝请求过于频繁，请稍后重试" })
        end
        error({ code = 2006, message = "懂片帝请求失败：HTTP " .. tostring(status) })
    end
    if trim(bodyText) == "" then
        error({ code = 2007, message = "懂片帝响应正文为空" })
    end
    local data = lime.json.decode(bodyText)
    if type(data) ~= "table" then
        error({ code = 2007, message = "懂片帝响应数据无效" })
    end
    return data
end

local function getJson(path)
    return signedRequest("GET", path, nil)
end

local function fromPage(page)
    return math.max(1, math.floor(tonumber(page) or 1))
end

local function stringList(value, limit)
    local out = {}
    if type(value) ~= "table" then return out end
    for _, item in ipairs(value) do
        local text = trim(tostring(item or ""))
        if text ~= "" then out[#out + 1] = text end
        if limit and #out >= limit then break end
    end
    return out
end

local function joinList(value, limit)
    return table.concat(stringList(value, limit), " / ")
end

local function resourceIdOf(url)
    local text = trim(tostring(url or ""))
    local id = text:match("/player/(av_[A-Za-z0-9_%-]+)") or text:match("/catalog/(av_[A-Za-z0-9_%-]+)")
    if id then return id end
    if text:match("^av_[A-Za-z0-9_%-]+$") then return text end
    return ""
end

local function resourceUrl(id)
    return BASE .. "/player/" .. id
end

local function coverSource(url)
    local target = trim(tostring(url or ""))
    if target == "" then return nil end
    return { url = target, headers = baseHeaders() }
end

local function parseUpdateTime(value)
    local raw = trim(tostring(value or ""))
    local date = raw:match("^(%d%d%d%d%-%d%d%-%d%d)")
    if not date then return nil end
    local timePart = raw:match("T(%d%d:%d%d:%d%d)") or "00:00:00"
    local timestamp = lime.time.parse("YYYY-MM-dd HH:mm:ss", date .. " " .. timePart)
    if timestamp then return timestamp end
    return lime.time.parse("YYYY-MM-dd", date)
end

local function cardRecord(card)
    if type(card) ~= "table" then return nil end
    local id = trim(tostring(card.id or ""))
    if id == "" then return nil end
    local chapterCount = nil
    if type(card.seasons) == "table" and type(card.seasons[1]) == "table" then
        chapterCount = tonumber(card.seasons[1].available_episode_count)
    end
    local remarks = trim(tostring(card.remarks or ""))
    local tags = stringList(card.genres)
    local meta = nil
    local year = tonumber(card.year)
    if year then meta = { { label = "年份", field = tostring(math.floor(year)) } } end
    return {
        id = id,
        name = trim(tostring(card.title or "")),
        url = resourceUrl(id),
        cover = coverSource(card.poster_url),
        chapterCount = chapterCount,
        latestChapter = remarks ~= "" and remarks or nil,
        tags = #tags > 0 and tags or nil,
        meta = meta,
    }
end

local function parseCards(data)
    local records, seen = {}, {}
    local cards = type(data) == "table" and data.cards or nil
    if type(cards) ~= "table" then return records end
    for _, card in ipairs(cards) do
        local record = cardRecord(card)
        if record and record.name ~= "" and not seen[record.id] then
            seen[record.id] = true
            records[#records + 1] = record
        end
    end
    return records
end

local function search(query)
    query = query or {}
    local keyword = trim(query.keyword or "")
    if keyword == "" then return { records = {} } end
    local page = fromPage(query.page)
    local path = "/v1/browse/catalog?page=" .. page .. "&limit=20&query_mode=fast_v3&search_fields=all&q=" .. urlEncode(keyword)
    return { records = parseCards(getJson(path)) }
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
    local page = fromPage(query.page)
    local filters = query.filters or {}
    local kind = queryValue(filters.kind, KINDS, "")
    local year = queryValue(filters.year, YEARS, "")
    local path = "/v1/browse/catalog?page=" .. page .. "&limit=20"
    if kind ~= "" then path = path .. "&kind=" .. kind end
    if year ~= "" then path = path .. "&year=" .. year end
    return { records = parseCards(getJson(path)) }
end

local function exploreSchema()
    return {
        paginationMode = "page",
        filters = {
            {
                field = "kind",
                label = "类型",
                type = "single",
                default = "",
                options = KINDS,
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

local function resourceInfo(url)
    local id = resourceIdOf(url)
    if id == "" then error({ code = 2007, message = "懂片帝资源地址无效" }) end
    local data = getJson("/v1/catalog/" .. id .. "/detail")
    local name = trim(tostring(data.title or ""))
    if name == "" then error({ code = 2007, message = "懂片帝详情为空" }) end

    local meta = {}
    local year = tonumber(data.year)
    if year then meta[#meta + 1] = { label = "年份", field = tostring(math.floor(year)) } end
    local kindLabel = KIND_LABELS[trim(tostring(data.content_kind or ""))]
    if kindLabel then meta[#meta + 1] = { label = "类型", field = kindLabel } end
    local area = trim(tostring(data.area or ""))
    if area ~= "" then meta[#meta + 1] = { label = "国家/地区", field = area } end
    local language = trim(tostring(data.language or ""))
    if language ~= "" then meta[#meta + 1] = { label = "语言", field = language } end
    local actors = joinList(data.actors, 8)
    if actors ~= "" then meta[#meta + 1] = { label = "主演", field = actors } end
    local directors = joinList(data.directors, 4)
    if directors ~= "" then meta[#meta + 1] = { label = "导演", field = directors } end

    local chapterCount = tonumber(data.episode_count) or tonumber(data.available_episode_count)
    if chapterCount == 0 then chapterCount = tonumber(data.current_episode_count) end
    local latestChapter = trim(tostring(data.remarks or ""))
    if latestChapter == "" then latestChapter = trim(tostring(data.episode_progress_text or "")) end
    local intro = trim(tostring(data.description or ""))

    local publicationStatus = nil
    if data.is_completed == true or trim(tostring(data.update_status or "")) == "completed" then
        publicationStatus = 4
    elseif trim(tostring(data.update_status or "")) == "ongoing" then
        publicationStatus = 2
    end

    local tags = stringList(data.genres)
    return {
        id = id,
        name = name,
        url = resourceUrl(id),
        cover = coverSource(data.poster_url),
        intro = intro ~= "" and intro or nil,
        latestChapter = latestChapter ~= "" and latestChapter or nil,
        latestUpdateTime = parseUpdateTime(data.updated_at),
        chapterCount = chapterCount and math.floor(chapterCount) or nil,
        publicationStatus = publicationStatus,
        tags = #tags > 0 and tags or nil,
        meta = #meta > 0 and meta or nil,
    }
end

local function episodeDesc(id, episode, routeId, index)
    local token = trim(tostring(episode.token or ""))
    local name = trim(tostring(episode.title or ""))
    if name == "" then name = "第" .. tostring(episode.number or (index + 1)) .. "集" end
    local chapterId = trim(tostring(episode.key or ""))
    if chapterId == "" then chapterId = "e" .. tostring(index + 1) end
    return {
        id = chapterId,
        name = name,
        url = BASE .. "/player/" .. id .. "/episode/" .. token .. "?line=" .. urlEncode(routeId),
        index = index,
    }
end

local function fetchEpisodes(id)
    local all, offset = {}, 0
    for _ = 1, 40 do
        local data = getJson("/v1/catalog/" .. id .. "/episodes?limit=48&offset=" .. offset .. "&fallback=default")
        local episodes = type(data.episodes) == "table" and data.episodes or {}
        for _, episode in ipairs(episodes) do
            if type(episode) == "table" and trim(tostring(episode.token or "")) ~= "" then
                all[#all + 1] = episode
            end
        end
        local pagination = type(data.episode_pagination) == "table" and data.episode_pagination or {}
        if not pagination.has_more or #episodes == 0 then break end
        offset = offset + (tonumber(pagination.returned_count) or #episodes)
    end
    return all
end

local function fetchLineOptions(token)
    local data = getJson("/v1/playback/resolve/" .. token .. "?view=compact")
    local options = type(data.line_options) == "table" and data.line_options or {}
    return options
end

local function chapterList(url, options)
    local id = resourceIdOf(url)
    if id == "" then error({ code = 2007, message = "懂片帝资源地址无效" }) end
    local episodes = fetchEpisodes(id)
    if #episodes == 0 then
        error({ code = 2007, message = "懂片帝暂无可播放剧集，可能是新导入资源" })
    end

    local lineOptions = fetchLineOptions(episodes[1].token)
    local routes, defaultRouteId, seen = {}, "", {}
    for _, option in ipairs(lineOptions) do
        if type(option) == "table" then
            local playFrom = trim(tostring(option.play_from or ""))
            if playFrom ~= "" and not seen[playFrom] then
                seen[playFrom] = true
                local label = trim(tostring(option.label or ""))
                routes[#routes + 1] = { id = playFrom, label = label ~= "" and label or playFrom }
                if option.selected == true and defaultRouteId == "" then defaultRouteId = playFrom end
            end
        end
    end
    if #routes == 0 then
        error({ code = 2007, message = "懂片帝暂无可播放线路，可能是新导入资源" })
    end
    if defaultRouteId == "" then defaultRouteId = routes[1].id end

    -- 宿主按资源记住当前线路并回传 routeId；线路已失效时明确报错，不静默回落到其他线路。
    local requested = trim(tostring(options and options.routeId or ""))
    if requested ~= "" and not seen[requested] then
        error({ code = 2007, message = "懂片帝当前线路不存在，请切换线路后刷新目录" })
    end
    local selectedRouteId = requested ~= "" and requested or defaultRouteId

    local chapters = {}
    for index, episode in ipairs(episodes) do
        chapters[#chapters + 1] = episodeDesc(id, episode, selectedRouteId, index - 1)
    end
    return {
        routes = routes,
        selectedRouteId = selectedRouteId,
        chapters = chapters,
    }
end

local function isImageUrl(url)
    local path = (tostring(url or ""):match("^[^?]+") or ""):lower()
    if path:find("byteimg%.com", 1, false) then return true end
    local ext = path:match("%.(%w+)$")
    if ext == "jpg" or ext == "jpeg" or ext == "png" or ext == "webp" or ext == "gif" or ext == "image" then
        return true
    end
    return false
end

local function detectFormat(line, url)
    local kind = trim(tostring(line.url_kind or "")):lower()
    local path = (tostring(url or ""):match("^[^?]+") or ""):lower()
    if kind == "hls" or path:match("%.m3u8$") then return "hls", "application/vnd.apple.mpegurl" end
    if kind == "dash" or path:match("%.mpd$") then return "dash", "application/dash+xml" end
    return "file", nil
end

local function chapterContent(request)
    if not request or not request.chapter then error("chapterContent: missing request.chapter") end
    local chapterUrl = trim(tostring(request.chapter.url or ""))
    local token = chapterUrl:match("/episode/(av_[^/?&]+)") or ""
    if token == "" then error({ code = 2007, message = "懂片帝章节地址无效" }) end
    local routeId = urlDecode(chapterUrl:match("[?&]line=([^&]+)") or "")

    local wanted, firstOption, selectedOption = nil, nil, nil
    for _, option in ipairs(fetchLineOptions(token)) do
        if type(option) == "table" then
            local playFrom = trim(tostring(option.play_from or ""))
            if not firstOption then firstOption = option end
            if option.selected == true and not selectedOption then selectedOption = option end
            if routeId ~= "" and playFrom == routeId then wanted = option; break end
        end
    end
    if not wanted and routeId == "" then wanted = selectedOption or firstOption end
    if not wanted then
        error({ code = 2007, message = "懂片帝当前线路不存在，请切换线路后刷新目录" })
    end

    local ticket = trim(tostring(wanted.url or "")):gsub("^resolve://", "")
    if ticket == "" then
        error({ code = 2007, message = "懂片帝未返回可播放地址，请切换线路后重试" })
    end
    local data = signedRequest("POST", "/v1/playback/resolve-line?view=compact", { ticket = ticket })
    local line = type(data.line) == "table" and data.line or {}
    local playUrl = trim(tostring(line.url or ""))
    if playUrl == "" or isImageUrl(playUrl) then
        error({ code = 2007, message = "懂片帝当前线路暂无可播放地址，请切换线路后重试" })
    end
    local format, mimeType = detectFormat(line, playUrl)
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
                        headers = baseHeaders(),
                    },
                },
            },
        },
    }
end

local function pickTestChapter(catalog)
    -- 首集 token 在部分作品上指向预告/片头，冒烟检测优先用第二集验证真实播放地址。
    return catalog.chapters[2] or catalog.chapters[1]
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
        for index = 1, math.min(#records, 2) do
            local current = chapterList(records[index].url)
            if current.chapters and #current.chapters > 0 then
                catalogUrl = records[index].url
                return current
            end
        end
        error("目录没有可检测的章节")
    end)
    run("chapterContent", function()
        local value = chapterContent({ resource = { url = catalogUrl }, chapter = pickTestChapter(catalog) })
        -- 站点每条线路是独立源，存在第二条线路时一并验证切换后可播放。
        if catalog.routes and #catalog.routes > 1 then
            local second = chapterList(catalogUrl, { routeId = catalog.routes[2].id })
            if not second.chapters or not second.chapters[1] then error("第二条线路没有可检测的章节") end
            chapterContent({ resource = { url = catalogUrl }, chapter = pickTestChapter(second) })
        end
        return value
    end)
    run("explore", function() local value = browse({ filters = { kind = "anime", year = "" }, page = 1 }).records; if #value == 0 then error("发现列表为空") end; return value end)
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
        name = "懂片帝",
        package = "com.lime.ai.dongpian",
        version = "0.1.0",
        author = "ai",
        description = "懂片帝（dongpian12.com）电影/电视剧/短剧/动漫/综艺视频源，走快速 JSON 接口",
        homepage = "https://dongpian12.com",
        logo = "https://dongpian12.com/assets/app-icon-512.png",
    },
    requires = { "crypto", "http", "json", "time" },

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
