-- 思必驰免 API Key 朗读；公开接口按 GET 参数直接返回 MP3。
local endpoint = "https://dds.dui.ai/runtime/v1/synthesize"
local max_text = 4096
local chunk_chars = 360
local max_audio = 16 * 1024 * 1024

-- 音色来自已验证的公开配置；粤语音色与普通话音色分别标注。
local voice_rows = {
    { id = "linbafp_qingxin", name = "零八（清新女声）", language = "zh-CN" },
    { id = "gdfanfp", name = "芳芳（甜美女声）", language = "zh-CN" },
    { id = "aningfp", name = "安宁（温婉女声）", language = "zh-CN" },
    { id = "lili1f_yubo", name = "璃璃（大气女声）", language = "zh-CN" },
    { id = "xmamif", name = "小咪（甜美女声）", language = "zh-CN" },
    { id = "madoufp_yubo", name = "麻豆（娱播女声）", language = "zh-CN" },
    { id = "madoufp_wenrou", name = "麻豆（温柔女声）", language = "zh-CN" },
    { id = "xjingfp", name = "小静（故事女声）", language = "zh-CN" },
    { id = "xijiufp", name = "小九（客服女声）", language = "zh-CN" },
    { id = "juan1f", name = "小美（热情女声）", language = "zh-CN" },
    { id = "xmguof", name = "婷婷（亲切女声）", language = "zh-CN" },
    { id = "gqlanfp", name = "小兰（温柔女声）", language = "zh-CN" },
    { id = "kaolaf", name = "考拉（清纯女声）", language = "zh-CN" },
    { id = "smjief", name = "小洁（清亮女声）", language = "zh-CN" },
    { id = "jjingfp", name = "晶晶（知性女声）", language = "zh-CN" },
    { id = "lanyuf", name = "蓝雨（温柔女声）", language = "zh-CN" },
    { id = "xiyaof_qingxin", name = "小妖（清新女声）", language = "zh-CN" },
    { id = "xizhefp", name = "行者（端庄女声）", language = "zh-CN" },
    { id = "feyinfp", name = "风吟（威严女声）", language = "zh-CN" },
    { id = "yaayif", name = "杨阿姨（和蔼女声）", language = "zh-CN" },
    { id = "zzherf", name = "朱株儿（舒适女声）", language = "zh-CN" },
    { id = "juyinf_guigushi", name = "绝音（鬼故事女声）", language = "zh-CN" },
    { id = "zzhuaf", name = "砖砖（自然女声）", language = "zh-CN" },
    { id = "anonyf", name = "小佚（平和女声）", language = "zh-CN" },
    { id = "luyaof", name = "瑶瑶（自然女声）", language = "zh-CN" },
    { id = "cyangfp", name = "初阳（乖巧女生）", language = "zh-CN" },
    { id = "hyanifa", name = "小妮（邻家女孩）", language = "zh-CN" },
    { id = "xbekef", name = "贝壳（可爱女童）", language = "zh-CN" },
    { id = "qianranfa", name = "然然（天真女童）", language = "zh-CN" },
    { id = "anonyg", name = "佚佚（呆萌女童）", language = "zh-CN" },
    { id = "xijunma", name = "小军（新闻男声）", language = "zh-CN" },
    { id = "wjianm_xsheng", name = "小江（亲切男声）", language = "zh-CN" },
    { id = "qiumum_0gushi", name = "秋木（开朗男声）", language = "zh-CN" },
    { id = "kaolam_diantai", name = "考拉（电台男声）", language = "zh-CN" },
    { id = "tzruimp", name = "小睿（活力男声）", language = "zh-CN" },
    { id = "yukaimp", name = "俞老师（磁性男声）", language = "zh-CN" },
    { id = "jlshimp", name = "季老师（稳重男声）", language = "zh-CN" },
    { id = "lzliafp", name = "连连（可爱男童）", language = "zh-CN" },
    { id = "tangtang_boyfp", name = "堂堂（少年正太）", language = "zh-CN" },
    { id = "gdfanf_natong", name = "大芳（元气男孩）", language = "zh-CN" },
    { id = "zhilingfp", name = "林志玲（甜美女神）", language = "zh-CN" },
    { id = "zhilingfp_huankuai", name = "林志玲（欢快女神）", language = "zh-CN" },
    { id = "gdgm", name = "郭德纲（沉稳幽默）", language = "zh-CN" },
    { id = "zxcmp", name = "周星驰（风趣幽默）", language = "zh-CN" },
    { id = "geyoump", name = "葛优（淡定风趣）", language = "zh-CN" },
    { id = "lunaif_ctn", name = "晓健（粤语女声）", language = "zh-HK" },
    { id = "hchunf_ctn", name = "何春（粤语女声）", language = "zh-HK" },
    { id = "dayaof_csd", name = "大瑶（山东女声）", language = "zh-CN" },
    { id = "xjingf_cdb", name = "翠花（东北女声）", language = "zh-CN" },
    { id = "wqingf_csn", name = "文卿（四川女声）", language = "zh-CN" },
    { id = "xizhuf_cyu", name = "木兰（河南女声）", language = "zh-CN" },
    { id = "ppangf_csn", name = "胖胖（四川女声）", language = "zh-CN" },
    { id = "yezi1f_csh", name = "叶子（上海女声）", language = "zh-CN" },
    { id = "qfyanf_cmn", name = "清风颜（闽南女声）", language = "zh-CN" },
    { id = "brettmp", name = "布雷特（中英双语）", language = "zh-CN" },
    { id = "lucyfa", name = "小浩（中英双语）", language = "zh-CN" },
}

local function query_escape(value)
    return (tostring(value):gsub(".", function(char)
        local byte = string.byte(char)
        local safe = (byte >= 0x30 and byte <= 0x39)
            or (byte >= 0x41 and byte <= 0x5a)
            or (byte >= 0x61 and byte <= 0x7a)
            or byte == 0x2d or byte == 0x2e or byte == 0x5f or byte == 0x7e
        if safe then return char end
        return string.format("%%%02X", byte)
    end))
end

local function utf8_size(byte)
    if not byte then return nil end
    if byte <= 0x7f then return 1 end
    if byte >= 0xc2 and byte <= 0xdf then return 2 end
    if byte >= 0xe0 and byte <= 0xef then return 3 end
    if byte >= 0xf0 and byte <= 0xf4 then return 4 end
end

-- 在 UTF-8 字符边界分块，避免把一个字符切进两个 GET 请求。
local function split_text(text)
    local chunks = {}
    local offset = 1
    local total = 0
    while offset <= #text do
        local start = offset
        local count = 0
        while offset <= #text and count < chunk_chars do
            local size = utf8_size(string.byte(text, offset))
            if not size or offset + size - 1 > #text then
                error("朗读文本不是有效的 UTF-8")
            end
            for index = offset + 1, offset + size - 1 do
                local byte = string.byte(text, index)
                if byte < 0x80 or byte > 0xbf then
                    error("朗读文本不是有效的 UTF-8")
                end
            end
            offset = offset + size
            count = count + 1
            total = total + 1
            if total > max_text then
                error({ code = 2001, message = "朗读文本超过 4096 个字符" })
            end
        end
        chunks[#chunks + 1] = string.sub(text, start, offset - 1)
    end
    return chunks
end

-- 只返回公开且稳定的音色标识与展示信息。
local function voices(request)
    local requested_language = request and request.language
    local result = {}
    for _, voice in ipairs(voice_rows) do
        if not requested_language or requested_language == voice.language then
            result[#result + 1] = voice
        end
    end
    return result
end

local function is_mp3(data)
    if type(data) ~= "string" then return false end
    if data:sub(1, 3) == "ID3" then return true end
    local first, second, third = data:byte(1, 3)
    return #data >= 4 and first == 0xff and (second & 0xe0) == 0xe0
        and (second & 0x06) ~= 0 and (third & 0xf0) ~= 0xf0
end

-- 服务端 speed 数值越大语速越慢；固定为默认值，避免与播放器倍速混用。
local function synthesize(request)
    local text = request.text
    if type(text) ~= "string" or not text:match("%S") then
        error("朗读文本不能为空")
    end

    local selected
    for _, voice in ipairs(voice_rows) do
        if voice.id == request.voiceId and voice.language == request.language then
            selected = voice
            break
        end
    end
    if not selected then error("声音或语言无效") end

    local output = {}
    local size = 0
    local speed = "1"
    for _, part in ipairs(split_text(text)) do
        local url = endpoint
            .. "?voiceId=" .. query_escape(selected.id)
            .. "&text=" .. query_escape(part)
            .. "&speed=" .. speed
            .. "&volume=100&audioType=mp3&mp3Quality=high&sampleRate=16000"
        local response = lime.http.get(url)
        if response.status ~= 200 then
            error({ code = 2006, message = "思必驰合成失败，HTTP " .. tostring(response.status) })
        end
        local audio = response:bytes()
        if not is_mp3(audio) then
            error({ code = 2007, message = "思必驰未返回 MP3 音频" })
        end
        size = size + #audio
        if size > max_audio then
            error({ code = 2007, message = "思必驰返回音频超过 16 MiB" })
        end
        output[#output + 1] = audio
    end

    return { mimeType = "audio/mpeg", data = table.concat(output) }
end

local function test()
    local chinese = voices({ language = "zh-CN" })
    if #chinese == 0 then
        return {
            { entry = "voices", status = "failed", message = "未能读取思必驰中文音色" },
            { entry = "synthesize", status = "blocked", message = "需要可用的中文音色" },
        }
    end
    local ok, sound = pcall(synthesize, {
        text = "这是一段语音试听。",
        voiceId = chinese[1].id,
        language = chinese[1].language,
    })
    local audio_ok = ok and is_mp3(sound.data)
    return {
        { entry = "voices", status = "passed", message = "读取到 " .. tostring(#voice_rows) .. " 个思必驰音色" },
        { entry = "synthesize", status = audio_ok and "passed" or "failed", message = audio_ok and "收到思必驰 MP3 音频" or "思必驰合成失败" },
    }
end

return {
    kind = "Tts",
    apiVersion = 1,
    manifest = {
        name = "思必驰",
        package = "com.lime.ai.aispeech",
        version = "0.1.0",
        author = "ai",
        description = "使用思必驰公开匿名接口进行逐段合成",
    },
    requires = { "http" },

    capabilities = {
        voices = voices,
        synthesize = synthesize,
    },
    test = test,
}
