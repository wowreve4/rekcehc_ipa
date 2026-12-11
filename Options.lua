-- WFAPICheck / Options.lua
-- /wfapi run [combat|idle] | last | export | list | env | clear | help

local ADDON, ns = ...

local function help()
	ns.Print("命令：")
	ns.Print("  |cffffcc00/wfapi run|r          运行当前上下文（脱战）的探针")
	ns.Print("  |cffffcc00/wfapi run combat|r   运行战斗上下文探针（需先进入战斗）")
	ns.Print("  |cffffcc00/wfapi last|r         重看上次结果")
	ns.Print("  |cffffcc00/wfapi export|r       导出 JSON（聊天窗分块）")
	ns.Print("  |cffffcc00/wfapi list|r         列出清单")
	ns.Print("  |cffffcc00/wfapi env|r          环境快照")
	ns.Print("  |cffffcc00/wfapi clear|r        清空历史")
end

local function doRun(phase)
	if phase and phase ~= "" then
		phase = phase:lower()
		if phase ~= "combat" and phase ~= "idle" then
			ns.Print("参数只能是 combat 或 idle。")
			return
		end
	else
		phase = nil
	end
	local run = ns.Run(phase)
	if run then ns.PrintReport(run) end
end

SLASH_WFAPICHECK1 = "/wfapi"
SlashCmdList["WFAPICHECK"] = function(msg)
	msg = tostring(msg or "")
	local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()

	if cmd == "" or cmd == "help" then
		help()
	elseif cmd == "run" then
		doRun(rest)
	elseif cmd == "last" then
		ns.PrintReport(ns.lastRun or (WFAPICheckDB and WFAPICheckDB.last))
	elseif cmd == "export" then
		ns.ExportToChat(ns.lastRun or (WFAPICheckDB and WFAPICheckDB.last))
	elseif cmd == "list" then
		ns.PrintManifest()
	elseif cmd == "env" then
		ns.PrintEnv()
	elseif cmd == "clear" then
		if type(WFAPICheckDB) == "table" then
			WFAPICheckDB.history = {}
			WFAPICheckDB.last = nil
			ns.lastRun = nil
		end
		ns.Print("已清空。")
	else
		ns.Print("未知命令：" .. cmd)
		help()
	end
end
