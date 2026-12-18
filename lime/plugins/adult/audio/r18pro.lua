local BASE = "https://r18.pro"
local CATEGORY_ID = "3"
local CATEGORY_PATH = "/videos/category/" .. CATEGORY_ID
local UA = "Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
local HEADERS = {
    ["User-Agent"] = UA,
    ["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
    ["Accept-Language"] = "ja,zh-CN;q=0.9,zh;q=0.8,en;q=0.7",
    ["Referer"] = BASE .. "/",
}
local IMAGE_HEADERS = {
    ["User-Agent"] = UA,
    ["Referer"] = BASE .. "/",
}
local MEDIA_HEADERS = {
    ["User-Agent"] = UA,
    ["Referer"] = BASE .. "/",
}
local PROFILE = "r18pro-main"
local SCOPES = {
    { scheme = "https", host = "r18.pro", includeSubdomains = true },
}
local SUB_LABELS = {
    ["全て"] = "全部",
    ["字幕付き"] = "字幕",
    ["中文音声"] = "中文",
    ["日本語音声"] = "日語",
    ["英文音声"] = "英文",
    ["韓国語音声"] = "韓国語",
}
local FALLBACK_SUBCATEGORIES = {
    { field = "sub__1029", label = "字幕" },
    { field = "sub__1031", label = "中文" },
    { field = "sub__1033", label = "日語" },
}

-- 认证成功后的自动重放由宿主完成；测试期间不弹出人工认证窗口。
local allowLogin = true

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function htmlDecode(value)
    return tostring(value or "")
        :gsub("&#x([%da-fA-F]+);", function(hex) return utf8.char(tonumber(hex, 16)) end)
        :gsub("&#(%d+);", function(dec) return utf8.char(tonumber(dec, 10)) end)
        :gsub("&nbsp;", " ")
        :gsub("&amp;", "&")
        :gsub("&quot;", '"')
        :gsub("&#39;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
end

local function cleanText(value)
    local text = tostring(value or "")
        :gsub("\226\128\139", "")  -- U+200B
        :gsub("\226\129\163", "")  -- U+2063
        :gsub("\239\187\191", "")  -- U+FEFF
        :gsub("\194\160", " ")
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

local function canonicalWatchUrl(value)
    local id = tostring(value or ""):match("/watch/([%w]+)")
    if id and id ~= "" then return BASE .. "/watch/" .. id end
    return absoluteUrl(value)
end

local function urlEncode(value)
    return lime.crypto.urlEncode(tostring(value or "")) or ""
end

local function coverSource(url)
    local value = trim(url)
    if value == "" then return nil end
    return { url = absoluteUrl(value), headers = IMAGE_HEADERS }
end

local function selectText(parent, selector)
    local node = parent and parent:select(selector)
    if not node then return "" end
    return cleanText(node:text())
end

local function selectAttr(parent, selector, name)
    local node = parent and parent:select(selector)
    if not node then return "" end
    return cleanText(node:attr(name))
end

-- Cloudflare managed challenge 不能由普通 HTTP 客户端执行，交给宿主认证 WebView。
local function requiresBrowserAuth(response)
    local status = tonumber(response and response.status) or 0
    if status ~= 403 and status ~= 503 then return false end
    local body = tostring(response and response:text() or ""):lower()
    return body:find("cf%-challenge") ~= nil
        or body:find("cf%-chl%-") ~= nil
        or body:find("cloudflare", 1, true) ~= nil
        or body:find("just a moment", 1, true) ~= nil
end

local function challengeOptions(url)
    return {
        profile = PROFILE,
        url = url,
        reason = "challenge",
        scopes = SCOPES,
        completion = {
            mode = "any",
            cookieNames = { "cf_clearance" },
        },
        request = {
            method = "GET",
            url = url,
            headers = {
                ["Accept"] = HEADERS["Accept"],
                ["Accept-Language"] = HEADERS["Accept-Language"],
            },
        },
    }
end

local function ensureChallenge()
    lime.browser.open(challengeOptions(BASE .. "/"))
end

-- 认证窗口完成时宿主会中断调用并在完成后自动重放；静默复用已有验证时再请求一次。
local function withChallengeRetry(fetch)
    local response = fetch()
    if requiresBrowserAuth(response) then
        ensureChallenge()
        response = fetch()
    end
    return response
end

local function checkBody(response)
    local status = tonumber(response and response.status) or 0
    if requiresBrowserAuth(response) then
        error({ code = 2001, message = "r18.pro 站点验证未通过，请稍后重试" })
    end
    if status == 404 then
        error({ code = 2004, message = "r18.pro 页面不存在" })
    end
    if status < 200 or status >= 300 then
        error({ code = 2006, message = "r18.pro 请求失败：HTTP " .. tostring(status) })
    end
    local body = tostring(response and response:text() or "")
    if body == "" then
        error({ code = 2007, message = "r18.pro 响应正文为空" })
    end
    return body
end

local function httpGet(path)
    local target = absoluteUrl(path)
    local response = withChallengeRetry(function()
        return lime.http.get(target, HEADERS)
    end)
    return checkBody(response)
end

local function httpPostForm(path, body)
    local target = absoluteUrl(path)
    local headers = {}
    for key, value in pairs(HEADERS) do headers[key] = value end
    headers["Content-Type"] = "application/x-www-form-urlencoded"
    local response = withChallengeRetry(function()
        return lime.http.post(target, body, headers)
    end)
    return checkBody(response)
end

-- 登录由宿主受控浏览器完成：站点登录表单含本地验证码，插件不接触账号密码。
local function login()
    if not allowLogin then return end
    lime.browser.open({
        profile = PROFILE,
        url = BASE .. "/login",
        reason = "login",
        scopes = SCOPES,
        completion = {
            mode = "any",
            cookieNames = { "user_id" },
        },
    })
end

local function categoryPath(sub, page)
    local path = CATEGORY_PATH
    if sub ~= "" then path = path .. "/" .. sub end
    return path .. "?page_id=" .. tostring(page)
end

local function subcategoryOptions(doc)
    local options = { { field = "", label = "全部" } }
    local seen = { [""] = true }
    local select = doc and doc:select("select#sub_categories_") or nil
    if select then
        for _, option in ipairs(select:selectAll("option")) do
            local value = trim(option:attr("value"))
            if value ~= "" and not seen[value] then
                seen[value] = true
                local label = cleanText(option:text())
                options[#options + 1] = {
                    field = value,
                    label = SUB_LABELS[label] or (label ~= "" and label or value),
                }
            end
        end
    end
    if #options == 1 then
        for _, item in ipairs(FALLBACK_SUBCATEGORIES) do
            options[#options + 1] = { field = item.field, label = item.label }
        end
    end
    return options
end

-- 列表与搜索结果共用同一套卡片结构；系列卡片用 “N本の音声” 声明章节数。
local function parseList(html)
    local doc = lime.dom.parse(html)
    local records, seen = {}, {}
    for _, card in ipairs(doc:selectAll(".video-latest-list.video-wrapper")) do
        local link = card:select(".video-title a")
        local url = link and canonicalWatchUrl(link:attr("href")) or ""
        if url ~= "" and not seen[url] then
            seen[url] = true
            local titleEl = card:select("h4[title]")
            local name = titleEl and cleanText(titleEl:attr("title")) or ""
            if name == "" and link then name = cleanText(link:text()) end
            local imgEl = card:select("img")
            local cover = imgEl and (imgEl:attr("data-src") or imgEl:attr("src")) or ""
            local author = selectText(card, ".video-info a")
            local intro = selectText(card, ".video-info p")
            local duration = selectText(card, ".video-duration")
            -- 系列卡片按站点语言显示 “39本の音声 / 39个音频 / 39 audios”；单集是时长。
            local count = 1
            if duration ~= "" and not duration:match("^%d+:%d%d") then
                count = tonumber(duration:match("(%d+)")) or 1
            end
            if name == "" then name = intro end
            if name == "" then name = "未命名" end
            records[#records + 1] = {
                id = url,
                url = url,
                name = name,
                author = author,
                cover = coverSource(cover),
                intro = intro ~= "" and intro or nil,
                audioKind = "series",
                chapterCount = count,
            }
        end
    end
    return records
end

local function parseEpisodeList(doc)
    local panel = doc:select("section.pt-series-panel")
    if not panel then return nil, {} end
    local seriesTitle = selectText(panel, ".pt-series-panel-title")
    local episodes, seen = {}, {}
    for _, item in ipairs(panel:selectAll("a.pt-series-episode")) do
        local href = absoluteUrl(item:attr("href"))
        if href ~= "" and not seen[href] then
            seen[href] = true
            episodes[#episodes + 1] = {
                url = href,
                cover = coverSource(selectAttr(item, "img", "data-src")) or coverSource(selectAttr(item, "img", "src")),
                no = selectText(item, ".pt-series-episode-no"),
                name = selectText(item, ".pt-series-episode-title"),
            }
        end
    end
    return seriesTitle ~= "" and seriesTitle or nil, episodes
end

local function parsePublishTime(doc)
    local node = doc:select(".video-views")
    local text = node and cleanText(node:text()) or ""
    local year, month, day = text:match("(%d%d)/(%d%d)/(%d%d)")
    if not year then return nil end
    local timestamp = lime.time.parse_offset("YYYY/MM/dd", "20" .. year .. "/" .. month .. "/" .. day, 9 * 3600)
    return timestamp
end

local function parseTags(doc)
    local tags, seen = {}, {}
    for _, link in ipairs(doc:selectAll(".pt-video-tags a")) do
        local label = cleanText(link:text())
        if label ~= "" and not seen[label] then
            seen[label] = true
            tags[#tags + 1] = label
        end
    end
    return tags
end

local function parseMedia(doc)
    local video = doc:select("video")
    local sourceEl = video and video:select("source") or nil
    local source = sourceEl and sourceEl:attr("src") or (video and video:attr("src")) or ""
    source = trim(source)
    local locked = video and video:attr("data-site-currency-locked") == "1" or false
    if source:find("locked%-video%.mp4") then
        locked = true
        source = ""
    end
    return absoluteUrl(source), locked
end

-- 登录后站点返回 /index.php/m3u8/<base64 payload>.<签名>，payload 内 e 为过期秒。
-- 单独的签名 URL 不携带 Cookie；把过期时间交给宿主判断什么时候重新解析。
local function sourceExpiry(url)
    local payload = tostring(url):match("/index%.php/m3u8/([%w_%-]+)%.")
    if not payload then return nil end
    local decoded = lime.crypto.base64Decode(payload)
    if not decoded then return nil end
    local expires = tonumber(decoded:match('"e"%s*:%s*(%d+)'))
    if expires and expires > 0 then return expires end
    return nil
end

local function resourceInfo(url)
    local target = canonicalWatchUrl(url)
    if target == "" then error({ code = 2001, message = "无效的资源地址" }) end
    local html = httpGet(target)
    local doc = lime.dom.parse(html)

    local pageTitle = selectText(doc, "h1[itemprop='title']")
    if pageTitle == "" then pageTitle = selectAttr(doc, "meta[name='title']", "content") end
    local seriesTitle, episodes = parseEpisodeList(doc)
    local name = seriesTitle or pageTitle
    if name == "" then error({ code = 2007, message = "r18.pro 未返回资源标题" }) end

    local cover = selectAttr(doc, "meta[property='og:image']", "content")
    local author = selectText(doc, ".publisher-name a")
    local intro = selectText(doc, ".watch-video-description p[itemprop='description']")
    if intro == "" then intro = selectText(doc, ".watch-video-description p") end

    local latestChapter, latestChapterUrl
    if #episodes > 0 then
        local last = episodes[#episodes]
        latestChapter = last.name
        latestChapterUrl = last.url
    end

    return {
        id = target,
        url = target,
        name = name,
        author = author,
        cover = coverSource(cover),
        intro = intro ~= "" and intro or nil,
        latestChapter = latestChapter,
        latestChapterUrl = latestChapterUrl,
        audioKind = "series",
        chapterCount = #episodes > 0 and #episodes or 1,
        latestUpdateTime = parsePublishTime(doc),
        tags = parseTags(doc),
    }
end

local function chapterList(url)
    local target = canonicalWatchUrl(url)
    local html = httpGet(target)
    local doc = lime.dom.parse(html)
    local seriesTitle, episodes = parseEpisodeList(doc)

    if #episodes == 0 then
        local name = selectText(doc, "h1[itemprop='title']")
        if name == "" then name = seriesTitle or "播放" end
        return {
            chapters = {
                { id = "main", name = name, url = target, index = 0 },
            },
        }
    end

    local chapters = {}
    for index, episode in ipairs(episodes) do
        local number = tonumber(episode.no) or index
        chapters[#chapters + 1] = {
            id = "ep" .. tostring(number),
            name = episode.name ~= "" and episode.name or ("第 " .. tostring(number) .. " 話"),
            url = episode.url,
            cover = episode.cover,
            index = index - 1,
        }
    end
    return { chapters = chapters }
end

local function chapterContent(request)
    if not request or not request.chapter then
        error({ code = 2001, message = "chapterContent 缺少章节参数" })
    end
    local chapterUrl = absoluteUrl(request.chapter.url)
    if chapterUrl == "" then error({ code = 2001, message = "章节播放地址为空" }) end

    local html = httpGet(chapterUrl)
    local source, locked = parseMedia(lime.dom.parse(html))
    if locked and allowLogin then
        login()
        html = httpGet(chapterUrl)
        source, locked = parseMedia(lime.dom.parse(html))
    end
    if locked or source == "" then
        error({ code = 2001, message = "r18.pro 该内容需要登录或站点解锁；若登录状态已失效，请在插件设置中退出后重新登录" })
    end

    local doc = lime.dom.parse(html)
    local title = request.chapter.name
    if title == nil or title == "" then
        title = selectText(doc, "h1[itemprop='title']")
    end
    local artist = selectText(doc, ".publisher-name a")

    return {
        blocks = {
            {
                id = "audio-main",
                type = "audio",
                title = title,
                artist = artist ~= "" and artist or nil,
                sources = {
                    {
                        id = "r18pro-hls",
                        format = "hls",
                        mimeType = "application/vnd.apple.mpegurl",
                        url = source,
                        expiresAt = sourceExpiry(source),
                        headers = MEDIA_HEADERS,
                    },
                },
            },
        },
    }
end

local function search(query)
    query = query or {}
    local keyword = trim(tostring(query.keyword or ""))
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    if keyword == "" then return { records = {} } end
    local url = BASE .. "/search?keyword=" .. urlEncode(keyword) .. "&page_id=" .. tostring(page)
    local body = httpPostForm(url, "category%5B%5D=" .. CATEGORY_ID .. "&date=")
    return { records = parseList(body) }
end

local function exploreSchema()
    local options
    local ok, html = pcall(httpGet, categoryPath("", 1))
    if ok then
        options = subcategoryOptions(lime.dom.parse(html))
    else
        options = subcategoryOptions(nil)
    end
    return {
        paginationMode = "page",
        filters = {
            {
                field = "sub",
                label = "子分类",
                type = "single",
                default = "",
                options = options,
            },
        },
    }
end

local function browse(query)
    query = query or {}
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    local filters = query.filters or {}
    local sub = trim(tostring(filters.sub or ""))
    if sub ~= "" and not sub:match("^sub__%d+$") then sub = "" end
    local html = httpGet(categoryPath(sub, page))
    return { records = parseList(html) }
end

local function test()
    allowLogin = false
    local results = {}
    local function add(entry, status, message)
        results[#results + 1] = { entry = entry, status = status, message = message }
    end
    local function messageOf(value)
        if type(value) == "table" and value.message and value.message ~= "" then return value.message end
        return tostring(value)
    end

    local searchPage
    local ok, value = pcall(search, { keyword = "asmr", page = 1 })
    if ok and value and #value.records > 0 then
        add("search", "passed", "可用")
        searchPage = value
    else
        add("search", "failed", ok and "搜索无结果" or messageOf(value))
    end

    local records = searchPage and searchPage.records or {}
    local info
    if records[1] then
        ok, value = pcall(resourceInfo, records[1].url)
        if ok then
            add("resourceInfo", "passed", "可用")
            info = value
        else
            add("resourceInfo", "failed", messageOf(value))
        end
    else
        add("resourceInfo", "failed", "缺少可检测资源")
    end

    local catalog
    local catalogUrl = info and info.url or (records[1] and records[1].url)
    if catalogUrl then
        ok, value = pcall(chapterList, catalogUrl)
        if ok and #value.chapters > 0 then
            add("chapterList", "passed", "可用")
            catalog = value
        else
            add("chapterList", "failed", ok and "目录为空" or messageOf(value))
        end
    else
        add("chapterList", "failed", "缺少可检测资源")
    end

    local contentOk, contentError = false, "没有可播放章节"
    if catalog and info then
        local chapter = catalog.chapters[1]
        local cok, cvalue = pcall(chapterContent, {
            resource = { id = info.id, url = info.url },
            chapter = chapter,
        })
        if cok then
            contentOk = true
        else
            contentError = messageOf(cvalue)
        end
    end
    if not contentOk then
        for index = 2, math.min(#records, 6) do
            local record = records[index]
            local lok, list = pcall(chapterList, record.url)
            if lok and #list.chapters > 0 then
                local cok, cvalue = pcall(chapterContent, {
                    resource = { id = record.id, url = record.url },
                    chapter = list.chapters[1],
                })
                if cok then
                    contentOk = true
                    break
                end
                contentError = messageOf(cvalue)
            end
        end
    end
    if contentOk then
        add("chapterContent", "passed", "可用")
    else
        local blocked = tostring(contentError):find("登录") ~= nil
        add("chapterContent", blocked and "blocked" or "failed", blocked and "需要登录后播放" or contentError)
    end

    ok, value = pcall(browse, { filters = {}, page = 1 })
    if ok and value and #value.records > 0 then
        add("explore", "passed", "可用")
    else
        add("explore", "failed", ok and "发现列表为空" or messageOf(value))
    end

    allowLogin = true
    return results
end

local function describeResource(request)
    local resource = request and request.resource or {}
    if not resource.id or not resource.url then
        error({ code = 2001, message = "resourceInfo 缺少资源参数" })
    end
    local record = resourceInfo(resource.url)
    record.id = resource.id
    record.url = canonicalWatchUrl(resource.url)
    return record
end

local function listResourceChapters(request)
    local resource = request and request.resource or {}
    if not resource.url then
        error({ code = 2001, message = "chapterList 缺少资源参数" })
    end
    return chapterList(resource.url)
end

local function settings()
    return {
        {
            key = "login",
            label = "登录 r18.pro",
            type = "click",
            icon = "LogIn",
            description = "锁定内容需要站点账号；登录在受控浏览器中完成，插件不接触密码。",
            actions = {
                { field = "loginBtn", label = "登录", action = "loginBtn" },
            },
        },
        {
            key = "logout",
            label = "退出登录",
            type = "click",
            icon = "LogOut",
            actions = {
                { field = "logoutBtn", label = "退出登录", action = "logoutBtn" },
            },
        },
    }
end

local function runSetting(request)
    local action = request and request.action or ""
    if action == "loginBtn" then
        login()
        return { ok = true, message = "已登录 r18.pro" }
    elseif action == "logoutBtn" then
        lime.browser.logout(PROFILE)
        return { ok = true, message = "已退出 r18.pro" }
    end
    error({ code = 2001, message = "不支持该设置操作" })
end

return {
    kind = "Audio",
    apiVersion = 1,
    manifest = {
        name = "r18.pro 音频",
        package = "com.lime.ai.r18pro.audio",
        version = "0.1.1",
        author = "ai",
        description = "ASMR 音频 | r18.pro（登录后解锁全部内容）",
        homepage = BASE,
        logo = BASE .. "/themes/youplay/img/icon.png",
    },
    requires = { "browser", "crypto", "dom", "http", "time" },

    capabilities = {
        search = search,
        resourceInfo = describeResource,
        chapterList = listResourceChapters,
        chapterContent = chapterContent,
        explore = browse,
        exploreSchema = exploreSchema,
    },
    test = test,
    actions = {
        list = settings,
        run = runSetting,
    },
}
