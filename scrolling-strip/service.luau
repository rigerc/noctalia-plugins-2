--!nonstrict
-- service.luau — owns the compositor window snapshot for the scrolling strip.
-- Service-first pattern: the widget never polls, it only watches state.
--   strip_windows        : { windows = { { id, focused, title, appId,
--                            floating, fullscreen, pinned, urgent } },
--                            activeId, label }
--   strip_focus_request  : { id, seq } written by widget/panel, carried out here.
--   strip_close_request  : { id, seq } written by panel, carried out here.
--
-- Real-time comes from the compositor event stream (socat on Hyprland,
-- event-stream on Niri). Because streams can be unavailable (no socat) or
-- die silently, update() also re-polls every poll_interval_ms as a safety
-- net — in-flight coalescing in the provider keeps bursts cheap.

local workspaces = require("./lib/providers/workspaces.luau")

local enableWorkspaces = noctalia.getConfig("enable_workspaces")
if enableWorkspaces == nil then enableWorkspaces = true end
local pollMs = noctalia.getConfig("poll_interval_ms") or 500

local function onWindows(snapshot)
	noctalia.state.set("strip_windows", snapshot)
end

noctalia.setUpdateInterval(pollMs)

function update()
	if enableWorkspaces then
		workspaces.refresh()
	end
end

if enableWorkspaces then
	workspaces.start(onWindows)
else
	noctalia.state.set("strip_windows", { windows = {}, activeId = nil, label = "" })
end

function onConfigChanged()
	local wantWs = noctalia.getConfig("enable_workspaces")
	if wantWs == nil then wantWs = true end
	pollMs = noctalia.getConfig("poll_interval_ms") or 500
	noctalia.setUpdateInterval(pollMs)
	if wantWs ~= enableWorkspaces then
		enableWorkspaces = wantWs
		if enableWorkspaces then
			workspaces.stop()
			workspaces.start(onWindows)
		else
			workspaces.stop()
			noctalia.state.set("strip_windows", { windows = {}, activeId = nil, label = "" })
		end
	end
end

-- Focus requests from the widget/panel (their VMs have no compositor
-- connection, so they publish `strip_focus_request` and the service carries it out here).
noctalia.state.watch("strip_focus_request", function(value)
	if type(value) == "table" and value.id ~= nil and value.id ~= "" then
		workspaces.focusWindow(value.id)
	end
end)

-- Close requests from the panel.
noctalia.state.watch("strip_close_request", function(value)
	if type(value) == "table" and value.id ~= nil and value.id ~= "" then
		workspaces.closeWindow(value.id)
	end
end)

-- The right-click menu can request an immediate snapshot without owning a
-- compositor connection of its own.
noctalia.state.watch("strip_refresh_request", function(value)
	if enableWorkspaces and type(value) == "table" and value.seq ~= nil then
		workspaces.refresh()
	end
end)

-- Debug/testing surface:
--   noctalia msg plugin local/scrolling-strip:service all dump
--   noctalia msg plugin local/scrolling-strip:service all refresh
--   noctalia msg plugin local/scrolling-strip:service all focus <window-id>
--   noctalia msg plugin local/scrolling-strip:service all close <window-id>
function onIpc(event, payload)
	if event == "refresh" then
		workspaces.refresh()
	elseif event == "dump" then
		local wins = nil
		pcall(function() wins = noctalia.state.get("strip_windows") end)
		local desc = {}
		if type(wins) == "table" and type(wins.windows) == "table" then
			for _, w in ipairs(wins.windows) do
				local flags = (w.focused and "*" or "")
					.. (w.urgent and "!" or "")
					.. (w.floating and "~" or "")
					.. (w.fullscreen and "F" or "")
					.. (w.pinned and "P" or "")
				desc[#desc + 1] = "[" .. flags .. "]" .. tostring(w.id) .. ":" .. tostring(w.title)
			end
		end
		noctalia.log("strip dump wins=" .. table.concat(desc, " "))
	elseif event == "focus" then
		if payload ~= nil and payload ~= "" then
			workspaces.focusWindow(tostring(payload))
		end
	elseif event == "close" then
		if payload ~= nil and payload ~= "" then
			workspaces.closeWindow(tostring(payload))
		end
	end
end
