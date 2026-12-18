-- Microsoft Edge 大声朗读独立引擎。
local base = "speech.platform.bing.com/consumer/speech/synthesize/readaloud"
local client = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
local browser_version = "143.0.3650.75"
local user_agent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0"
local max_audio = 16 * 1024 * 1024
local max_text = 4096
local voices_cache
local voices_expiry = 0
local digest_bucket, digest_cache

-- Edge v2 摘要按 edge-tts 的 drm.py 校验，测试文件保存了固定时间向量。
local mask = 0xffffffff
local sha_initial = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19}
local sha_start = {0xfd9fbea2, 0x91243ce7, 0xbe499094, 0xcd2e1e0a, 0x6c006f49, 0x04bd35ab, 0xfeb0a7e4, 0x03effbd2}
local sha_prefix = {0xeb24bf9e, 0x1558691f, 0xa0c09ee2, 0x0cfa32ba, 0xa622ee8c, 0xd1dd9491, 0xc0dd25a0, 0xf9e70ab6, 0xf0c31573, 0x7058ce4e, 0x7188e606, 0x00e5ab33, 0xd258b060, 0x72766564}
local sha_constants = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local checksum_seed = {
    {0xe82e91b1, 0xb32700d0},
    {0x44de24c6, 0x88dff51d},
    {0x3beb65bc, 0x29514038},
    {0xc89c5933, 0xb328cbdf},
    {0x8d1ec211, 0xd405b4d5},
    {0x314ef5d5, 0x26e55f3c},
    {0xe92491b1, 0x607801c6},
    {0xf0a5b9d5, 0x82b2c1fb},
    {0x06064cf3, 0xfa51a3da},
    {0xda79fa60, 0x207cc464},
    {0xbed20560, 0x3c3c74f3},
    {0x89f9c9f8, 0xd2d14b61},
    {0x35fa38c6, 0xbb04a2c1},
    {0xcb49e3c6, 0xc5626167},
}

local function rotate(value, count)
    return ((value >> count) | (value << (32 - count))) & mask
end

local function small_sigma0(value)
    return rotate(value, 7) ~ rotate(value, 18) ~ (value >> 3)
end

local function small_sigma1(value)
    return rotate(value, 17) ~ rotate(value, 19) ~ (value >> 10)
end

local function add_schedule(words, first)
    for i = first, 64 do
        words[i] = (small_sigma1(words[i - 2]) + words[i - 7] + small_sigma0(words[i - 15]) + words[i - 16]) & mask
    end
end

local function compress(state, words, first)
    local a, b, c, d, e, f, g, h = table.unpack(state)
    for i = first, 64 do
        local constant = i == 15 and first == 15 and 0xc9dc06a7 or sha_constants[i]
        local choice = (e & f) ~ ((~e) & g)
        local majority = (a & b) ~ (a & c) ~ (b & c)
        local sigma1 = rotate(e, 6) ~ rotate(e, 11) ~ rotate(e, 25)
        local sigma0 = rotate(a, 2) ~ rotate(a, 13) ~ rotate(a, 22)
        local temp = h + sigma1 + choice + constant + words[i]
        a, b, c, d, e, f, g, h = (temp + sigma0 + majority) & mask, a, b, c, (d + temp) & mask, e, f, g
    end
    return {a, b, c, d, e, f, g, h}
end

local function add_state(state, working)
    local output = {}
    for i = 1, 8 do output[i] = (state[i] + working[i]) & mask end
    return output
end

local function edge_sha(data)
    local words = {}
    for i = 1, 14 do words[i] = 0 end
    words[15] = string.unpack(">I3", data)
    words[16] = string.unpack(">I4", data, 4)
    for i = 17, 30 do
        local x, y = i - 2, i - 15
        local sigma1 = x >= 15 and small_sigma1(words[x]) or 0
        local sigma0 = y >= 15 and small_sigma0(words[y]) or 0
        if i == 17 then sigma1 = sigma1 ~ 0x000b92c0 end
        if i == 30 then sigma0 = sigma0 ~ 0x059c0b80 end
        words[i] = (sha_prefix[i - 16] + sigma1 + words[i - 7] + sigma0) & mask
    end
    words[31] = (small_sigma1(words[29]) + words[24] + small_sigma0(words[16]) +
        words[15] + 0xc9dc06a7 - sha_constants[15]) & mask
    add_schedule(words, 32)
    local state = add_state(sha_initial, compress(sha_start, words, 15))
    local size = 57 + #data
    local padded = data:sub(8) .. "\x80" .. string.rep("\0", (55 - size) % 64) .. string.pack(">I8", size * 8)
    for offset = 1, #padded, 64 do
        words = {}
        for i = 1, 16 do words[i] = string.unpack(">I4", padded, offset + (i - 1) * 4) end
        add_schedule(words, 17)
        state = add_state(state, compress(state, words, 1))
    end
    return string.pack(">I4I4I4I4I4I4I4I4", table.unpack(state))
end

local function checksum(data, digest)
    local a, b = string.unpack("<I4I4", digest)
    local key = {a | 1, b | 1}
    local factor = {(key[1] * 0x82893933) & mask, (key[2] * 0x82893933) & mask}
    local terms, offsets = {}, {}
    for i, seed in ipairs(checksum_seed) do
        terms[i] = (seed[1] * factor[(i - 1) % 2 + 1]) & mask
        offsets[i] = seed[2]
    end
    data = "\0" .. data
    data = data .. string.rep("\0", (-#data) % 8)
    for i = 1, #data, 4 do
        local word = string.unpack("<I4", data, i)
        local index = (i - 1) // 4 % 2 + 1
        local term = word * key[index]
        local offset = rotate(word, 16) * (index == 1 and 0xef0569fb or 0xc31713db)
        if i == 1 then
            term = term + 0xf2f90b1a * factor[1]
            offset = offset + 0x0b1a0000
        end
        terms[#terms + 1], offsets[#offsets + 1] = term & mask, offset & mask
    end
    local state, total, last, total_swapped = 0, 0, 0, 0
    local function step(value, multiplier)
        return (rotate(value & mask, 16) * multiplier) & mask
    end
    for i = 1, #terms, 2 do
        local left = step(offsets[i] + terms[i], 0x76f50f34)
        local right = step(offsets[i + 1] + terms[i + 1], 0x1881ce3c)
        last = (step(right, 0x35bd1ec9) + right) & mask
        total_swapped = (total_swapped + step(left, 0xc3efea97) + left + last) & mask
        state = step(state * key[1] + terms[i], 0xcf98b111)
        state = step(step(step(state, 0x87085b9f), 0x12ceb96d), 0x257e1d83)
        total = (total + state) & mask
        state = step(state * key[2] + terms[i + 1], 0xa27416f5)
        state = step(step(step(state, 0xd38396ff), 0x7c932b89), 0xbfa49f69)
        total = (total + state) & mask
    end
    return string.pack("<I4I4", last ~ state, total_swapped ~ total)
end

local function hex(bytes)
    return (bytes:gsub(".", function(byte) return string.format("%02X", byte:byte()) end))
end

local function request_id()
    return string.format("%08x%08x%08x%08x", math.random(0xffffffff), math.random(0xffffffff),
        math.random(0xffffffff), math.random(0xffffffff))
end

local function protocol_query(now)
    local ticks = ((now + 11644473600) // 300) * 3000000000
    if ticks ~= digest_bucket then
        local salt = tostring(ticks) .. client
        local result = edge_sha(salt)
        digest_bucket, digest_cache = ticks, hex(checksum(salt, result)) .. "-" .. hex(result)
    end
    return "&Sec-MS-GEC=" .. digest_cache .. "&Sec-MS-GEC-Version=2-" .. browser_version
end

-- 将 UTC Unix 秒数转换为协议时间戳，避免依赖 Lua 沙箱中的系统库。
local function timestamp(now)
    local z = now // 86400 + 719468
    local era = z // 146097
    local day_of_era = z % 146097
    local year_of_era = (day_of_era - day_of_era // 1460 + day_of_era // 36524 - day_of_era // 146096) // 365
    local year = year_of_era + era * 400
    local day_of_year = day_of_era - (365 * year_of_era + year_of_era // 4 - year_of_era // 100)
    local march_month = (5 * day_of_year + 2) // 153
    local month = (march_month + 2) % 12 + 1
    year = year + (month <= 2 and 1 or 0)
    local day = day_of_year - (153 * march_month + 2) // 5 + 1
    return string.format("%04d-%02d-%02dT%02d:%02d:%02dZ", year, month, day,
        now // 3600 % 24, now // 60 % 60, now % 60)
end

-- 按 Edge 的 ShortName 匹配中文显示名，保存和合成仍使用 ShortName。
local voice_names = {
    ["zh-CN-XiaoxiaoNeural"] = "晓晓",
    ["zh-CN-XiaoyiNeural"] = "晓伊",
    ["zh-CN-XiaoxuanNeural"] = "晓萱",
    ["zh-CN-YunjianNeural"] = "云健",
    ["zh-CN-YunxiNeural"] = "云希",
    ["zh-CN-YunxiaNeural"] = "云夏",
    ["zh-CN-YunyangNeural"] = "云扬",
    ["zh-CN-liaoning-XiaobeiNeural"] = "晓北（辽宁）",
    ["zh-CN-shaanxi-XiaoniNeural"] = "晓妮（陕西）",
    ["zh-HK-HiuGaaiNeural"] = "曉佳",
    ["zh-HK-HiuMaanNeural"] = "曉曼",
    ["zh-HK-WanLungNeural"] = "雲龍",
    ["zh-TW-HsiaoChenNeural"] = "曉臻",
    ["zh-TW-HsiaoYuNeural"] = "曉雨",
    ["zh-TW-YunJheNeural"] = "雲哲",
}

local function voices(request)
    local now = lime.time.unix()
    if not voices_cache or now >= voices_expiry then
        local url = "https://" .. base .. "/voices/list?trustedclienttoken=" .. client .. protocol_query(now)
        local response = lime.http.get(url, { ["User-Agent"] = user_agent, Accept = "application/json" })
        if response.status ~= 200 then
            error("Edge 音色查询失败，HTTP " .. tostring(response.status))
        end
        local rows = {}
        for _, voice in ipairs(lime.json.decode(response:text())) do
            if type(voice.ShortName) == "string" and type(voice.Locale) == "string" then
                rows[#rows + 1] = {
                    id = voice.ShortName,
                    name = voice_names[voice.ShortName]
                        or (type(voice.DisplayName) == "string" and voice.DisplayName:match("%S") and voice.DisplayName)
                        or (type(voice.FriendlyName) == "string" and voice.FriendlyName:match("%S") and voice.FriendlyName)
                        or voice.ShortName,
                    language = voice.Locale,
                }
            end
        end
        if #rows == 0 then error("Edge 音色列表为空") end
        voices_cache, voices_expiry = rows, now + 300
    end
    local rows = {}
    for _, voice in ipairs(voices_cache) do
        if not request.language or request.language == voice.language then
            rows[#rows + 1] = voice
        end
    end
    return rows
end

local function escape(text)
    return (text:gsub("[%z\1-\8\11\12\14-\31]", " "):gsub("[&<>'\"]", {
        ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ["'"] = "&apos;", ['"'] = "&quot;",
    }))
end

local function header_value(headers, name)
    for line in headers:gmatch("[^\r\n]+") do
        local key, value = line:match("^([^:]+):%s*(.-)%s*$")
        if key and key:lower() == name then return value end
    end
end

local function synthesize_part(socket, request, text, date, remaining)
    -- Lua TTS 不接收语速和音调，固定使用服务默认值。
    local rate, pitch = 0, 0
    local ssml = string.format(
        '<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="%s"><voice name="%s"><prosody rate="%+d%%" pitch="%+dHz">%s</prosody></voice></speak>',
        escape(request.language), escape(request.voiceId), rate, pitch, text)
    socket:send("text", "Content-Type:application/json; charset=utf-8\r\nPath:speech.config\r\nX-Timestamp:" .. date
        .. '\r\n\r\n{"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}')
    socket:send("text", "X-RequestId:" .. request_id() .. "\r\nX-Timestamp:" .. date
        .. "\r\nContent-Type:application/ssml+xml\r\nPath:ssml\r\n\r\n" .. ssml)
    local parts, size = {}, 0
    while true do
        local kind, message = socket:receive()
        if not kind then error("Edge 在线连接在合成完成前关闭") end
        if kind == "text" then
            local headers = message:match("^(.-)\r\n\r\n") or message
            if header_value(headers, "path") == "turn.end" then
                if size == 0 then error("Edge 未返回音频") end
                return table.concat(parts)
            end
        elseif kind == "binary" then
            if #message < 2 then error("Edge 二进制消息无效") end
            local length = string.unpack(">I2", message)
            if length == 0 or length + 2 > #message then error("Edge 音频消息头长度无效") end
            local headers = message:sub(3, length + 2)
            local body = message:sub(length + 3)
            if header_value(headers, "path") ~= "audio" then error("Edge 音频消息路径无效") end
            if #body > 0 then
                if header_value(headers, "content-type") ~= "audio/mpeg" then error("Edge 音频格式无效") end
                size = size + #body
                if size > remaining then error("Edge 音频超过 16 MiB") end
                parts[#parts + 1] = body
            end
        end
    end
end

local function synthesize(request)
    local text = escape(request.text)
    local offset, size, output = 1, 0, {}
    while offset <= #text do
        local stop = math.min(offset + max_text, #text + 1)
        while stop <= #text and text:byte(stop) & 0xc0 == 0x80 do stop = stop - 1 end
        if stop <= #text then
            local partial_entity = text:sub(offset, stop - 1):match(".*()&[^;]*$")
            if partial_entity then stop = offset + partial_entity - 1 end
        end
        local now = lime.time.unix()
        local url = "wss://" .. base .. "/edge/v1?TrustedClientToken=" .. client
            .. protocol_query(now) .. "&ConnectionId=" .. request_id()
        local socket = lime.websocket.connect(url, { headers = {
            Origin = "chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", ["User-Agent"] = user_agent,
            Cookie = "muid=" .. request_id():upper() .. ";",
        } })
        local part = synthesize_part(socket, request, text:sub(offset, stop - 1), timestamp(now), max_audio - size)
        socket:close()
        output[#output + 1] = part
        size = size + #part
        offset = stop
    end
    if size == 0 then error("Edge 未返回音频") end
    return { mimeType = "audio/mpeg", data = table.concat(output) }
end

local function test()
    local ok, rows = pcall(voices, {language = "zh-CN"})
    if not ok or #rows == 0 then
        return {
            {entry = "voices", status = "failed", message = "未能读取 Edge 中文音色"},
            {entry = "synthesize", status = "blocked", message = "需要可用的中文音色"},
        }
    end
    local spoke = pcall(synthesize, {text = "这是一段语音试听。", voiceId = rows[1].id, language = "zh-CN"})
    return {
        {entry = "voices", status = "passed", message = "读取到 Edge 中文音色"},
        {entry = "synthesize", status = spoke and "passed" or "failed",
            message = spoke and "收到 Edge 合成音频" or "Edge 合成失败"},
    }
end

return {
    kind = "Tts",
    apiVersion = 1,
    manifest = {
        name = "Edge朗读",
        package = "com.lime.ai.edge-read-aloud",
        version = "0.1.0",
        author = "ai",
        description = "使用微软 Edge 在线音色进行逐段合成",
        logo = "https://edgestatic.azureedge.net/shared/cms/lrs1c69a1j/section-images/2c3f3c46bd764335beec466a0acfde0e-png-w639.avif",
    },
    requires = { "http", "json", "time", "websocket" },

    capabilities = {
        voices = voices,
        synthesize = synthesize,
    },
    test = test,
}
