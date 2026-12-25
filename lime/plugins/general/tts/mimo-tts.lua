-- Xiaomi MiMo TTS 独立引擎。
-- 通过官方 OpenAI 兼容的 chat/completions 接口合成 MP3；模型、API Key、
-- 声音设计描述与克隆样本均在插件设置中配置，存入插件私有存储。
local endpoint = "https://api.xiaomimimo.com/v1/chat/completions"
local max_chars = 600
local max_audio = 16 * 1024 * 1024
local default_model = "mimo-v2.5-tts"
local default_voice_design = "自然、清晰、温暖的中文女声，语速适中，适合朗读"

local storage_keys = {
    api_key = "mimo:apiKey",
    model = "mimo:model",
    voice_design = "mimo:voiceDesign",
    clone_sample = "mimo:cloneSample",
}

local model_defs = {
    { id = "mimo-v2.5-tts", name = "MiMo TTS（预置音色）" },
    { id = "mimo-v2.5-tts-voicedesign", name = "MiMo TTS 声音设计" },
    { id = "mimo-v2.5-tts-voiceclone", name = "MiMo TTS 声音克隆" },
}
local model_ids = {}
for _, model in ipairs(model_defs) do model_ids[model.id] = true end

-- 预置音色（仅 mimo-v2.5-tts）；id 同时作为接口 audio.voice。
local voice_defs = {
    { "mimo_default", "MiMo 默认", "zh-CN" },
    { "冰糖", "冰糖", "zh-CN" },
    { "茉莉", "茉莉", "zh-CN" },
    { "苏打", "苏打", "zh-CN" },
    { "白桦", "白桦", "zh-CN" },
    { "Mia", "Mia", "en-US" },
    { "Chloe", "Chloe", "en-US" },
    { "Milo", "Milo", "en-US" },
    { "Dean", "Dean", "en-US" },
}

local voice_by_id = {}
local voice_rows = {}
for _, voice in ipairs(voice_defs) do
    voice_by_id[voice[1]] = voice
    voice_rows[#voice_rows + 1] = { id = voice[1], name = voice[2], language = voice[3] }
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

local function stored(key)
    return trim(lime.storage.get(key))
end

local function saved_model()
    local model = stored(storage_keys.model)
    if model_ids[model] then return model end
    return default_model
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
    if text == "" then error("MiMo 朗读文本为空") end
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
    if #parts == 0 then error("MiMo 朗读文本为空") end
    return parts
end

-- lime.crypto.base64Decode 只返回 UTF-8 字符串，不能承载 MP3 二进制。
local function decode_base64(value, remaining)
    local compact = tostring(value or ""):gsub("%s+", "")
    if #compact % 4 ~= 0 or not compact:match("^[A-Za-z0-9+/]+=?=?$") then
        error("MiMo 返回的音频 Base64 无效")
    end
    local padding = #compact - #(compact:gsub("=+$", ""))
    if #compact * 3 / 4 - padding > remaining then error("MiMo 音频超过 16 MiB") end
    local output = {}
    for position = 1, #compact, 4 do
        local characters = compact:sub(position, position + 3)
        local first = base64_values[characters:sub(1, 1)]
        local second = base64_values[characters:sub(2, 2)]
        local third = characters:sub(3, 3) == "=" and 0 or base64_values[characters:sub(3, 3)]
        local fourth = characters:sub(4, 4) == "=" and 0 or base64_values[characters:sub(4, 4)]
        if not first or not second or third == nil or fourth == nil then
            error("MiMo 返回的音频 Base64 包含非法字符")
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

local function checked_voice(request)
    local voice = voice_by_id[request.voiceId]
    if not voice then error("MiMo 音色不存在") end
    if request.language and request.language ~= voice[3] then error("MiMo 音色和语言不匹配") end
    return voice
end

-- 按当前设置的模型组装一次合成请求所需的 messages 与 audio.voice。
local function request_shape(request)
    local model = saved_model()
    if model == default_model then
        local voice = checked_voice(request)
        return model, nil, voice[1]
    elseif model == "mimo-v2.5-tts-voicedesign" then
        local description = stored(storage_keys.voice_design)
        if description == "" then description = default_voice_design end
        return model, description, nil
    end
    local sample = stored(storage_keys.clone_sample)
    if sample == "" then
        error("MiMo 声音克隆模型需要先在插件设置中填写克隆音色样本（data:audio/mpeg;base64,... 或 data:audio/wav;base64,...）")
    end
    if #sample > 14 * 1024 * 1024 then error("MiMo 克隆音色样本过大（上限 10 MB）") end
    if not sample:match("^data:audio/") then
        sample = "data:audio/mpeg;base64," .. sample
    end
    return model, nil, sample
end

local function request_part(text, api_key, model, user_content, voice)
    local messages = {}
    if user_content then
        messages[#messages + 1] = { role = "user", content = user_content }
    end
    messages[#messages + 1] = { role = "assistant", content = text }
    local audio = { format = "mp3" }
    if voice then audio.voice = voice end
    local body = lime.json.encode({
        model = model,
        messages = messages,
        audio = audio,
        stream = false,
    })
    local response = lime.http.post(endpoint, body, {
        ["Content-Type"] = "application/json",
        ["api-key"] = api_key,
        Authorization = "Bearer " .. api_key,
    })
    local text_body = response:text()
    if response.status < 200 or response.status >= 300 then
        local detail = ""
        local ok, payload = pcall(lime.json.decode, text_body)
        if ok and type(payload) == "table" and type(payload.error) == "table"
            and type(payload.error.message) == "string" then
            detail = "：" .. payload.error.message
        end
        error("MiMo 语音请求失败，HTTP " .. tostring(response.status) .. detail)
    end
    local ok, payload = pcall(lime.json.decode, text_body)
    if not ok or type(payload) ~= "table" then error("MiMo 响应格式无效") end
    local choices = payload.choices
    local message = type(choices) == "table" and type(choices[1]) == "table" and choices[1].message or nil
    local audio_data = type(message) == "table" and type(message.audio) == "table" and message.audio.data or nil
    if type(audio_data) ~= "string" or audio_data == "" then
        error("MiMo 响应缺少音频字段")
    end
    return audio_data
end

local function synthesize(request)
    if type(request) ~= "table" then error("MiMo 朗读请求无效") end
    local api_key = stored(storage_keys.api_key)
    if api_key == "" then error("请先在插件设置中填写 MiMo API Key") end
    local model, user_content, voice = request_shape(request)
    local parts = split_text(request.text)
    local output, size = {}, 0
    for _, text in ipairs(parts) do
        local encoded = request_part(text, api_key, model, user_content, voice)
        local audio = decode_base64(encoded, max_audio - size)
        if #audio < 4 or not (audio:sub(1, 3) == "ID3"
            or audio:byte(1) == 0xff and audio:byte(2) & 0xe0 == 0xe0) then
            error("MiMo 返回的数据不是 MP3")
        end
        output[#output + 1] = audio
        size = size + #audio
    end
    if size == 0 then error("MiMo 未返回音频") end
    return { mime = "audio/mpeg", data = table.concat(output) }
end

-- =====================================================================
-- 设置：API Key、模型、声音设计描述与克隆样本
-- persist = false：由 actions.run 写入插件私有存储，synthesize 从中读取；
-- API Key 留空表示保持不变，便于仅切换模型时保存。
-- =====================================================================

local function settings_list()
    return {{
        id = "config",
        name = "MiMo 设置",
        type = "dialog",
        icon = "Settings",
        persist = false,
        description = "填写小米 MiMo 开放平台的 API Key 并选择 TTS 模型",
        fields = {
            {
                id = "apiKey", name = "API Key", type = "input", inputType = "password",
                required = false, hint = "留空保持不变；填写则替换",
            },
            {
                id = "model", name = "模型", type = "select", required = true,
                options = model_defs, default = saved_model(),
            },
            {
                id = "voiceDesign", name = "声音设计描述", type = "input", inputType = "text",
                required = false, default = stored(storage_keys.voice_design),
                hint = "仅声音设计模型：如温柔自然的中文女声，语速适中",
            },
            {
                id = "cloneSample", name = "克隆音色样本", type = "input", inputType = "text",
                required = false, default = stored(storage_keys.clone_sample),
                hint = "仅声音克隆模型：data:audio/mpeg;base64,... 或 data:audio/wav;base64,...（≤10 MB）",
            },
        },
        buttons = {
            { id = "save", name = "保存", action = "saveConfig" },
        },
    }}
end

local function settings_action(request)
    if type(request) ~= "table" or request.action ~= "saveConfig" or type(request.data) ~= "table" then
        error({ code = 2005, message = "无效的 MiMo 设置" })
    end
    local data = request.data
    local model = trim(data.model)
    if not model_ids[model] then
        return { ok = false, message = "模型无效" }
    end
    local api_key = trim(data.apiKey)
    if api_key ~= "" then
        lime.storage.set(storage_keys.api_key, api_key)
    elseif stored(storage_keys.api_key) == "" then
        return { ok = false, message = "请填写 MiMo API Key" }
    end
    lime.storage.set(storage_keys.model, model)
    lime.storage.set(storage_keys.voice_design, trim(data.voiceDesign))
    lime.storage.set(storage_keys.clone_sample, trim(data.cloneSample))
    return { ok = true, close = true, message = "MiMo 设置已保存" }
end

return {
    kind = "Tts",
    apiVersion = 1,
    manifest = {
        name = "MiMo朗读",
        package = "com.lime.ai.mimo-tts",
        version = "0.1.0",
        author = "ai",
        icon = "https://mimo.mi.com/static/favicon.5c3d18dc51d9cbea.png",
        description = "使用小米 MiMo TTS",
    },
    requires = { "http", "json", "storage" },

    capabilities = {
        voices = voice_rows,
        synthesize = synthesize,
    },
    actions = {
        items = settings_list,
        run = settings_action,
    },
    test = {
        synthesize = {
            text = "这是一段语音试听。",
            voiceId = "mimo_default",
            language = "zh-CN",
        },
    },
}
