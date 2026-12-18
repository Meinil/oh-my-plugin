-- 火山翻译匿名 TTS 独立引擎。
-- 音色与请求字段来自 MultiTTS 公开语音包；接口直接按 JSON 返回 Base64 音频。
-- 不携带应用 Cookie、账号信息或伪造转发头。
local endpoint = "https://translate.volcengine.com/crx/tts/v1/"
local max_text = 4096
local chunk_chars = 500
local max_audio = 16 * 1024 * 1024
local headers = {
    ["Accept"] = "application/json",
    ["Content-Type"] = "application/json; charset=utf-8",
}

-- language 使用宿主识别的完整 locale；请求时按服务协议只发送主语言代码。
local voice_forest = {
    { label = "男童", children = {
        { id = "tts.other.BV050_streaming", name = "新新", language = "zh-CN" },
        { id = "tts.other.BV415_streaming", name = "林林", language = "zh-CN" },
        { id = "tts.other.BV153_streaming", name = "昆廷", language = "zh-CN" },
        { id = "tts.other.BV426_streaming", name = "懒小羊", language = "zh-CN" },
        { id = "tts.other.BV051_streaming", name = "萌宝", language = "zh-CN" },
        { id = "tts.other.BV061_streaming", name = "云亦", language = "zh-CN" },
        { id = "tts.other.BV063_streaming", name = "小海绵", language = "zh-CN" },
    } },
    { label = "男青年", children = {
        { id = "zh_male_rap", name = "嘻哈歌手", language = "zh-CN" },
        { id = "tts.other.BV008_streaming", name = "王松🦄", language = "zh-CN" },
        { id = "tts.other.BV056_streaming", name = "阳天", language = "zh-CN" },
        { id = "tts.other.BV414_streaming", name = "加布里埃尔", language = "zh-CN" },
        { id = "tts.other.BV401_streaming", name = "辰韦", language = "zh-CN" },
        { id = "tts.other.BV410_streaming", name = "林舟", language = "zh-CN" },
        { id = "tts.other.BV411_streaming", name = "温言", language = "zh-CN" },
        { id = "tts.other.BV156_streaming", name = "威廉", language = "zh-CN" },
        { id = "tts.other.BV159_streaming", name = "陆安", language = "zh-CN" },
        { id = "tts.other.BV142_streaming", name = "世文", language = "zh-CN" },
        { id = "tts.other.BV143_streaming", name = "千山", language = "zh-CN" },
        { id = "tts.other.BV130_streaming", name = "弗兰克", language = "zh-CN" },
        { id = "tts.other.BV120_streaming", name = "小陌", language = "zh-CN" },
        { id = "tts.other.BV107_streaming", name = "皓一", language = "zh-CN" },
        { id = "tts.other.BR001_streaming", name = "说唱小哥", language = "zh-CN" },
        { label = "方言", children = {
            { id = "tts.other.BV021_streaming", name = "乔治", language = "zh-CN" },
            { id = "tts.other.BV212_streaming", name = "凡达", language = "zh-CN" },
            { id = "tts.other.BV213_streaming", name = "广西表哥", language = "zh-CN" },
            { id = "tts.other.BV214_streaming", name = "牛哥", language = "zh-CN" },
            { id = "tts.other.BV215_streaming", name = "乔纳森", language = "zh-CN" },
            { id = "tts.other.BV219_streaming", name = "乔尔", language = "zh-CN" },
            { id = "tts.other.BV222_streaming", name = "阿伟", language = "zh-CN" },
            { id = "tts.other.BV227_streaming", name = "轮轮", language = "zh-CN" },
            { id = "tts.other.BV019_streaming", name = "重庆小伙", language = "zh-CN" },
        } },
    } },
    { label = "男中年", children = {
        { id = "tts.other.BV002_streaming", name = "莫远", language = "zh-CN" },
        { id = "tts.other.BV124_streaming", name = "本杰明", language = "zh-CN" },
        { id = "tts.other.BV419_streaming", name = "白枫", language = "zh-CN" },
        { id = "tts.other.BV701_streaming", name = "袁华", language = "zh-CN" },
        { id = "tts.other.BV144_streaming", name = "尼古拉斯", language = "zh-CN" },
        { id = "tts.other.BV182_streaming", name = "泽维尔", language = "zh-CN" },
        { id = "tts.other.BV185_streaming", name = "布莱恩", language = "zh-CN" },
        { id = "tts.other.BV408_streaming", name = "乐为", language = "zh-CN" },
        { id = "tts.other.BV417_streaming", name = "派派", language = "zh-CN" },
        { id = "tts.other.BV154_streaming", name = "理查德", language = "zh-CN" },
        { id = "tts.other.BV158_streaming", name = "解说陈老", language = "zh-CN" },
        { id = "tts.other.BV148_streaming", name = "奥利弗", language = "zh-CN" },
        { id = "tts.other.BV150_streaming", name = "帕特里克", language = "zh-CN" },
        { id = "tts.other.BV134_streaming", name = "艾萨克", language = "zh-CN" },
        { id = "tts.other.BV139_streaming", name = "杰克", language = "zh-CN" },
        { id = "tts.other.BV140_streaming", name = "凯文", language = "zh-CN" },
        { id = "tts.other.BV123_streaming", name = "应晖", language = "zh-CN" },
        { id = "tts.other.BV131_streaming", name = "格雷戈里", language = "zh-CN" },
        { id = "tts.other.BV129_streaming", name = "爱德华", language = "zh-CN" },
        { id = "tts.other.BV125_streaming", name = "查尔斯", language = "zh-CN" },
        { id = "tts.other.BV119_streaming", name = "神尊🦄", language = "zh-CN" },
        { id = "tts.other.BV033_streaming", name = "穆柔", language = "zh-CN" },
        { id = "tts.other.BV110_streaming", name = "斯蒂芬", language = "zh-CN" },
        { id = "tts.other.BV117_streaming", name = "亚瑟", language = "zh-CN" },
        { id = "tts.other.BV100_streaming", name = "沐明", language = "zh-CN" },
        { id = "tts.other.BV101_streaming", name = "文森特", language = "zh-CN" },
        { id = "tts.other.BV102_streaming", name = "闵晨", language = "zh-CN" },
        { id = "tts.other.BV006_streaming", name = "季辰", language = "zh-CN" },
        { id = "tts.other.BV012_streaming", name = "于辉", language = "zh-CN" },
        { id = "tts.other.BV003_streaming", name = "雅各布", language = "zh-CN" },
        { id = "tts.other.BV004_streaming", name = "高远", language = "zh-CN" },
        { id = "zh_male_xiaoming", name = "安小航", language = "zh-CN" },
        { id = "zh_male_zhubo", name = "安小振", language = "zh-CN" },
        { id = "zh_male_chunhou", name = "安小峰🦄", language = "zh-CN" },
        { label = "方言", children = {
            { id = "tts.other.BV026_streaming", name = "吴江", language = "zh-CN" },
        } },
    } },
    { label = "女童", children = {
        { id = "tts.other.BV207_streaming", name = "德博拉", language = "zh-CN" },
        { id = "tts.other.BV427_streaming", name = "艾琳", language = "zh-CN" },
        { id = "zh_female_story", name = "安小豆", language = "zh-CN" },
        { id = "tts.other.BV118_streaming", name = "克里斯蒂娜", language = "zh-CN" },
        { id = "tts.other.BV057_streaming", name = "萝拉", language = "zh-CN" },
    } },
    { label = "女青年", children = {
        { id = "zh_female_zhubo", name = "安小恩", language = "zh-CN" },
        { id = "tts.other.BV409_streaming", name = "海莉", language = "zh-CN" },
        { id = "tts.other.BV405_streaming", name = "微晴🦄", language = "zh-CN" },
        { id = "tts.other.BV406_streaming", name = "梦欣🦄", language = "zh-CN" },
        { id = "tts.other.BV412_streaming", name = "思月", language = "zh-CN" },
        { id = "tts.other.BV418_streaming", name = "雅薇", language = "zh-CN" },
        { id = "tts.other.BV428_streaming", name = "青青", language = "zh-CN" },
        { id = "tts.other.BV425_streaming", name = "黛玉", language = "zh-CN" },
        { id = "tts.other.BV700_V2_streaming", name = "灿灿", language = "zh-CN" },
        { id = "tts.other.BV407_streaming", name = "然月", language = "zh-CN" },
        { id = "tts.other.BV132_streaming", name = "海伦娜", language = "zh-CN" },
        { id = "tts.other.BV300_streaming", name = "艾琳", language = "zh-CN" },
        { id = "tts.other.BV301_streaming", name = "菲奥娜", language = "zh-CN" },
        { id = "tts.other.BV402_streaming", name = "乐悠", language = "zh-CN" },
        { id = "tts.other.BV155_streaming", name = "乌苏拉", language = "zh-CN" },
        { id = "tts.other.BV183_streaming", name = "温妮", language = "zh-CN" },
        { id = "tts.other.BV184_streaming", name = "泽拉", language = "zh-CN" },
        { id = "tts.other.BV200_streaming", name = "卡米拉", language = "zh-CN" },
        { id = "tts.other.BV201_streaming", name = "戴安娜", language = "zh-CN" },
        { id = "tts.other.BV202_streaming", name = "艾琳", language = "zh-CN" },
        { id = "tts.other.BV203_streaming", name = "芬妮", language = "zh-CN" },
        { id = "tts.other.BV204_streaming", name = "阿比盖尔", language = "zh-CN" },
        { id = "tts.other.BV205_streaming", name = "布兰卡", language = "zh-CN" },
        { id = "tts.other.BV206_streaming", name = "克莱尔", language = "zh-CN" },
        { id = "tts.other.BV180_streaming", name = "维多利亚", language = "zh-CN" },
        { id = "tts.other.BV149_streaming", name = "瑞秋", language = "zh-CN" },
        { id = "tts.other.BV151_streaming", name = "苏菲亚", language = "zh-CN" },
        { id = "tts.other.BV145_streaming", name = "奥利维亚", language = "zh-CN" },
        { id = "tts.other.BV147_streaming", name = "奎因", language = "zh-CN" },
        { id = "tts.other.BV137_streaming", name = "莉莉安", language = "zh-CN" },
        { id = "tts.other.BV141_streaming", name = "娜塔莎", language = "zh-CN" },
        { id = "tts.other.BV133_streaming", name = "艾莎", language = "zh-CN" },
        { id = "tts.other.BV136_streaming", name = "凯瑟琳", language = "zh-CN" },
        { id = "tts.other.BV122_streaming", name = "艾米丽", language = "zh-CN" },
        { id = "tts.other.BV128_streaming", name = "格蕾丝", language = "zh-CN" },
        { id = "tts.other.BV064_streaming", name = "心怡", language = "zh-CN" },
        { id = "tts.other.BV113_streaming", name = "楠风", language = "zh-CN" },
        { id = "tts.other.BV115_streaming", name = "冷沂", language = "zh-CN" },
        { id = "tts.other.BV116_streaming", name = "布丽姬特", language = "zh-CN" },
        { id = "tts.other.BV108_streaming", name = "小池", language = "zh-CN" },
        { id = "tts.other.BV104_streaming", name = "木曦", language = "zh-CN" },
        { label = "方言", children = {
            { id = "tts.other.BV025_streaming", name = "仙玉", language = "zh-CN" },
            { id = "zh_female_sichuan", name = "安小晴", language = "zh-CN" },
            { id = "tts.other.BV020_streaming", name = "二丫", language = "zh-CN" },
            { id = "tts.other.BV211_streaming", name = "艾琳", language = "zh-CN" },
            { id = "tts.other.BV216_streaming", name = "布兰卡", language = "zh-CN" },
            { id = "tts.other.BV217_streaming", name = "美芝", language = "zh-CN" },
            { id = "tts.other.BV218_streaming", name = "克莱尔", language = "zh-CN" },
            { id = "tts.other.BV221_streaming", name = "美丫", language = "zh-CN" },
            { id = "tts.other.BV226_streaming", name = "妹陀", language = "zh-CN" },
            { id = "tts.other.BV423_streaming", name = "和花", language = "zh-CN" },
            { id = "tts.other.BV424_streaming", name = "香果", language = "zh-CN" },
        } },
        { id = "zh_female_qingxin", name = "安小雅🦄", language = "zh-CN" },
        { id = "tts.other.BV001_streaming", name = "祁柔🦄", language = "zh-CN" },
        { id = "tts.other.BV005_streaming", name = "酒儿🦄", language = "zh-CN" },
        { id = "tts.other.BV007_streaming", name = "初晴", language = "zh-CN" },
        { id = "tts.other.BV010_streaming", name = "芬妮", language = "zh-CN" },
    } },
    { label = "女中年", children = {
        { id = "tts.other.BV011_streaming", name = "冰冰", language = "zh-CN" },
        { id = "tts.other.BV034_streaming", name = "白柳", language = "zh-CN" },
        { id = "tts.other.BV302_streaming", name = "格洛丽亚", language = "zh-CN" },
        { id = "tts.other.BV403_streaming", name = "阿月", language = "zh-CN" },
        { id = "tts.other.BV109_streaming", name = "小程", language = "zh-CN" },
        { id = "tts.other.BV114_streaming", name = "阿曼达", language = "zh-CN" },
        { id = "tts.other.BV121_streaming", name = "丹妮尔", language = "zh-CN" },
        { id = "tts.other.BV126_streaming", name = "芙蕾雅", language = "zh-CN" },
        { id = "tts.other.BV135_streaming", name = "杰西卡", language = "zh-CN" },
        { id = "tts.other.BV146_streaming", name = "帕梅拉", language = "zh-CN" },
        { id = "tts.other.BV152_streaming", name = "特蕾莎", language = "zh-CN" },
        { id = "tts.other.BV157_streaming", name = "王姨", language = "zh-CN" },
        { label = "方言", children = {
            { id = "tts.other.BV210_streaming", name = "佟姐", language = "zh-CN" },
            { id = "tts.other.BV223_streaming", name = "德博拉", language = "zh-CN" },
        } },
    } },
    { id = "tts.other.BV028_streaming", name = "BV028", language = "en-US" },
    { id = "tts.other.BV029_streaming", name = "BV029", language = "en-US" },
    { id = "tts.other.BV030_streaming", name = "BV030", language = "en-US" },
    { id = "tts.other.BV031_streaming", name = "BV031", language = "en-US" },
    { id = "tts.other.BV040_streaming", name = "Sweetea", language = "en-GB" },
    { id = "tts.other.BV060_streaming", name = "BV060", language = "en-US" },
    { id = "tts.other.BV062_streaming", name = "BV062", language = "en-US" },
    { id = "tts.other.BV066_streaming", name = "BV066", language = "en-US" },
    { id = "tts.other.BV067_streaming", name = "BV067", language = "en-US" },
    { id = "tts.other.BV071_streaming", name = "BV071", language = "en-US" },
    { id = "tts.other.BV072_streaming", name = "BV072", language = "en-US" },
    { id = "tts.other.BV076_streaming", name = "BV076", language = "en-US" },
    { id = "tts.other.BV077_streaming", name = "BV077", language = "en-US" },
    { id = "tts.other.BV080_streaming", name = "BV080", language = "en-US" },
    { id = "tts.other.BV084_streaming", name = "BV084", language = "en-US" },
    { id = "tts.other.BV127_streaming", name = "BV127", language = "en-US" },
    { id = "tts.other.BV138_streaming", name = "Nancy", language = "en-US" },
    { id = "tts.other.BV161_streaming", name = "BV161", language = "en-US" },
    { id = "tts.other.BV162_streaming", name = "BV162", language = "en-US" },
    { id = "tts.other.BV163_streaming", name = "BV163", language = "en-US" },
    { id = "tts.other.BV164_streaming", name = "BV164", language = "en-US" },
    { id = "tts.other.BV165_streaming", name = "BV165", language = "en-US" },
    { id = "tts.other.BV166_streaming", name = "BV166", language = "en-US" },
    { id = "tts.other.BV167_streaming", name = "BV167", language = "en-US" },
    { id = "tts.other.BV168_streaming", name = "BV168", language = "en-US" },
    { id = "tts.other.BV170_streaming", name = "BV170", language = "en-US" },
    { id = "tts.other.BV171_streaming", name = "BV171", language = "en-US" },
    { id = "tts.other.BV172_streaming", name = "BV172", language = "en-US" },
    { id = "tts.other.BV173_streaming", name = "BV173", language = "en-US" },
    { id = "tts.other.BV174_streaming", name = "BV174", language = "en-US" },
    { id = "tts.other.BV175_streaming", name = "BV175", language = "en-US" },
    { id = "tts.other.BV190_streaming", name = "BV190", language = "en-US" },
    { id = "tts.other.BV191_streaming", name = "BV191", language = "en-US" },
    { id = "tts.other.BV192_streaming", name = "BV192", language = "en-US" },
    { id = "tts.other.BV421_streaming", name = "思安", language = "en-US" },
    { id = "tts.other.BV500_streaming", name = "BV500", language = "en-US" },
    { id = "tts.other.BV502_streaming", name = "Gloria", language = "en-US" },
    { id = "tts.other.BV503_streaming", name = "朱丽", language = "en-US" },
    { id = "tts.other.BV504_streaming", name = "罗为", language = "en-US" },
    { id = "tts.other.BV505_streaming", name = "Cara", language = "en-US" },
    { id = "tts.other.BV506_streaming", name = "Tune", language = "en-US" },
    { id = "tts.other.BV507_streaming", name = "BV507", language = "en-US" },
    { id = "tts.other.BV508_streaming", name = "BV508", language = "en-US" },
    { id = "tts.other.BV510_streaming", name = "BV510", language = "en-US" },
    { id = "tts.other.BV511_streaming", name = "Bella", language = "en-US" },
    { id = "tts.other.BV512_streaming", name = "BV512", language = "en-US" },
    { id = "tts.other.BV513_streaming", name = "BV513", language = "en-US" },
    { id = "tts.other.BV514_streaming", name = "BV514", language = "en-US" },
    { id = "tts.other.BV515_streaming", name = "BV515", language = "en-US" },
    { id = "tts.other.BV530_streaming", name = "Majy", language = "pt-PT" },
    { id = "tts.other.BV540_streaming", name = "BV540", language = "en-US" },
    { id = "tts.other.BV541_streaming", name = "BV541", language = "en-US" },
    { id = "tts.other.BV545_streaming", name = "BV545", language = "en-US" },
    { id = "tts.other.BV546_streaming", name = "BV546", language = "en-US" },
    { id = "tts.other.BV562_streaming", name = "BV562", language = "en-US" },
    { id = "tts.other.BV565_streaming", name = "BV565", language = "en-US" },
    { id = "tts.other.BV566_streaming", name = "BV566", language = "en-US" },
    { id = "tts.other.BV567_streaming", name = "BV567", language = "en-US" },
    { id = "tts.other.BV602_streaming", name = "BV602", language = "en-US" },
    { id = "tts.other.BV603_streaming", name = "BV603", language = "en-US" },
    { id = "tts.other.BV700_streaming", name = "BV700", language = "en-US" },
    { id = "en_male_adam", name = "Adam", language = "en-US" },
    { id = "tts.other.BV027_streaming", name = "Fanny", language = "en-US" },
    { id = "en_male_bob", name = "Bob", language = "en-US" },
    { id = "tts.other.BV032_TOBI_streaming", name = "British-F", language = "en-GB" },
    { id = "tts.other.BV516_streaming", name = "Darcy", language = "en-AU" },
    { id = "en_female_sarah", name = "Sarah", language = "en-AU" },
    { id = "tts.other.BR002_streaming", name = "Rapper", language = "en-US" },
    { id = "jp_male_satoshi", name = "Satoshi", language = "ja-JP" },
    { id = "jp_female_mai", name = "Mai", language = "ja-JP" },
    { id = "kr_male_gye", name = "Gye", language = "ko-KR" },
    { id = "tts.other.BV059_streaming", name = "秀妍", language = "ko-KR" },
    { id = "es_male_george", name = "George", language = "es-ES" },
    { id = "tts.other.BV065_streaming", name = "Sunny", language = "es-ES" },
    { id = "pt_female_alice", name = "Alice", language = "pt-PT" },
    { id = "tts.other.BV531_streaming", name = "Tam", language = "pt-PT" },
    { id = "id_female_noor", name = "Noor", language = "id-ID" },
    { id = "tts.other.BV160_streaming", name = "Indonesian-M", language = "id-ID" },
    { id = "de_female_sophie", name = "Sophie", language = "de-DE" },
    { id = "fr_male_enzo", name = "Enzo", language = "fr-FR" },
    { id = "tts.other.BV078_streaming", name = "French-F", language = "fr-FR" },
    { id = "tts.other.BV092_streaming", name = "Malay-F", language = "ms-MY" },
    { id = "tts.other.BV075_streaming", name = "Vietnamese-M", language = "vi-VN" },
    { id = "tts.other.BV074_streaming", name = "Vietnamese-F", language = "vi-VN" },
    { id = "tts.other.BV068_streaming", name = "Russian-F", language = "ru-RU" },
    { id = "tts.other.BV083_streaming", name = "Turkish-M", language = "tr-TR" },
    { id = "tts.other.BV087_streaming", name = "Italian-M", language = "it-IT" },
    { id = "tts.other.BV570_streaming", name = "Arabic-M", language = "ar-SA" },
    { id = "tts.other.BV016_streaming", name = "BV016", language = "ja-JP" },
    { id = "tts.other.BV017_streaming", name = "BV017", language = "ja-JP" },
    { id = "tts.other.BV018_streaming", name = "BV018", language = "ja-JP" },
    { id = "tts.other.BV022_streaming", name = "BV022", language = "zh-CN" },
    { id = "tts.other.BV023_streaming", name = "BV023", language = "zh-CN" },
    { id = "tts.other.BV024_streaming", name = "BV024", language = "zh-CN" },
    { id = "tts.other.BV520_streaming", name = "琴音", language = "ja-JP" },
    { id = "tts.other.BV521_streaming", name = "小兰", language = "ja-JP" },
    { id = "tts.other.BV522_streaming", name = "春奈", language = "ja-JP" },
    { id = "tts.other.BV523_streaming", name = "BV523", language = "zh-CN" },
    { id = "tts.other.BV524_streaming", name = "星夜", language = "ja-JP" },
    { id = "tts.other.BV525_streaming", name = "BV525", language = "zh-CN" },
    { id = "tts.other.BV528_streaming", name = "BV528", language = "zh-CN" },
}

local voice_by_id = {}
local voice_count = 0
local first_chinese
local function index_voices(nodes)
    for _, node in ipairs(nodes) do
        if node.children then
            index_voices(node.children)
        else
            voice_by_id[node.id] = node
            voice_count = voice_count + 1
            if not first_chinese and node.language == "zh-CN" then
                first_chinese = node
            end
        end
    end
end
index_voices(voice_forest)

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

local function limit_end(text, start)
    local position = start
    for _ = 1, chunk_chars do
        if position > #text then break end
        position = position + utf8_width(text, position)
    end
    return math.min(position, #text + 1)
end

-- 单次请求最多 500 个 Unicode 码点，优先在标点或空白处分段。
local function split_text(value)
    local text = trim(tostring(value or ""):gsub("[%z\1-\8\11\12\14-\31]", " "))
    if text == "" then error({ code = 2001, message = "火山翻译朗读文本为空" }) end

    local position, total = 1, 0
    while position <= #text do
        position = position + utf8_width(text, position)
        total = total + 1
    end
    if total > max_text then error({ code = 2001, message = "朗读文本超过 4096 个字符" }) end

    local parts, start = {}, 1
    while start <= #text do
        local hard_stop = limit_end(text, start)
        local stop = hard_stop
        if hard_stop <= #text then
            local cursor, soft_stop = start, nil
            while cursor < hard_stop do
                local width = utf8_width(text, cursor)
                local character = text:sub(cursor, cursor + width - 1)
                local byte = text:byte(cursor)
                if punctuation[character] or (byte and byte <= 0x20) then soft_stop = cursor + width end
                cursor = cursor + width
            end
            if soft_stop then stop = soft_stop end
        end
        local part = trim(text:sub(start, stop - 1))
        if part ~= "" then parts[#parts + 1] = part end
        start = stop
    end
    return parts
end

local function decode_base64(value, remaining)
    if type(value) ~= "string" or #value % 4 ~= 0 or not value:match("^[A-Za-z0-9+/]+=?=?$") then
        error({ code = 2007, message = "火山翻译返回的音频 Base64 无效" })
    end
    local padding = #value - #(value:gsub("=+$", ""))
    if #value * 3 / 4 - padding > remaining then
        error({ code = 2007, message = "火山翻译音频超过 16 MiB" })
    end
    local output = {}
    for position = 1, #value, 4 do
        local characters = value:sub(position, position + 3)
        local first = base64_values[characters:sub(1, 1)]
        local second = base64_values[characters:sub(2, 2)]
        local third = characters:sub(3, 3) == "=" and 0 or base64_values[characters:sub(3, 3)]
        local fourth = characters:sub(4, 4) == "=" and 0 or base64_values[characters:sub(4, 4)]
        if not first or not second or third == nil or fourth == nil then
            error({ code = 2007, message = "火山翻译返回的音频 Base64 包含非法字符" })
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

local function audio_kind(data)
    if type(data) ~= "string" then return nil end
    if #data >= 12 and data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WAVE" then
        return "audio/wav"
    end
    if data:sub(1, 3) == "ID3" then return "audio/mpeg" end
    local first, second, third = data:byte(1, 3)
    if #data >= 4 and first == 0xff and (second & 0xe0) == 0xe0
        and (second & 0x06) ~= 0 and (third & 0xf0) ~= 0xf0 then
        return "audio/mpeg"
    end
    return nil
end

-- 取出 WAV 的 fmt 与 PCM data；多段响应只拼接 PCM，重新生成单个 RIFF 头。
local function parse_wav(data)
    local position = 13
    local format, pcm = nil, {}
    while position + 7 <= #data do
        local chunk_id = data:sub(position, position + 3)
        local size = string.unpack("<I4", data, position + 4)
        local content_start = position + 8
        local content_stop = content_start + size - 1
        if content_stop > #data then
            error({ code = 2007, message = "火山翻译返回的 WAV 数据块不完整" })
        end
        if chunk_id == "fmt " then
            format = data:sub(content_start, content_stop)
        elseif chunk_id == "data" then
            pcm[#pcm + 1] = data:sub(content_start, content_stop)
        end
        position = content_start + size
        if size % 2 == 1 then position = position + 1 end
    end
    if not format or #pcm == 0 then
        error({ code = 2007, message = "火山翻译返回的 WAV 缺少格式或音频数据" })
    end
    return format, table.concat(pcm)
end

local function build_wav(format, pcm)
    local format_padding = #format % 2 == 1 and "\0" or ""
    local riff_size = 4 + 8 + #format + #format_padding + 8 + #pcm
    return "RIFF" .. string.pack("<I4", riff_size) .. "WAVE"
        .. "fmt " .. string.pack("<I4", #format) .. format .. format_padding
        .. "data" .. string.pack("<I4", #pcm) .. pcm
end

local function request_audio(voice, text, remaining)
    local language = voice.language:match("^([^-]+)")
    if not language then error({ code = 2007, message = "火山翻译音色语言无效" }) end
    local body = lime.json.encode({
        speaker = voice.id,
        language = language,
        text = text,
    })
    local response = lime.http.post(endpoint, body, headers)
    if response.status < 200 or response.status >= 300 then
        error({ code = 2006, message = "火山翻译语音请求失败，HTTP " .. tostring(response.status) })
    end
    local ok, payload = pcall(lime.json.decode, response:text())
    if not ok or type(payload) ~= "table" then
        error({ code = 2007, message = "火山翻译响应不是有效 JSON" })
    end
    local base = payload.base_resp
    if type(base) ~= "table" or base.status_code ~= 0 then
        local message = type(base) == "table" and tostring(base.status_message or "") or ""
        error({ code = 2007, message = "火山翻译服务返回错误：" .. message })
    end
    local audio = payload.audio
    if type(audio) ~= "table" or type(audio.data) ~= "string" then
        error({ code = 2007, message = "火山翻译响应缺少音频字段" })
    end
    local data = decode_base64(audio.data, remaining)
    local kind = audio_kind(data)
    if not kind then error({ code = 2007, message = "火山翻译返回的数据不是 WAV 或 MP3" }) end
    return kind, data
end

local function voices(_request)
    return voice_forest
end

local function synthesize(request)
    if type(request) ~= "table" then error({ code = 2001, message = "火山翻译请求无效" }) end
    local voice = voice_by_id[request.voiceId]
    if not voice then error({ code = 2001, message = "火山翻译音色不存在" }) end
    if request.language and request.language ~= voice.language then
        error({ code = 2001, message = "火山翻译音色和语言不匹配" })
    end
    local parts = split_text(request.text)
    local kind, format, output, size = nil, nil, {}, 0
    for _, text in ipairs(parts) do
        local part_kind, audio = request_audio(voice, text, max_audio - size)
        if kind and kind ~= part_kind then
            error({ code = 2007, message = "火山翻译同一音色返回了混合音频格式" })
        end
        kind = part_kind
        size = size + #audio
        if size > max_audio then error({ code = 2007, message = "火山翻译音频超过 16 MiB" }) end
        if kind == "audio/wav" then
            local part_format, pcm = parse_wav(audio)
            if format and format ~= part_format then
                error({ code = 2007, message = "火山翻译分段 WAV 格式不一致" })
            end
            format = part_format
            output[#output + 1] = pcm
        else
            output[#output + 1] = audio
        end
    end

    if kind == "audio/wav" then
        return { mimeType = "audio/wav", data = build_wav(format, table.concat(output)) }
    end
    return { mimeType = "audio/mpeg", data = table.concat(output) }
end

local function test()
    if not first_chinese then
        return {
            { entry = "voices", status = "failed", message = "未能读取火山翻译中文音色" },
            { entry = "synthesize", status = "blocked", message = "需要可用的中文音色" },
        }
    end
    local ok, sound = pcall(synthesize, {
        text = "这是一段语音试听。",
        voiceId = first_chinese.id,
        language = first_chinese.language,
    })
    local audio_ok = ok and audio_kind(sound.data) == sound.mimeType
    return {
        { entry = "voices", status = "passed", message = "读取到 " .. tostring(voice_count) .. " 个火山翻译音色" },
        { entry = "synthesize", status = audio_ok and "passed" or "failed",
            message = audio_ok and "收到火山翻译音频" or "火山翻译合成失败" },
    }
end

return {
    kind = "Tts",
    apiVersion = 1,
    manifest = {
        name = "火山翻译",
        package = "com.lime.ai.volc-translate",
        version = "0.1.0",
        author = "ai",
        logo = "https://p3-scmimg.bytescm.com/tos-cn-i-rn3s1tazwm/lab/mt-portal/mt-portal-fe/static/image/favicon.8a2e2043.ico~tplv-rn3s1tazwm-resize:0:0:q80.image",
        description = "使用火山翻译公开匿名接口逐段合成",
    },
    requires = { "http", "json" },

    capabilities = {
        voices = voices,
        synthesize = synthesize,
    },
    test = test,
}
