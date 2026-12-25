-- 将该文件导入 Lime 的插件管理即可添加 WebDAV 备份介质。
local form_key = "connection"
local xml_body = [[<?xml version="1.0" encoding="utf-8"?>
<D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/><D:getcontentlength/><D:getlastmodified/></D:prop></D:propfind>]]

local function encode_segment(text)
    return (text:gsub("[^A-Za-z0-9._~-]", function(char)
        return string.format("%%%02X", char:byte())
    end))
end

local function trim(text)
    return (text or ""):match("^%s*(.-)%s*$")
end

local function endpoint_url(value)
    return (trim(value):gsub("/+$", ""):gsub("^([%a]+)://", function(scheme)
        return scheme:lower() .. "://"
    end))
end

local function connection(form)
    local endpoint = endpoint_url(form.endpoint)
    local username = trim(form.username)
    local password = form.password
    if not endpoint:match("^https?://[^/]+") or endpoint:find("[?#%s]") then
        return nil, "请输入有效的 HTTP 或 HTTPS 服务地址"
    end
    if username == "" or username:find(":") or not password or password == "" then
        return nil, "请输入有效的 WebDAV 用户名和密码"
    end
    local parts = {}
    for part in trim(form.directory):gmatch("[^/]+") do
        if part == "." or part == ".." or part:find("[\\%z%c]") then
            return nil, "备份目录包含无效路径段"
        end
        parts[#parts + 1] = encode_segment(part)
    end
    return {
        endpoint = endpoint .. "/",
        username = username,
        authorization = "Basic " .. lime.crypto.base64Encode(username .. ":" .. password),
        segments = parts,
        directory = trim(form.directory) == "" and "/" or trim(form.directory),
    }
end

local function saved()
    local fields = {}
    for _, key in ipairs({"endpoint", "username", "password", "directory"}) do
        fields[key] = lime.storage.get(form_key .. ":" .. key)
    end
    return connection(fields)
end

local function request(transport, config, method, url, fields)
    local options = fields or {}
    options.method, options.url = method, url
    options.headers = options.headers or {}
    options.headers.Authorization = config.authorization
    return transport:request(options)
end

local function success(response)
    return response.status >= 200 and response.status < 300
end

local function status_error(response)
    if response.status == 401 then return "WebDAV 认证失败，请重新输入账号和密码" end
    if response.status == 403 then return "WebDAV 无权执行此操作" end
    if response.status == 404 then return "WebDAV 文件或目录不存在" end
    return "WebDAV 返回 HTTP " .. response.status
end

local entities = {amp = "&", lt = "<", gt = ">", quot = '"', apos = "'"}
local function unescape(value)
    return (trim(value):gsub("&([^;]+);", function(entity)
        if entities[entity] then return entities[entity] end
        local code = entity:sub(1, 2) == "#x" and tonumber(entity:sub(3), 16)
            or entity:sub(1, 1) == "#" and tonumber(entity:sub(2), 10)
        if code and code > 0 and code <= 0x10ffff and (code < 0xd800 or code > 0xdfff) then
            return utf8.char(code)
        end
        return ""
    end))
end

local function responses(xml)
    if not xml or xml:lower():find("<!doctype", 1, true) then
        error("WebDAV 返回了无效的目录文档")
    end
    local plain = xml:gsub("<!%-%-.-%-%->", ""):gsub("(<[/]?)[%w_.-]+:([%w_.-]+)", "%1%2")
    if not plain:find("<multistatus[%s>]") or not plain:find("</multistatus%s*>") then
        error("WebDAV 返回了无效的目录文档")
    end
    local result = {}
    for node in plain:gmatch("<response%f[%s>][^>]*>(.-)</response%s*>") do
        local href = unescape(node:match("<href%s*>(.-)</href%s*>"))
        local item = { href = href }
        for propstat in node:gmatch("<propstat%s*>(.-)</propstat%s*>") do
            if (propstat:match("<status%s*>(.-)</status%s*>") or ""):match("%s200%s") then
                item.collection = item.collection or propstat:find("<collection[%s/>]") ~= nil
                item.size = item.size or tonumber(propstat:match("<getcontentlength%s*>(%d+)</getcontentlength%s*>"))
                item.modified = item.modified or propstat:match("<getlastmodified%s*>(.-)</getlastmodified%s*>")
            end
        end
        if href ~= "" then result[#result + 1] = item end
    end
    return result
end

local function propfind(transport, config, url, depth)
    local response = request(transport, config, "PROPFIND", url, {
        headers = {Depth = tostring(depth), ["Content-Type"] = "application/xml"},
        body = xml_body,
    })
    if response.status == 207 then return responses(response.text), response end
    return nil, response
end

local function directory_url(config, count)
    local path = table.concat(config.segments, "/", 1, count or #config.segments)
    return config.endpoint .. (path == "" and "" or path .. "/")
end

local function resolve_directory(transport, config, url)
    local nodes, response = propfind(transport, config, url, 0)
    if response.status == 404 then return false end
    if not nodes then error(status_error(response)) end
    for _, item in ipairs(nodes) do
        local link = transport:resolveUrl(url, item.href)
        if link and item.collection and link:gsub("/+$", "") == url:gsub("/+$", "") then
            return true
        end
    end
    return false
end

local function create_directory(transport, config)
    for depth = 1, #config.segments do
        local url = directory_url(config, depth)
        if not resolve_directory(transport, config, url) then
            local created = request(transport, config, "MKCOL", url)
            if not success(created) and not (created.status == 405 and resolve_directory(transport, config, url)) then
                error(status_error(created))
            end
        end
    end
end

local function backup_name(id)
    if type(id) ~= "string" or #id ~= 32 or not id:match("^[0-9a-f]+$") then
        error("WebDAV 备份标识无效")
    end
    return "lime-" .. id .. ".zip"
end

local function list_objects(transport, config, url)
    local nodes, response = propfind(transport, config, url, 1)
    if not nodes then error(status_error(response)) end
    local objects, seen = {}, {}
    local directory = assert(transport:resolveUrl(url, "./"))
    for _, item in ipairs(nodes) do
        local absolute = transport:resolveUrl(url, item.href)
        if absolute and not item.collection and absolute:sub(1, #directory) == directory then
            local name = absolute:sub(#directory + 1)
            local id = name:match("^lime%-([0-9a-f]+)%.zip$")
            if id and #id == 32 and not seen[id] then
                seen[id] = true
                objects[#objects + 1] = {id = id, backupId = id, fileName = name, size = item.size, updatedAt = item.modified}
            end
        end
    end
    return objects
end

local function access(transport, config, url)
    local objects = list_objects(transport, config, url)
    local can_read = true
    if #objects > 0 then
        local object_url = url .. objects[1].fileName
        local sample = request(transport, config, "HEAD", object_url)
        if sample.status == 405 or sample.status == 501 then
            sample = request(transport, config, "GET", object_url, {
                headers = {Range = "bytes=0-0"}, receive = {mode = "digest"},
            })
        end
        can_read = success(sample)
    end
    local nonce = transport:newId()
    local temp = url .. ".lime-probe-" .. nonce .. ".part"
    local moved = url .. ".lime-probe-" .. nonce .. ".moved"
    local result = request(transport, config, "PUT", temp, {
        body = "lime", headers = {["If-None-Match"] = "*"}, temporary = true,
    })
    if success(result) then
        result = request(transport, config, "MOVE", temp, {
            headers = {Destination = moved, Overwrite = "F"}, temporary = true,
        })
    end
    return {status = "access", canList = true, canRead = can_read, canWrite = success(result),
        writeError = not success(result) and status_error(result) or nil}
end

local months = {Jan = "01", Feb = "02", Mar = "03", Apr = "04", May = "05", Jun = "06",
    Jul = "07", Aug = "08", Sep = "09", Oct = "10", Nov = "11", Dec = "12"}
local function modified_key(date)
    local day, month, year, time = (date or ""):match("(%d%d?) (%a%a%a) (%d%d%d%d) (%d%d:%d%d:%d%d)")
    if not year or not months[month] then return "" end
    return year .. months[month] .. string.format("%02d", tonumber(day)) .. time
end

local function list_page(transport, config, url, cursor)
    local all = list_objects(transport, config, url)
    table.sort(all, function(a, b)
        local left, right = modified_key(a.updatedAt), modified_key(b.updatedAt)
        if left == right then return a.id < b.id end
        return left > right
    end)
    local first = 1
    if cursor then
        first = nil
        for index, object in ipairs(all) do
            if object.id == cursor then first = index + 1; break end
        end
        if not first then error("备份列表已变化，请重新加载") end
    end
    local objects, last = {}, math.min(first + 19, #all)
    for index = first, last do
        local object = all[index]
        local response = request(transport, config, "GET", url .. object.fileName, {
            headers = {Range = "bytes=-65557"}, receive = {mode = "zipComment"},
        })
        if response.text and response.text ~= "" then
            local ok, metadata = pcall(lime.json.decode, response.text)
            if ok and type(metadata) == "table" and metadata.backupId == object.backupId then
                object.metadata = metadata
            end
        end
        objects[#objects + 1] = object
    end
    return {status = "page", objects = objects, nextCursor = last < #all and all[last].id or nil}
end

local function publish(transport, config, url, operation)
    local name = backup_name(operation.backupId)
    local final = url .. name
    local object = { id = operation.backupId, backupId = operation.backupId, fileName = name, size = operation.size }
    local function verify()
        local existing = request(transport, config, "GET", final, {receive = {mode = "digest"}})
        if existing.status == 404 then return nil end
        if not success(existing) then error(status_error(existing)) end
        if existing.sha256 == operation.sha256 and existing.size == operation.size then
            return {status = "published", object = object}
        end
        return {status = "conflict"}
    end
    local published = verify()
    if published then return published end
    local temp = url .. ".lime-" .. transport:newId() .. ".part"
    local put = request(transport, config, "PUT", temp, {
        headers = {["If-None-Match"] = "*", ["Content-Type"] = "application/zip"},
        upload = {offset = 0, length = operation.size}, temporary = true,
    })
    if not success(put) then error(status_error(put)) end
    local ok, moved = pcall(request, transport, config, "MOVE", temp, {
        headers = {Destination = final, Overwrite = "F"},
    })
    if ok and success(moved) then return {status = "published", object = object} end
    if not ok or moved.status == 409 or moved.status == 412 then
        local found = verify()
        if found then return found end
    end
    error(ok and status_error(moved) or "发布响应中断，可重试本次备份")
end

local function with_session(operation)
    local config = saved()
    if not config then return nil, {status = "authorizationRequired"} end
    if operation.session ~= "webdav" then error("WebDAV 会话无效") end
    return config, directory_url(config)
end

local function with_location(operation)
    local config, url_or_err = with_session(operation)
    if not config then return nil, url_or_err end
    if operation.location ~= url_or_err then error("WebDAV 备份位置已变化，请重试") end
    return config, url_or_err
end

local function backup_connect(_operation)
    if not saved() then return {status = "authorizationRequired"} end
    return {status = "connected", session = "webdav"}
end

local function backup_disconnect(_operation)
    return {status = "disconnected"}
end

local function backup_resolve_location(operation)
    local config, url = with_session(operation)
    if not config then return url end
    if not resolve_directory(operation.transfer, config, url) then
        return {status = "missingLocation"}
    end
    return {status = "location", id = url, displayName = config.directory}
end

local function backup_create_location(operation)
    local config, url = with_session(operation)
    if not config then return url end
    create_directory(operation.transfer, config)
    return {status = "location", id = url, displayName = config.directory}
end

local function backup_check_access(operation)
    local config, url = with_location(operation)
    if not config then return url end
    return access(operation.transfer, config, url)
end

local function backup_list(operation)
    local config, url = with_location(operation)
    if not config then return url end
    return list_page(operation.transfer, config, url, operation.cursor)
end

local function backup_publish(operation)
    local config, url = with_location(operation)
    if not config then return url end
    return publish(operation.transfer, config, url, operation)
end

local function backup_retrieve(operation)
    local config, url = with_location(operation)
    if not config then return url end
    local response = request(operation.transfer, config, "GET", url .. backup_name(operation.objectId), {
        receive = {mode = "archive", offset = 0},
    })
    if not success(response) then error(status_error(response)) end
    return {status = "retrieved"}
end

local settings_items = {{
    id = form_key, type = "dialog", name = "WebDAV 连接", icon = "Cloud",
    fields = {
        {id = "endpoint", type = "input", name = "服务地址", required = true},
        {id = "username", type = "input", name = "用户名", required = true},
        {id = "password", type = "input", inputType = "password", name = "密码或应用专用密码", required = true},
        {id = "directory", type = "input", name = "备份目录", required = true, default = "/"},
    },
    buttons = {
        {id = "test", action = "test", name = "测试连接"},
        {id = "save", action = "save", name = "保存"},
    },
}}

local function settings_action(operation)
    local args = operation.data
    if args.__storedSecrets and args.__storedSecrets.password then
        local old_endpoint = endpoint_url(lime.storage.get(form_key .. ":endpoint"))
        local endpoint = endpoint_url(args.endpoint)
        if old_endpoint ~= endpoint or trim(lime.storage.get(form_key .. ":username")) ~= trim(args.username) then
            return {ok = false, message = "地址或账号已变更，请重新填写密码"}
        end
    end
    local config, message = connection(args)
    if not config then return {ok = false, message = message} end
    local transport, url = operation.transfer, directory_url(config)
    -- 测试连接不写入远端；目录缺失只提示，留待保存时创建。
    if operation.action == "test" then
        if not resolve_directory(transport, config, url) then
            return {ok = true, persist = false, close = false,
                message = "连接成功，目录尚不存在，保存时会自动创建"}
        end
        local permissions = access(transport, config, url)
        return {ok = true, persist = false, close = false,
            message = permissions.canWrite and "连接成功，可读写" or "连接成功，目录只读"}
    end
    local created = not resolve_directory(transport, config, url)
    if created then create_directory(transport, config) end
    -- 保存前探测目标目录，确认已可读写并清理探测对象。
    access(transport, config, url)
    return {ok = true, close = true,
        message = created and ("WebDAV 连接已保存，已创建备份目录 " .. config.directory)
            or "WebDAV 连接已保存",
        backupConnection = {username = config.username, location = config.directory}}
end

return {
    apiVersion = 1, kind = "Storage",
    manifest = {
        name = "WebDAV",
        package = "lime.storage.webdav",
        version = "1.0.1",
        description = "将 Lime 的 ZIP 快照保存到 WebDAV 目录。",
        icon = "http://www.webdav.org/images/webdav-logo.jpg",
    },
    requires = {"http", "storage", "crypto", "json"},
    capabilities = {
        connect = backup_connect,
        disconnect = backup_disconnect,
        resolveLocation = backup_resolve_location,
        createLocation = backup_create_location,
        checkAccess = backup_check_access,
        list = backup_list,
        publish = backup_publish,
        retrieve = backup_retrieve,
    },
    actions = {items = settings_items, run = settings_action},
}
