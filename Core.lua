-- WFAPICheck / Core.lua
-- 运行时 API 符合性自检：把 research/api-requirements.json 声明的需求逐条探一遍。
-- 只读探针；不写 SecureCmd、不调用 SecureAction。

local ADDON, ns = ...

ns.version = "0.1.0"
ns.schema = "wfapicheck/1"

local type, tostring, pcall, select, unpack = type, tostring, pcall, select, unpack or table.unpack

local issecret = rawget(_G, "issecretvalue")

---------------------------------------------------------------------------
-- 基础工具
---------------------------------------------------------------------------

function ns.Print(msg)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99WFAPICheck|r " .. tostring(msg))
	else
		print("WFAPICheck " .. tostring(msg))
	end
end

function ns.IsSecret(v)
	if type(issecret) ~= "function" then return false end
	local ok, res = pcall(issecret, v)
	return (ok and res == true) or false
end

function ns.Truncate(v, n)
	local s = tostring(v)
	n = n or 48
	if #s > n then return s:sub(1, n) .. "…" end
	return s
end

-- 解析 "C_Spell.IsSpellInRange" 这类路径；返回 value, err
function ns.Resolve(path)
	if type(path) ~= "string" or path == "" then return nil, "empty path" end
	local cur = _G
	for part in string.gmatch(path, "[^%.]+") do
		if cur == nil then return nil, "nil before " .. part end
		local ok, v = pcall(function() return cur[part] end)
		if not ok then return nil, tostring(v) end
		cur = v
	end
	return cur
end

function ns.Describe(v)
	if ns.IsSecret(v) then return "secret" end
	local t = type(v)
	if t == "string" then return 'string:"' .. ns.Truncate(v, 32) .. '"' end
	if t == "number" or t == "boolean" then return t .. ":" .. tostring(v) end
	if t == "nil" then return "nil" end
	return t
end

---------------------------------------------------------------------------
-- 上下文与前置条件
---------------------------------------------------------------------------

function ns.GetPlates()
	if type(C_NamePlate) ~= "table" or type(C_NamePlate.GetNamePlates) ~= "function" then
		return nil
	end
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	if not ok or type(plates) ~= "table" then return nil end
	return plates
end

function ns.CheckNeeds(entry)
	for _, need in ipairs(entry.needs or {}) do
		if need == "target" then
			local ok, exists = pcall(UnitExists, "target")
			if not ok or exists ~= true then return false, "no target" end
		elseif need == "player" then
			local ok, exists = pcall(UnitExists, "player")
			if not ok or exists ~= true then return false, "no player" end
		elseif need == "mouseover" then
			local ok, exists = pcall(UnitExists, "mouseover")
			if not ok or exists ~= true then return false, "no mouseover" end
		elseif need == "nameplate" then
			local plates = ns.GetPlates()
			if not plates or #plates == 0 then return false, "no nameplate" end
		end
	end
	return true
end

function ns.ResolveArg(a, ctx)
	if type(a) ~= "string" then return a end
	if a == "$player" then return "player" end
	if a == "$target" then return "target" end
	if a == "$mouseover" then return "mouseover" end
	if a == "$nameplate" then return ctx.nameplateUnit end
	if a == "$spell" then return ctx.spellID end
	if a == "$item" then return ctx.itemID end
	return a
end

---------------------------------------------------------------------------
-- 环境快照
---------------------------------------------------------------------------

local function safeCall(f, ...)
	if type(f) ~= "function" then return nil, "not callable" end
	local r = { n = select("#", ...) }
	local ok, a, b, c, d = pcall(f, ...)
	if not ok then return nil, tostring(a) end
	return a, b, c, d
end

function ns.CaptureEnv()
	local env = {
		addon = "WFAPICheck/" .. ns.version,
		schema = ns.schema,
		manifest = ns.manifestVersion or "unknown",
	}
	local version, build, _, toc = safeCall(GetBuildInfo)
	env.client = tostring(version or "?")
	env.build = tostring(build or "?")
	env.toc = tonumber(toc) or 0
	env.project_id = tostring(rawget(_G, "WOW_PROJECT_ID"))
	env.camelot = tostring(rawget(_G, "WOW_PROJECT_CAMELOT"))
	env.locale = tostring(safeCall(GetLocale) or "?")
	env.in_combat = (type(InCombatLockdown) == "function" and InCombatLockdown() == true) or false
	if type(IsInInstance) == "function" then
		local _, itype = pcall(IsInInstance)
		env.instance_type = tostring(itype or "none")
	else
		env.instance_type = "unknown"
	end
	if type(C_CVar) == "table" and type(C_CVar.GetCVar) == "function" then
		local ok, v = pcall(C_CVar.GetCVar, "nameplateMaxDistance")
		env.nameplate_max_distance = ok and tostring(v) or nil
	else
		env.nameplate_max_distance = nil
	end
	local plates = ns.GetPlates()
	env.nameplate_count = plates and #plates or -1
	return env
end

---------------------------------------------------------------------------
-- 运行
---------------------------------------------------------------------------

function ns.Run(phaseOverride)
	local inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() == true
	local current = inCombat and "combat" or "idle"
	if phaseOverride and phaseOverride ~= current then
		ns.Print(string.format("当前上下文是 |cffffcc00%s|r，无法运行 |cffffcc00%s|r 探针。",
			current, phaseOverride))
		return nil
	end
	local phase = phaseOverride or current

	local ctx = { phase = phase, itemID = 8149 }
	local plates = ns.GetPlates()
	if plates and plates[1] then
		ctx.plate = plates[1]
		ctx.nameplateUnit = plates[1].namePlateUnitToken
	end

	ns.blocked = {}
	local run = {
		generated_at = tostring(date("%Y-%m-%dT%H:%M:%S")),
		phase = phase,
		env = ns.CaptureEnv(),
		results = {},
	}
	for _, entry in ipairs(ns.manifest or {}) do
		if entry.phase == "any" or entry.phase == phase then
			run.results[#run.results + 1] = ns.RunEntry(entry, ctx)
		end
	end
	run.summary = ns.Summarize(run.results)
	ns.lastRun = run
	ns.Store(run)
	return run
end

function ns.Store(run)
	if type(WFAPICheckDB) ~= "table" then WFAPICheckDB = {} end
	WFAPICheckDB.version = 1
	WFAPICheckDB.last = run
	WFAPICheckDB.history = WFAPICheckDB.history or {}
	table.insert(WFAPICheckDB.history, 1, run)
	while #WFAPICheckDB.history > 10 do table.remove(WFAPICheckDB.history) end
end

---------------------------------------------------------------------------
-- 事件
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("ADDON_ACTION_BLOCKED")
frame:RegisterEvent("ADDON_ACTION_FORBIDDEN")

frame:SetScript("OnEvent", function(_, event, arg1, arg2)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON then
			if type(WFAPICheckDB) ~= "table" then WFAPICheckDB = {} end
			WFAPICheckDB.version = WFAPICheckDB.version or 1
			ns.Print("已加载。输入 |cffffcc00/wfapi help|r 查看用法。")
		end
		return
	end
	-- 记录本会话被游戏拦下的调用，供探针归类
	ns.blocked = ns.blocked or {}
	local addonName, funcName = arg1, arg2
	ns.blocked[tostring(funcName)] = tostring(addonName)
end)
