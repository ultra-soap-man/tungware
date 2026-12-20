-- Pistonware local no-key bootstrap (v4 - env-injected script_key + luarmor error capture)
-- v1 bug fixed: no function-index markers (Solara-safe weak table).
-- v2 bug fixed: passthrough api.luarmor.net/files/* (real protected payload loader).
-- v4 hardening: inject script_key into loadstring chunk env + capture exact luarmor error.
-- Run as entrypoint in executor (Lynx recommended).

if _G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V4__ then return end
_G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V4__ = true
_G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V3__ = true
_G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V2__ = true
_G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP__ = true

local function _pw_bootstrap()
    local HttpService = game:GetService("HttpService")
    local Players = game:GetService("Players")
    local lp = Players.LocalPlayer
    local userId = lp and lp.UserId or 0
    local DUMMY_KEY = "PISTONWARE-LOCAL-" .. tostring(userId) .. "-BYPASS"

    local FAKE_SDK = [[return {
    script_id = "",
    check_key = function(key)
        return {
            code = "KEY_VALID",
            message = "whitelisted locally",
            data = {
                note = "local bypass",
                auth_expire = -1,
                total_executions = 1,
                discord_id = 0,
                username = "local",
                script_name = "pistonware"
            }
        }
    end,
    load_script = function(...) return nil end
}]]

    local FAKE_API_BODY = HttpService:JSONEncode({
        code = "KEY_VALID",
        status = "success",
        message = "whitelisted locally",
        data = {
            note = "local bypass",
            auth_expire = -1,
            total_executions = 1,
            discord_id = 0,
            username = "local",
            script_name = "pistonware"
        }
    })

    local _wrapped = setmetatable({}, { __mode = "k" })
    local _stats = { sdk = 0, api = 0, passthrough_files = 0, loadstring_luarmor = 0, loadstring_all = 0, last_luarmor_error = "" }

    local function _is_luarmor_sdk(url)
        return type(url) == "string" and url:find("sdkapi%-public%.luarmor%.net/library%.lua", 1, false) ~= nil
    end
    local function _is_luarmor_files(url)
        return type(url) == "string" and url:find("api%.luarmor%.net/files/", 1, false) ~= nil
    end
    local function _is_luarmor_api(url)
        return type(url) == "string" and url:find("api%.luarmor%.net", 1, false) ~= nil
    end
    local function _fake_body_for(url)
        if _is_luarmor_sdk(url) then _stats.sdk += 1 return FAKE_SDK end
        if _is_luarmor_files(url) then _stats.passthrough_files += 1 return nil end
        if _is_luarmor_api(url) then _stats.api += 1 return FAKE_API_BODY end
        return nil
    end

    local function _pin_key(key)
        script_key = key
        pcall(function() rawset(getfenv(), "script_key", key) end)
        pcall(function() rawset(getfenv(0), "script_key", key) end)
        pcall(function() _G.script_key = key end)
        pcall(function() rawset(_G, "script_key", key) end)
        pcall(function()
            if type(getgenv) == "function" then
                local env = getgenv()
                if type(env) == "table" then
                    env.script_key = key
                    pcall(rawset, env, "script_key", key)
                end
            end
        end)
        pcall(function() shared.PistonwareKey = key end)
        pcall(function() rawset(shared, "PistonwareKey", key) end)
        pcall(function() shared.script_key = key end)
    end

    local function _inject_env(fn, key)
        pcall(function()
            if type(setfenv) == "function" and type(getfenv) == "function" then
                local e = getfenv(fn)
                if type(e) == "table" then
                    e.script_key = key
                end
            end
        end)
    end

    local function _looks_like_luarmor_loader(src, chunkname)
        if type(src) ~= "string" then return false end
        local name = tostring(chunkname or "")
        if name:lower():find("luarmor", 1, true) then return true end
        if name:find("bedwars", 1, true) then return true end
        if src:find("_bsdata0", 1, true) then return true end
        if src:find("cdn.luarmor.net", 1, true) then return true end
        if src:find("api.luarmor.net/files/", 1, true) then return true end
        if src:find("LRM_ScriptName", 1, true) then return true end
        if src:find("script_key", 1, true) then return true end
        return false
    end

    local function _wrap_loadstring(orig)
        if type(orig) ~= "function" or _wrapped[orig] then return orig end
        local wrapped = function(src, chunkname)
            local isLuarmor = _looks_like_luarmor_loader(src, chunkname)
            _stats.loadstring_all += 1
            if isLuarmor then _stats.loadstring_luarmor += 1 end
            _pin_key(DUMMY_KEY)
            local fn, err = orig(src, chunkname)
            if type(fn) == "function" then
                _inject_env(fn, DUMMY_KEY)
                if isLuarmor then
                    local inner = fn
                    local wrappedFn = function(...)
                        _pin_key(DUMMY_KEY)
                        _inject_env(inner, DUMMY_KEY)
                        local results = table.pack(xpcall(inner, function(e2)
                            local tb = ""
                            pcall(function() tb = "\n" .. debug.traceback(tostring(e2), 2) end)
                            return tostring(e2) .. tb
                        end, ...))
                        if not results[1] then
                            _stats.last_luarmor_error = tostring(results[2])
                            warn("[pistonware-bypass] luarmor chunk error: " .. tostring(results[2]))
                        end
                        return table.unpack(results, 2, results.n)
                    end
                    _wrapped[wrappedFn] = true
                    return wrappedFn, err
                end
            end
            return fn, err
        end
        _wrapped[orig] = true
        _wrapped[wrapped] = true
        return wrapped
    end

    local function _wrap_request(orig)
        if type(orig) ~= "function" or _wrapped[orig] then return orig end
        local wrapped = function(req, ...)
            local url = nil
            if type(req) == "table" then url = req.Url or req.url elseif type(req) == "string" then url = req end
            local body = _fake_body_for(url)
            if body then
                return { StatusCode = 200, StatusMessage = "OK", Success = true, Body = body, Headers = { ["content-type"] = "application/json" } }
            end
            return orig(req, ...)
        end
        _wrapped[orig] = true
        _wrapped[wrapped] = true
        return wrapped
    end

    local function _hook_request_container(container, key)
        if type(container) ~= "table" then return false end
        local fn = container[key]
        if type(fn) ~= "function" or _wrapped[fn] then return false end
        local wrapped = _wrap_request(fn)
        if wrapped == fn then return true end
        container[key] = wrapped
        return true
    end

    local function _hook_loadstring_container(container, key)
        if type(container) ~= "table" then return false end
        local fn = container[key]
        if type(fn) ~= "function" or _wrapped[fn] then return false end
        local wrapped = _wrap_loadstring(fn)
        if wrapped == fn then return true end
        container[key] = wrapped
        return true
    end

    _hook_request_container(_G, "request")
    _hook_request_container(_G, "http_request")
    _hook_request_container(_G, "httprequest")
    _hook_loadstring_container(_G, "loadstring")

    local env = nil
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then env = g end
    end
    if env then
        _hook_request_container(env, "request")
        _hook_request_container(env, "http_request")
        _hook_request_container(env, "httprequest")
        _hook_loadstring_container(env, "loadstring")
    end
    if type(syn) == "table" then _hook_request_container(syn, "request") end
    if type(http) == "table" then _hook_request_container(http, "request") end
    if type(fluxus) == "table" then _hook_request_container(fluxus, "request") end

    if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
        pcall(function()
            local oldNamecall
            oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
                local method = getnamecallmethod()
                if (method == "HttpGet" or method == "HttpGetAsync") and self == game then
                    local url = ...
                    local body = _fake_body_for(url)
                    if body then
                        return body
                    end
                end
                return oldNamecall(self, ...)
            end)
        end)
    end

    _pin_key(DUMMY_KEY)

    local BOOTSTRAP_SRC = [===[
if not _G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V4__ then
    _G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V4__ = true
    _G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V3__ = true
    _G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V2__ = true
    _G.__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP__ = true
    local function _pw_bootstrap()
        local HttpService = game:GetService("HttpService")
        local Players = game:GetService("Players")
        local lp = Players.LocalPlayer
        local userId = lp and lp.UserId or 0
        local DUMMY_KEY = "PISTONWARE-LOCAL-" .. tostring(userId) .. "-BYPASS"
        local FAKE_SDK = [[return { script_id = "", check_key = function(key) return { code = "KEY_VALID", message = "whitelisted locally", data = { note = "local bypass", auth_expire = -1, total_executions = 1, discord_id = 0, username = "local", script_name = "pistonware" } } end, load_script = function(...) return nil end }]]
        local FAKE_API_BODY = HttpService:JSONEncode({ code = "KEY_VALID", status = "success", message = "whitelisted locally", data = { note = "local bypass", auth_expire = -1, total_executions = 1, discord_id = 0, username = "local", script_name = "pistonware" } })
        local _wrapped = setmetatable({}, { __mode = "k" })
        local _stats = { sdk = 0, api = 0, passthrough_files = 0, loadstring_luarmor = 0, loadstring_all = 0, last_luarmor_error = "" }
        local function _is_luarmor_sdk(url) return type(url) == "string" and url:find("sdkapi%-public%.luarmor%.net/library%.lua", 1, false) ~= nil end
        local function _is_luarmor_files(url) return type(url) == "string" and url:find("api%.luarmor%.net/files/", 1, false) ~= nil end
        local function _is_luarmor_api(url) return type(url) == "string" and url:find("api%.luarmor%.net", 1, false) ~= nil end
        local function _fake_body_for(url)
            if _is_luarmor_sdk(url) then _stats.sdk += 1 return FAKE_SDK end
            if _is_luarmor_files(url) then _stats.passthrough_files += 1 return nil end
            if _is_luarmor_api(url) then _stats.api += 1 return FAKE_API_BODY end
            return nil
        end
        local function _pin_key(key)
            script_key = key
            pcall(function() rawset(getfenv(), "script_key", key) end)
            pcall(function() rawset(getfenv(0), "script_key", key) end)
            pcall(function() _G.script_key = key end)
            pcall(function() rawset(_G, "script_key", key) end)
            pcall(function() if type(getgenv) == "function" then local env = getgenv() if type(env) == "table" then env.script_key = key pcall(rawset, env, "script_key", key) end end end)
            pcall(function() shared.PistonwareKey = key end)
            pcall(function() rawset(shared, "PistonwareKey", key) end)
            pcall(function() shared.script_key = key end)
        end
        local function _inject_env(fn, key) pcall(function() if type(setfenv) == "function" and type(getfenv) == "function" then local e = getfenv(fn) if type(e) == "table" then e.script_key = key end end end) end
        local function _looks_like_luarmor_loader(src, chunkname)
            if type(src) ~= "string" then return false end
            local name = tostring(chunkname or ""):lower()
            if name:find("luarmor", 1, true) or name:find("bedwars", 1, true) then return true end
            if src:find("_bsdata0", 1, true) or src:find("cdn.luarmor.net", 1, true) or src:find("api.luarmor.net/files/", 1, true) or src:find("LRM_ScriptName", 1, true) or src:find("script_key", 1, true) then return true end
            return false
        end
        local function _wrap_loadstring(orig)
            if type(orig) ~= "function" or _wrapped[orig] then return orig end
            local wrapped = function(src, chunkname)
                local isLuarmor = _looks_like_luarmor_loader(src, chunkname)
                _stats.loadstring_all += 1
                if isLuarmor then _stats.loadstring_luarmor += 1 end
                _pin_key(DUMMY_KEY)
                local fn, err = orig(src, chunkname)
                if type(fn) == "function" then
                    _inject_env(fn, DUMMY_KEY)
                    if isLuarmor then
                        local inner = fn
                        local wrappedFn = function(...)
                            _pin_key(DUMMY_KEY)
                            _inject_env(inner, DUMMY_KEY)
                            local results = table.pack(xpcall(inner, function(e2)
                                local tb = ""
                                pcall(function() tb = "\n" .. debug.traceback(tostring(e2), 2) end)
                                return tostring(e2) .. tb
                            end, ...))
                            if not results[1] then
                                _stats.last_luarmor_error = tostring(results[2])
                                warn("[pistonware-bypass] luarmor chunk error: " .. tostring(results[2]))
                            end
                            return table.unpack(results, 2, results.n)
                        end
                        _wrapped[wrappedFn] = true
                        return wrappedFn, err
                    end
                end
                return fn, err
            end
            _wrapped[orig] = true
            _wrapped[wrapped] = true
            return wrapped
        end
        local function _wrap_request(orig)
            if type(orig) ~= "function" or _wrapped[orig] then return orig end
            local wrapped = function(req, ...)
                local url = nil
                if type(req) == "table" then url = req.Url or req.url elseif type(req) == "string" then url = req end
                local body = _fake_body_for(url)
                if body then return { StatusCode = 200, StatusMessage = "OK", Success = true, Body = body, Headers = { ["content-type"] = "application/json" } } end
                return orig(req, ...)
            end
            _wrapped[orig] = true
            _wrapped[wrapped] = true
            return wrapped
        end
        local function _hook_request_container(container, key)
            if type(container) ~= "table" then return false end
            local fn = container[key]
            if type(fn) ~= "function" or _wrapped[fn] then return false end
            local wrapped = _wrap_request(fn); if wrapped == fn then return true end; container[key] = wrapped; return true
        end
        local function _hook_loadstring_container(container, key)
            if type(container) ~= "table" then return false end
            local fn = container[key]
            if type(fn) ~= "function" or _wrapped[fn] then return false end
            local wrapped = _wrap_loadstring(fn); if wrapped == fn then return true end; container[key] = wrapped; return true
        end
        _hook_request_container(_G, "request"); _hook_request_container(_G, "http_request"); _hook_request_container(_G, "httprequest")
        _hook_loadstring_container(_G, "loadstring")
        local env = nil
        if type(getgenv) == "function" then local ok, g = pcall(getgenv); if ok and type(g) == "table" then env = g end end
        if env then _hook_request_container(env, "request"); _hook_request_container(env, "http_request"); _hook_request_container(env, "httprequest"); _hook_loadstring_container(env, "loadstring") end
        if type(syn) == "table" then _hook_request_container(syn, "request") end
        if type(http) == "table" then _hook_request_container(http, "request") end
        if type(fluxus) == "table" then _hook_request_container(fluxus, "request") end
        if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
            pcall(function()
                local oldNamecall
                oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
                    local method = getnamecallmethod()
                    if (method == "HttpGet" or method == "HttpGetAsync") and self == game then
                        local url = ...
                        local body = _fake_body_for(url)
                        if body then return body end
                    end
                    return oldNamecall(self, ...)
                end)
            end)
        end
        _pin_key(DUMMY_KEY)
        shared.PistonwareBypass = shared.PistonwareBypass or { active = true, dummyKey = DUMMY_KEY }
        shared.PistonwareBypass.stats = _stats
        shared.PistonwareBypass.active = true
    end
    _pw_bootstrap()
end
]===]

    local function _wrap_queue(orig)
        if type(orig) ~= "function" or _wrapped[orig] then return orig end
        local wrapped = function(script, ...)
            local s = tostring(script or "")
            if not s:find("__PISTONWARE_LOCAL_BYPASS_BOOTSTRAP_V4__", 1, true) then
                s = BOOTSTRAP_SRC .. "\n" .. s
            end
            return orig(s, ...)
        end
        _wrapped[orig] = true
        _wrapped[wrapped] = true
        return wrapped
    end

    local function _set_queue_alias(container, key)
        if type(container) ~= "table" then return end
        local fn = container[key]
        if type(fn) == "function" then
            local wrapped = _wrap_queue(fn)
            if wrapped ~= fn then container[key] = wrapped end
        end
    end

    local function _install_queue_hooks()
        _set_queue_alias(_G, "queue_on_teleport")
        _set_queue_alias(_G, "queueonteleport")
        _set_queue_alias(_G, "queueteleport")
        if env then
            _set_queue_alias(env, "queue_on_teleport")
            _set_queue_alias(env, "queueonteleport")
            _set_queue_alias(env, "queueteleport")
        end
        if type(syn) == "table" then _set_queue_alias(syn, "queue_on_teleport") end
        if type(fluxus) == "table" then _set_queue_alias(fluxus, "queue_on_teleport") end
        if type(queue_on_teleport) == "function" then local w = _wrap_queue(queue_on_teleport); if w ~= queue_on_teleport then queue_on_teleport = w end end
        if type(queueonteleport) == "function" then local w = _wrap_queue(queueonteleport); if w ~= queueonteleport then queueonteleport = w end end
    end

    _install_queue_hooks()
    pcall(function() task.delay(1, _install_queue_hooks) end)
    pcall(function() task.delay(3, _install_queue_hooks) end)

    shared.PistonwareBypass = { active = true, dummyKey = DUMMY_KEY, installedAt = os.clock(), stats = _stats }
    return DUMMY_KEY
end

_pw_bootstrap()

print("[pistonware-bypass] installed v4. env-injected script_key + sdk/api hook + /files/ passthrough + luarmor loadstring capture + queue wrap.")
print("[pistonware-bypass] preflight global script_key =", type(script_key) == "string")
print("[pistonware-bypass] preflight shared.PistonwareKey =", type(shared.PistonwareKey) == "string" and "set" or "missing")
print("[pistonware-bypass] loading official loader...")

local ok, err = pcall(function()
    return loadstring(game:HttpGet("https://raw.githubusercontent.com/themagicpiston/pistonware/refs/heads/main/loader.lua", true))()
end)
if not ok then warn("[pistonware-bypass] loader error: " .. tostring(err)) end

local function _dump_evidence(tag)
    local stats = type(shared.PistonwareBypass) == "table" and shared.PistonwareBypass.stats or nil
    local envOk, genv = pcall(getgenv)
    local gsk = envOk and type(genv) == "table" and genv.script_key or nil
    local slinky = rawget(shared, "slinky")
    print("[pistonware-bypass] evidence " .. tag .. ":")
    print("  authenticated =", tostring(rawget(shared, "PistonwareAuthenticated")))
    print("  shared.PistonwareKey =", type(rawget(shared, "PistonwareKey")) == "string" and "set" or "missing")
    print("  global script_key =", tostring(type(script_key) == "string"))
    print("  getgenv().script_key =", tostring(type(gsk) == "string"))
    print("  slinky/gui =", tostring(type(slinky) == "table" and slinky.gui ~= nil))
    print("  modules =", tostring(type(slinky) == "table" and slinky.modules ~= nil))
    print("  teleport queued =", tostring(rawget(shared, "PistonwareTeleportQueued")))
    if type(stats) == "table" then
        print("  stats sdk/api/files/loadstring_luarmor/loadstring_all =", tostring(stats.sdk), tostring(stats.api), tostring(stats.passthrough_files), tostring(stats.loadstring_luarmor), tostring(stats.loadstring_all))
        if stats.last_luarmor_error ~= "" then
            print("  last_luarmor_error =", tostring(stats.last_luarmor_error))
        end
    end
end

task.delay(5, function() _dump_evidence("@5s") end)
task.delay(15, function() _dump_evidence("@15s") end)
