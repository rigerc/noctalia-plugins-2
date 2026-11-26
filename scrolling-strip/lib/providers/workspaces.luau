--!nonstrict
-- lib/providers/workspaces.luau — compositor window provider (Hyprland/Niri).
-- Publishes snapshots shaped for the scrolling strip:
--   { windows = { {
--       id=string, focused=bool, title=string?, appId=string?,
--       floating=bool?, fullscreen=bool?, pinned=bool?, urgent=bool?
--     } }, activeId=string?, label=string }
-- "windows" holds the focused workspace's windows only, in compositor
-- (taskbar) order, capped by the caller. Silent empty snapshot when no
-- supported compositor exists.
-- Returns exactly one table (module contract, plugin_api >= 22).

local M = {}

local SEPARATOR = "__NOCTALIA_STRIP_WS_SEP__"
local mode = "none" -- "hypr" | "niri" | "none"
local refreshInFlight = false
local refreshPending = false
local publishFn = nil
-- runStream handles tracked internally; set to true while a stream is live so
-- M.stop() can signal that no new snapshot callbacks should fire.
local streamActive = false

local function shellQuote(value)
	return "'" .. string.gsub(tostring(value or ""), "'", "'\"'\"'") .. "'"
end

-- ── Hyprland ─────────────────────────────────────────────────────────────

local function publishHypr(clientsJson, activeJson, wsJson, directionJson)
	local clients = noctalia.json.decode(clientsJson)
	if type(clients) ~= "table" then
		noctalia.log("strip ws: clients JSON invalid, keeping last state")
		return
	end
	-- activewindow is absent/invalid when nothing is focused; that is normal.
	local active = noctalia.json.decode(activeJson)
	if type(active) ~= "table" then
		active = {}
	end
	local activeAddr = active.address
	local activeWs = nil
	if type(active.workspace) == "table" then
		activeWs = active.workspace.id
	end
	if activeWs == nil then
		-- No focused window (empty workspace, layer focused): fall back to
		-- the active workspace so the line still shows its windows.
		local ws = noctalia.json.decode(wsJson or "")
		if type(ws) == "table" and ws.id ~= nil then
			activeWs = ws.id
		end
	end
	-- Fall back to the active window's workspace; without one, show all.
	local direction = "right"
	local directionOption = noctalia.json.decode(directionJson or "")
	if type(directionOption) == "table" and type(directionOption.str) == "string" then
		direction = directionOption.str
	end
	local verticalLayout = direction == "up" or direction == "down"
	local list = {}
	for ordinal, c in ipairs(clients) do
		local wsId = nil
		if type(c.workspace) == "table" then
			wsId = c.workspace.id
		end
		if activeWs == nil or wsId == activeWs then
			local x, y = 0, 0
			if type(c.at) == "table" then
				x = tonumber(c.at[1]) or 0
				y = tonumber(c.at[2]) or 0
			end
			local appIdValue = c.class or c.initialClass
			if appIdValue == nil or appIdValue == "" then
				appIdValue = nil
			else
				appIdValue = tostring(appIdValue)
			end
			table.insert(list, {
				id = tostring(c.address or ""),
				focused = activeAddr ~= nil and c.address == activeAddr,
				title = tostring(c.title or c.class or c.initialClass or ""),
				appId = appIdValue,
				-- Markers: decode defensively — older Hyprland versions may
				-- lack `urgent`; `fullscreen` is an integer bitmask (non-zero
				-- means some form of fullscreen).
				floating = c.floating == true,
				fullscreen = (tonumber(c.fullscreen) or 0) ~= 0
					or (tonumber(c.fullscreenClient) or 0) ~= 0,
				pinned = c.pinned == true,
				urgent = c.urgent == true,
				_sortFloating = c.floating == true,
				_sortPrimary = verticalLayout and y or x,
				_sortSecondary = verticalLayout and x or y,
				_sortOrdinal = ordinal,
			})
		end
	end
	-- `hyprctl clients` is enumeration/mapping order, not scrolling-layout
	-- order. Sort tiled windows by their physical position on the tape;
	-- floating windows have no tape position, so keep them after tiled ones.
	table.sort(list, function(a, b)
		if a._sortFloating ~= b._sortFloating then
			return not a._sortFloating
		end
		if a._sortPrimary ~= b._sortPrimary then
			return a._sortPrimary < b._sortPrimary
		end
		if a._sortSecondary ~= b._sortSecondary then
			return a._sortSecondary < b._sortSecondary
		end
		return a._sortOrdinal < b._sortOrdinal
	end)
	for _, window in ipairs(list) do
		window._sortFloating = nil
		window._sortPrimary = nil
		window._sortSecondary = nil
		window._sortOrdinal = nil
	end
	if publishFn then
		publishFn({
			windows = list,
			activeId = activeAddr and tostring(activeAddr) or nil,
			label = activeWs ~= nil and ("ws " .. tostring(activeWs)) or "",
		})
	end
end

local function hyprSnapshot()
	if not streamActive then return end
	if refreshInFlight then
		refreshPending = true
		return
	end
	refreshInFlight = true
	-- NOTE: no && chaining: `hyprctl -j activewindow` exits non-zero when
	-- nothing is focused, which must NOT fail the whole snapshot.
	local cmd = "clients=$(hyprctl -j clients 2>/dev/null);"
		.. " active=$(hyprctl -j activewindow 2>/dev/null);"
		.. " ws=$(hyprctl -j activeworkspace 2>/dev/null);"
		.. " direction=$(hyprctl -j getoption scrolling:direction 2>/dev/null);"
		.. " printf '%s\\n" .. SEPARATOR .. "\\n%s\\n" .. SEPARATOR .. "\\n%s\\n" .. SEPARATOR
		.. "\\n%s\\n' \"$clients\" \"$active\" \"$ws\" \"$direction\""
	noctalia.runAsync(cmd, function(res)
		refreshInFlight = false
		if refreshPending then
			refreshPending = false
			hyprSnapshot()
			return
		end
		if res.exitCode ~= 0 then
			return
		end
		local s1, e1 = string.find(res.stdout, "\n" .. SEPARATOR .. "\n", 1, true)
		if not s1 then
			return
		end
		local s2, e2 = string.find(res.stdout, "\n" .. SEPARATOR .. "\n", e1 + 1, true)
		if not s2 then
			return
		end
		local s3, e3 = string.find(res.stdout, "\n" .. SEPARATOR .. "\n", e2 + 1, true)
		if not s3 then
			return
		end
		publishHypr(
			string.sub(res.stdout, 1, s1 - 1),
			string.sub(res.stdout, e1 + 1, s2 - 1),
			string.sub(res.stdout, e2 + 1, s3 - 1),
			string.sub(res.stdout, e3 + 1)
		)
	end, 5000)
end

local HYPR_RECONNECT_SENTINEL = "__STRIP_HYPR_RECONNECT__"
local NIRI_RECONNECT_SENTINEL = "__STRIP_NIRI_RECONNECT__"

local function hyprStream()
	if not noctalia.commandExists("socat") then
		noctalia.log("strip ws: socat missing, Hyprland updates via poll fallback")
		return
	end
	local runtimeDir = noctalia.getenv("XDG_RUNTIME_DIR")
	local sig = noctalia.getenv("HYPRLAND_INSTANCE_SIGNATURE")
	if not runtimeDir or not sig then
		noctalia.log("strip ws: Hyprland env missing, updates via poll fallback")
		return
	end
	local socket = runtimeDir .. "/hypr/" .. sig .. "/.socket2.sock"
	-- `exec socat` replaces the shell so Noctalia's stream termination kills
	-- socat directly (no orphaned shell parent).
	-- `kill -0 "$P"` guards the outer loop so a hard host crash does not
	-- leave a zombie shell cycling every 5 seconds indefinitely.
	-- A sentinel line is printed before each socat connect so the callback
	-- can trigger an immediate snapshot on every (re)connect, ensuring the
	-- strip is fresh even when no window events follow reconnection.
	local cmd = "P=$PPID; while kill -0 \"$P\" 2>/dev/null; do"
		.. " while [ ! -S " .. shellQuote(socket) .. " ]; do sleep 5; done;"
		.. " printf '" .. HYPR_RECONNECT_SENTINEL .. "\\n';"
		.. " exec socat -u UNIX-CONNECT:" .. shellQuote(socket) .. " - 2>&1;"
		.. " sleep 5; done"
	noctalia.runStream(cmd, function(line)
		if line == HYPR_RECONNECT_SENTINEL then
			-- Stream just (re)connected: take a fresh snapshot so the strip
			-- reflects reality even if no window events fire after reconnect.
			hyprSnapshot()
			return
		end
		local ev = string.match(line or "", "^([%a%d_]+)>>")
		if ev == "openwindow" or ev == "closewindow" or ev == "movewindow" or ev == "movewindowv2"
			or ev == "activewindow" or ev == "activewindowv2" or ev == "workspace" or ev == "workspacev2" then
			hyprSnapshot()
		end
	end)
end

-- ── Niri ─────────────────────────────────────────────────────────────────

local function publishNiri(windowsJson)
	local wins = noctalia.json.decode(windowsJson)
	if type(wins) ~= "table" then
		return
	end
	local focusWs = nil
	for _, w in ipairs(wins) do
		if w.is_focused then
			focusWs = w.workspace_id
			break
		end
	end
	local list = {}
	for ordinal, w in ipairs(wins) do
		if focusWs == nil or w.workspace_id == focusWs then
			local column, row = math.huge, math.huge
			if type(w.layout) == "table" and type(w.layout.pos_in_scrolling_layout) == "table" then
				column = tonumber(w.layout.pos_in_scrolling_layout[1]) or math.huge
				row = tonumber(w.layout.pos_in_scrolling_layout[2]) or math.huge
			end
			local niriAppId = w.app_id
			if niriAppId == nil or niriAppId == "" then
				niriAppId = nil
			else
				niriAppId = tostring(niriAppId)
			end
			table.insert(list, {
				id = tostring(w.id or ""),
				focused = w.is_focused == true,
				title = tostring(w.title or w.app_id or ""),
				appId = niriAppId,
				-- Markers: Niri exposes is_floating and is_urgent directly.
				-- Niri has no pinned/fullscreen concepts in the same form.
				floating = w.is_floating == true or column == math.huge,
				fullscreen = false,
				pinned = false,
				urgent = w.is_urgent == true,
				_sortFloating = w.is_floating == true or column == math.huge,
				_sortColumn = column,
				_sortRow = row,
				_sortOrdinal = ordinal,
			})
		end
	end
	-- Niri exposes the canonical tiled position as (column, row). Its window
	-- enumeration order is unrelated to the scrolling layout.
	table.sort(list, function(a, b)
		if a._sortFloating ~= b._sortFloating then
			return not a._sortFloating
		end
		if a._sortColumn ~= b._sortColumn then
			return a._sortColumn < b._sortColumn
		end
		if a._sortRow ~= b._sortRow then
			return a._sortRow < b._sortRow
		end
		return a._sortOrdinal < b._sortOrdinal
	end)
	for _, window in ipairs(list) do
		window._sortFloating = nil
		window._sortColumn = nil
		window._sortRow = nil
		window._sortOrdinal = nil
	end
	if publishFn then
		publishFn({ windows = list, activeId = nil, label = "" })
	end
end

local function niriSnapshot()
	if not streamActive then return end
	if refreshInFlight then
		refreshPending = true
		return
	end
	refreshInFlight = true
	noctalia.runAsync("niri msg --json windows 2>/dev/null", function(res)
		refreshInFlight = false
		if refreshPending then
			refreshPending = false
			niriSnapshot()
			return
		end
		if res.exitCode ~= 0 then
			return
		end
		publishNiri(res.stdout)
	end, 5000)
end

local function niriStream()
	-- Wrap in a reconnect loop so the stream recovers after a Niri restart or
	-- transient socket error. `kill -0 "$P"` prevents a zombie shell loop if
	-- the Noctalia host crashes. A sentinel line before each connect triggers
	-- an immediate snapshot on reconnect (same pattern as hyprStream).
	local cmd = "P=$PPID; while kill -0 \"$P\" 2>/dev/null; do"
		.. " printf '" .. NIRI_RECONNECT_SENTINEL .. "\\n';"
		.. " niri msg --json event-stream 2>/dev/null;"
		.. " sleep 3; done"
	noctalia.runStream(cmd, function(line)
		if line == NIRI_RECONNECT_SENTINEL then
			-- Stream just (re)connected: take a fresh snapshot immediately.
			niriSnapshot()
			return
		end
		local ev = noctalia.json.decode(line or "")
		if type(ev) ~= "table" then
			return
		end
		if ev.WindowOpenedOrChanged ~= nil or ev.WindowClosed ~= nil
			or ev.WindowFocusChanged ~= nil or ev.WindowLayoutsChanged ~= nil
			or ev.WindowUrgencyChanged ~= nil
			or ev.WorkspaceActivated ~= nil or ev.WorkspacesChanged ~= nil then
			niriSnapshot()
		end
	end)
end

-- ── Public ───────────────────────────────────────────────────────────────

-- Starts detection + snapshot + live stream. publish(snapshot) is called on
-- every change; call it once with the initial value yourself if needed.
function M.start(publish)
	publishFn = publish
	streamActive = true
	if noctalia.commandExists("hyprctl") then
		mode = "hypr"
		noctalia.log("strip ws: Hyprland mode, live stream + poll fallback")
		hyprSnapshot()
		hyprStream()
	elseif noctalia.commandExists("niri") then
		mode = "niri"
		noctalia.log("strip ws: Niri mode, live event-stream")
		niriSnapshot()
		niriStream()
	else
		mode = "none"
		noctalia.log("strip ws: no supported compositor, line stays empty")
		publish({ windows = {}, activeId = nil, label = "" })
	end
end

-- Stops the provider: any in-flight snapshot callbacks become no-ops so that
-- a subsequent M.start() call does not receive results from stale streams.
-- The underlying runStream processes are terminated by the host on reload;
-- this only prevents their callbacks from publishing after M.stop().
function M.stop()
	streamActive = false
	publishFn = nil
	refreshInFlight = false
	refreshPending = false
end

function M.refresh()
	if not streamActive then return end
	if mode == "hypr" then
		hyprSnapshot()
	elseif mode == "niri" then
		niriSnapshot()
	end
end

function M.focusWindow(id)	if id == nil or id == "" then
		noctalia.log("strip ws: focus refused (empty id)")
		return
	end
	if mode == "hypr" then
		-- Hyprland >= 0.55 speaks Lua dispatchers; older releases use the
		-- legacy `focuswindow address:…` form. Try new first; fall back to
		-- legacy only when the dispatcher is genuinely unknown (not when the
		-- window no longer exists or another runtime error occurred).
		local idStr = tostring(id)
		local newCmd = "hyprctl dispatch 'hl.dsp.focus({ window = \"address:" .. idStr .. "\" })'"
		noctalia.runAsync(newCmd, function(res)
			if res.exitCode ~= 0 then
				local isUnknownDispatcher = type(res.stderr) == "string"
					and (string.find(res.stderr, "unknown dispatcher", 1, true) ~= nil
						or string.find(res.stderr, "No such dispatcher", 1, true) ~= nil)
				if isUnknownDispatcher then
					noctalia.runAsync("hyprctl dispatch focuswindow address:" .. idStr, function(res2)
						if res2.exitCode ~= 0 then
							noctalia.log("strip ws: focuswindow legacy failed for " .. idStr)
						end
					end)
				else
					noctalia.log("strip ws: focuswindow new-api failed for " .. idStr .. ": " .. tostring(res.stderr))
				end
			end
		end)
	elseif mode == "niri" then
		noctalia.runAsync("niri msg action focus-window --id " .. shellQuote(id), function(res)
			if res.exitCode ~= 0 then
				noctalia.log("strip ws: niri focus failed for " .. tostring(id))
			end
		end)
	else
		noctalia.log("strip ws: focus ignored (no compositor)")
	end
end

function M.closeWindow(id)
	if id == nil or id == "" then
		noctalia.log("strip ws: close refused (empty id)")
		return
	end
	if mode == "hypr" then
		local idStr = tostring(id)
		noctalia.runAsync("hyprctl dispatch closewindow address:" .. idStr, function(res)
			if res.exitCode ~= 0 then
				noctalia.log("strip ws: closewindow failed for " .. idStr)
			end
		end)
	elseif mode == "niri" then
		noctalia.runAsync("niri msg action close-window --id " .. shellQuote(id), function(res)
			if res.exitCode ~= 0 then
				noctalia.log("strip ws: niri close failed for " .. tostring(id))
			end
		end)
	else
		noctalia.log("strip ws: close ignored (no compositor)")
	end
end

return M
