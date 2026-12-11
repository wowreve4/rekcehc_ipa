-- WFAPICheck / Report.lua
-- 汇总、聊天窗输出、可粘贴的 JSON 导出。

local ADDON, ns = ...

local type, tostring, ipairs, pairs, table = type, tostring, ipairs, pairs, table

local STATUS_ORDER = {
	"OK", "SKIPPED", "UNAVAILABLE", "MISMATCH",
	"MISSING", "NOT_CALLABLE", "PROTECTED", "SECRET", "ERROR",
}

local STATUS_COLOR = {
	OK = "|cff33ff66", SKIPPED = "|cff999999", UNAVAILABLE = "|cffffcc00",
	MISMATCH = "|cffff8800", MISSING = "|cffff3333", NOT_CALLABLE = "|cffff3333",
	PROTECTED = "|cffff33ff", SECRET = "|cffff33ff", ERROR = "|cffff3333",
}

local STATUS_LABEL = {
	OK = "通过", SKIPPED = "跳过", UNAVAILABLE = "无法判定",
	MISMATCH = "不符预期", MISSING = "缺失", NOT_CALLABLE = "不可调用",
	PROTECTED = "被保护", SECRET = "受保密", ERROR = "报错",
}

function ns.Summarize(results)
	local s = { total = 0 }
	for _, r in ipairs(results) do
		s.total = s.total + 1
		s[r.status] = (s[r.status] or 0) + 1
		if r.required and r.status ~= "OK" and r.status ~= "SKIPPED" then
			s.required_failed = (s.required_failed or 0) + 1
		end
	end
	return s
end

local function colorFor(status)
	return STATUS_COLOR[status] or "|cffffffff"
end

function ns.PrintEnv(env)
	env = env or (ns.lastRun and ns.lastRun.env)
	if not env then ns.Print("还没有运行记录，先 |cffffcc00/wfapi run|r。") return end
	ns.Print(string.format("客户端 %s (build %s, toc %s) · 项目 %s · camelot=%s",
		env.client, env.build, tostring(env.toc), env.project_id, tostring(env.camelot)))
	ns.Print(string.format("语言 %s · 实例 %s · 姓名板 %s · nameplateMaxDistance=%s",
		env.locale, env.instance_type, tostring(env.nameplate_count),
		tostring(env.nameplate_max_distance)))
end

function ns.PrintReport(run)
	run = run or ns.lastRun
	if not run then ns.Print("还没有运行记录，先 |cffffcc00/wfapi run|r。") return end
	local s = run.summary or ns.Summarize(run.results)

	ns.Print(string.format("=== %s · %s 上下文 ===", run.generated_at, run.phase))
	local bits = {}
	for _, st in ipairs(STATUS_ORDER) do
		if s[st] and s[st] > 0 then
			bits[#bits + 1] = string.format("%s%s %d|r", colorFor(st), STATUS_LABEL[st], s[st])
		end
	end
	ns.Print(string.format("共 %d 条：%s", s.total, table.concat(bits, "  ")))

	local problems = 0
	for _, r in ipairs(run.results) do
		if r.status ~= "OK" and r.status ~= "SKIPPED" then
			problems = problems + 1
			if problems <= 25 then
				ns.Print(string.format("%s[%s]|r %s — %s",
					colorFor(r.status), STATUS_LABEL[r.status] or r.status,
					tostring(r.id), tostring(r.detail or "")))
			end
		end
	end
	if problems > 25 then
		ns.Print(string.format("…还有 %d 条，用 |cffffcc00/wfapi export|r 看全量。", problems - 25))
	end
	if problems == 0 then
		ns.Print("全部通过。")
	end
end

---------------------------------------------------------------------------
-- JSON 导出
---------------------------------------------------------------------------

local function esc(s)
	s = tostring(s)
	s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
	s = s:gsub("[%z\1-\31]", function(c) return string.format("\\u%04x", string.byte(c)) end)
	return '"' .. s .. '"'
end

local function enc(v)
	local t = type(v)
	if v == nil then return "null" end
	if t == "boolean" then return v and "true" or "false" end
	if t == "number" then
		if v ~= v then return "null" end
		return tostring(v)
	end
	if t == "string" then return esc(v) end
	if t == "table" then
		local n = #v
		if n > 0 then
			local out = {}
			for i = 1, n do out[i] = enc(v[i]) end
			return "[" .. table.concat(out, ",") .. "]"
		end
		local keys = {}
		for k in pairs(v) do keys[#keys + 1] = tostring(k) end
		table.sort(keys)
		local out = {}
		for _, k in ipairs(keys) do
			out[#out + 1] = esc(k) .. ":" .. enc(v[k])
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	return esc(tostring(v))
end

function ns.EncodeRun(run)
	run = run or ns.lastRun
	if not run then return nil end
	local results = {}
	for _, r in ipairs(run.results) do
		results[#results + 1] = enc({
			key = r.key, id = r.id, kind = r.kind, group = r.group,
			required = r.required, phase = r.phase,
			status = r.status, detail = r.detail, why = r.why,
		})
	end
	return '{"schema":' .. esc(ns.schema)
		.. ',"generated_at":' .. esc(run.generated_at)
		.. ',"phase":' .. esc(run.phase)
		.. ',"env":' .. enc(run.env)
		.. ',"summary":' .. enc(run.summary or ns.Summarize(run.results))
		.. ',"results":[' .. table.concat(results, ",") .. ']}'
end

-- 聊天窗单行长度有限，分块打印
function ns.ExportToChat(run)
	local json = ns.EncodeRun(run)
	if not json then ns.Print("没有可导出的运行记录。") return end
	local chunk = 180
	local i = 1
	while i <= #json do
		ns.Print(json:sub(i, i + chunk - 1))
		i = i + chunk
	end
	ns.Print("（以上为 JSON，可复制粘贴；同时已写入 WFAPICheckDB.last）")
end

function ns.PrintManifest()
	local byGroup = {}
	for _, e in ipairs(ns.manifest or {}) do
		local g = e.group or "misc"
		byGroup[g] = byGroup[g] or {}
		table.insert(byGroup[g], e)
	end
	local groups = {}
	for g in pairs(byGroup) do groups[#groups + 1] = g end
	table.sort(groups)
	for _, g in ipairs(groups) do
		ns.Print(string.format("|cff66ccff%s|r (%d)", g, #byGroup[g]))
		for _, e in ipairs(byGroup[g]) do
			ns.Print(string.format("  %s  [%s/%s]%s", e.id, e.phase, e.kind,
				e.required == false and " (可选)" or ""))
		end
	end
end
