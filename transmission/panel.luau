--!nonstrict
-- SPDX-License-Identifier: MIT
-- Native Transmission queue panel.

local open = noctalia.state.get("panelOpen") == true
local snapshot = noctalia.state.get("snapshot")
local commandResult = noctalia.state.get("commandResult")

local searchText = ""
local searchRevision = 0
local statusFilter = "all"
local sortMode = "activity"
local page = 1
local scrollRevision = 0
local PAGE_SIZE = 30
local SORT_RUN = 128
local MERGE_BATCH = 768
local addOpen = false
local addMagnet = ""
local addMessage = nil
local addPendingId = nil
local removeHash = nil
local removeName = ""
local pendingCommand = nil -- {id, kind, hash, magnet}
local statusMessage = nil -- {text, isError, expiresAtMs}
local lastCommandId = tonumber((commandResult or {}).id) or 0
local lastSeenResultId = lastCommandId
local view = nil
local viewWork = nil
local renderPending = false
local lastRenderMs = 0
local RENDER_THROTTLE_MS = 750

local debugEnabled = noctalia.getConfig("debug") == true

local function debugLog(message)
	if debugEnabled then
		noctalia.log("[transmission:panel] " .. message)
	end
end

local STATUS_VALUES = { "all", "downloading", "seeding", "queued", "paused", "checking", "errors" }
local SORT_VALUES = { "activity", "name", "progress" }

-- hoisted: static locale strings, rebuilt only when the entry reloads
local RATE_UNITS = {
	noctalia.tr("rates.bytes"),
	noctalia.tr("rates.kib"),
	noctalia.tr("rates.mib"),
	noctalia.tr("rates.gib"),
	noctalia.tr("rates.tib"),
}
local STATUS_OPTIONS = {
	noctalia.tr("filter.all"),
	noctalia.tr("filter.downloading"),
	noctalia.tr("filter.seeding"),
	noctalia.tr("filter.queued"),
	noctalia.tr("filter.paused"),
	noctalia.tr("filter.checking"),
	noctalia.tr("filter.errors"),
}
local SORT_OPTIONS = {
	noctalia.tr("sort.activity"),
	noctalia.tr("sort.name"),
	noctalia.tr("sort.progress"),
}

local function indexOf(list, value)
	for i, v in ipairs(list) do
		if v == value then
			return i - 1
		end
	end
	return 0
end

local function tr(key, vars)
	if type(vars) == "table" then
		return noctalia.tr(key, vars)
	end
	return noctalia.tr(key)
end

local function nowMs()
	return noctalia.nowMs()
end

local function asNumber(value, fallback)
	local n = tonumber(value)
	if n == nil then
		return fallback
	end
	return n
end

local function asciiLower(s)
	if type(s) ~= "string" then
		return ""
	end
	return string.lower(s)
end

local function formatRate(bytesPerSec)
	local n = asNumber(bytesPerSec, 0)
	if n < 0 then
		n = 0
	end
	local units = RATE_UNITS
	local value = n
	local idx = 1
	while value >= 1024 and idx < #units do
		value = value / 1024
		idx += 1
	end
	local rounded
	if idx == 1 then
		rounded = tostring(math.floor(value))
	else
		rounded = string.format("%.1f", value)
	end
	return tr("rates.format", { value = rounded, unit = units[idx] })
end

local function formatEta(seconds)
	local s = asNumber(seconds, -1)
	if s < 0 then
		return noctalia.tr("panel.eta_unknown")
	end
	s = math.floor(s)
	if s < 60 then
		return tr("panel.eta", { duration = tr("panel.seconds", { seconds = s }) })
	end
	local days = math.floor(s / 86400)
	s = s % 86400
	local hours = math.floor(s / 3600)
	s = s % 3600
	local minutes = math.floor(s / 60)
	local secs = s % 60
	local duration
	if days > 0 then
		duration = tr("panel.days", { days = days, hours = hours })
	elseif hours > 0 then
		duration = tr("panel.hours", { hours = hours, minutes = minutes })
	else
		duration = tr("panel.minutes", { minutes = minutes, seconds = secs })
	end
	return tr("panel.eta", { duration = duration })
end

local function formatAge(ms)
	if type(ms) ~= "number" or ms <= 0 then
		return noctalia.tr("panel.updated_now")
	end
	local delta = math.max(0, math.floor((nowMs() - ms) / 1000))
	if delta < 5 then
		return noctalia.tr("panel.updated_now")
	end
	if delta < 60 then
		return tr("panel.updated", { age = tr("panel.seconds", { seconds = delta }) })
	end
	local minutes = math.floor(delta / 60)
	if minutes < 60 then
		return tr("panel.updated", { age = tr("panel.minutes", { minutes = minutes, seconds = delta % 60 }) })
	end
	local hours = math.floor(minutes / 60)
	return tr("panel.updated", { age = tr("panel.hours", { hours = hours, minutes = minutes % 60 }) })
end

local function snap()
	if type(snapshot) ~= "table" then
		return {}
	end
	return snapshot
end

local function currentRows()
	local s = snap()
	if type(s.rows) ~= "table" then
		return {}
	end
	return s.rows
end

local function phaseText()
	local s = snap()
	local phase = s.phase or "setup"
	local server = type(s.serverLabel) == "string" and s.serverLabel or ""
	if phase == "connecting" then
		if server ~= "" then
			return tr("phase.connecting_server", { server = server })
		end
		return noctalia.tr("phase.connecting")
	end
	if phase == "online" then
		if server ~= "" then
			return tr("phase.online_server", { server = server })
		end
		return noctalia.tr("phase.online")
	end
	if phase == "offline" then
		if server ~= "" then
			return tr("phase.offline_server", { server = server })
		end
		return noctalia.tr("phase.offline")
	end
	return noctalia.tr("phase.setup")
end

local function statusLabel(status)
	local key = "status." .. tostring(status)
	local value = noctalia.tr(key)
	if value == key then
		return noctalia.tr("status.unknown")
	end
	return value
end

local function failedText(code)
	if type(code) == "string" and code ~= "" then
		local key = "errors." .. code
		local text = noctalia.tr(key)
		if text ~= key then
			return text
		end
	end
	return noctalia.tr("command.failed")
end

local function nameLower(row)
	-- memoized on the panel's own copy of the row (state values are copied per entry)
	local nl = row._nl
	if nl == nil then
		nl = asciiLower(tostring(row.name or ""))
		row._nl = nl
	end
	return nl
end

local function rowMatchesFilter(row, query)
	if type(row) ~= "table" then
		return false
	end
	if query ~= "" then
		local name = nameLower(row)
		if not name:find(query, 1, true) then
			return false
		end
	end
	if statusFilter == "all" then
		return true
	end
	if statusFilter == "errors" then
		return row.hasError == true
	end
	if statusFilter == "downloading" then
		return row.status == "downloading"
	end
	if statusFilter == "seeding" then
		return row.status == "seeding"
	end
	if statusFilter == "paused" then
		return row.status == "paused"
	end
	if statusFilter == "checking" then
		return row.status == "checking" or row.status == "queued_check"
	end
	if statusFilter == "queued" then
		local rs = row.rawStatus
		return rs == 1 or rs == 3 or rs == 5
	end
	return true
end

local function isTransferring(row)
	local rs = row.rawStatus
	return rs == 4 or rs == 6
end

local function compareRows(a, b)
	if sortMode == "name" then
		local an = nameLower(a)
		local bn = nameLower(b)
		if an ~= bn then
			return an < bn
		end
		return tostring(a.hash) < tostring(b.hash)
	end
	if sortMode == "progress" then
		local ap = asNumber(a.percent, 0)
		local bp = asNumber(b.percent, 0)
		if ap ~= bp then
			return ap > bp
		end
		local an = nameLower(a)
		local bn = nameLower(b)
		if an ~= bn then
			return an < bn
		end
		return tostring(a.hash) < tostring(b.hash)
	end
	local at = isTransferring(a) and 1 or 0
	local bt = isTransferring(b) and 1 or 0
	if at ~= bt then
		return at > bt
	end
	local ar = asNumber(a.rateDown, 0) + asNumber(a.rateUp, 0)
	local br = asNumber(b.rateDown, 0) + asNumber(b.rateUp, 0)
	if ar ~= br then
		return ar > br
	end
	local an = nameLower(a)
	local bn = nameLower(b)
	if an ~= bn then
		return an < bn
	end
	return tostring(a.hash) < tostring(b.hash)
end

local function mergeViewRuns(work)
	local source, target = work.rows, work.merged
	for _ = 1, MERGE_BATCH do
		if work.a == nil then
			local first = work.output
			work.middle = math.min(first + work.width, #source + 1)
			work.last = math.min(first + work.width * 2 - 1, #source)
			work.a = first
			work.b = work.middle
		end
		if work.a < work.middle and (work.b > work.last or not compareRows(source[work.b], source[work.a])) then
			target[work.output] = source[work.a]
			work.a += 1
		else
			target[work.output] = source[work.b]
			work.b += 1
		end
		work.output += 1
		if work.output > #source then
			work.rows, work.merged = target, source
			work.width *= 2
			work.output = 1
			work.a = nil
			return
		end
		if work.output > work.last then
			work.a = nil
		end
	end
end

local function stepView(work)
	if work.source ~= nil then
		-- Collect at most one sorted run per callback.
		local rows = work.source
		local scanEnd = math.min(#rows, work.index + SORT_RUN - 1)
		while work.index <= scanEnd and #work.run < SORT_RUN do
			local row = rows[work.index]
			work.index += 1
			if rowMatchesFilter(row, work.query) then
				table.insert(work.run, row)
			end
		end
		if #work.run >= SORT_RUN or work.index > #rows then
			table.sort(work.run, compareRows)
			for _, row in ipairs(work.run) do
				table.insert(work.rows, row)
			end
			table.clear(work.run)
		end
		if work.index <= #rows then
			return false
		end
		work.source = nil
	end
	if work.width < #work.rows then
		mergeViewRuns(work)
	end
	return work.width >= #work.rows
end

local function startView()
	local s = snap()
	if viewWork ~= nil or (s.rowsAtMs or 0) == 0
		or (view and view.generation == s.generation and view.rowsAtMs == s.rowsAtMs) then
		return
	end
	viewWork = {
		generation = s.generation, rowsAtMs = s.rowsAtMs, source = currentRows(),
		index = 1, query = asciiLower(searchText),
		rows = {}, run = {}, merged = {}, width = SORT_RUN, output = 1,
	}
	panel.setNeedsFrameTick(true)
end

local function hasActiveFilters()
	return searchText ~= "" or statusFilter ~= "all"
end

local function resetView()
	page = 1
	scrollRevision += 1
	view = nil
	viewWork = nil
	panel.setNeedsFrameTick(false)
	removeHash = nil
	removeName = ""
end

local function clearPendingIfStale()
	if pendingCommand and pendingCommand.generation ~= snap().generation then
		pendingCommand = nil
		addPendingId = nil
		addMessage = nil
	end
end

local function commandPendingFor(hash, kind)
	if pendingCommand == nil then
		return false
	end
	if pendingCommand.hash ~= hash then
		return false
	end
	if kind ~= nil and pendingCommand.kind ~= kind then
		return false
	end
	return true
end

local function sendCommand(kind, hash, magnet)
	local s = snap()
	if pendingCommand ~= nil or not s.listFresh or view == nil or view.rowsAtMs ~= s.rowsAtMs then
		return false
	end
	local id = math.max(lastCommandId, lastSeenResultId) + 1
	lastCommandId = id
	local cmd = {
		id = id,
		generation = s.generation,
		kind = kind,
		hash = hash,
		magnet = magnet,
	}
	pendingCommand = { id = id, generation = s.generation, kind = kind, hash = hash }
	if kind == "add" then
		addPendingId = id
		addMessage = noctalia.tr("command.add")
	end
	statusMessage = nil
	noctalia.state.set("torrentCommand", cmd)
	debugLog("send " .. tostring(kind) .. " id=" .. tostring(id) .. " generation=" .. tostring(s.generation))
	return true
end

local function openSettings()
	noctalia.openSettings()
end

local function closePanel()
	panel.close()
end

local function requestRefresh()
	local current = asNumber(noctalia.state.get("refreshRequest"), 0)
	noctalia.state.set("refreshRequest", current + 1)
end

local function canPause(row)
	local rs = row.rawStatus
	return rs == 3 or rs == 4 or rs == 5 or rs == 6
end

local function canResume(row)
	return row.rawStatus == 0
end

local render

local function queueRender()
	if not open then
		return
	end
	local now = nowMs()
	if now - lastRenderMs >= RENDER_THROTTLE_MS then
		render()
		return
	end
	renderPending = true
end

render = function()
	if not open then
		return
	end
	renderPending = false
	lastRenderMs = nowMs()
	clearPendingIfStale()
	if statusMessage ~= nil and nowMs() >= statusMessage.expiresAtMs then
		statusMessage = nil
	end
	local s = snap()
	local phase = s.phase or "setup"
	startView()
	local total = #currentRows()
	local filtered = view and view.rows or {}
	local matches = #filtered
	local pageCount = math.max(1, math.ceil(matches / PAGE_SIZE))
	page = math.min(page, pageCount)
	local first = (page - 1) * PAGE_SIZE + 1
	local last = math.min(page * PAGE_SIZE, matches)
	local visible = last >= first and (tostring(first) .. "–" .. tostring(last)) or "0"
	local canManage = s.listFresh == true and view ~= nil and view.rowsAtMs == s.rowsAtMs and pendingCommand == nil
	if removeHash ~= nil and view ~= nil then
		local found = false
		for index = first, last do
			if filtered[index].hash == removeHash then
				found = true
				break
			end
		end
		if not found then
			removeHash = nil
			removeName = ""
		end
	end

	local summary = type(s.summary) == "table" and s.summary or { active = 0, total = 0, down = 0, up = 0 }
	local headerStatus = phaseText()
	if phase == "online" and type(s.version) == "string" and s.version ~= "" then
		headerStatus = tr("panel.version", { connection = headerStatus, version = s.version })
	end
	if phase == "offline" and type(s.errorCode) == "string" and s.errorCode ~= "" then
		local key = "errors." .. s.errorCode
		local reason = noctalia.tr(key)
		if reason ~= key then
			headerStatus = tr("panel.offline_reason", { connection = headerStatus, reason = reason })
		end
	end

	local listChildren = {}

	if phase == "setup" then
		table.insert(listChildren, ui.column({ gap = 8, padding = 20, align = "center" }, {
			ui.label({ text = noctalia.tr("panel.setup"), fontSize = 16, fontWeight = "medium", color = "on_surface" }),
			ui.label({ text = noctalia.tr("panel.example"), fontSize = 12, color = "on_surface_variant" }),
			ui.button({ text = noctalia.tr("actions.settings"), variant = "primary", onClick = "openSettings" }),
		}))
	elseif view == nil and (phase == "connecting" or phase == "online" or total > 0) then
		table.insert(listChildren, ui.column({ padding = 20 }, {
			ui.label({ text = noctalia.tr("panel.loading"), color = "on_surface_variant", fontSize = 13 }),
		}))
	elseif total > 0 and phase == "offline" then
		table.insert(listChildren, ui.row({ padding = 10, radius = 8, fill = "surface_container", gap = 8, align = "center", border = "#00000000", borderWidth = 0 }, {
			ui.glyph({ name = "wifi-off", size = 16, color = "error" }),
			ui.label({ text = noctalia.tr("panel.cached"), color = "on_surface", fontSize = 12, flexGrow = 1 }),
			ui.button({ text = noctalia.tr("actions.retry"), variant = "secondary", onClick = "retryConnection" }),
		}))
	end

	if view ~= nil and phase ~= "setup" then
		if total == 0 and phase == "online" then
			table.insert(listChildren, ui.column({ padding = 20 }, {
				ui.label({ text = noctalia.tr("panel.empty"), color = "on_surface_variant", fontSize = 13 }),
			}))
		elseif matches == 0 and total > 0 then
			table.insert(listChildren, ui.column({ gap = 8, padding = 20 }, {
				ui.label({ text = noctalia.tr("panel.no_matches"), color = "on_surface_variant", fontSize = 13 }),
				ui.button({ text = noctalia.tr("actions.clear"), variant = "secondary", onClick = "clearFilters" }),
			}))
		else
			for index = first, last do
				local row = filtered[index]
				local hash = tostring(row.hash or "")
				local selectedRemove = removeHash == hash
				local rowChildren = {}
				local statusText = tr("panel.row_status", {
					status = statusLabel(row.status),
					percent = tostring(math.floor(asNumber(row.percent, 0) * 100)),
					eta = formatEta(row.eta),
				})

				local actions = {}
				local pendingThis = commandPendingFor(hash, nil)
				if pendingThis then
					local msg = noctalia.tr("command.pending")
					if pendingCommand and pendingCommand.unknown then
						msg = noctalia.tr("command.checking")
					end
					table.insert(actions, ui.label({ text = msg, fontSize = 11, color = "on_surface_variant" }))
				else
					if canResume(row) then
						table.insert(actions, ui.button({ key = "resume-" .. hash, text = noctalia.tr("actions.resume"), variant = "secondary", onClick = function() resumeTorrent(hash) end, enabled = canManage }))
					elseif canPause(row) then
						table.insert(actions, ui.button({ key = "pause-" .. hash, text = noctalia.tr("actions.pause"), variant = "secondary", onClick = function() pauseTorrent(hash) end, enabled = canManage }))
					end
					table.insert(actions, ui.button({ key = "remove-" .. hash, text = noctalia.tr("actions.remove"), variant = "ghost", onClick = function() promptRemove(hash, tostring(row.name or "")) end, enabled = canManage }))
				end

				local errorChildren = {}
				if row.hasError == true then
					local errText = type(row.errorString) == "string" and row.errorString ~= "" and row.errorString or noctalia.tr("panel.torrent_error")
					table.insert(errorChildren, ui.label({ text = errText, fontSize = 11, color = "error", maxLines = 2 }))
				end

				table.insert(rowChildren, ui.row({ key = "row-" .. hash, gap = 12, paddingV = 8, align = "center" }, {
					ui.column({ flexGrow = 1, gap = 4 }, {
						ui.label({ text = tostring(row.name or ""), fontSize = 13, fontWeight = "medium", color = "on_surface", maxLines = 1, tooltip = tostring(row.name or "") }),
						ui.progress({ progress = asNumber(row.percent, 0), height = 3, fill = "primary", track = "outline_variant" }),
						ui.label({ text = statusText, fontSize = 11, color = row.hasError and "error" or "on_surface_variant", maxLines = 1 }),
						(#errorChildren > 0) and ui.column({ gap = 2 }, errorChildren) or ui.box({ width = 0, height = 0, visible = false }),
					}),
					ui.column({ width = 150, gap = 2, align = "end" }, {
						ui.label({ text = tr("rates.down", { rate = formatRate(row.rateDown) }), fontSize = 11, color = "on_surface_variant" }),
						ui.label({ text = tr("rates.up", { rate = formatRate(row.rateUp) }), fontSize = 11, color = "on_surface_variant" }),
					}),
					ui.row({ gap = 6, align = "center" }, actions),
				}))

				if selectedRemove then
					table.insert(rowChildren, ui.box({
						key = "confirm-" .. hash,
						fill = "surface_container",
						radius = 8,
						padding = 12,
						border = "#00000000",
						borderWidth = 0,
					}, {
						ui.column({ gap = 8 }, {
							ui.label({ text = noctalia.tr("panel.confirm_remove"), fontSize = 13, fontWeight = "medium", color = "error" }),
							ui.label({ text = removeName, fontSize = 12, color = "on_surface", maxLines = 2 }),
							ui.label({ text = noctalia.tr("panel.keep_files"), fontSize = 12, color = "on_surface_variant" }),
							ui.row({ gap = 8, justify = "end" }, {
								ui.button({ text = noctalia.tr("actions.cancel"), variant = "ghost", onClick = "cancelRemove" }),
								ui.button({ text = noctalia.tr("actions.remove_torrent"), variant = "destructive", onClick = "confirmRemove", enabled = canManage }),
							}),
						}),
					}))
				end

				table.insert(listChildren, ui.column({ key = "item-" .. hash, gap = 0 }, rowChildren))
				if index < last then
					table.insert(listChildren, ui.separator({ color = "outline_variant" }))
				end
			end
		end
	end

	local addBlock = ui.box({ width = 0, height = 0, visible = false })
	if addOpen then
		local addChildren = {
			ui.label({ text = noctalia.tr("actions.add_torrent"), fontSize = 13, fontWeight = "medium", color = "on_surface" }),
			ui.input({ key = "add-magnet", placeholder = noctalia.tr("panel.magnet_placeholder"), onChange = "onAddMagnetChange", onSubmit = "submitAddMagnet", focus = true }),
			ui.row({ gap = 8, justify = "end" }, {
				ui.button({ text = noctalia.tr("actions.cancel"), variant = "ghost", onClick = "cancelAdd" }),
				ui.button({ text = noctalia.tr("actions.add"), variant = "primary", onClick = "submitAddMagnet", enabled = canManage }),
			}),
		}
		if type(addMessage) == "string" and addMessage ~= "" then
			table.insert(addChildren, 2, ui.label({ text = addMessage, fontSize = 12, color = "on_surface_variant", maxLines = 2 }))
		end
		addBlock = ui.box({ fill = "surface_container", radius = 8, padding = 12, border = "#00000000", borderWidth = 0 }, {
			ui.column({ gap = 8 }, addChildren),
		})
	end

	local messageBlock = ui.box({ width = 0, height = 0, visible = false })
	if statusMessage ~= nil then
		messageBlock = ui.row({
			fill = "surface_container",
			radius = 8,
			padding = 10,
			gap = 8,
			align = "center",
			border = "#00000000",
			borderWidth = 0,
		}, {
			ui.label({
				text = statusMessage.text,
				fontSize = 12,
				color = statusMessage.isError and "error" or "on_surface",
				maxLines = 2,
				flexGrow = 1,
			}),
		})
	end

	local filterRow = ui.row({ gap = 8, align = "center" }, {
		ui.select({ options = STATUS_OPTIONS, selectedIndex = indexOf(STATUS_VALUES, statusFilter), onChange = "onStatusFilter", width = 170 }),
		ui.select({ options = SORT_OPTIONS, selectedIndex = indexOf(SORT_VALUES, sortMode), onChange = "onSortMode", width = 170 }),
		hasActiveFilters() and ui.button({ text = noctalia.tr("actions.clear"), variant = "ghost", onClick = "clearFilters" }) or ui.box({ width = 0, height = 0, visible = false }),
	})

	local countText
	if hasActiveFilters() then
		countText = tr("panel.count_filtered", { visible = visible, matches = matches, total = total })
	else
		countText = tr("panel.count", { visible = visible, total = total })
	end

	local updatedText = formatAge(s.rowsAtMs)

	panel.render(ui.column({ flexGrow = 1, gap = 12, padding = 16 }, {
		ui.row({ align = "center", gap = 8 }, {
			ui.column({ flexGrow = 1, gap = 2 }, {
				ui.label({ text = noctalia.tr("title"), fontSize = 20, fontWeight = "bold", color = "on_surface" }),
				ui.label({ text = headerStatus, fontSize = 12, color = "on_surface_variant", maxLines = 1 }),
			}),
			ui.button({ text = noctalia.tr("actions.add"), variant = "primary", onClick = "toggleAdd", enabled = canManage or addOpen }),
			ui.button({ glyph = "refresh", variant = "ghost", tooltip = noctalia.tr("actions.refresh"), onClick = "refreshNow" }),
			ui.button({ glyph = "settings", variant = "ghost", tooltip = noctalia.tr("actions.settings"), onClick = function() noctalia.openSettings() end }),
			ui.button({ glyph = "x", variant = "ghost", tooltip = noctalia.tr("actions.close"), onClick = function() panel.close() end }),
		}),

		ui.row({ fill = "surface_container", radius = 8, padding = 12, gap = 16, align = "center", border = "#00000000", borderWidth = 0 }, {
			ui.column({ gap = 2, flexGrow = 1 }, {
				ui.label({ text = noctalia.tr("rates.download"), fontSize = 11, color = "on_surface_variant" }),
				ui.label({ text = formatRate(summary.down), fontSize = 16, fontWeight = "medium", color = "on_surface" }),
			}),
			ui.column({ gap = 2, flexGrow = 1 }, {
				ui.label({ text = noctalia.tr("rates.upload"), fontSize = 11, color = "on_surface_variant" }),
				ui.label({ text = formatRate(summary.up), fontSize = 16, fontWeight = "medium", color = "on_surface" }),
			}),
			ui.label({ text = tr("rates.active", { count = asNumber(summary.active, 0) }), fontSize = 12, color = "on_surface_variant" }),
		}),

		ui.input({ key = "search-" .. tostring(searchRevision), placeholder = noctalia.tr("filter.search"), onChange = "onSearchChange", onSubmit = "noop" }),
		filterRow,
		addBlock,
		messageBlock,

		ui.separator({ color = "outline_variant" }),
		ui.scroll({ key = "queue-" .. tostring(scrollRevision), flexGrow = 1, gap = 0, align = "stretch" }, listChildren),
		ui.row({ align = "center", gap = 8 }, {
			ui.label({ text = countText, fontSize = 11, color = "on_surface_variant", flexGrow = 1 }),
			pageCount > 1 and ui.row({ gap = 8 }, {
				ui.button({ text = noctalia.tr("actions.previous_page"), variant = "ghost", onClick = "previousPage", enabled = page > 1 }),
				ui.button({ text = noctalia.tr("actions.next_page"), variant = "ghost", onClick = "nextPage", enabled = page < pageCount }),
			}) or ui.box({ visible = false, width = 0, height = 0 }),
			ui.label({ text = updatedText, fontSize = 11, color = "on_surface_variant" }),
		}),
	}))
end

function noop(_value) end

function onSearchChange(value)
	searchText = type(value) == "string" and value or ""
	resetView()
	render()
end

function onStatusFilter(value)
	local idx = math.floor(tonumber(value) or 0) + 1
	statusFilter = STATUS_VALUES[idx] or "all"
	resetView()
	render()
end

function onSortMode(value)
	local idx = math.floor(tonumber(value) or 0) + 1
	sortMode = SORT_VALUES[idx] or "activity"
	resetView()
	render()
end

function clearFilters()
	searchText = ""
	statusFilter = "all"
	searchRevision += 1
	resetView()
	render()
end

function refreshNow()
	requestRefresh()
	render()
end

function retryConnection()
	requestRefresh()
end

function toggleAdd()
	addOpen = not addOpen
	addMessage = nil
	if not addOpen then
		addMagnet = ""
	end
	render()
end

function onAddMagnetChange(value)
	addMagnet = type(value) == "string" and value or ""
end

function cancelAdd()
	addOpen = false
	addMagnet = ""
	addMessage = nil
	render()
end

function submitAddMagnet(_value)
	local magnet = (type(addMagnet) == "string" and addMagnet or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if magnet == "" or not magnet:lower():match("^magnet:%?") then
		addMessage = noctalia.tr("errors.invalid_input")
		render()
		return
	end
	local ok = sendCommand("add", nil, magnet)
	if not ok then
		addMessage = noctalia.tr("errors.busy")
		render()
		return
	end
	render()
end

function promptRemove(hash, name)
	removeHash = hash
	removeName = name
	render()
end

function cancelRemove()
	removeHash = nil
	removeName = ""
	render()
end

function confirmRemove()
	if removeHash == nil then
		return
	end
	local ok = sendCommand("remove", removeHash, nil)
	if ok then
		removeHash = nil
		removeName = ""
	end
	render()
end

function pauseTorrent(hash)
	sendCommand("pause", hash, nil)
	render()
end

function resumeTorrent(hash)
	sendCommand("resume", hash, nil)
	render()
end

function previousPage()
	page = math.max(1, page - 1)
	scrollRevision += 1
	cancelRemove()
end

function nextPage()
	page += 1
	scrollRevision += 1
	cancelRemove()
end

function openSettings()
	noctalia.openSettings()
end

function closePanel()
	panel.close()
end

noctalia.state.watch("snapshot", function(value)
	local previousGeneration = snap().generation
	snapshot = value
	if previousGeneration ~= snap().generation then
		resetView()
		clearPendingIfStale()
		addOpen = false
		addMagnet = ""
		statusMessage = nil
	end
	queueRender()
end)

noctalia.state.watch("commandResult", function(value)
	if type(value) ~= "table" then
		return
	end
	local id = asNumber(value.id, 0)
	lastSeenResultId = math.max(lastSeenResultId, id)
	if pendingCommand == nil or id ~= pendingCommand.id or value.generation ~= pendingCommand.generation then
		return
	end
	local resultPhase = value.phase
	if resultPhase == "checking" then
		pendingCommand.unknown = true
		if addPendingId == id then
			addMessage = noctalia.tr("command.checking")
		end
	elseif resultPhase ~= "pending" then
		local kind = pendingCommand.kind
		local message
		local isError = resultPhase == "failed" or resultPhase == "unknown"
		if resultPhase == "failed" then
			message = failedText(value.messageCode)
		elseif resultPhase == "unknown" then
			message = noctalia.tr("command.unknown")
		elseif resultPhase == "observed" then
			message = noctalia.tr("command.observed_" .. kind)
		elseif resultPhase == "duplicate" then
			message = noctalia.tr("command.duplicate")
		else
			local key = ({ pause = "paused", resume = "resumed", remove = "removed", add = "added" })[kind]
			message = noctalia.tr("command." .. (key or "succeeded"))
		end
		pendingCommand = nil
		if addPendingId == id then
			addPendingId = nil
			if isError then
				addMessage = message
			else
				addOpen = false
				addMagnet = ""
				addMessage = nil
			end
		end
		if not (kind == "add" and isError and addOpen) then
			statusMessage = { text = message, isError = isError, expiresAtMs = nowMs() + 6000 }
		end
	end
	render()
end)

function onOpen(_context)
	open = true
	panel.setWantsSecondTicks(true)
	noctalia.state.set("panelOpen", true)
	render()
end

function onClose()
	open = false
	renderPending = false
	statusMessage = nil
	viewWork = nil
	removeHash = nil
	removeName = ""
	noctalia.state.set("panelOpen", false)
	panel.setNeedsFrameTick(false)
end

function onFrameTick()
	if open and viewWork and stepView(viewWork) then
		view = { generation = viewWork.generation, rowsAtMs = viewWork.rowsAtMs, rows = viewWork.rows }
		viewWork = nil
		panel.setNeedsFrameTick(false)
		render()
	end
end

function update()
	if statusMessage ~= nil and nowMs() >= statusMessage.expiresAtMs then
		statusMessage = nil
		if open then
			render()
		end
	end
	if renderPending and open then
		local now = nowMs()
		if now - lastRenderMs >= RENDER_THROTTLE_MS then
			render()
		end
	end
end

if open then
	panel.setWantsSecondTicks(true)
	render()
end
