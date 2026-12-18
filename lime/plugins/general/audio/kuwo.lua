-- 元力KW：由 MusicFree 元力KW 插件 (qwerwhr/musicfree-plugins) 转换。
-- 单曲映射为单个音频资源（章节为其自身），专辑/歌单/排行榜映射为资源、曲目映射为章节；
-- 播放地址沿用原插件的 kw.php 解析（exhigh/lossless 两档清晰度），歌词由 lrclist 转为字幕轨道。
-- 转换时不移植 MusicFree 专属能力（歌手搜索/歌手作品页）；专辑仍可通过专辑详情地址导入。

local PAGE_SIZE = 30
local SEARCH_URL = "http://search.kuwo.cn/r.s"
local UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
local MOBILE_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 13_2_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/13.0.3 Mobile/15E148 Safari/604.1"
local HEADERS = {
    ["User-Agent"] = UA,
    ["Accept"] = "*/*",
    ["Accept-Language"] = "zh-CN,zh;q=0.9,en;q=0.8",
}
local MOBILE_HEADERS = {
    ["User-Agent"] = MOBILE_UA,
    ["Accept"] = "*/*",
    ["Accept-Language"] = "zh-CN,zh;q=0.9,en;q=0.8",
}

-- 与原插件 qualityLevels 一致：low/standard 取 exhigh，high/super 取 lossless。
local QUALITY = { low = "exhigh", standard = "exhigh", high = "lossless", super = "lossless" }

local function trim(value) return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "") end

-- 等价原插件 he.decode（HTML 实体解码）。
local function htmlDecode(value)
    local text = tostring(value or "")
        :gsub("&#x([%da-fA-F]+);", function(hex)
            local code = tonumber(hex, 16)
            if code and code > 0 and code < 0x110000 then
                local ok, char = pcall(utf8.char, code)
                if ok then return char end
            end
            return ""
        end)
        :gsub("&#(%d+);", function(dec)
            local code = tonumber(dec, 10)
            if code and code > 0 and code < 0x110000 then
                local ok, char = pcall(utf8.char, code)
                if ok then return char end
            end
            return ""
        end)
        :gsub("&quot;", '"')
        :gsub("&apos;", "'")
        :gsub("&#39;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
        :gsub("&nbsp;", " ")
        :gsub("&amp;", "&")
    return text
end

local function decode(value) return htmlDecode(value or "") end

local function urlEncode(value)
    local encoded = lime.crypto.urlEncode(tostring(value or ""))
    return encoded or ""
end

local function buildQuery(params)
    local parts = {}
    for _, pair in ipairs(params) do
        parts[#parts + 1] = urlEncode(pair[1]) .. "=" .. urlEncode(tostring(pair[2]))
    end
    return table.concat(parts, "&")
end

local function copyHeaders(headers)
    local result = {}
    for key, value in pairs(headers or {}) do result[key] = value end
    return result
end

local function getJson(url, headers)
    local response = lime.http.get(url, headers or HEADERS)
    local status = tonumber(response and response.status) or 0
    if status < 200 or status >= 300 then
        error({ code = 2006, message = "酷我请求失败：HTTP " .. tostring(status) })
    end
    local data = lime.json.decode(response:text())
    if type(data) ~= "table" then error({ code = 2007, message = "酷我响应格式无效" }) end
    return data
end

-- 原插件 artworkShort2Long：短路径自首个 "/" 起拼接为 1080 封面地址，无 "/" 时无封面。
local function artworkShort2Long(short)
    if short == nil then return nil end
    local value = tostring(short)
    local index = value:find("/", 1, true)
    if index then return "https://img4.kuwo.cn/star/albumcover/1080" .. value:sub(index) end
    return nil
end

local function coverSource(url)
    local value = trim(url)
    if value == "" then return nil end
    return {
        url = (value:gsub("^http://([%w%-]+%.kuwo%.cn/)", "https://%1")),
        headers = { ["User-Agent"] = UA },
    }
end

local function validTotal(value)
    local total = tonumber(value)
    if not total or total < 0 or total ~= math.floor(total) then return nil end
    return total
end

-- 单曲名缓存：详情接口偶发失败时，章节名仍可取到搜索/详情时已知的歌名，
-- 不退化为「歌曲 <ID>」兜底名。
local function cacheSongName(musicId, name)
    if trim(name) ~= "" then lime.storage.set("songname:" .. tostring(musicId), name) end
end

local function cachedSongName(musicId)
    return trim(lime.storage.get("songname:" .. tostring(musicId)))
end

-- 资源使用酷我详情地址作为稳定标识（id 与 url 一致）：
-- 单曲 /song/<音乐ID>、专辑 /album_detail/<专辑ID>、歌单 /playlist_detail/<歌单ID>。
local function rankUrl(id) return "https://www.kuwo.cn/rankList?bangId=" .. id end
local function songUrl(musicId) return "https://www.kuwo.cn/song/" .. tostring(musicId) end
local function albumUrl(albumId) return "https://www.kuwo.cn/album_detail/" .. tostring(albumId) end
local function playlistUrl(playlistId) return "https://www.kuwo.cn/playlist_detail/" .. tostring(playlistId) end

-- 解析资源地址为 kind 与数值标识；章节地址恒为单曲地址。
local function parseResourceUrl(url)
    local text = tostring(url or "")
    local rankId = text:match("/rankList%?bangId=(%d+)$")
    if rankId then return "rank", rankId end
    local playlistId = text:match("playlist_detail/(%d+)") or text:match("h5app/playlist/(%d+)")
    if playlistId then return "playlist", playlistId end
    local albumId = text:match("album_detail/(%d+)")
    if albumId then return "album", albumId end
    local musicId = text:match("/song/(%d+)")
    if musicId then return "song", musicId end
    return nil, nil
end

local function parseMusicId(url)
    local text = tostring(url or "")
    local musicId = text:match("/song/(%d+)")
    if musicId then return musicId end
    if text:match("^%d+$") then return text end
    return nil
end

-- 统一各接口的曲目条目（搜索 abslist 大写字段 / musiclist 小写字段）为内部曲目结构，
-- 字段选取与原插件 formatMusicItem 及各 musiclist 映射一致。
local function musicItemOf(item)
    if type(item) ~= "table" then return nil end
    local musicId = item.MUSICRID or item.musicrid or item.id
    if type(musicId) == "string" then
        local stripped = musicId:gsub("^MUSIC_", "")
        musicId = stripped
    end
    musicId = trim(musicId)
    if musicId == "" then return nil end
    return {
        id = musicId,
        title = decode(item.NAME or item.name),
        artist = decode(item.ARTIST or item.artist),
        album = decode(item.ALBUM or item.album),
        albumId = trim(item.ALBUMID or item.albumid),
        artistId = trim(item.ARTISTID or item.artistid),
        artwork = artworkShort2Long(item.web_albumpic_short) or item.albumpic or item.pic,
    }
end

local function songResourceOf(music, cacheName)
    if not music or music.id == "" then return nil end
    local url = songUrl(music.id)
    local name = music.title
    if name == "" then name = music.artist end
    if name == "" then name = tostring(music.id) end
    if cacheName and music.title ~= "" then cacheSongName(music.id, music.title) end
    return {
        id = url,
        url = url,
        name = name,
        author = music.artist ~= "" and music.artist or nil,
        cover = coverSource(music.artwork),
        intro = music.album ~= "" and music.album or nil,
        audioKind = "track",
        chapterCount = 1,
        latestChapter = name,
        latestChapterUrl = url,
    }
end

local function chapterOf(music, index, occurrence)
    local track = songResourceOf(music)
    return {
        id = tostring(music.id) .. "@" .. tostring(occurrence),
        name = track.name,
        url = track.url,
        index = index,
        cover = track.cover,
        track = track,
    }
end

-- 原插件 searchMusic。
local function searchMusic(keyword, page)
    local params = {
        { "client", "kt" },
        { "all", keyword },
        { "pn", page - 1 },
        { "rn", PAGE_SIZE },
        { "uid", "2579233520" },
        { "ver", "kwplayer_ar_8.5.4.2" },
        { "vipver", "1" },
        { "ft", "music" },
        { "cluster", "0" },
        { "strategy", "2000" },
        { "encoding", "utf8" },
        { "rformat", "json" },
        { "vermerge", "1" },
        { "mobi", "1" },
    }
    local data = getJson(SEARCH_URL .. "?" .. buildQuery(params))
    local list = type(data.abslist) == "table" and data.abslist or {}
    local records = {}
    for _, item in ipairs(list) do
        local record = songResourceOf(musicItemOf(item), true)
        if record then records[#records + 1] = record end
    end
    return records, validTotal(data.TOTAL)
end

-- 原插件 getMusicSheetResponseById（歌单分页响应，默认每页 50）。
local function getMusicSheetResponseById(playlistId, page, rn)
    rn = rn or 50
    local params = {
        { "op", "getlistinfo" },
        { "pid", playlistId },
        { "pn", page - 1 },
        { "rn", rn },
        { "encode", "utf8" },
        { "keyset", "pl2012" },
        { "vipver", "MUSIC_9.1.1.2_BCS2" },
        { "newver", "1" },
    }
    return getJson("http://nplserver.kuwo.cn/pl.svc?" .. buildQuery(params))
end

-- 原插件 importMusicSheet 的全量分页逻辑（每页 80、按 total 推算页数），
-- 歌单章节列表沿用同一取数方式。
local function playlistTracks(playlistId)
    local tracks = {}
    local page = 1
    local totalPages = 1
    repeat
        local response = getMusicSheetResponseById(playlistId, page, 80)
        if page == 1 then
            totalPages = math.ceil((validTotal(response.total) or 0) / 80)
        end
        local list = response.musiclist or response.musicList
        if type(list) ~= "table" or #list == 0 then break end
        for _, item in ipairs(list) do tracks[#tracks + 1] = item end
        page = page + 1
    until page > totalPages
    return tracks
end

-- 原插件 getAlbumInfo 的取数（专辑第一页 100 首全量）。
local function getAlbumInfoData(albumId)
    local params = {
        { "pn", "0" },
        { "rn", "100" },
        { "albumid", albumId },
        { "stype", "albuminfo" },
        { "sortby", "0" },
        { "alflac", "1" },
        { "show_copyright_off", "1" },
        { "pcmp4", "1" },
        { "encoding", "utf8" },
        { "plat", "pc" },
        { "thost", "search.kuwo.cn" },
        { "vipver", "MUSIC_9.1.1.2_BCS2" },
        { "devid", "38668888" },
        { "newver", "1" },
        { "pcjson", "1" },
    }
    return getJson(SEARCH_URL .. "?" .. buildQuery(params))
end

-- 原插件 getLyric / getMusicInfo 共用的单曲详情与歌词接口。
local function songDetail(musicId)
    local params = {
        { "musicId", musicId },
        { "httpStatus", "1" },
    }
    local url = "https://m.kuwo.cn/newh5/singles/songinfoandlrc?" .. buildQuery(params)
    local ok, data = pcall(getJson, url, MOBILE_HEADERS)
    if ok and type(data) == "table" and type(data.data) == "table" then return data.data end
    return nil
end

-- 原插件 getMusicInfo 的封面尺寸修正：starheads 换 800、albumcover 换 800。
local function fixSongArtwork(pic)
    local value = trim(pic)
    if value == "" then return nil end
    if value:find("starheads/", 1, true) then
        return (value:gsub("starheads/%d+", "starheads/800", 1))
    end
    if value:find("albumcover/", 1, true) then
        return (value:gsub("albumcover/%d+", "albumcover/800", 1))
    end
    return value
end

-- 歌单条目映射与原插件 getRecommendSheetsByTag 的 data 映射一致。
local function playlistResourceOf(item)
    if type(item) ~= "table" then return nil end
    local id = trim(item.id)
    if not id:match("^%d+$") then return nil end
    local kind = trim(item.type)
    local isAlbum = kind == "album" or (kind == "" and trim(item.digest) == "13")
    if not isAlbum and kind ~= "" and kind ~= "songlist" then return nil end
    local url = isAlbum and albumUrl(id) or playlistUrl(id)
    local name = decode(item.name)
    if name == "" then return nil end
    return {
        id = url,
        url = url,
        name = name,
        author = trim(item.uname) ~= "" and trim(item.uname) or nil,
        cover = coverSource(item.img),
        intro = nil,
        audioKind = "collection",
        chapterCount = validTotal(item.total),
    }
end

-- 原插件 getRecommendSheetsByTag。
local function getRecommendSheetsByTag(tag, page)
    local rn = 20
    local result
    if tag and trim(tag.id) ~= "" then
        if trim(tag.digest) == "10000" then
            local url = "http://wapi.kuwo.cn/api/pc/classify/playlist/getTagPlayList?loginUid=0&loginSid=0&appUid=76039576&pn="
                .. tostring(page - 1) .. "&id=" .. urlEncode(tostring(tag.id)) .. "&rn=" .. tostring(rn)
            local body = getJson(url)
            result = type(body.data) == "table" and body.data or {}
        else
            if page > 1 then return {} end
            local url = "http://mobileinterfaces.kuwo.cn/er.s?type=get_pc_qz_data&f=web&id="
                .. urlEncode(tostring(tag.id)) .. "&prod=pc"
            local body = getJson(url)
            local merged = {}
            if type(body) == "table" then
                for _, group in ipairs(body) do
                    if type(group) == "table" and type(group.list) == "table" then
                        for _, item in ipairs(group.list) do merged[#merged + 1] = item end
                    end
                end
            end
            result = { total = 0, data = merged }
        end
    else
        local url = "https://wapi.kuwo.cn/api/pc/classify/playlist/getRcmPlayList?loginUid=0&loginSid=0&appUid=76039576&&pn="
            .. tostring(page - 1) .. "&rn=" .. tostring(rn) .. "&order=hot"
        local body = getJson(url)
        result = type(body.data) == "table" and body.data or {}
    end
    -- 专区的多个栏目可能重复推荐同一资源；按规范地址保留第一次出现的位置。
    local records, seen = {}, {}
    local list = type(result.data) == "table" and result.data or {}
    for _, item in ipairs(list) do
        local record = playlistResourceOf(item)
        if record and not seen[record.id] then
            seen[record.id] = true
            records[#records + 1] = record
        end
    end
    return records
end

-- 原插件 getRecommendSheetTags（含置顶四项）。
local function getRecommendSheetTags()
    local url = "http://wapi.kuwo.cn/api/pc/classify/playlist/getTagList?cmd=rcm_keyword_playlist&user=0&prod=kwplayer_pc_9.0.5.0&vipver=9.0.5.0&source=kwplayer_pc_9.0.5.0&loginUid=0&loginSid=0&appUid=76039576"
    local body = getJson(url)
    local groups = type(body.data) == "table" and body.data or {}
    local data = {}
    for _, group in ipairs(groups) do
        if type(group) == "table" and type(group.data) == "table" and #group.data > 0 then
            data[#data + 1] = group
        end
    end
    local pinned = {
        { id = "1848", title = "翻唱", digest = "10000" },
        { id = "621", title = "网络", digest = "10000" },
        { id = "35", title = "欧美", digest = "10000" },
        { id = "146", title = "伤感", digest = "10000" },
    }
    return data, pinned
end

-- 原插件 getTopLists（榜单分组；接口现行响应为根节点 child、旧版为 data.child，两者兼容）。
local function getTopLists()
    local body = getJson("http://wapi.kuwo.cn/api/pc/bang/list")
    local root = type(body.data) == "table" and type(body.data.child) == "table" and body.data or body
    local groups = type(root.child) == "table" and root.child or {}
    local result = {}
    for _, group in ipairs(groups) do
        if type(group) == "table" then
            local items, seen = {}, {}
            local children = type(group.child) == "table" and group.child or {}
            for _, item in ipairs(children) do
                local id = type(item) == "table" and trim(item.sourceid) or ""
                if id:match("^%d+$") and not seen[id] then
                    seen[id] = true
                    local url = rankUrl(id)
                    local name = decode(item.name)
                    items[#items + 1] = {
                        id = url, url = url, audioKind = "collection",
                        name = name ~= "" and name or ("榜单 " .. id),
                        cover = coverSource(item.pic5) or coverSource(item.pic2) or coverSource(item.pic),
                        intro = decode(item.intro),
                    }
                end
            end
            if #items > 0 then
                local key, label = trim(group.id), trim(decode(group.disname))
                if key == "" then key = label end
                if key == "" then key = "group" .. tostring(#result + 1) end
                result[#result + 1] = { field = key, label = label ~= "" and label or key, records = items }
            end
        end
    end
    return result
end

-- 原插件 getTopListDetail（榜单前 80 首）。
local function getTopListDetail(topId)
    local params = {
        { "from", "pc" },
        { "fmt", "json" },
        { "pn", "0" },
        { "rn", "80" },
        { "type", "bang" },
        { "data", "content" },
        { "id", topId },
        { "show_copyright_off", "0" },
        { "pcmp4", "1" },
        { "isbang", "1" },
        { "userid", "0" },
        { "httpStatus", "1" },
    }
    local data = getJson("http://kbangserver.kuwo.cn/ksong.s?" .. buildQuery(params))
    local list = type(data.musiclist) == "table" and data.musiclist or {}
    return list
end

-- 原插件 getMediaSource（kw.php 解析，level 按 qualityLevels）。
local function getMediaUrl(musicId, level)
    local url = "https://music.haitangw.cc/music/kw.php?id=" .. urlEncode(tostring(musicId)) .. "&level=" .. urlEncode(level)
    local data = getJson(url)
    local body = type(data.data) == "table" and data.data or {}
    local mediaUrl = trim(body.url)
    if mediaUrl == "" then error({ code = 2007, message = "酷我解析地址失败" }) end
    return mediaUrl
end

local function mimeTypeOf(url)
    local path = tostring(url):lower():match("^[^?#]+") or ""
    if path:sub(-4) == ".mp3" then return "audio/mpeg" end
    if path:sub(-5) == ".flac" then return "audio/flac" end
    if path:sub(-4) == ".m4a" then return "audio/mp4" end
    if path:sub(-4) == ".ogg" then return "audio/ogg" end
    return nil
end

-- 由原插件 getLyric 的 lrclist（time 为秒、lineLyric 为行文本）转为字幕轨道 cues。
local function lyricCues(body)
    local list = body and body.lrclist
    if type(list) ~= "table" then return {} end
    local parsed = {}
    for _, line in ipairs(list) do
        if type(line) == "table" then
            local seconds = tonumber(line.time)
            local text = trim(line.lineLyric)
            if seconds and seconds >= 0 and text ~= "" then
                parsed[#parsed + 1] = { ms = math.floor(seconds * 1000), text = text }
            end
        end
    end
    table.sort(parsed, function(a, b) return a.ms < b.ms end)
    local cues = {}
    for index, item in ipairs(parsed) do
        local endMs = (parsed[index + 1] and parsed[index + 1].ms) or (item.ms + 4000)
        if endMs <= item.ms then endMs = item.ms + 4000 end
        cues[#cues + 1] = { id = "cue-" .. tostring(index), startMs = item.ms, endMs = endMs, text = item.text }
    end
    return cues
end

-- 单曲详情兜底名称：歌词首行为「歌名 - 歌手」时取歌名部分。
local function titleFromLyric(body)
    local list = body and body.lrclist
    if type(list) == "table" and type(list[1]) == "table" then
        local line = trim(list[1].lineLyric)
        local title = line:match("^(.+)%s*%-%s*")
        if title and trim(title) ~= "" then return trim(title) end
    end
    return nil
end

local function songInfoOf(musicId, fallbackName)
    local body = songDetail(musicId)
    local info = body and body.songinfo
    if type(info) ~= "table" then info = {} end
    local name = decode(info.name or info.songName or info.SONGNAME or info.songname)
    if name == "" then name = titleFromLyric(body) or "" end
    if name ~= "" then cacheSongName(musicId, name) end
    if name == "" then name = cachedSongName(musicId) end
    if name == "" then name = trim(fallbackName) end
    if name ~= "" then cacheSongName(musicId, name) end
    if name == "" then name = "歌曲 " .. tostring(musicId) end
    return {
        body = body,
        name = name,
        artist = decode(info.artist),
        album = decode(info.album),
        artwork = fixSongArtwork(info.pic),
    }
end

local function search(query)
    query = query or {}
    local keyword = trim(tostring(query.keyword or ""))
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    if keyword == "" then return { records = {}, total = 0 } end
    local records, total = searchMusic(keyword, page)
    return { records = records, total = total }
end

local function resourceInfoForSong(musicId)
    local info = songInfoOf(musicId)
    local url = songUrl(musicId)
    return {
        id = url,
        url = url,
        name = info.name,
        author = info.artist ~= "" and info.artist or nil,
        cover = coverSource(info.artwork),
        intro = info.album ~= "" and info.album or nil,
        audioKind = "track",
        chapterCount = 1,
        latestChapter = info.name,
        latestChapterUrl = url,
    }
end

local function resourceInfoForAlbum(albumId)
    local data = getAlbumInfoData(albumId)
    local name = decode(data.name)
    if name == "" then error({ code = 2007, message = "酷我专辑缺少标题" }) end
    local info = decode(data.info)
    local list = type(data.musiclist) == "table" and data.musiclist or {}
    local latestChapter, latestChapterUrl
    local last = list[#list]
    if type(last) == "table" then
        local lastMusic = musicItemOf(last)
        if lastMusic then
            latestChapter = lastMusic.title ~= "" and lastMusic.title or nil
            latestChapterUrl = songUrl(lastMusic.id)
        end
    end
    local published
    local pubValue = trim(data.pub)
    if pubValue ~= "" then
        local ts = lime.time.parse_offset("YYYY-MM-DD", pubValue, 8 * 3600)
        if type(ts) == "number" then published = ts end
    end
    local artwork = trim(data.img) ~= "" and data.img or artworkShort2Long(data.pic)
    return {
        id = albumUrl(albumId),
        url = albumUrl(albumId),
        name = name,
        author = decode(data.artist) ~= "" and decode(data.artist) or nil,
        cover = coverSource(artwork),
        intro = info ~= "" and info or nil,
        audioKind = "collection",
        chapterCount = #list > 0 and #list or validTotal(data.songnum),
        latestChapter = latestChapter,
        latestChapterUrl = latestChapterUrl,
        latestUpdateTime = published,
    }
end

local function resourceInfoForPlaylist(playlistId)
    local data = getMusicSheetResponseById(playlistId, 1, 1)
    local name = decode(data.title)
    if name == "" then error({ code = 2007, message = "酷我歌单缺少标题" }) end
    local intro = decode(data.info)
    return {
        id = playlistUrl(playlistId),
        url = playlistUrl(playlistId),
        name = name,
        author = trim(data.uname) ~= "" and trim(data.uname) or nil,
        cover = coverSource(data.pic),
        intro = intro ~= "" and intro or nil,
        audioKind = "collection",
        chapterCount = validTotal(data.total),
    }
end

local function resourceInfo(url)
    local kind, id = parseResourceUrl(url)
    if kind == "rank" then
        for _, group in ipairs(getTopLists()) do
            for _, board in ipairs(group.records) do
                if board.url == rankUrl(id) then return board end
            end
        end
        error({ code = 2007, message = "酷我排行榜不存在" })
    end
    if kind == "song" then return resourceInfoForSong(id) end
    if kind == "album" then return resourceInfoForAlbum(id) end
    if kind == "playlist" then return resourceInfoForPlaylist(id) end
    error({ code = 2001, message = "无效的酷我资源地址" })
end

local function chapterListForSong(musicId, fallbackName)
    local info = songInfoOf(musicId, fallbackName)
    return {
        chapters = {
            { id = "main", name = info.name, url = songUrl(musicId), index = 0 },
        },
    }
end

local function chaptersOfMusics(musics)
    -- 用同曲出现次数区分重复项，歌单插入其他歌曲不改变已收藏章节的身份。
    local chapters, seen = {}, {}
    for index, music in ipairs(musics) do
        local occurrence = seen[music.id] or 0
        seen[music.id] = occurrence + 1
        chapters[#chapters + 1] = chapterOf(music, index - 1, occurrence)
    end
    return chapters
end

local function chapterList(url, options)
    local kind, id = parseResourceUrl(url)
    if kind == "song" then return chapterListForSong(id, options and options.resourceName) end
    if kind == "rank" or kind == "album" or kind == "playlist" then
        local items, label
        if kind == "rank" then
            items, label = getTopListDetail(id), "排行榜"
        elseif kind == "album" then
            local data = getAlbumInfoData(id)
            items, label = type(data.musiclist) == "table" and data.musiclist or {}, "专辑"
        else
            items, label = playlistTracks(id), "歌单"
        end
        local musics = {}
        for _, item in ipairs(items) do
            local music = musicItemOf(item)
            if music then musics[#musics + 1] = music end
        end
        if #musics == 0 then error({ code = 2007, message = "酷我" .. label .. "没有可播曲目" }) end
        return { chapters = chaptersOfMusics(musics) }
    end
    error({ code = 2001, message = "无效的酷我资源地址" })
end

local function chapterContent(request)
    if not request or not request.chapter then
        error({ code = 2001, message = "chapterContent 缺少章节参数" })
    end
    local musicId = parseMusicId(request.chapter.url) or parseMusicId(request.chapter.id)
    if not musicId then error({ code = 2001, message = "无效的酷我单曲地址" }) end

    local detail = songDetail(musicId)
    local info = detail and detail.songinfo
    local artist = type(info) == "table" and decode(info.artist) or ""

    local sources = {}
    local function addSource(id, quality)
        local ok, mediaUrl = pcall(getMediaUrl, musicId, QUALITY[quality])
        if not ok or not mediaUrl or mediaUrl == "" then return end
        for _, source in ipairs(sources) do
            if source.url == mediaUrl then return end
        end
        sources[#sources + 1] = {
            id = id,
            quality = quality,
            url = mediaUrl,
            format = "file",
            mimeType = mimeTypeOf(mediaUrl),
        }
    end
    addSource("kuwo-low", "standard")
    addSource("kuwo-high", "super")
    if #sources == 0 then error({ code = 2007, message = "未取得可播放音频地址" }) end

    local textTracks = {}
    local cues = lyricCues(detail)
    -- 移动端偶尔返回 HTTP 200 但 data 为空；网页端的歌词独立于歌曲详情。
    if #cues == 0 then
        local headers = copyHeaders(HEADERS)
        headers["Referer"] = "https://www.kuwo.cn/"
        local url = "https://www.kuwo.cn/openapi/v1/www/lyric/getlyric?musicId=" .. urlEncode(musicId)
        local ok, data = pcall(getJson, url, headers)
        if ok and type(data) == "table" and type(data.data) == "table" then
            cues = lyricCues(data.data)
        end
    end
    if #cues > 0 then
        textTracks = {
            { id = "lyrics", kind = "lyrics", label = "歌词", default = true, cues = cues },
        }
    end

    return {
        blocks = {
            {
                id = "audio-main",
                type = "audio",
                title = request.chapter.name,
                artist = artist ~= "" and artist or nil,
                sources = sources,
                textTracks = textTracks,
            },
        },
    }
end

-- 排行榜按分组筛选，榜单本身作为资源；推荐歌单继续按分组和标签筛选。
local DEFAULT_BOARD = { "tag", "pinned", "1848:10000" }

local function boardGroups()
    local groups = {}

    local okTop, tops = pcall(getTopLists)
    if okTop and type(tops) == "table" then
        local bangGroups = {}
        for _, group in ipairs(tops) do
            bangGroups[#bangGroups + 1] = { field = group.field, label = group.label }
        end
        if #bangGroups > 0 then
            groups[#groups + 1] = { field = "bang", label = "排行榜", children = bangGroups }
        end
    end

    local function tagChildrenOf(items, build)
        local children = {}
        local seen = {}
        for _, item in ipairs(items or {}) do
            if type(item) == "table" then
                local built = build(item)
                if built and not seen[built.field] then
                    seen[built.field] = true
                    children[#children + 1] = built
                end
            end
        end
        return children
    end

    local function tagLeaf(item, title)
        local field = tostring(item.id) .. ":" .. tostring(item.digest)
        return { field = field, label = title ~= "" and title or field }
    end

    local tagGroups = {}
    local okTags, fetchedGroups, pinned = pcall(getRecommendSheetTags)
    local pinnedItems
    if okTags then
        pinnedItems = pinned or {}
    else
        pinnedItems = {
            { id = "1848", title = "翻唱", digest = "10000" },
            { id = "621", title = "网络", digest = "10000" },
            { id = "146", title = "伤感", digest = "10000" },
            { id = "35", title = "欧美", digest = "10000" },
        }
    end
    local pinnedChildren = tagChildrenOf(pinnedItems, function(item)
        return tagLeaf(item, trim(item.title))
    end)
    if #pinnedChildren > 0 then
        tagGroups[#tagGroups + 1] = { field = "pinned", label = "置顶", children = pinnedChildren }
    end
    if okTags then
        for _, group in ipairs(fetchedGroups or {}) do
            local children = tagChildrenOf(group.data, function(item)
                return tagLeaf(item, decode(item.name))
            end)
            if #children > 0 then
                local key = trim(group.id)
                if key == "" then key = trim(group.name) end
                if key == "" then key = "group" .. tostring(#tagGroups + 1) end
                local label = decode(group.name)
                tagGroups[#tagGroups + 1] = {
                    field = key,
                    label = label ~= "" and label or key,
                    children = children,
                }
            end
        end
    end
    if #tagGroups > 0 then
        groups[#groups + 1] = { field = "tag", label = "推荐歌单", children = tagGroups }
    end

    return groups
end

local function defaultBoardFor(groups)
    for _, group in ipairs(groups) do
        if group.field == "bang" and group.children and group.children[1] then
            return { "bang", group.children[1].field }
        end
    end
    return { DEFAULT_BOARD[1], DEFAULT_BOARD[2], DEFAULT_BOARD[3] }
end

-- 递归校验请求路径是否为已声明选项的叶子路径，无效时回退到默认榜单。
local function validPathAt(nodes, path, depth)
    for _, node in ipairs(nodes or {}) do
        if node.field == path[depth] then
            local children = node.children or {}
            if depth == #path then
                if #children > 0 then return nil end
                local resolved = {}
                for i = 1, #path do resolved[i] = path[i] end
                return resolved
            end
            if #children == 0 then return nil end
            return validPathAt(children, path, depth + 1)
        end
    end
    return nil
end

local function validBoardPath(groups, path)
    local fallback = defaultBoardFor(groups)
    if type(path) ~= "table" or #path == 0 then return fallback end
    return validPathAt(groups, path, 1) or fallback
end

local function exploreSchema(query)
    local groups = boardGroups()
    local requested = query and query.filters and query.filters.board or nil
    local resolved = validBoardPath(groups, requested)
    return {
        paginationMode = resolved[1] == "tag" and resolved[3]:match(":10000$") and "page" or "none",
        resolvedFilters = { board = resolved },
        filters = {
            {
                field = "board",
                label = "榜单/歌单",
                type = "cascade",
                reloadOnChange = true,
                default = defaultBoardFor(groups),
                options = groups,
            },
        },
    }
end

local function explore(query)
    query = query or {}
    local page = math.max(1, math.floor(tonumber(query.page) or 1))
    local path = (query.filters or {}).board or defaultBoardFor(boardGroups())
    if type(path) ~= "table" then error({ code = 2001, message = "无效的榜单/歌单路径" }) end
    if path[1] == "bang" and #path == 2 then
        if page > 1 then return { records = {} } end
        for _, group in ipairs(getTopLists()) do
            if group.field == path[2] then return { records = group.records } end
        end
    end
    if path[1] == "tag" and #path == 3 then
        local tagId, digest = trim(path[3]):match("^(.+):(.+)$")
        if tagId and digest then
            return { records = getRecommendSheetsByTag({ id = tagId, digest = digest }, page) }
        end
    end
    error({ code = 2001, message = "不支持的榜单/歌单" })
end

local function test(request)
    local results = {}
    local function run(entry, fn)
        local value = fn()
        results[#results + 1] = { entry = entry, status = "passed", message = "可用" }
        return value
    end
    local records = run("search", function()
        local value = search({ keyword = "周杰伦", page = 1 }).records
        if #value == 0 then error("搜索无结果") end
        return value
    end)
    local info = run("resourceInfo", function() return resourceInfo(records[1].url) end)
    local catalog = run("chapterList", function() return chapterList(info.url) end)
    if not catalog.chapters or not catalog.chapters[1] then error("目录没有可检测的章节") end
    run("chapterContent", function() return chapterContent({ resource = { url = info.url }, chapter = catalog.chapters[1] }) end)
    local exploreOk, exploreValue = pcall(explore, { filters = { board = { "tag", "pinned", "1848:10000" } }, page = 1 })
    if exploreOk and exploreValue.records and #exploreValue.records > 0 then
        results[#results + 1] = { entry = "explore", status = "passed", message = "可用" }
    else
        local message = "发现列表为空"
        if not exploreOk and type(exploreValue) == "table" and exploreValue.message then message = exploreValue.message end
        results[#results + 1] = { entry = "explore", status = "failed", message = message }
    end
    return results
end

-- 资源身份由来源明确提供，此来源使用规范地址作为稳定 id。
local function resourceRecord(record)
    record.id = record.url
    return record
end

local function searchResources(query)
    local page = search(query)
    for _, record in ipairs(page.records) do resourceRecord(record) end
    return page
end

local function describeResource(request)
    local resource = (request and request.resource) or {}
    if not resource.id or not resource.url then
        error({ code = 2001, message = "resourceInfo 缺少资源参数" })
    end
    local kind = parseResourceUrl(resource.url)
    if not kind then error({ code = 2001, message = "无效的酷我资源地址" }) end
    local record = resourceRecord(resourceInfo(resource.url))
    record.id = resource.id
    return record
end

local function listResourceChapters(request)
    local resource = (request and request.resource) or {}
    if not resource.url then
        error({ code = 2001, message = "chapterList 缺少资源参数" })
    end
    return chapterList(resource.url, { routeId = request.routeId, resourceName = resource.name })
end

return {
    kind = "Audio",
    apiVersion = 1,
    manifest = {
        name = "元力KW",
        package = "com.lime.ai.kuwo.audio",
        version = "0.1.4",
        author = "公众号:科技长青&元力菌",
        description = "酷我单曲、歌单、专辑与排行榜，含歌词",
        homepage = "https://www.kuwo.cn/",
        logo = "https://h5s.kuwo.cn/www/kw-www/img/logo.ce08bf7.png",
    },
    requires = { "crypto", "http", "json", "storage", "time" },

    capabilities = {
        search = searchResources,
        resourceInfo = describeResource,
        chapterList = listResourceChapters,
        chapterContent = chapterContent,
        explore = explore,
        exploreSchema = exploreSchema,
    },
    test = test,
}
