-- WFAPICheck / Probes.lua
-- 每种 kind 的探针实现 + 行为型探针。
-- 所有调用都包在 pcall 里；只读。

local ADDON, ns = ...

local type, tostring, pcall, ipairs, select, math = type, tostring, pcall, ipairs, select, math
local unpack = unpack or table.unpack

local function S(v) return ns.IsSecret(v) end

local function pack(...) return { n = select("#", ...), ... } end

local function call(f, ...)
	if type(f) ~= "function" then return false, "not callable" end
	local r = pack(pcall(f, ...))
	if not r[1] then return false, tostring(r[2]) end
	return true, r[2], r[3], r[4], r[5]
end

local function looksProtected(err)
	local s = tostring(err):lower()
	return s:find("block", 1, true) or s:find("protect", 1, true)
		or s:find("restricted", 1, true) or s:find("secure", 1, true)
end

local function blockedName(id)
	local short = tostring(id):match("([^%.]+)$")
	if ns.blocked and (ns.blocked[id] or (short and ns.blocked[short])) then
		return short or id
	end
	return nil
end

local function checkExpect(expect, v)
	if not expect or expect == "any" then return true end
	if expect == "boolean" then return v == true or v == false end
	if expect == "number" then return type(v) == "number" end
	if expect == "nil_or_bool" then return v == nil or v == true or v == false end
	return true
end

---------------------------------------------------------------------------
-- kind: exists / call / event / cvar
---------------------------------------------------------------------------

function ns.ProbeExists(e)
	local v, err = ns.Resolve(e.id)
	if v == nil then
		if err then return "ERROR", "解析失败: " .. tostring(err) end
		if e.expect_status == "missing" then return "OK", "不存在（符合预期）" end
		return "MISSING", "路径不存在"
	end
	if e.expect_status == "missing" then
		return "MISMATCH", "存在（" .. type(v) .. "），但预期不存在"
	end
	return "OK", type(v)
end

function ns.ProbeCall(e, ctx)
	local f, err = ns.Resolve(e.id)
	if type(f) ~= "function" then
		if f == nil and err then return "ERROR", "解析失败: " .. tostring(err) end
		if f == nil then return "MISSING", "路径不存在" end
		return "NOT_CALLABLE", "type=" .. type(f)
	end
	local args = {}
	for i, a in ipairs(e.args or {}) do args[i] = ns.ResolveArg(a, ctx) end
	local ok, v1 = call(f, unpack(args, 1, #args))
	if not ok then
		local bn = blockedName(e.id)
		if bn then return "PROTECTED", "ADDON_ACTION_BLOCKED: " .. bn end
		if looksProtected(v1) then return "PROTECTED", tostring(v1) end
		return "ERROR", tostring(v1)
	end
	if S(v1) then return "SECRET", "返回 secret 值" end
	if not checkExpect(e.expect, v1) then
		return "MISMATCH", "预期 " .. tostring(e.expect) .. "，实际 " .. ns.Describe(v1)
	end
	return "OK", ns.Describe(v1)
end

function ns.ProbeEvent(e)
	local ev = e.id
	if type(C_EventUtils) == "table" and type(C_EventUtils.IsEventValid) == "function" then
		local ok, valid = pcall(C_EventUtils.IsEventValid, ev)
		if ok and type(valid) == "boolean" then
			if valid then return "OK", "IsEventValid=true" end
			return "MISSING", "IsEventValid=false"
		end
	end
	-- 回退：注册一次看结果
	if type(CreateFrame) ~= "function" then return "UNAVAILABLE", "无 C_EventUtils，也无法建框" end
	local ok, f = pcall(CreateFrame, "Frame")
	if not ok or type(f) ~= "table" and type(f) ~= "userdata" then
		return "UNAVAILABLE", "CreateFrame 失败"
	end
	local ok2, res = pcall(f.RegisterEvent, f, ev)
	if not ok2 then return "UNAVAILABLE", "RegisterEvent 报错: " .. tostring(res) end
	if res == false then return "MISSING", "RegisterEvent=false" end
	if res == nil then return "UNAVAILABLE", "RegisterEvent 未返回状态，无法判定" end
	return "OK", "RegisterEvent=true"
end

function ns.ProbeCvar(e)
	if type(C_CVar) ~= "table" or type(C_CVar.GetCVar) ~= "function" then
		return "MISSING", "C_CVar.GetCVar 不存在"
	end
	local name = (e.args and e.args[1]) or e.id
	local ok, v = call(C_CVar.GetCVar, name)
	if not ok then return "ERROR", tostring(v) end
	if S(v) then return "SECRET" end
	if v == nil then return "MISSING", tostring(name) .. " 无值" end
	return "OK", tostring(name) .. "=" .. tostring(v)
end

---------------------------------------------------------------------------
-- 行为型探针的公共部分
---------------------------------------------------------------------------

function ns.CollectSpellIDs(ctx)
	if ctx.spellIDs then return ctx.spellIDs end
	local ids = {}
	local sb = C_SpellBook
	if type(sb) == "table" and type(sb.GetNumSpellBookSkillLines) == "function" then
		local ok, n = pcall(sb.GetNumSpellBookSkillLines)
		if ok and type(n) == "number" then
			local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
			for li = 1, n do
				local ok2, line = pcall(sb.GetSpellBookSkillLineInfo, li)
				if ok2 and type(line) == "table" and not (line.offSpecID and line.offSpecID ~= 0) then
					local off = line.itemIndexOffset or 0
					for k = 1, (line.numSpellBookItems or 0) do
						local ok3, itemType, actionID, spellID = pcall(sb.GetSpellBookItemType, off + k, bank)
						local sid = spellID or actionID
						if ok3 and sid then ids[#ids + 1] = sid end
					end
				end
			end
		end
	end
	if #ids == 0 then ids = { 133, 585, 172, 197 } end -- 法术书读不到时的候选
	ctx.spellIDs = ids
	return ids
end

local behaviors = {}
ns.behaviors = behaviors

---------------------------------------------------------------------------
-- 行为探针
---------------------------------------------------------------------------

function behaviors.spell_in_range(e, ctx)
	if type(C_Spell) ~= "table" or type(C_Spell.IsSpellInRange) ~= "function" then
		return "MISSING", "C_Spell.IsSpellInRange 不存在"
	end
	local ids = ns.CollectSpellIDs(ctx)
	if #ids == 0 then return "UNAVAILABLE", "法术书里没有候选法术" end
	local unit = "target"
	for i = 1, math.min(#ids, 6) do
		local id = ids[i]
		local ok, v = call(C_Spell.IsSpellInRange, id, unit)
		if not ok then
			if looksProtected(v) then return "PROTECTED", tostring(v) end
			return "ERROR", tostring(v)
		end
		if S(v) then return "SECRET", "spell " .. tostring(id) .. " 返回 secret" end
		if v == true or v == false then
			return "OK", string.format("spell %s → %s", tostring(id), tostring(v))
		end
	end
	return "UNAVAILABLE", "候选法术全部返回 nil"
end

function behaviors.spell_info(e, ctx)
	if type(C_Spell) ~= "table" or type(C_Spell.GetSpellInfo) ~= "function" then
		return "MISSING", "C_Spell.GetSpellInfo 不存在"
	end
	local ids = ns.CollectSpellIDs(ctx)
	for i = 1, math.min(#ids, 5) do
		local ok, info = call(C_Spell.GetSpellInfo, ids[i])
		if ok and type(info) == "table" then
			return "OK", string.format("%s min=%s max=%s",
				tostring(info.name), tostring(info.minRange), tostring(info.maxRange))
		end
	end
	return "UNAVAILABLE", "没有可解析的法术信息"
end

function behaviors.spellbook_scan(e, ctx)
	if type(C_SpellBook) ~= "table" or type(C_SpellBook.GetNumSpellBookSkillLines) ~= "function" then
		return "MISSING", "C_SpellBook.GetNumSpellBookSkillLines 不存在（Classic 无此 API）"
	end
	local ok, n = call(C_SpellBook.GetNumSpellBookSkillLines)
	if not ok then return "ERROR", tostring(n) end
	local ok2, line = call(C_SpellBook.GetSpellBookSkillLineInfo, 1)
	if not ok2 or type(line) ~= "table" then
		return "UNAVAILABLE", "第一页读不到"
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
	local ok3, itemType = call(C_SpellBook.GetSpellBookItemType, 1, bank)
	if not ok3 then return "UNAVAILABLE", "槽位读取失败: " .. tostring(itemType) end
	return "OK", string.format("lines=%s slot1=%s items=%s",
		tostring(n), tostring(itemType), tostring(line.numSpellBookItems))
end

function behaviors.spellbook_item_range(e, ctx)
	if type(C_SpellBook) ~= "table" or type(C_SpellBook.IsSpellBookItemInRange) ~= "function" then
		return "MISSING", "C_SpellBook.IsSpellBookItemInRange 不存在"
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
	local ok, v = call(C_SpellBook.IsSpellBookItemInRange, 1, bank, "target")
	if not ok then
		if looksProtected(v) then return "PROTECTED", tostring(v) end
		return "ERROR", tostring(v)
	end
	if S(v) then return "SECRET" end
	if v == true or v == false then return "OK", "slot1 → " .. tostring(v) end
	return "UNAVAILABLE", "slot1 返回 nil"
end

function behaviors.item_in_range(e, ctx)
	if type(C_Item) ~= "table" or type(C_Item.IsItemInRange) ~= "function" then
		return "MISSING", "C_Item.IsItemInRange 不存在"
	end
	local itemID = ctx.itemID or 8149
	if type(C_Item.RequestLoadItemDataByID) == "function" then
		pcall(C_Item.RequestLoadItemDataByID, itemID)
	end
	local ok, v = call(C_Item.IsItemInRange, itemID, "target")
	if not ok then
		local bn = blockedName("C_Item.IsItemInRange")
		if bn then return "PROTECTED", "ADDON_ACTION_BLOCKED: " .. bn end
		if looksProtected(v) then return "PROTECTED", tostring(v) end
		return "ERROR", tostring(v)
	end
	if S(v) then return "SECRET" end
	local owned = "?"
	if type(C_Item.GetItemCount) == "function" then
		local ok2, c = pcall(C_Item.GetItemCount, itemID)
		if ok2 then owned = tostring(c) end
	end
	if v == true or v == false then
		return "OK", string.format("item %d → %s（持有=%s）", itemID, tostring(v), owned)
	end
	return "UNAVAILABLE", string.format("item %d 返回 %s（未持有/无数据时的正常表现）", itemID, tostring(v))
end

function behaviors.nameplate_first(e, ctx)
	if type(C_NamePlate) ~= "table" or type(C_NamePlate.GetNamePlateForUnit) ~= "function" then
		return "MISSING", "C_NamePlate.GetNamePlateForUnit 不存在"
	end
	local plates = ns.GetPlates()
	if not plates or #plates == 0 then return "SKIPPED", "当前没有姓名板" end
	local p = plates[1]
	ctx.plate = p
	ctx.nameplateUnit = p.namePlateUnitToken
	local token = ctx.nameplateUnit or "nameplate1"
	local ok, again = call(C_NamePlate.GetNamePlateForUnit, token, false)
	if not ok then return "ERROR", tostring(again) end
	if S(again) then return "SECRET" end
	if again == nil then return "UNAVAILABLE", "token " .. tostring(token) .. " 查不到框" end
	return "OK", "unit=" .. tostring(token)
end

function behaviors.nameplate_screen(e, ctx)
	local p = ctx.plate
	if not p then
		local plates = ns.GetPlates()
		p = plates and plates[1]
	end
	if not p then return "SKIPPED", "当前没有姓名板" end

	local parts = {}
	local gotNumber, gotSecret, gotRestricted, gotError = false, false, false, false
	for _, m in ipairs({ "GetLeft", "GetCenter", "GetRect", "GetScale" }) do
		local fn = p[m]
		if type(fn) ~= "function" then
			parts[#parts + 1] = m .. ":absent"
		else
			local ok, a = call(fn, p)
			if not ok then
				gotError = true
				if looksProtected(a) then gotRestricted = true end
				parts[#parts + 1] = m .. ":err(" .. ns.Truncate(a, 24) .. ")"
			elseif S(a) then
				gotSecret = true
				parts[#parts + 1] = m .. ":secret"
			elseif type(a) == "number" then
				gotNumber = true
				parts[#parts + 1] = m .. ":" .. tostring(a)
			else
				parts[#parts + 1] = m .. ":" .. ns.Describe(a)
			end
		end
	end

	local detail = table.concat(parts, " | ")
	if gotRestricted then return "PROTECTED", detail end
	if gotNumber then return "OK", detail end
	if gotSecret then return "SECRET", detail end
	if gotError then return "ERROR", detail end
	return "UNAVAILABLE", detail
end

function behaviors.player_map_pos(e, ctx)
	if type(C_Map) ~= "table" or type(C_Map.GetPlayerMapPosition) ~= "function" then
		return "MISSING", "C_Map.GetPlayerMapPosition 不存在"
	end
	local mapID
	if type(C_Map.GetBestMapForUnit) == "function" then
		local ok, m = call(C_Map.GetBestMapForUnit, "player")
		if ok then mapID = m end
	end
	if not mapID then return "UNAVAILABLE", "拿不到当前地图 ID" end
	local ok, pos = call(C_Map.GetPlayerMapPosition, mapID, "player")
	if not ok then return "ERROR", tostring(pos) end
	if pos == nil then return "UNAVAILABLE", "返回 nil（副本/战场常见）" end
	if S(pos) then return "SECRET" end
	local ok2, x, y = pcall(pos.GetXY, pos)
	if not ok2 then return "UNAVAILABLE", "pos:GetXY 失败" end
	if type(x) ~= "number" then return "UNAVAILABLE", "坐标非数字" end
	return "OK", string.format("map=%s x=%.3f y=%.3f", tostring(mapID), x, y)
end

function behaviors.map_world_size(e, ctx)
	if type(C_Map) ~= "table" or type(C_Map.GetMapWorldSize) ~= "function" then
		return "MISSING", "C_Map.GetMapWorldSize 不存在（Classic 无此 API）"
	end
	local mapID
	if type(C_Map.GetBestMapForUnit) == "function" then
		local ok, m = call(C_Map.GetBestMapForUnit, "player")
		if ok then mapID = m end
	end
	if not mapID then return "UNAVAILABLE", "拿不到当前地图 ID" end
	local ok, w, h = call(C_Map.GetMapWorldSize, mapID)
	if not ok then return "ERROR", tostring(w) end
	if type(w) ~= "number" or type(h) ~= "number" then
		return "UNAVAILABLE", "返回非数字"
	end
	return "OK", string.format("w=%.0f h=%.0f", w, h)
end

function behaviors.secret_value(e, ctx)
	if type(issecretvalue) ~= "function" then
		return "MISSING", "issecretvalue 不存在"
	end
	local ok, a = pcall(issecretvalue, 1)
	if not ok then return "ERROR", tostring(a) end
	local ok2, b = pcall(issecretvalue, {})
	return "OK", string.format("1→%s table→%s", tostring(a), tostring(b))
end

function behaviors.threat_pair(e, ctx)
	if type(UnitThreatSituation) ~= "function" then return "MISSING", "UnitThreatSituation 不存在" end
	local ok, v = call(UnitThreatSituation, "player", "target")
	if not ok then
		if looksProtected(v) then return "PROTECTED", tostring(v) end
		return "ERROR", tostring(v)
	end
	if S(v) then return "SECRET" end
	return "OK", "status=" .. tostring(v)
end

---------------------------------------------------------------------------
-- 入口
---------------------------------------------------------------------------

function ns.RunKind(e, ctx)
	if e.kind == "exists" then return ns.ProbeExists(e) end
	if e.kind == "call" then return ns.ProbeCall(e, ctx) end
	if e.kind == "event" then return ns.ProbeEvent(e) end
	if e.kind == "cvar" then return ns.ProbeCvar(e) end
	if e.kind == "behavior" then
		local b = ns.behaviors[e.probe]
		if not b then return "ERROR", "未实现的 probe: " .. tostring(e.probe) end
		return b(e, ctx)
	end
	return "ERROR", "未知 kind: " .. tostring(e.kind)
end

function ns.RunEntry(entry, ctx)
	local r = {
		key = entry.key,
		id = entry.id,
		kind = entry.kind,
		group = entry.group,
		required = entry.required ~= false,
		phase = entry.phase or "any",
		why = entry.why,
	}
	local ok, reason = ns.CheckNeeds(entry)
	if not ok then
		r.status = "SKIPPED"
		r.detail = reason
		return r
	end
	local status, detail, value = ns.RunKind(entry, ctx)
	r.status = status
	r.detail = detail
	r.value = value
	return r
end
