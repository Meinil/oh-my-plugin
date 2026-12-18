-- Google 翻译匿名 TTS 独立引擎。
-- 请求格式参照开源 gTTS 的 batchexecute 协议；响应中的 Base64 音频在 Lua 内解码。
local endpoint = "https://translate.google.com/_/TranslateWebserverUi/data/batchexecute"
local rpc_id = "jQ1olc"
local max_chars = 100
local max_audio = 16 * 1024 * 1024
local headers = {
    ["Content-Type"] = "application/x-www-form-urlencoded;charset=utf-8",
    ["Referer"] = "http://translate.google.com/",
    ["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/47.0.2526.106 Safari/537.36",
}

-- id 同时作为 Google TTS 的 tl 参数，language 用于宿主侧语言筛选。
local voice_defs = {
    { "zh", "中文（普通话）", "zh-CN" },
    { "zh-CN", "中文（简体）", "zh-CN" },
    { "zh-TW", "中文（繁体）", "zh-TW" },
    { "af", "Afrikaans", "af-ZA" },
    { "am", "Amharic", "am-ET" },
    { "ar", "Arabic", "ar-SA" },
    { "bg", "Bulgarian", "bg-BG" },
    { "bn", "Bengali", "bn-BD" },
    { "bs", "Bosnian", "bs-BA" },
    { "ca", "Catalan", "ca-ES" },
    { "cs", "Czech", "cs-CZ" },
    { "cy", "Welsh", "cy-GB" },
    { "da", "Danish", "da-DK" },
    { "de", "German", "de-DE" },
    { "el", "Greek", "el-GR" },
    { "en", "English", "en-US" },
    { "es", "Spanish", "es-ES" },
    { "et", "Estonian", "et-EE" },
    { "eu", "Basque", "eu-ES" },
    { "fi", "Finnish", "fi-FI" },
    { "fr", "French", "fr-FR" },
    { "fr-CA", "French (Canada)", "fr-CA" },
    { "gl", "Galician", "gl-ES" },
    { "gu", "Gujarati", "gu-IN" },
    { "ha", "Hausa", "ha-NG" },
    { "hi", "Hindi", "hi-IN" },
    { "hr", "Croatian", "hr-HR" },
    { "hu", "Hungarian", "hu-HU" },
    { "id", "Indonesian", "id-ID" },
    { "is", "Icelandic", "is-IS" },
    { "it", "Italian", "it-IT" },
    { "iw", "Hebrew", "iw-IL" },
    { "ja", "Japanese", "ja-JP" },
    { "jw", "Javanese", "jw-ID" },
    { "km", "Khmer", "km-KH" },
    { "kn", "Kannada", "kn-IN" },
    { "ko", "Korean", "ko-KR" },
    { "la", "Latin", "la-US" },
    { "lt", "Lithuanian", "lt-LT" },
    { "lv", "Latvian", "lv-LV" },
    { "ml", "Malayalam", "ml-IN" },
    { "mr", "Marathi", "mr-IN" },
    { "ms", "Malay", "ms-MY" },
    { "my", "Myanmar (Burmese)", "my-MM" },
    { "ne", "Nepali", "ne-NP" },
    { "nl", "Dutch", "nl-NL" },
    { "no", "Norwegian", "no-NO" },
    { "pa", "Punjabi (Gurmukhi)", "pa-IN" },
    { "pl", "Polish", "pl-PL" },
    { "pt", "Portuguese (Brazil)", "pt-BR" },
    { "pt-PT", "Portuguese (Portugal)", "pt-PT" },
    { "ro", "Romanian", "ro-RO" },
    { "ru", "Russian", "ru-RU" },
    { "si", "Sinhala", "si-LK" },
    { "sk", "Slovak", "sk-SK" },
    { "sq", "Albanian", "sq-AL" },
    { "sr", "Serbian", "sr-RS" },
    { "su", "Sundanese", "su-ID" },
    { "sv", "Swedish", "sv-SE" },
    { "sw", "Swahili", "sw-TZ" },
    { "ta", "Tamil", "ta-IN" },
    { "te", "Telugu", "te-IN" },
    { "th", "Thai", "th-TH" },
    { "tl", "Filipino", "tl-PH" },
    { "tr", "Turkish", "tr-TR" },
    { "uk", "Ukrainian", "uk-UA" },
    { "ur", "Urdu", "ur-PK" },
    { "vi", "Vietnamese", "vi-VN" },
    { "yue", "Cantonese", "yue-CN" },
}

local punctuation = {
    ["."] = true, [","] = true, [":"] = true, ["!"] = true, ["?"] = true,
    ["。"] = true, ["，"] = true, ["："] = true, ["！"] = true, ["？"] = true,
    ["；"] = true, ["、"] = true,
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

local function limit_end(text, start)
    local position = start
    for _ = 1, max_chars do
        if position > #text then break end
        position = position + utf8_width(text, position)
    end
    return math.min(position, #text + 1)
end

-- 按 Unicode 码点限制单段长度；段内优先保留最后一个标点或空白。
local function split_text(value)
    local text = trim(tostring(value or ""):gsub("[%z\1-\8\11\12\14-\31]", " "))
    if text == "" then error("Google 翻译朗读文本为空") end
    local parts, start = {}, 1
    while start <= #text do
        local hard_stop = limit_end(text, start)
        local stop = hard_stop
        if hard_stop <= #text then
            local position, soft_stop = start, nil
            while position < hard_stop do
                local next_position = position + utf8_width(text, position)
                local character = text:sub(position, next_position - 1)
                if punctuation[character] or character:match("%s") then
                    soft_stop = next_position
                end
                position = next_position
            end
            if soft_stop then stop = soft_stop end
        end
        local part = trim(text:sub(start, stop - 1))
        if part ~= "" then parts[#parts + 1] = part end
        start = stop
    end
    if #parts == 0 then error("Google 翻译朗读文本为空") end
    return parts
end

-- lime.crypto.base64Decode 只返回 UTF-8 字符串，不能承载 MP3 二进制。
local function decode_base64(value, remaining)
    if #value % 4 ~= 0 or not value:match("^[A-Za-z0-9+/]+=?=?$") then
        error("Google 翻译返回的音频 Base64 无效")
    end
    local padding = #value - #(value:gsub("=+$", ""))
    if #value * 3 / 4 - padding > remaining then error("Google 翻译音频超过 16 MiB") end
    local output = {}
    for position = 1, #value, 4 do
        local characters = value:sub(position, position + 3)
        local first = base64_values[characters:sub(1, 1)]
        local second = base64_values[characters:sub(2, 2)]
        local third = characters:sub(3, 3) == "=" and 0 or base64_values[characters:sub(3, 3)]
        local fourth = characters:sub(4, 4) == "=" and 0 or base64_values[characters:sub(4, 4)]
        if not first or not second or third == nil or fourth == nil then
            error("Google 翻译返回的音频 Base64 包含非法字符")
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
    if not first then error("Google 翻译响应缺少音频字段") end
    local start = first + #marker
    local stop = body:find('\\"]"', start, true)
    if not stop then error("Google 翻译音频字段不完整") end
    local audio = decode_base64(body:sub(start, stop - 1), remaining)
    if #audio < 4 or not (audio:sub(1, 3) == "ID3"
        or audio:byte(1) == 0xff and audio:byte(2) & 0xe0 == 0xe0) then
        error("Google 翻译返回的数据不是 MP3")
    end
    return audio
end

local function request_part(request, text, remaining)
    local parameters = "[" .. lime.json.encode(text) .. ","
        .. lime.json.encode(request.voiceId) .. ',null,"null"]'
    local rpc = '[[["' .. rpc_id .. '",' .. lime.json.encode(parameters) .. ',null,"generic"]]]'
    local body = "f.req=" .. lime.crypto.urlEncode(rpc) .. "&"
    local response = lime.http.post(endpoint, body, headers)
    if response.status < 200 or response.status >= 300 then
        error("Google 翻译语音请求失败，HTTP " .. tostring(response.status))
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
    local parts = split_text(request.text)
    local output, size = {}, 0
    for _, text in ipairs(parts) do
        local audio = request_part(request, text, max_audio - size)
        output[#output + 1] = audio
        size = size + #audio
    end
    if size == 0 then error("Google 翻译未返回音频") end
    return { mimeType = "audio/mpeg", data = table.concat(output) }
end

local function test()
    local ok, rows = pcall(voices, { language = "zh-CN" })
    if not ok or #rows == 0 then
        return {
            { entry = "voices", status = "failed", message = "未能读取 Google 翻译中文音色" },
            { entry = "synthesize", status = "blocked", message = "需要可用的中文音色" },
        }
    end
    local spoke = pcall(synthesize, { text = "这是一段语音试听。", voiceId = "zh-CN", language = "zh-CN" })
    return {
        { entry = "voices", status = "passed", message = "读取到 Google 翻译中文音色" },
        { entry = "synthesize", status = spoke and "passed" or "failed", message = spoke and "收到 Google 翻译合成音频" or "Google 翻译合成失败" },
    }
end

return {
    kind = "Tts",
    apiVersion = 1,
    manifest = {
        name = "Google翻译",
        package = "com.lime.ai.google-translate",
        version = "0.1.0",
        author = "ai",
        description = "使用 Google 翻译匿名语音接口逐段合成",
        logo = "https://www.gstatic.com/images/branding/product/2x/translate_24dp.png",
    },
    requires = { "http", "json", "crypto" },

    capabilities = {
        voices = voices,
        synthesize = synthesize,
    },
    test = test,
}
