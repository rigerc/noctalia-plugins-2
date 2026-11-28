--!nonstrict
-- SPDX-License-Identifier: MIT
-- Background Transmission sync service. Owns RPC, polling, snapshots, and command dispatch.

local Rpc = require("./rpc.luau")

local SUMMARY_INTERVAL_MS = 15000
local BACKOFF_MS = { 3000, 6000, 12000, 24000, 48000, 60000 }
local TICK_MS = 250

-- oldest integer rpc-version accepted: 17 is Transmission 4.0 (README floor)
local MIN_RPC_VERSION = 17

local debugEnabled = noctalia.getConfig("debug") == true

local function debugLog(message)
	if debugEnabled then
		noctalia.log("[transmission:sync] " .. message)
	end
end

local rpc = Rpc.new({
	url = noctalia.getConfig("rpc_url"),
	username = noctalia.getConfig("username"),
	password = noctalia.getConfig("password"),
	debug = debugEnabled,
})

local generation = 0
local inFlight = nil

local phase = rpc:isConfigured() and "connecting" or "setup"
local serverLabel = ""
local version = nil
local summary = nil
local summaryAtMs = 0
local rows = {}
local rowsByHash = {}
local rowsAtMs = 0
local listFresh = false
local errorCode = nil

local panelOpen = noctalia.state.get("panelOpen") == true
-- cached per-tick; the host calls onConfigChanged() when a read getSetting value changes
local offlineMode = noctalia.getSetting("shell.offline_mode") == true
local refreshRequestSeen = tonumber(noctalia.state.get("refreshRequest")) or 0
local commandSeen = 0

local pendingListRefresh = false
local pendingSummary = false
local pendingPostWriteList = false
local reconcileCommand = nil
local pendingProbe = false
local pendingCommand = nil
local listNormalize = nil

local nextSummaryAt = 0
local nextListAt = 0
local backoffIndex = 0
local nextRetryAt = 0
local retryKind = nil
local lastSnapshotSig = nil

noctalia.setUpdateInterval(TICK_MS)

local function now()
	return noctalia.nowMs()
end



local function configuredRefreshMs()
	local seconds = tonumber(noctalia.getConfig("refresh_interval_seconds")) or 10
	if seconds < 2 then
		seconds = 2
	end
	if seconds > 60 then
		seconds = 60
	end
	return math.floor(seconds * 1000)
end

local function isOfflineMode()
	return offlineMode
end

local function publishSnapshot()
	local sig = table.concat({
		tostring(generation),
		tostring(phase),
		tostring(serverLabel),
		tostring(version),
		tostring(summaryAtMs),
		tostring(rowsAtMs),
		tostring(#rows),
		tostring(listFresh),
		tostring(errorCode),
		summary and tostring(summary.active) or "",
		summary and tostring(summary.total) or "",
		summary and tostring(summary.down) or "",
		summary and tostring(summary.up) or "",
	}, "|")
	if sig == lastSnapshotSig then
		return
	end
	lastSnapshotSig = sig
	noctalia.state.set("snapshot", {
		generation = generation,
		phase = phase,
		serverLabel = serverLabel,
		version = version,
		summary = summary,
		summaryAtMs = summaryAtMs,
		rows = rows,
		rowsAtMs = rowsAtMs,
		listFresh = listFresh,
		errorCode = errorCode,
	})
end

local function setPhase(nextPhase, nextError)
	if nextPhase ~= phase or nextError ~= errorCode then
		local detail = if nextError ~= nil then " (" .. tostring(nextError) .. ")" else ""
		debugLog("phase " .. tostring(phase) .. " -> " .. tostring(nextPhase) .. detail)
	end
	phase = nextPhase
	errorCode = nextError
	publishSnapshot()
end

local function clearDataForGeneration()
	summary = nil
	summaryAtMs = 0
	rows = {}
	rowsByHash = {}
	rowsAtMs = 0
	listFresh = false
	version = nil
end

local function bumpGeneration(reason)
	generation += 1
	inFlight = nil
	pendingCommand = nil
	pendingProbe = false
	pendingSummary = false
	pendingListRefresh = false
	pendingPostWriteList = false
	reconcileCommand = nil
	backoffIndex = 0
	nextRetryAt = 0
	retryKind = nil
	nextSummaryAt = 0
	nextListAt = 0
	listNormalize = nil
	clearDataForGeneration()
	debugLog("generation bumped: " .. tostring(reason))
end

local function resetBackoff(kind)
	if retryKind == kind then
		backoffIndex = 0
		nextRetryAt = 0
		retryKind = nil
	end
end

local function scheduleBackoff(kind)
	if kind ~= retryKind then
		backoffIndex = 0
		retryKind = kind
	end
	backoffIndex = math.min(backoffIndex + 1, #BACKOFF_MS)
	nextRetryAt = now() + BACKOFF_MS[backoffIndex]
	debugLog("backoff " .. tostring(backoffIndex) .. "/" .. tostring(#BACKOFF_MS) .. ", retry in " .. tostring(BACKOFF_MS[backoffIndex]) .. "ms")
end

local function canWriteNow()
	return phase == "online" and listFresh and not pendingPostWriteList and not isOfflineMode()
end

local function publishCommandResult(result)
	noctalia.state.set("commandResult", result)
end

local function rejectCommand(cmd, code)
	publishCommandResult({
		id = cmd.id,
		generation = cmd.generation,
		phase = "failed",
		hash = cmd.hash,
		messageCode = code,
	})
end

local function reportCommand(cmd, phase, code, hash)
	publishCommandResult({
		id = cmd.id,
		generation = cmd.generation,
		phase = phase,
		hash = hash or cmd.hash,
		messageCode = code,
	})
end

local function reconcileWrite(cmd, uncertain)
	pendingPostWriteList = true
	listFresh = false
	if uncertain then
		reconcileCommand = {
			id = cmd.id,
			generation = cmd.generation,
			kind = cmd.kind,
			hash = cmd.hash or (cmd.kind == "add" and Rpc.magnetHash(cmd.magnet)) or nil,
		}
		reportCommand(cmd, "checking", "checking")
	end
	publishSnapshot()
end

local function finishReconciliation()
	local cmd = reconcileCommand
	reconcileCommand = nil
	if cmd == nil then
		return
	end
	local row = cmd.hash and rowsByHash[cmd.hash] or nil
	local observed = (cmd.kind == "add" and row ~= nil)
		or (cmd.kind == "remove" and row == nil)
		or (cmd.kind == "pause" and row and row.rawStatus == 0)
		or (cmd.kind == "resume" and row and row.rawStatus >= 3 and row.rawStatus <= 6)
	reportCommand(cmd, observed and "observed" or "unknown", observed and cmd.kind or "unknown")
end

local function commandAllowed(cmd)
	if type(cmd) ~= "table" then
		return false, "protocol"
	end
	if cmd.generation ~= generation then
		return false, "stale"
	end
	if not canWriteNow() then
		if isOfflineMode() then
			return false, "offline"
		end
		return false, "stale"
	end
	local kind = cmd.kind
	if kind == "add" then
		local magnet, err = Rpc.normalizeMagnet(cmd.magnet)
		if magnet == nil then
			return false, err or "invalid_input"
		end
		cmd.magnet = magnet
		return true, nil
	end
	local hash = Rpc.normalizeHash(cmd.hash)
	if hash == nil then
		return false, "invalid_input"
	end
	cmd.hash = hash
	local row = rowsByHash[hash]
	if row == nil then
		return false, "stale"
	end
	if kind == "pause" then
		-- status 5 (queued_seed) is pausable; only stopped/checking states reject
		if row.rawStatus == 0 or row.rawStatus == 1 or row.rawStatus == 2 then
			return false, "stale"
		end
		return true, nil
	end
	if kind == "resume" then
		if row.rawStatus ~= 0 then
			return false, "stale"
		end
		return true, nil
	end
	if kind == "remove" then
		return true, nil
	end
	return false, "invalid_input"
end

local function beginRequest(kind, cmd)
	local req = { kind = kind, command = cmd, generation = generation, startedAtMs = now() }
	inFlight = req
	return req
end

local function requestActive(req)
	return inFlight == req and generation == req.generation and not isOfflineMode()
end

local function finishRequest(req)
	if not requestActive(req) then
		return false
	end
	inFlight = nil
	return true
end

local function handleReadFailure(code, kind)
	listFresh = false
	if kind == "summary" then
		pendingSummary = true
	elseif kind == "list" and not pendingPostWriteList then
		pendingListRefresh = panelOpen
	end
	if kind == "probe" or code == "handshake" or code == "protocol" or code == "credentials" or code == "access" or code == "path" or code == "redirect" then
		pendingProbe = true
	end
	if code == "credentials" or code == "access" or code == "path" or code == "redirect" then
		retryKind = kind
		nextRetryAt = math.huge
	else
		scheduleBackoff(kind)
	end
	setPhase("offline", code or "protocol")
end

local function requestProbe()
	local req = beginRequest("probe")
	local function active()
		return requestActive(req)
	end
	setPhase("connecting", nil)
	rpc:probe(function(result)
		if not finishRequest(req) then
			return
		end
		if not result.ok then
			handleReadFailure(result.code, "probe")
			return
		end
		local probe = result.value
		version = probe.version
		if probe.rpcVersion ~= nil and probe.rpcVersion < MIN_RPC_VERSION then
			handleReadFailure("unsupported", "probe")
			return
		end
		pendingProbe = false
		pendingSummary = true
		resetBackoff("probe")
		debugLog("probe ok, server version=" .. tostring(version))
		publishSnapshot()
	end, active)
end

local function requestSummary()
	local req = beginRequest("summary")
	pendingSummary = false
	rpc:request("summary", {}, function(result)
		if not finishRequest(req) then
			return
		end
		if not result.ok then
			handleReadFailure(result.code, "summary")
			return
		end
		summary = result.value
		summaryAtMs = now()
		nextSummaryAt = summaryAtMs + SUMMARY_INTERVAL_MS
		resetBackoff("summary")
		debugLog("summary ok, active=" .. tostring(summary.active) .. " total=" .. tostring(summary.total))
		if not panelOpen or errorCode == nil or listFresh then
			setPhase("online", nil)
		else
			publishSnapshot()
		end
	end, { isCurrent = function() return requestActive(req) end })
end

local function requestList()
	local req = beginRequest("list")
	pendingListRefresh = false
	rpc:request("list", {}, function(result)
		if not finishRequest(req) then
			return
		end
		if not result.ok then
			handleReadFailure(result.code, "list")
			return
		end
		listNormalize = { raw = result.value.raw, rows = {}, index = 1, byHash = {} }
		debugLog("list ok, normalizing " .. tostring(#listNormalize.raw) .. " rows")
	end, { isCurrent = function() return requestActive(req) end })
end

local function dispatchCommand(cmd)
	local req = beginRequest("command", cmd)
	reportCommand(cmd, "pending", cmd.kind)

	local kind = cmd.kind
	local rpcKind = ({ pause = "stop", resume = "start" })[kind] or kind
	local input = { hash = cmd.hash, magnet = cmd.magnet }
	rpc:request(rpcKind, input, function(result)
		if not finishRequest(req) then
			return
		end
		if not result.ok then
			local uncertain = result.code == "transport" or result.code == "transient"
				or (result.code == "protocol" and result.status ~= nil and result.status >= 200 and result.status < 300)
			if uncertain then
				reconcileWrite(cmd, true)
			else
				reconcileWrite(cmd, false)
				reportCommand(cmd, "failed", result.code or "rpc")
			end
			return
		end

		reconcileWrite(cmd, false)
		if kind == "add" then
			local outcome = result.value
			local resultPhase = outcome.outcome == "duplicate" and "duplicate" or "succeeded"
			reportCommand(cmd, resultPhase, resultPhase, outcome.hash)
		else
			reportCommand(cmd, "succeeded", "succeeded")
		end
	end, { isCurrent = function() return requestActive(req) end })
end

local function maybeAcceptCommand()
	local raw = noctalia.state.get("torrentCommand")
	if type(raw) ~= "table" then
		return
	end
	local id = tonumber(raw.id) or 0
	if id <= commandSeen then
		return
	end
	commandSeen = id
	-- clear payload to avoid retaining magnet text
	noctalia.state.set("torrentCommand", nil)
	debugLog("command received id=" .. tostring(id) .. " kind=" .. tostring(raw.kind))

	if raw.generation ~= generation then
		debugLog("command id=" .. tostring(id) .. " rejected: stale generation")
		rejectCommand(raw, "stale")
		return
	end
	if pendingCommand ~= nil or (inFlight ~= nil and inFlight.kind == "command") then
		rejectCommand(raw, "busy")
		return
	end
	local ok, err = commandAllowed(raw)
	if not ok then
		debugLog("command id=" .. tostring(id) .. " rejected: " .. tostring(err or "stale"))
		rejectCommand(raw, err or "stale")
		return
	end
	debugLog("command id=" .. tostring(id) .. " accepted kind=" .. tostring(raw.kind))
	pendingCommand = raw
end

local function stepListNormalize()
	local work = listNormalize
	if work == nil then
		return false
	end
	local last = math.min(#work.raw, work.index + 255)
	for i = work.index, last do
		local row, err = Rpc.normalizeRow(work.raw[i])
		if row == nil or work.byHash[row.hash] ~= nil then
			listNormalize = nil
			handleReadFailure(err or "protocol", "list")
			return false
		end
		work.byHash[row.hash] = row
		table.insert(work.rows, row)
	end
	if last < #work.raw then
		work.index = last + 1
		return true
	end

	rows = work.rows
	rowsByHash = work.byHash
	rowsAtMs = now()
	nextListAt = panelOpen and (rowsAtMs + configuredRefreshMs()) or 0
	listFresh = true
	listNormalize = nil
	pendingPostWriteList = false
	resetBackoff("list")
	setPhase("online", nil)
	finishReconciliation()
	return false
end

local function schedulePanelList()
	if not panelOpen then
		nextListAt = 0
		pendingListRefresh = false
		return
	end
	nextListAt = now() + configuredRefreshMs()
	if noctalia.getConfig("refresh_on_open") ~= false then
		pendingListRefresh = true
	end
end

local function pickWork()
	if inFlight ~= nil then
		return
	end
	if isOfflineMode() then
		setPhase("offline", "offline")
		return
	end
	if not rpc:isConfigured() then
		setPhase("setup", rpc:configError() or "invalid_url")
		return
	end

	if pendingCommand ~= nil then
		local cmd = pendingCommand
		pendingCommand = nil
		local ok, err = commandAllowed(cmd)
		if ok then
			dispatchCommand(cmd)
		else
			rejectCommand(cmd, err or "stale")
		end
		return
	end

	local t = now()
	if t < nextRetryAt then
		return
	end
	if pendingProbe or version == nil then
		requestProbe()
	elseif pendingPostWriteList then
		requestList()
	elseif pendingSummary or (nextSummaryAt > 0 and t >= nextSummaryAt) then
		requestSummary()
	elseif panelOpen and (pendingListRefresh or (nextListAt > 0 and t >= nextListAt)) then
		requestList()
	end
end

local function syncFromConfig()
	local nextUrl = noctalia.getConfig("rpc_url")
	local nextUser = noctalia.getConfig("username")
	local nextPass = noctalia.getConfig("password")
	local nextDebug = noctalia.getConfig("debug") == true
	if nextDebug ~= debugEnabled then
		debugEnabled = nextDebug
		rpc.debug = nextDebug
		debugLog("debug logging " .. (nextDebug and "enabled" or "disabled"))
	end
	local changed = rpc:setConfig({ url = nextUrl, username = nextUser, password = nextPass })
	serverLabel = rpc:serverLabel()
	if changed then
		bumpGeneration("config")
		schedulePanelList()
		if rpc:isConfigured() then
			setPhase("connecting", nil)
		else
			setPhase("setup", rpc:configError())
		end
	else
		publishSnapshot()
	end
end

noctalia.state.watch("panelOpen", function(value)
	panelOpen = value == true
	schedulePanelList()
end)

noctalia.state.watch("refreshRequest", function(value)
	local n = tonumber(value) or 0
	if n <= refreshRequestSeen then
		return
	end
	refreshRequestSeen = n
	if rpc:isConfigured() then
		pendingListRefresh = true
		nextRetryAt = 0
	end
end)

noctalia.state.watch("torrentCommand", function(_value)
	maybeAcceptCommand()
end)

function onConfigChanged()
	local wasOffline = offlineMode
	offlineMode = noctalia.getSetting("shell.offline_mode") == true
	syncFromConfig()
	if offlineMode == wasOffline then
		return
	end
	if offlineMode then
		local stale = inFlight
		inFlight = nil
		listNormalize = nil
		listFresh = false
		if stale and stale.kind == "command" then
			reconcileWrite(stale.command, true)
		end
		setPhase("offline", "offline")
	else
		pendingProbe = rpc:isConfigured()
		pendingListRefresh = panelOpen
		nextRetryAt = 0
	end
end

function onExit(signal, reason)
	debugLog("service exit signal=" .. tostring(signal) .. " reason=" .. tostring(reason))
	inFlight = nil
end

function update()
	maybeAcceptCommand()
	if inFlight ~= nil and now() - inFlight.startedAtMs > 30000 then
		local stale = inFlight
		inFlight = nil
		debugLog("request watchdog kind=" .. stale.kind)
		if stale.kind == "command" then
			reconcileWrite(stale.command, true)
		else
			handleReadFailure("transient", stale.kind)
		end
	end
	if not stepListNormalize() then
		pickWork()
	end
end

syncFromConfig()
schedulePanelList()
