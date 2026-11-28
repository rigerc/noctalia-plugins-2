--!nonstrict
-- SPDX-License-Identifier: MIT
-- Bar widget showing Transmission transfer rates and connection state.

local snapshot = noctalia.state.get("snapshot")

local function tr(key, vars)
	if type(vars) == "table" then
		return noctalia.tr(key, vars)
	end
	return noctalia.tr(key)
end

-- hoisted: static locale strings, rebuilt only when the entry reloads
local RATE_UNITS = {
	noctalia.tr("rates.bytes"),
	noctalia.tr("rates.kib"),
	noctalia.tr("rates.mib"),
	noctalia.tr("rates.gib"),
	noctalia.tr("rates.tib"),
}

local function asNumber(value, fallback)
	local n = tonumber(value)
	if n == nil then
		return fallback
	end
	return n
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

local function phaseLabel(s)
	local phase = type(s) == "table" and s.phase or "setup"
	if phase == "online" then
		return noctalia.tr("phase.online")
	end
	if phase == "connecting" then
		return noctalia.tr("phase.connecting")
	end
	if phase == "offline" then
		return noctalia.tr("phase.offline")
	end
	return noctalia.tr("phase.setup")
end

local function render()
	local s = type(snapshot) == "table" and snapshot or {}
	local phase = s.phase or "setup"
	local summary = type(s.summary) == "table" and s.summary or {}
	local down = asNumber(summary.down, 0)
	local up = asNumber(summary.up, 0)
	local active = asNumber(summary.active, 0)
	local total = asNumber(summary.total, 0)

	barWidget.setGlyph("download")

	local text
	if phase == "online" or phase == "offline" then
		text = tr("rates.down", { rate = formatRate(down) })
	else
		text = noctalia.tr("title")
	end
	barWidget.setText(text)

	local color = "on_surface"
	if phase == "offline" or phase == "setup" then
		color = "error"
	elseif phase == "connecting" then
		color = "on_surface_variant"
	end
	barWidget.setColor(color)

	local server = type(s.serverLabel) == "string" and s.serverLabel ~= "" and s.serverLabel or "-"
	local version = type(s.version) == "string" and s.version ~= "" and s.version or "-"
	local tooltip = {
		{ key = noctalia.tr("title"), value = phaseLabel(s) },
		{ key = noctalia.tr("tooltip.server"), value = server },
		{ key = noctalia.tr("tooltip.version"), value = version },
		{ key = noctalia.tr("rates.download"), value = formatRate(down) },
		{ key = noctalia.tr("rates.upload"), value = formatRate(up) },
		{ key = noctalia.tr("tooltip.torrents"), value = tostring(active) .. " / " .. tostring(total) },
		{ key = noctalia.tr("tooltip.action"), value = noctalia.tr("tooltip.open_queue") },
	}
	barWidget.setTooltip(tooltip)
end

noctalia.state.watch("snapshot", function(value)
	snapshot = value
	render()
end)

function onClick()
	noctalia.togglePanel("rigerc/transmission:torrents")
end

render()
