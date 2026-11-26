--!nonstrict
-- menu.luau — window-list switcher panel, opened from the bar widget's right-click.
-- Displays all windows on the active workspace with icons, titles, and marker badges.
-- Click a row to focus the window; × button to close it; right-click a row for a
-- context menu (Focus / Close / Copy title). Filter with the search input at the top.
-- Reads state only (strip_windows); compositor operations go via state requests to
-- the service, which owns the compositor connection.

local snapshot = { windows = {}, label = "" }
local isOpen = false
local filterText = ""

-- Icon cache: separate from widget.luau (different VM). Same FIFO-64 cap.
local ICON_CACHE_MAX = 64
local iconCache = {}
local iconCacheOrder = {}

local function nowMs()
	local ok, value = pcall(function() return noctalia.nowMs() end)
	if ok and type(value) == "number" then return value end
	return os.time() * 1000
end

local function resolveIcon(appId, sizePx)
	if type(appId) ~= "string" or appId == "" then return nil end
	local key = appId .. ":" .. tostring(sizePx)
	local cached = iconCache[key]
	if cached ~= nil then
		return cached ~= false and cached or nil
	end
	local ok, path = pcall(function() return noctalia.appIconPath(appId, sizePx) end)
	local value = (ok and type(path) == "string" and path ~= "") and path or false
	if iconCache[key] == nil then
		if #iconCacheOrder >= ICON_CACHE_MAX then
			local oldest = table.remove(iconCacheOrder, 1)
			iconCache[oldest] = nil
		end
		iconCacheOrder[#iconCacheOrder + 1] = key
	end
	iconCache[key] = value
	return value ~= false and value or nil
end

local function getWindows()
	if type(snapshot) == "table" and type(snapshot.windows) == "table" then
		return snapshot.windows
	end
	return {}
end

local function windowMatchesFilter(w, filter)
	if filter == "" then return true end
	local lf = string.lower(filter)
	local title = string.lower(type(w.title) == "string" and w.title or "")
	local appId = string.lower(type(w.appId) == "string" and w.appId or "")
	return string.find(title, lf, 1, true) ~= nil
		or string.find(appId, lf, 1, true) ~= nil
end

-- ── Context menu ────────────────────────────────────────────────────────────

-- Panel context menu, opened on row right-click (API 28).
-- The result is delivered as a string matching one of the item ids.
local contextWindowId = nil

function ctxFocus()
	if contextWindowId ~= nil then
		noctalia.state.set("strip_focus_request", { id = contextWindowId, seq = nowMs() })
		panel.close()
	end
end

function ctxClose()
	if contextWindowId ~= nil then
		noctalia.state.set("strip_close_request", { id = contextWindowId, seq = nowMs() })
		contextWindowId = nil
	end
end

function ctxCopyTitle()
	if contextWindowId == nil then return end
	local wins = getWindows()
	for _, w in ipairs(wins) do
		if tostring(w.id or "") == contextWindowId then
			local title = type(w.title) == "string" and w.title or ""
			pcall(function() noctalia.copyToClipboard(title, "text/plain") end)
			break
		end
	end
	contextWindowId = nil
end

local function openRowContextMenu(winId)
	contextWindowId = tostring(winId)
	pcall(function()
		panel.openContextMenu({
			items = {
				{ id = "focus", label = noctalia.tr("menu.ctx.focus"), glyph = "arrow-right" },
				{ id = "close", label = noctalia.tr("menu.ctx.close"), glyph = "x", variant = "destructive" },
				{ id = "copy",  label = noctalia.tr("menu.ctx.copy_title"), glyph = "copy" },
			},
			onSelect = function(itemId)
				if itemId == "focus" then ctxFocus()
				elseif itemId == "close" then ctxClose()
				elseif itemId == "copy" then ctxCopyTitle()
				end
			end,
		})
	end)
end

-- ── Row builder ─────────────────────────────────────────────────────────────

local ICON_SIZE = 18
local BADGE_SIZE = 8

local function buildMarkerBadges(w)
	local badges = {}
	if w.urgent == true then
		badges[#badges + 1] = ui.box({
			key = "badge-urgent",
			width = BADGE_SIZE,
			height = BADGE_SIZE,
			radius = BADGE_SIZE / 2,
			fill = "error",
			tooltip = noctalia.tr("menu.badge.urgent"),
		})
	end
	if w.floating == true then
		badges[#badges + 1] = ui.box({
			key = "badge-floating",
			width = BADGE_SIZE,
			height = BADGE_SIZE,
			radius = 1,
			fill = "on_surface_variant/0.5",
			tooltip = noctalia.tr("menu.badge.floating"),
		})
	end
	if w.fullscreen == true then
		badges[#badges + 1] = ui.box({
			key = "badge-fullscreen",
			width = BADGE_SIZE,
			height = BADGE_SIZE,
			radius = 1,
			fill = "tertiary/0.7",
			tooltip = noctalia.tr("menu.badge.fullscreen"),
		})
	end
	if w.pinned == true then
		badges[#badges + 1] = ui.box({
			key = "badge-pinned",
			width = BADGE_SIZE,
			height = BADGE_SIZE,
			radius = 1,
			fill = "secondary/0.7",
			tooltip = noctalia.tr("menu.badge.pinned"),
		})
	end
	return badges
end

local function buildWindowRow(w)
	local id = tostring(w.id or "")
	local title = type(w.title) == "string" and w.title or ""
	local iconPath = resolveIcon(w.appId, ICON_SIZE)

	-- Icon or placeholder
	local iconNode
	if iconPath then
		iconNode = ui.image({ key = "icon", path = iconPath, width = ICON_SIZE, height = ICON_SIZE })
	else
		iconNode = ui.box({ key = "icon-placeholder", width = ICON_SIZE, height = ICON_SIZE, opacity = 0 })
	end

	-- Title label (flexGrow so it fills the row and truncates instead of
	-- squeezing the close button against the text)
	local titleLabel = ui.label({
		key = "title",
		text = title ~= "" and title or (type(w.appId) == "string" and w.appId or ""),
		fontSize = 12,
		maxLines = 1,
		flexGrow = 1,
		fontWeight = w.focused == true and "semibold" or "normal",
		color = w.urgent == true and "error" or (w.focused == true and "on_surface" or "on_surface_variant"),
	})

	-- Marker badges (urgent = red dot, floating = grey, fullscreen = teal, pinned = blue)
	local badges = buildMarkerBadges(w)
	local badgeRow = nil
	if #badges > 0 then
		badgeRow = ui.row({ key = "badges", gap = 3, align = "center" }, badges)
	end

	-- Close button
	local closeBtn = ui.button({
		key = "close",
		glyph = "x",
		variant = "ghost",
		controlSize = "xs",
		onClick = function()
			noctalia.state.set("strip_close_request", { id = id, seq = nowMs() })
		end,
	})

	-- Inner content: icon + title + badges (fills remaining space)
	local innerChildren = { iconNode, titleLabel }
	if badgeRow then
		innerChildren[#innerChildren + 1] = badgeRow
	end
	local inner = ui.row({
		key = "inner",
		gap = 8,
		align = "center",
		flexGrow = 1,
	}, innerChildren)

	-- Full row: inner (flex) + close button
	return ui.row({
		key = "row-" .. id,
		gap = 4,
		align = "center",
		padding = { horizontal = 4, vertical = 3 },
		radius = 6,
		fill = w.focused == true and "primary/0.12" or "transparent",
		onClick = function()
			noctalia.state.set("strip_focus_request", { id = id, seq = nowMs() })
			panel.close()
		end,
		onRightClick = function()
			openRowContextMenu(id)
		end,
	}, { inner, closeBtn })
end

-- ── Render ──────────────────────────────────────────────────────────────────

local function render()
	local allWins = getWindows()
	local wins = {}
	for _, w in ipairs(allWins) do
		if windowMatchesFilter(w, filterText) then
			wins[#wins + 1] = w
		end
	end

	local count = #allWins
	local label = type(snapshot.label) == "string" and snapshot.label ~= "" and snapshot.label or nil

	-- Header
	local headerText = label and (noctalia.tr("menu.title") .. "  ·  " .. label)
		or noctalia.tr("menu.title")
	local header = ui.label({
		key = "header",
		text = headerText,
		fontSize = 13,
		fontWeight = "bold",
	})
	local countLabel = ui.label({
		key = "count",
		text = noctalia.trp("menu.window_count", count, { count = tostring(count) }),
		fontSize = 11,
		color = "on_surface_variant",
	})

	-- Filter input
	local filterInput = ui.input({
		key = "filter",
		placeholder = noctalia.tr("menu.filter_placeholder"),
		value = filterText,
		fontSize = 12,
		onChange = function(text)
			filterText = text or ""
			render()
		end,
	})

	-- Window rows
	local rowNodes = {}
	for _, w in ipairs(wins) do
		rowNodes[#rowNodes + 1] = buildWindowRow(w)
	end

	local emptyNode = nil
	if #wins == 0 then
		emptyNode = ui.label({
			key = "empty",
			text = filterText ~= "" and noctalia.tr("menu.no_match") or noctalia.tr("menu.no_windows"),
			fontSize = 12,
			color = "on_surface_variant",
			textAlign = "center",
		})
	end

	-- Scrollable window list (flexGrow = 1 fills remaining panel height)
	local listContent = emptyNode and { emptyNode } or rowNodes
	local list = ui.scroll({
		key = "win-list",
		flexGrow = 1,
	}, listContent)

	-- Footer buttons
	local footerButtons = ui.row({ key = "footer", gap = 6, align = "center" }, {
		ui.button({
			key = "refresh",
			text = noctalia.tr("menu.refresh"),
			glyph = "refresh",
			variant = "ghost",
			controlSize = "sm",
			onClick = function()
				noctalia.state.set("strip_refresh_request", { seq = nowMs() })
			end,
		}),
		ui.button({
			key = "settings",
			text = noctalia.tr("menu.open_settings"),
			glyph = "settings",
			variant = "ghost",
			controlSize = "sm",
			onClick = "openSettings",
		}),
	})

	panel.render(ui.column({
		key = "root",
		padding = 12,
		gap = 8,
		align = "stretch",
		flexGrow = 1,
	}, {
		header,
		countLabel,
		filterInput,
		ui.separator({ key = "sep", spacing = 2 }),
		list,
		ui.separator({ key = "sep2", spacing = 0 }),
		footerButtons,
	}))
end

-- ── Actions ─────────────────────────────────────────────────────────────────

function openSettings()
	panel.close()
	noctalia.openSettings()
end

function onOpen(_context)
	isOpen = true
	filterText = ""
	render()
end

function onClose()
	isOpen = false
	filterText = ""
end

-- ── State wiring ─────────────────────────────────────────────────────────────

noctalia.state.watch("strip_windows", function(value)
	if type(value) == "table" then snapshot = value end
	if isOpen then render() end
end)

pcall(function()
	local value = noctalia.state.get("strip_windows")
	if type(value) == "table" then snapshot = value end
end)
