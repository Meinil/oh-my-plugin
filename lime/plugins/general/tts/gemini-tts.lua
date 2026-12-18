-- Gemini 网页匿名 TTS 独立引擎。
-- 请求使用 Gemini 公共网页的 batchexecute RPC；响应中的 Base64 MP3 在 Lua 内解码。
local endpoint = "https://gemini.google.com/_/BardChatUi/data/batchexecute?rpcids=XqA3Ic"
local rpc_id = "XqA3Ic"
local max_chars = 1000
local max_audio = 16 * 1024 * 1024
local user_agent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36"
local headers = {
    Accept = "*/*",
    Origin = "https://gemini.google.com",
    Referer = "https://gemini.google.com/",
    ["Content-Type"] = "application/x-www-form-urlencoded;charset=UTF-8",
    ["User-Agent"] = user_agent,
}

-- id 同时作为 Gemini 网页合成请求的音色代码；列表取自对应 MultiTTS 附件。
local voice_defs = {
    { "en", "English", "en-US" },
    { "en-gb", "English (UK)", "en-GB" },
    { "zh", "Chinese", "zh-CN" },
    { "zh-cn", "Chinese (China)", "zh-CN" },
    { "zh-tw", "Chinese (Taiwan)", "zh-TW" },
    { "ar", "Arabic", "ar-EG" },
    { "nl", "Dutch", "nl-NL" },
    { "fr", "French", "fr-FR" },
    { "fr-ca", "French (Canada)", "fr-CA" },
    { "de", "German", "de-DE" },
    { "it", "Italian", "it-IT" },
    { "ja", "Japanese", "ja-JP" },
    { "ko", "Korean", "ko-KR" },
    { "pl", "Polish", "pl-PL" },
    { "pt", "Portuguese", "pt-BR" },
    { "pt-br", "Portuguese (Brazil)", "pt-BR" },
    { "pt-pt", "Portuguese (Portugal)", "pt-PT" },
    { "ru", "Russian", "ru-RU" },
    { "es", "Spanish", "es-ES" },
    { "es-419", "Spanish (Latin America)", "es-ES" },
    { "th", "Thai", "th-TH" },
    { "tr", "Turkish", "tr-TR" },
    { "bg", "Bulgarian", "bg-BG" },
    { "hr", "Croatian", "hr-HR" },
    { "cs", "Czech", "cs-CZ" },
    { "da", "Danish", "da-DK" },
    { "fi", "Finnish", "fi-FI" },
    { "el", "Greek", "el-GR" },
    { "iw", "Hebrew", "iw-IL" },
    { "hi", "Hindi", "hi-IN" },
    { "hu", "Hungarian", "hu-HU" },
    { "id", "Indonesian", "id-ID" },
    { "lv", "Latvian", "lv-LV" },
    { "lt", "Lithuanian", "lt-LT" },
    { "no", "Norwegian", "no-NO" },
    { "ro", "Romanian", "ro-RO" },
    { "sr", "Serbian", "sr-RS" },
    { "sk", "Slovak", "sk-SK" },
    { "sl", "Slovenian", "sl-SI" },
    { "sv", "Swedish", "sv-SE" },
    { "uk", "Ukrainian", "uk-UA" },
    { "sr-latn", "Serbian (Latin)", "sh-RS" },
    { "vi", "Vietnamese", "vi-VN" },
    { "bn", "Bangla", "bn-IN" },
    { "et", "Estonian", "et-EE" },
    { "mr", "Marathi", "mr-IN" },
    { "sw", "Swahili", "sw-TZ" },
    { "ta", "Tamil", "ta-IN" },
    { "gu", "Gujarati", "gu-IN" },
    { "kn", "Kannada", "kn-IN" },
    { "ml", "Malayalam", "ml-IN" },
    { "te", "Telugu", "te-IN" },
    { "ur", "Urdu", "ur-PK" },
}

local voice_by_id = {}
for _, voice in ipairs(voice_defs) do
    voice_by_id[voice[1]] = voice
end

local punctuation = {
    ["."] = true, [","] = true, [":"] = true, [";"] = true, ["!"] = true, ["?"] = true,
    ["。"] = true, ["，"] = true, ["："] = true, ["；"] = true, ["、"] = true, ["！"] = true, ["？"] = true,
}
local base64_alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local base64_values = {}
for index = 1, #base64_alphabet do
    base64_values[base64_alphabet:sub(index, index)] = index - 1
end

local function trim(value)
    return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function utf8_width(text, position)
    local byte = text:byte(position)
    if not byte then return 0 end
    if byte < 0x80 then return 1 end
    local width = byte >= 0xf0 and 4 or byte >= 0xe0 and 3 or byte >= 0xc0 and 2 or 1
    for offset = 1, width - 1 do
        local continuation = text:byte(position + offset)
        if not continuation or continuation < 0x80 or continuation > 0xbf then return 1 end
    end
    return width
end

-- 按 Unicode 码点分段，并优先在标点或空白后切开，避免单次请求过长。
local function split_text(value)
    local text = trim(tostring(value or ""):gsub("[%z\1-\8\11\12\14-\31]", " "))
    if text == "" then error("Gemini 朗读文本为空") end
    local parts, start = {}, 1
    while start <= #text do
        local position, hard_stop = start, start
        for _ = 1, max_chars do
            if hard_stop > #text then break end
            hard_stop = hard_stop + utf8_width(text, hard_stop)
        end
        hard_stop = math.min(hard_stop, #text + 1)
        local stop = hard_stop
        if hard_stop <= #text then
            while position < hard_stop do
                local width = utf8_width(text, position)
                local character = text:sub(position, position + width - 1)
                local byte = text:byte(position)
                if punctuation[character] or (byte and byte <= 0x20) then
                    stop = position + width
                end
                position = position + width
            end
        end
        local part = trim(text:sub(start, stop - 1))
        if part ~= "" then parts[#parts + 1] = part end
        start = stop
    end
    if #parts == 0 then error("Gemini 朗读文本为空") end
    return parts
end

-- lime.crypto.base64Decode 只返回 UTF-8 字符串，不能承载 MP3 二进制。
local function decode_base64(value, remaining)
    if #value % 4 ~= 0 or not value:match("^[A-Za-z0-9+/]+=?=?$") then
        error("Gemini 返回的音频 Base64 无效")
    end
    local padding = #value - #(value:gsub("=+$", ""))
    if #value * 3 / 4 - padding > remaining then error("Gemini 音频超过 16 MiB") end
    local output = {}
    for position = 1, #value, 4 do
        local characters = value:sub(position, position + 3)
        local first = base64_values[characters:sub(1, 1)]
        local second = base64_values[characters:sub(2, 2)]
        local third = characters:sub(3, 3) == "=" and 0 or base64_values[characters:sub(3, 3)]
        local fourth = characters:sub(4, 4) == "=" and 0 or base64_values[characters:sub(4, 4)]
        if not first or not second or third == nil or fourth == nil then
            error("Gemini 返回的音频 Base64 包含非法字符")
        end
        output[#output + 1] = string.char((first << 2) | (second >> 4))
        if characters:sub(3, 3) ~= "=" then
            output[#output + 1] = string.char(((second & 0x0f) << 4) | (third >> 2))
        end
        if characters:sub(4, 4) ~= "=" then
            output[#output + 1] = string.char(((third & 0x03) << 6) | fourth)
        end
    end
    return table.concat(output)
end

local function audio_from_response(body, remaining)
    local marker = '"' .. rpc_id .. '","[\\"'
    local first = body:find(marker, 1, true)
    if not first then error("Gemini 响应缺少音频字段") end
    local start = first + #marker
    local stop = body:find('\\"]"', start, true)
    if not stop then error("Gemini 音频字段不完整") end
    local audio = decode_base64(body:sub(start, stop - 1), remaining)
    if #audio < 4 or not (audio:sub(1, 3) == "ID3"
        or audio:byte(1) == 0xff and audio:byte(2) & 0xe0 == 0xe0) then
        error("Gemini 返回的数据不是 MP3")
    end
    return audio
end

local function checked_voice(request)
    local voice = voice_by_id[request.voiceId]
    if not voice then error("Gemini 音色不存在") end
    if request.language and request.language ~= voice[3] then error("Gemini 音色和语言不匹配") end
    return voice
end

local function request_part(text, voice, remaining)
    local parameters = "[null," .. lime.json.encode(text) .. ","
        .. lime.json.encode(voice[1]) .. ",null,1]"
    local rpc = '[[["' .. rpc_id .. '",' .. lime.json.encode(parameters) .. ',null,"generic"]]]'
    local encoded, encode_error = lime.crypto.urlEncode(rpc)
    if not encoded then error("Gemini 请求编码失败：" .. tostring(encode_error)) end
    local response = lime.http.post(endpoint, "f.req=" .. encoded, headers)
    if response.status < 200 or response.status >= 300 then
        error("Gemini 语音请求失败，HTTP " .. tostring(response.status))
    end
    return audio_from_response(response:text(), remaining)
end

local function voices(request)
    request = request or {}
    local result = {}
    for _, voice in ipairs(voice_defs) do
        if not request.language or request.language == voice[3] then
            result[#result + 1] = { id = voice[1], name = voice[2], language = voice[3] }
        end
    end
    return result
end

local function synthesize(request)
    local voice = checked_voice(request)
    local parts = split_text(request.text)
    local output, size = {}, 0
    for _, text in ipairs(parts) do
        local audio = request_part(text, voice, max_audio - size)
        output[#output + 1] = audio
        size = size + #audio
    end
    if size == 0 then error("Gemini 未返回音频") end
    return { mimeType = "audio/mpeg", data = table.concat(output) }
end

local function test()
    local ok, rows = pcall(voices, { language = "zh-CN" })
    if not ok or #rows == 0 then
        return {
            { entry = "voices", status = "failed", message = "未能读取 Gemini 中文音色" },
            { entry = "synthesize", status = "blocked", message = "需要可用的中文音色" },
        }
    end
    local spoke = pcall(synthesize, { text = "这是一段语音试听。", voiceId = "zh-cn", language = "zh-CN" })
    return {
        { entry = "voices", status = "passed", message = "读取到 Gemini 中文音色" },
        { entry = "synthesize", status = spoke and "passed" or "failed", message = spoke and "收到 Gemini 合成音频" or "Gemini 合成失败" },
    }
end

return {
    kind = "Tts",
    apiVersion = 1,
    manifest = {
        name = "Gemini",
        package = "com.lime.ai.gemini-tts",
        version = "0.1.0",
        author = "ai",
        logo = "https://www.gstatic.com/lamda/images/gemini_sparkle_4g_512_lt_f94943af3be039176192d.png",
        description = "使用 Gemini 网页匿名语音接口逐段合成",
    },
    requires = { "http", "json", "crypto" },

    capabilities = {
        voices = voices,
        synthesize = synthesize,
    },
    test = test,
}
