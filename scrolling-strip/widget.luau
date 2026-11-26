--!nonstrict
-- widget.luau — a one-line window indicator for scrolling-layout workflows.
-- Renders ONLY the scrolling strip: one segment per window on the focused
-- workspace, the active window long and highlighted. Nothing else.
-- Click a segment to focus it, scroll to cycle focus across the strip.

-- ── Config (plugin-level settings are seeded into every entry) ────────────
local function boolConfig(key, fallback)
	local value = noctalia.getConfig(key)
	if value == nil then return fallback end
	return value == true
end

local function numConfig(key, fallback)
	local value = tonumber(noctalia.getConfig(key))
	if value == nil then return fallback end
	return value
end

local function enumConfig(key, fallback, allowed)
	local value = noctalia.getConfig(key)
	if value == nil then return fallback end
	for _, a in ipairs(allowed) do
		if value == a then return value end
	end
	return fallback
end

-- All config variables are module-level so onConfigChanged can refresh them.
local showLine, maxDots, inactiveLengthBase, activeLengthBase
local segmentThicknessBase, segmentGapBase, segmentStyle, showOverflow
local colorMode, activeColor, inactiveColor, overflowColor
local backgroundStyle, backgroundColor
local animationsEnabled, animationStyle, animationDuration, animationEasing
local stripAlignment, stripAlignOffsetBase
local showFocusedTitle, focusedTitlePosition, focusedTitleMaxWidth
local focusedTitleFontSizeBase, focusedTitleBold
local focusedTitleColorMode, focusedTitleColor
local highlightHovered, previewHoveredTitle
local stripScale, titleScale
local showFocusedIcon, focusedIconPosition, focusedIconSizeBase
local scrollDirectionInverted
local showSegmentTooltips, tooltipFormat
local showUrgent, urgentColor, urgentBlink
local markFloating
-- ── New settings (v0.9) ────────────────────────────────────────────────────
local activeSoftness, activeGlowColor      -- softness / glow
local hoverGrowPx                          -- hover-grow
local segmentContent                       -- icon-only / icon+bar mode
local segmentIconSizeBase                  -- per-segment icon size
local titleOverflow, marqueeSpeedCps       -- marquee title
local animateAddRemove                     -- entrance / exit
local animationStaggerMs                   -- stagger indicator

-- Scaled sizes derived from base values and scale factors.
local effInactiveLength, effActiveLength, effThickness, effGap
local effOverflowFont, effBgPadding, effAlignOffset
local effTitleFont, effIconSize, effTitleOuterGap, effIconGap
local effSegIconSize, effHoverGrow         -- per-segment icon + hover-grow scaled

local function readConfig()
	showLine = boolConfig("enable_workspaces", true)
	maxDots = numConfig("max_window_dots", 8)
	inactiveLengthBase = numConfig("inactive_length", 8)
	activeLengthBase = numConfig("active_length", 24)
	segmentThicknessBase = numConfig("segment_thickness", 4)
	segmentGapBase = numConfig("segment_gap", 4)
	segmentStyle = enumConfig("segment_style", "pill", { "pill", "rounded", "square" })
	showOverflow = boolConfig("show_overflow", true)
	colorMode = enumConfig("color_mode", "theme", { "theme", "custom" })
	activeColor = colorMode == "custom" and (noctalia.getConfig("active_color") or "#89B4FA") or "primary"
	inactiveColor = colorMode == "custom" and (noctalia.getConfig("inactive_color") or "#6C7086") or "secondary"
	overflowColor = colorMode == "custom" and (noctalia.getConfig("overflow_color") or "#A6ADC8") or "on_surface_variant"
	backgroundStyle = enumConfig("background_style", "transparent", { "transparent", "subtle", "custom" })
	backgroundColor = noctalia.getConfig("background_color") or "#313244"
	animationsEnabled = boolConfig("animations_enabled", true)
	animationStyle = enumConfig("animation_style", "resize", { "resize", "fade", "both" })
	animationDuration = numConfig("animation_duration_ms", 180)
	animationEasing = enumConfig("animation_easing", "ease_out", { "linear", "ease_out", "ease_in", "ease_in_out", "back_out" })
	stripAlignment = enumConfig("strip_alignment", "middle", { "top", "middle", "bottom" })
	stripAlignOffsetBase = numConfig("strip_align_offset", 8)
	showFocusedTitle = boolConfig("show_focused_title", false)
	focusedTitlePosition = enumConfig("focused_title_position", "left", { "left", "right" })
	focusedTitleMaxWidth = numConfig("focused_title_max_width", 160)
	focusedTitleFontSizeBase = numConfig("focused_title_font_size", 11)
	focusedTitleBold = boolConfig("focused_title_bold", false)
	focusedTitleColorMode = enumConfig("focused_title_color_mode", "theme", { "theme", "custom" })
	focusedTitleColor = focusedTitleColorMode == "custom" and (noctalia.getConfig("focused_title_color") or "#CDD6F4") or "on_surface"
	highlightHovered = boolConfig("highlight_hovered_window", true)
	previewHoveredTitle = boolConfig("preview_hovered_title", false)
	stripScale = math.max(0.01, numConfig("strip_scale", 1.0))
	titleScale = math.max(0.01, numConfig("focused_title_scale", 1.0))
	showFocusedIcon = boolConfig("show_focused_icon", false)
	focusedIconPosition = enumConfig("focused_icon_position", "left", { "left", "right" })
	focusedIconSizeBase = numConfig("focused_icon_size", 14)
	scrollDirectionInverted = boolConfig("scroll_direction_inverted", false)
	showSegmentTooltips = boolConfig("show_segment_tooltips", true)
	tooltipFormat = enumConfig("tooltip_format", "title", { "title", "app_title", "title_app" })
	showUrgent = boolConfig("show_urgent", true)
	urgentColor = colorMode == "custom" and (noctalia.getConfig("urgent_color") or "#F38BA8") or "error"
	urgentBlink = boolConfig("urgent_blink", true)
	markFloating = enumConfig("mark_floating", "none", { "none", "border", "dim" })
	-- v0.9 new settings
	activeSoftness = numConfig("active_softness", 0)
	activeGlowColor = noctalia.getConfig("active_glow_color") or (activeColor .. "/0.5")
	hoverGrowPx = numConfig("hover_grow_px", 2)
	segmentContent = enumConfig("segment_content", "bar", { "bar", "icon", "icon_bar" })
	segmentIconSizeBase = numConfig("segment_icon_size", 14)
	titleOverflow = enumConfig("title_overflow", "truncate", { "truncate", "marquee" })
	marqueeSpeedCps = math.max(1, numConfig("marquee_speed_cps", 6))
	animateAddRemove = boolConfig("animate_add_remove", true)
	animationStaggerMs = math.max(0, numConfig("animation_stagger_ms", 0))
end

local IDLE_INTERVAL_MS = 600000
local ANIMATION_INTERVAL_MS = 16
local HOVER_OPACITY = 0.55
-- Marquee timing constants
local MARQUEE_HOLD_MS = 1200
local MARQUEE_TICK_MS = 1000 / 6  -- recalculated per speed but used as base

-- ── Scaled sizes (base × scale, rounded) ───────────────────────────────────
-- A positive base never rounds below 1px, so a small size survives a low
-- scale. A zero (or negative) base stays 0: gap / hover-grow / align-offset
-- settings of 0 must mean "none", not a 1px hairline.
local function scaleSize(base, scale)
	local b = tonumber(base) or 0
	local s = tonumber(scale) or 1.0
	if s <= 0 then
		s = 1.0
	end
	if b <= 0 then
		return 0
	end
	return math.max(1, math.floor(b * s + 0.5))
end

local function computeScaledSizes()
	effInactiveLength = scaleSize(inactiveLengthBase, stripScale)
	effActiveLength = scaleSize(activeLengthBase, stripScale)
	effThickness = scaleSize(segmentThicknessBase, stripScale)
	effGap = scaleSize(segmentGapBase, stripScale)
	effOverflowFont = scaleSize(10, stripScale)
	effBgPadding = scaleSize(4, stripScale)
	effAlignOffset = scaleSize(stripAlignOffsetBase, stripScale)
	effTitleFont = scaleSize(focusedTitleFontSizeBase, titleScale)
	effIconSize = scaleSize(focusedIconSizeBase, titleScale)
	effTitleOuterGap = scaleSize(6, titleScale)
	effIconGap = scaleSize(6, titleScale)
	effSegIconSize = scaleSize(segmentIconSizeBase, stripScale)
	effHoverGrow = scaleSize(hoverGrowPx, stripScale)
end

readConfig()
computeScaledSizes()

-- ── State ─────────────────────────────────────────────────────────────────
local winSnapshot = { windows = {} } -- strip_windows snapshot
local lastFocusedId = nil
local transitionStartMs = nil
local transitionFrom = {}
local transitionTargetId = nil
local hoveredWindowId = nil

-- Title fade-through state: rendered payload is what is drawn (with opacity),
-- pending payload is the newest target during a fade.
local titleRendered = nil -- { winId, title, appId, iconPath } | nil
local titlePending = nil
local titlePhase = nil -- "out" | "in" | nil
local titlePhaseStartMs = nil
local titleOutFrom = 1.0

-- ── Marquee state ─────────────────────────────────────────────────────────
local marqueeOffset = 0            -- char index of first visible char (0-based)
local marqueeDir = 1               -- +1 forward, -1 backward
local marqueeHoldUntil = 0         -- nowMs() until which we hold position
local marqueeLastTickMs = 0        -- last time we advanced a char
local marqueeLastTitle = nil       -- title string the current marquee run is for

-- ── Hover-grow state ─────────────────────────────────────────────────────
-- Per-segment hover amounts: id → { amount: 0..1, startMs, target: 0|1 }
local hoverAmounts = {}
local HOVER_ANIM_MS = 100

-- ── Entrance / exit (add/remove animation) state ─────────────────────────
local TOMBSTONE_MAX = 8
local knownIds = {}         -- id → true: ids seen in last snapshot
local enterStart = {}       -- id → nowMs() when this id first appeared
local tombstones = {}       -- ordered list of { id, lastLength, startMs }
local tombstoneMap = {}     -- id → index in tombstones (quick lookup)

-- Vertical bar flag: set at the top of render() so buildSegment can use it
-- without being passed it as an argument. Reads barWidget.isVertical() once
-- per frame inside render().
local vertical = false

-- Icon path cache with a simple FIFO eviction cap (64 entries) to prevent
-- unbounded growth on desktops that cycle through many applications.
local ICON_CACHE_MAX = 64
local iconCache = {}   -- key → path|false
local iconCacheOrder = {}  -- ordered list of keys for eviction
local tooltipActive = false  -- true when we have set a capsule tooltip
local render -- forward declaration (handleHover re-renders locally)

local function nowMs()
	local ok, v = pcall(function() return noctalia.nowMs() end)
	if ok and type(v) == "number" then return v end
	return os.time() * 1000
end

local function wins()
	if type(winSnapshot) == "table" and type(winSnapshot.windows) == "table" then
		return winSnapshot.windows
	end
	return {}
end

local function clamp(value, low, high)
	return math.min(high, math.max(low, value))
end

local function ease(value)
	local t = clamp(value, 0, 1)
	if animationEasing == "linear" then
		return t
	elseif animationEasing == "ease_in" then
		return t * t * t
	elseif animationEasing == "ease_in_out" then
		if t < 0.5 then return 4 * t * t * t end
		local u = -2 * t + 2
		return 1 - (u * u * u) / 2
	elseif animationEasing == "back_out" then
		local c1 = 1.70158
		local c3 = c1 + 1
		local u = t - 1
		return 1 + c3 * u * u * u + c1 * u * u
	end
	local u = 1 - t
	return 1 - u * u * u
end

-- Simple linear ease for short-lived animations not tied to the main easing.
local function easeLinear(t)
	return clamp(t, 0, 1)
end

local function focusedId(list)
	for _, window in ipairs(list) do
		if window.focused == true then return tostring(window.id or "") end
	end
	return nil
end

local function findWindow(list, id)
	if id == nil then
		return nil
	end
	local want = tostring(id)
	for _, window in ipairs(list) do
		if tostring(window.id or "") == want then
			return window
		end
	end
	return nil
end

local function getFocusedWindow(list)
	for _, window in ipairs(list) do
		if window.focused == true then
			return window
		end
	end
	return nil
end

local function getHoveredWindow(list)
	if hoveredWindowId == nil then
		return nil
	end
	local w = findWindow(list, hoveredWindowId)
	if w == nil then
		return nil
	end
	if w.focused == true then
		return nil
	end
	return w
end

local function getDisplayWindow(list)
	if previewHoveredTitle then
		local hovered = getHoveredWindow(list)
		if hovered ~= nil then
			return hovered
		end
	end
	return getFocusedWindow(list)
end

local function resolveIconPath(appId, sizePx)
	if type(appId) ~= "string" or appId == "" then
		return nil
	end
	local key = appId .. ":" .. tostring(sizePx)
	local cached = iconCache[key]
	if cached ~= nil then
		if cached == false then
			return nil
		end
		return cached
	end
	local ok, path = pcall(function()
		return noctalia.appIconPath(appId, sizePx)
	end)
	local value = (ok and type(path) == "string" and path ~= "") and path or false
	-- Evict oldest entry if at capacity before inserting.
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

-- resolveIconPath gated by showFocusedIcon (title-block icon).
local function resolveTitleIconPath(appId, sizePx)
	if not showFocusedIcon then
		return nil
	end
	return resolveIconPath(appId, sizePx)
end

local function makeTitlePayload(win, iconPath)
	if win == nil then
		return { winId = "", title = "", appId = nil, iconPath = nil }
	end
	local title = win.title
	if type(title) ~= "string" then
		title = ""
	end
	local appId = win.appId
	if type(appId) ~= "string" or appId == "" then
		appId = nil
	end
	local icon = iconPath
	if type(icon) ~= "string" or icon == "" then
		icon = nil
	end
	return { winId = tostring(win.id or ""), title = title, appId = appId, iconPath = icon }
end

local function payloadEquals(a, b)
	if a == nil or b == nil then
		return a == b
	end
	return a.winId == b.winId and a.title == b.title and a.appId == b.appId and a.iconPath == b.iconPath
end

local function getDesiredPayload(list)
	local display = getDisplayWindow(list)
	return makeTitlePayload(display, resolveTitleIconPath(display and display.appId, effIconSize))
end

local function titleHalfMs()
	return math.max(1, animationDuration / 2)
end

local function titleOpacityAt(atMs)
	if titlePhase == nil or titlePhaseStartMs == nil then
		return 1
	end
	local half = titleHalfMs()
	if titlePhase == "out" then
		local raw = clamp((atMs - titlePhaseStartMs) / half, 0, 1)
		return titleOutFrom * (1 - ease(raw))
	else
		local raw = clamp((atMs - titlePhaseStartMs) / half, 0, 1)
		return ease(raw)
	end
end

local function hasUrgentWindow()
	if not showUrgent or not urgentBlink or not animationsEnabled then return false end
	local list = wins()
	for _, w in ipairs(list) do
		if w.urgent == true then return true end
	end
	return false
end

-- Returns true when any hover-grow animation is still running.
local function hasActiveHoverAnim(atMs)
	if not animationsEnabled or effHoverGrow <= 0 then return false end
	for _, state in pairs(hoverAmounts) do
		local raw = (atMs - state.startMs) / math.max(1, HOVER_ANIM_MS)
		if raw < 1 then return true end
	end
	return false
end

-- Returns true when any entrance/exit animation is still running.
local function hasActiveEnterExit(atMs)
	if not animateAddRemove or not animationsEnabled then return false end
	for id, startMs in pairs(enterStart) do
		local raw = (atMs - startMs) / math.max(1, animationDuration)
		if raw < 1 then return true end
	end
	for _, tb in ipairs(tombstones) do
		local raw = (atMs - tb.startMs) / math.max(1, animationDuration)
		if raw < 1 then return true end
	end
	return false
end

-- Returns true when marquee is actively scrolling (needs 16ms ticks).
local function marqueeIsActive()
	if not showFocusedTitle or titleOverflow ~= "marquee" then return false end
	local payload = titleRendered
	if payload == nil then return false end
	local title = payload.title or ""
	if title == "" then return false end
	-- Char budget for visible area.
	local charBudget = math.floor(focusedTitleMaxWidth / (effTitleFont * 0.6))
	return #title > charBudget
end

local function refreshInterval()
	local atMs = nowMs()
	local needsFast = transitionStartMs ~= nil
		or titlePhase ~= nil
		or hasUrgentWindow()
		or marqueeIsActive()
		or hasActiveHoverAnim(atMs)
		or hasActiveEnterExit(atMs)
	if needsFast then
		noctalia.setUpdateInterval(ANIMATION_INTERVAL_MS)
	else
		noctalia.setUpdateInterval(IDLE_INTERVAL_MS)
	end
end

-- Advance / coalesce the fade-through state machine. Returns the opacity the
-- current frame should draw the (possibly old) titleRendered payload with.
local function updateTitleState(desired, atMs)
	if titleRendered == nil then
		titleRendered = desired
		titlePending = nil
		titlePhase = nil
		return 1
	end
	if not animationsEnabled then
		if not payloadEquals(desired, titleRendered) then
			titleRendered = desired
		end
		titlePending = nil
		titlePhase = nil
		return 1
	end
	if titlePhase == nil then
		if not payloadEquals(desired, titleRendered) then
			titlePending = desired
			titlePhase = "out"
			titlePhaseStartMs = atMs
			titleOutFrom = 1.0
			refreshInterval()
		end
		return titlePhase == nil and 1 or titleOpacityAt(atMs)
	elseif titlePhase == "out" then
		if payloadEquals(desired, titleRendered) then
			-- Reverted to what is on screen: cancel the fade.
			titlePending = nil
			titlePhase = nil
			return 1
		end
		if titlePending == nil or not payloadEquals(desired, titlePending) then
			-- Coalesce: keep the original fade-out progress, swap the target.
			titlePending = desired
		end
		local half = titleHalfMs()
		if titlePhaseStartMs ~= nil and (atMs - titlePhaseStartMs) / half >= 1 then
			-- At zero opacity: switch content, begin fade-in.
			titleRendered = titlePending
			titlePhase = "in"
			titlePhaseStartMs = atMs
			return 0
		end
		return titleOpacityAt(atMs)
	else -- "in"
		if payloadEquals(desired, titleRendered) then
			titlePending = titleRendered
			local half = titleHalfMs()
			if titlePhaseStartMs ~= nil and (atMs - titlePhaseStartMs) / half >= 1 then
				titlePhase = nil
				titlePending = nil
				return 1
			end
			return titleOpacityAt(atMs)
		else
			-- Interrupt the fade-in: fade the partially visible payload out.
			local current = titleOpacityAt(atMs)
			titlePending = desired
			titlePhase = "out"
			titlePhaseStartMs = atMs
			titleOutFrom = clamp(current, 0, 1)
			refreshInterval()
			return current
		end
	end
end

local function transitionProgress(atMs)
	if transitionStartMs == nil then return 1, 1 end
	local raw = clamp((atMs - transitionStartMs) / math.max(1, animationDuration), 0, 1)
	return raw, ease(raw)
end

-- focusAmount now accepts an optional per-segment delay (ms) for stagger.
local function focusAmount(id, atMs, delayMs)
	local delay = delayMs or 0
	if transitionStartMs == nil then
		return id == lastFocusedId and 1 or 0
	end
	local effectiveStart = transitionStartMs + delay
	if atMs <= effectiveStart then
		-- Pre-delay: hold the from value
		local from = transitionFrom[id] or 0
		return from
	end
	local raw = clamp((atMs - effectiveStart) / math.max(1, animationDuration), 0, 1)
	local progress = ease(raw)
	local from = transitionFrom[id] or 0
	local target = id == transitionTargetId and 1 or 0
	return from + (target - from) * progress
end

-- ── Entrance / exit helpers ───────────────────────────────────────────────
local function addTombstone(id, lastLen, atMs)
	if tombstoneMap[id] ~= nil then return end -- already tombstoned
	-- Cap at TOMBSTONE_MAX: evict oldest if needed.
	if #tombstones >= TOMBSTONE_MAX then
		local evicted = table.remove(tombstones, 1)
		tombstoneMap[evicted.id] = nil
		-- re-index remaining
		for i, tb in ipairs(tombstones) do
			tombstoneMap[tb.id] = i
		end
	end
	local entry = { id = id, lastLength = lastLen, startMs = atMs }
	tombstones[#tombstones + 1] = entry
	tombstoneMap[id] = #tombstones
end

local function purgeStaleTombstones(atMs)
	local i = 1
	while i <= #tombstones do
		local tb = tombstones[i]
		local elapsed = atMs - tb.startMs
		if elapsed >= animationDuration then
			tombstoneMap[tb.id] = nil
			table.remove(tombstones, i)
			-- re-index
			for j = i, #tombstones do
				tombstoneMap[tombstones[j].id] = j
			end
		else
			i = i + 1
		end
	end
end

-- Returns the enter-progress (0..1, eased) for a segment, or 1 if not entering.
local function enterProgress(id, atMs)
	local startMs = enterStart[id]
	if startMs == nil then return 1 end
	local raw = clamp((atMs - startMs) / math.max(1, animationDuration), 0, 1)
	if raw >= 1 then
		enterStart[id] = nil
		return 1
	end
	return ease(raw)
end

-- ── Hover-grow helpers ────────────────────────────────────────────────────
local function getHoverAmount(id, atMs)
	if not animationsEnabled or effHoverGrow <= 0 then return 0 end
	local state = hoverAmounts[id]
	if state == nil then return 0 end
	local raw = (atMs - state.startMs) / math.max(1, HOVER_ANIM_MS)
	local t = clamp(raw, 0, 1)
	local current = state.fromAmount + (state.target - state.fromAmount) * easeLinear(t)
	return clamp(current, 0, 1)
end

local function setHoverTarget(id, target, atMs)
	local current = getHoverAmount(id, atMs)
	hoverAmounts[id] = { target = target, fromAmount = current, startMs = atMs }
end

-- ── Icon resolution for per-segment use ──────────────────────────────────
local function resolveSegmentIcon(appId)
	if segmentContent == "bar" then return nil end
	if type(appId) ~= "string" or appId == "" then return nil end
	return resolveIconPath(appId, effSegIconSize)
end

local function acceptSnapshot(value)
	local newList = type(value.windows) == "table" and value.windows or {}
	local newFocusedId = focusedId(newList)

	-- ── Entrance / exit diff ──────────────────────────────────────────────
	if animateAddRemove and animationsEnabled then
		local atMs = nowMs()
		local newIdSet = {}
		for _, w in ipairs(newList) do
			newIdSet[tostring(w.id or "")] = true
		end
		-- Detect new arrivals.
		for id in pairs(newIdSet) do
			if not knownIds[id] then
				enterStart[id] = atMs
			end
		end
		-- Detect departures: find ids in knownIds not in newIdSet.
		for id in pairs(knownIds) do
			if not newIdSet[id] then
				-- Only tombstone if it was in the visible window (not just a
				-- previously overflow-cropped window that was never rendered).
				-- We record last length for smooth collapse.
				local lastLen = effInactiveLength
				if id == lastFocusedId then lastLen = effActiveLength end
				addTombstone(id, lastLen, atMs)
				enterStart[id] = nil
			end
		end
		knownIds = newIdSet
	else
		-- Keep knownIds in sync even when animations disabled.
		knownIds = {}
		for _, w in ipairs(newList) do
			knownIds[tostring(w.id or "")] = true
		end
		enterStart = {}
		tombstones = {}
		tombstoneMap = {}
	end

	if lastFocusedId == nil then
		lastFocusedId = newFocusedId
		transitionTargetId = newFocusedId
	elseif newFocusedId ~= lastFocusedId then
		if animationsEnabled then
			local atMs = nowMs()
			local current = {}
			for _, window in ipairs(newList) do
				local id = tostring(window.id or "")
				current[id] = focusAmount(id, atMs)
			end
			transitionFrom = current
			transitionTargetId = newFocusedId
			transitionStartMs = atMs
			noctalia.setUpdateInterval(ANIMATION_INTERVAL_MS)
		else
			transitionStartMs = nil
			transitionFrom = {}
			transitionTargetId = newFocusedId
		end
		lastFocusedId = newFocusedId
	end
	-- Clear hover when its window disappears from a new snapshot.
	if hoveredWindowId ~= nil and findWindow(newList, hoveredWindowId) == nil then
		local prevHovered = hoveredWindowId
		hoveredWindowId = nil
		hoverAmounts[prevHovered] = nil
		clearSegmentTooltip()
	end
	winSnapshot = value
	refreshInterval()
end

local function segmentRadius()
	if segmentStyle == "square" then return 0 end
	if segmentStyle == "rounded" then return math.min(3, effThickness / 2) end
	return effThickness / 2
end

local function containerProps()
	local props = { gap = effGap, align = "center" }
	if backgroundStyle ~= "transparent" then
		props.padding = effBgPadding
		props.radius = math.max(effBgPadding, effThickness)
		props.fill = backgroundStyle == "custom" and backgroundColor or "surface_variant/0.45"
	end
	return props
end

local function stopAnimation()
	transitionStartMs = nil
	transitionFrom = {}
	refreshInterval()
end

-- Focus runs in the SERVICE vm (it owns the compositor connection); the
-- widget only publishes the request.
local function requestFocus(id)
	if id == nil or id == "" then
		return
	end
	noctalia.state.set("strip_focus_request", { id = tostring(id), seq = nowMs() })
end

-- Build the tooltip text for a window based on the tooltip_format setting.
local function buildTooltipText(w)
	local title = type(w.title) == "string" and w.title ~= "" and w.title or nil
	local app = type(w.appId) == "string" and w.appId ~= "" and w.appId or nil
	if tooltipFormat == "app_title" then
		if app and title then return app .. " — " .. title end
		return app or title or ""
	elseif tooltipFormat == "title_app" then
		if title and app then return title .. " (" .. app .. ")" end
		return title or app or ""
	end
	-- default: "title"
	return title or app or ""
end

local function setSegmentTooltip(w)
	if not showSegmentTooltips then return end
	local text = buildTooltipText(w)
	if text == "" then return end
	pcall(function() barWidget.setTooltip(text) end)
	tooltipActive = true
end

local function clearSegmentTooltip()
	if not tooltipActive then return end
	pcall(function() barWidget.clearTooltip() end)
	tooltipActive = false
end

local function handleHover(id, state)
	local isEnter = state == "true" or state == true
	local isLeave = state == "false" or state == false
	local atMs = nowMs()
	if isEnter then
		local list = wins()
		local w = findWindow(list, id)
		if w == nil or w.focused == true then
			return
		end
		if hoveredWindowId ~= tostring(id) then
			hoveredWindowId = tostring(id)
			setSegmentTooltip(w)
		end
		-- Trigger hover-grow animation for this segment.
		setHoverTarget(tostring(id), 1, atMs)
		noctalia.setUpdateInterval(ANIMATION_INTERVAL_MS)
		render()
	elseif isLeave then
		-- Clear only when the leaving ID is still the active hover ID.
		if hoveredWindowId ~= nil and hoveredWindowId == tostring(id) then
			hoveredWindowId = nil
			clearSegmentTooltip()
		end
		-- Animate hover-grow back to 0 for this segment.
		setHoverTarget(tostring(id), 0, atMs)
		noctalia.setUpdateInterval(ANIMATION_INTERVAL_MS)
		render()
	end
end

-- ── Marquee tick ─────────────────────────────────────────────────────────
-- Called each render to advance the marquee state machine. Returns the
-- substring of `title` to display (already sliced to charBudget chars).
local function updateMarquee(title, atMs)
	local charBudget = math.floor(focusedTitleMaxWidth / math.max(1, effTitleFont * 0.6))
	local len = #title
	if len <= charBudget then
		-- Fits: reset and show in full.
		marqueeOffset = 0
		marqueeDir = 1
		marqueeHoldUntil = 0
		marqueeLastTitle = title
		return title
	end
	-- Title changed: reset.
	if marqueeLastTitle ~= title then
		marqueeOffset = 0
		marqueeDir = 1
		marqueeHoldUntil = atMs + MARQUEE_HOLD_MS
		marqueeLastTickMs = atMs
		marqueeLastTitle = title
	end
	-- While holding, don't advance.
	if atMs < marqueeHoldUntil then
		return string.sub(title, marqueeOffset + 1, marqueeOffset + charBudget)
	end
	-- Advance if enough time since last tick.
	local msPerChar = math.max(1, 1000 / marqueeSpeedCps)
	if (atMs - marqueeLastTickMs) >= msPerChar then
		marqueeOffset = marqueeOffset + marqueeDir
		marqueeLastTickMs = atMs
		-- Clamp and reverse at ends.
		local maxOffset = len - charBudget
		if marqueeOffset >= maxOffset then
			marqueeOffset = maxOffset
			marqueeDir = -1
			marqueeHoldUntil = atMs + MARQUEE_HOLD_MS
		elseif marqueeOffset <= 0 then
			marqueeOffset = 0
			marqueeDir = 1
			marqueeHoldUntil = atMs + MARQUEE_HOLD_MS
		end
	end
	return string.sub(title, marqueeOffset + 1, marqueeOffset + charBudget)
end

-- Single title-block builder used by side-by-side and stacked layouts.
-- The outer slot keeps a stable key and fixed width so hover previews and
-- icons never move the strip. Labels content-size (the host ignores label
-- `width`, making textAlign a no-op here), so the icon+title group is
-- centered within the slot via `justify` on the parent row; opacity sits
-- on the inner container so text and icon fade together.
local function buildTitleBlock(payload, opacity, textAlign, atMs)
	local titleText = (payload and type(payload.title) == "string") and payload.title or ""
	-- Apply marquee or truncate.
	if titleOverflow == "marquee" and titleText ~= "" then
		titleText = updateMarquee(titleText, atMs or nowMs())
	end
	local showIcon = showFocusedIcon and payload ~= nil and payload.iconPath ~= nil
	local labelMaxWidth = focusedTitleMaxWidth
	if showIcon then
		labelMaxWidth = math.max(1, focusedTitleMaxWidth - effIconSize - effIconGap)
	end
	local label = ui.label({
		key = "focused-title",
		text = titleText,
		fontSize = effTitleFont,
		fontWeight = focusedTitleBold and "bold" or "normal",
		color = focusedTitleColor,
		width = labelMaxWidth,
		maxWidth = labelMaxWidth,
		maxLines = 1,
		textAlign = textAlign,
	})
	local innerChildren
	if showIcon then
		local image = ui.image({
			key = "focused-title-icon",
			path = payload.iconPath,
			width = effIconSize,
			height = effIconSize,
		})
		if focusedIconPosition == "right" then
			innerChildren = { label, image }
		else
			innerChildren = { image, label }
		end
	else
		innerChildren = { label }
	end
	local inner = ui.row({
		key = "focused-title-block",
		gap = effIconGap,
		align = "center",
		opacity = opacity,
	}, innerChildren)
	return ui.row({
		key = "focused-title-slot",
		width = focusedTitleMaxWidth,
		align = "center",
		justify = "center",
	}, { inner })
end

-- ── Segment builder ───────────────────────────────────────────────────────
-- Always sets border props explicitly. Noctalia 5.5's reconciler keeps a
-- retained box's border when the prop is dropped, so a segment that stopped
-- being marked (floating -> tiled, or gained focus) would keep a 1px outline.
-- A transparent zero-width border clears it on every host version.
local function applySegmentBorder(props, segBorder, segBorderWidth)
	if segBorder ~= nil then
		props.border = segBorder
		props.borderWidth = segBorderWidth
	else
		props.border = "#00000000"
		props.borderWidth = 0
	end
end

-- Builds a single segment node. Handles bar / icon / icon_bar modes.
local function buildSegment(w, focused, isHovered, isUrgent, isFloating, length, opacity, segFill,
	segBorder, segBorderWidth, atMs, idx)
	local id = tostring(w.id or "")
	local key = "seg-" .. id
	local radius = segmentRadius()

	if segmentContent == "bar" then
		-- Classic bar pill / box.
		local segProps = {
			key = key,
			width = vertical and effThickness or length,
			height = vertical and length or effThickness,
			radius = radius,
			fill = segFill,
			opacity = opacity,
			onClick = function() requestFocus(id) end,
			onHover = function(state) handleHover(id, state) end,
		}
		if focused and activeSoftness > 0 then
			segProps.softness = activeSoftness
		end
		applySegmentBorder(segProps, segBorder, segBorderWidth)
		return ui.box(segProps)
	end

	-- icon or icon_bar mode.
	local iconPath = resolveSegmentIcon(w.appId)
	local iconOpacity = focused and 1 or 0.6
	local dotSize = math.max(2, scaleSize(2, stripScale))
	local iconSize = effSegIconSize

	if iconPath ~= nil then
		-- Render the icon image.
		local imgProps = {
			key = key .. "-img",
			path = iconPath,
			width = iconSize,
			height = iconSize,
			radius = radius,
			fit = "contain",
			opacity = iconOpacity,
		}
		if focused then
			-- Active ring: use border on image.
			imgProps.border = activeColor
			imgProps.borderWidth = math.max(1, scaleSize(2, stripScale))
		end
		local img = ui.image(imgProps)

		if segmentContent == "icon" then
			-- Icon only: wrap in a box for onClick/onHover, with active dot underneath.
			local dot = nil
			if focused then
				dot = ui.box({
					key = key .. "-dot",
					width = dotSize * 3,
					height = dotSize,
					radius = dotSize / 2,
					fill = activeColor,
					opacity = opacity,
				})
			end
			local children = dot and { img, dot } or { img }
			return ui.column({
				key = key,
				gap = math.max(1, scaleSize(2, stripScale)),
				align = "center",
				opacity = opacity,
				onClick = function() requestFocus(id) end,
				onHover = function(state) handleHover(id, state) end,
			}, children)
		else
			-- icon_bar: icon stacked above the bar segment (works in both orientations).
			local barProps = {
				key = key .. "-bar",
				width = vertical and effThickness or length,
				height = vertical and length or effThickness,
				radius = radius,
				fill = segFill,
				opacity = opacity,
			}
			if focused and activeSoftness > 0 then
				barProps.softness = activeSoftness
			end
			local barBox = ui.box(barProps)
			local children = { img, barBox }
			return ui.column({
				key = key,
				gap = math.max(1, scaleSize(2, stripScale)),
				align = "center",
				onClick = function() requestFocus(id) end,
				onHover = function(state) handleHover(id, state) end,
			}, children)
		end
	else
		-- No icon: fall back to classic bar pill regardless of mode.
		local segProps = {
			key = key,
			width = vertical and effThickness or length,
			height = vertical and length or effThickness,
			radius = radius,
			fill = segFill,
			opacity = opacity,
			onClick = function() requestFocus(id) end,
			onHover = function(state) handleHover(id, state) end,
		}
		if focused and activeSoftness > 0 then
			segProps.softness = activeSoftness
		end
		applySegmentBorder(segProps, segBorder, segBorderWidth)
		return ui.box(segProps)
	end
end

-- ── Render ────────────────────────────────────────────────────────────────
render = function()
	local list = wins()
	if not showLine or #list == 0 then
		barWidget.setVisible(false)
		if transitionStartMs ~= nil then
			transitionStartMs = nil
			transitionFrom = {}
		end
		if titlePhase ~= nil then
			titlePhase = nil
			titlePending = nil
		end
		if hoveredWindowId ~= nil then
			hoveredWindowId = nil
			clearSegmentTooltip()
		end
		-- Clear tombstones when strip is hidden.
		tombstones = {}
		tombstoneMap = {}
		refreshInterval()
		return
	end
	barWidget.setVisible(true)

	-- Update module-level vertical flag so buildSegment can read it.
	vertical = false
	pcall(function() vertical = barWidget.isVertical() end)

	local atMs = nowMs()
	purgeStaleTombstones(atMs)

	local rawProgress, easedProgress = transitionProgress(atMs)

	-- Determine focused index for stagger + overflow windowing.
	local shown = math.min(#list, maxDots)
	local first = 1
	if #list > shown then
		local focusedIndex = 1
		for i, w in ipairs(list) do
			if w.focused == true then
				focusedIndex = i
				break
			end
		end
		first = math.max(1, focusedIndex - math.floor((shown - 1) / 2))
		first = math.min(first, #list - shown + 1)
	end

	-- Find focused index in the visible slice (for stagger distance).
	local focusedSliceIdx = 1
	for i = first, first + shown - 1 do
		if list[i] and list[i].focused == true then
			focusedSliceIdx = i - first + 1
			break
		end
	end

	local segs = {}

	if first > 1 then
		if showOverflow then
			segs[#segs + 1] = ui.label({
				key = "overflow-before",
				text = "+" .. tostring(first - 1),
				fontSize = effOverflowFont,
				color = overflowColor,
			})
		end
	end

	-- Render tombstones BEFORE the strip (segments that just closed).
	-- They render as collapsing ghost boxes interspersed at correct positions.
	-- Since we don't know where in the list they were, we render them before
	-- live segments for simplicity (per plan: just ghost boxes).
	for _, tb in ipairs(tombstones) do
		local elapsed = atMs - tb.startMs
		local raw = clamp(elapsed / math.max(1, animationDuration), 0, 1)
		local collapseT = ease(raw)
		local ghostLength = tb.lastLength * (1 - collapseT)
		local ghostOpacity = clamp(1 - collapseT, 0, 1)
		if ghostLength >= 1 and ghostOpacity > 0.01 then
			segs[#segs + 1] = ui.box({
				key = "tomb-" .. tb.id,
				width = vertical and effThickness or math.max(1, math.floor(ghostLength)),
				height = vertical and math.max(1, math.floor(ghostLength)) or effThickness,
				radius = segmentRadius(),
				fill = inactiveColor,
				opacity = ghostOpacity,
			})
		end
	end

	for i = first, first + shown - 1 do
		local w = list[i]
		local focused = w.focused == true
		local id = tostring(w.id or "")
		local isHovered = highlightHovered and hoveredWindowId ~= nil and hoveredWindowId == id and not focused
		local isUrgent = showUrgent and w.urgent == true
		local isFloating = w.floating == true

		-- Stagger: delay for this segment based on distance from focused.
		local sliceIdx = i - first + 1
		local staggerDelay = 0
		if animationStaggerMs > 0 and animationsEnabled then
			local dist = math.abs(sliceIdx - focusedSliceIdx)
			-- Cap total tail so strip ≤ 600ms total.
			local maxTail = math.max(0, 600 - animationDuration)
			staggerDelay = math.min(dist * animationStaggerMs, maxTail)
		end

		local length
		if animationStyle == "fade" then
			length = focused and effActiveLength or effInactiveLength
		else
			local amount = focusAmount(id, atMs, staggerDelay)
			length = effInactiveLength + (effActiveLength - effInactiveLength) * amount
		end

		-- Hover-grow: add scaled px to inactive (not focused) segments.
		if not focused and effHoverGrow > 0 then
			local ha = getHoverAmount(id, atMs)
			if ha > 0 then
				length = length + effHoverGrow * ha
			end
		end

		-- Entrance animation: scale length + opacity from 0.
		local enterP = 1
		if animateAddRemove and animationsEnabled then
			enterP = enterProgress(id, atMs)
		end
		local entryScale = enterP

		local opacity = entryScale  -- start with entry opacity
		if (animationStyle == "fade" or animationStyle == "both") and transitionStartMs ~= nil then
			local from = transitionFrom[id] or 0
			local isGain = id == transitionTargetId
			local target = isGain and 1 or 0
			if from ~= target then
				local fadeMin = 0.3
				local p = isGain and easedProgress or (1 - easedProgress)
				opacity = opacity * clamp(fadeMin + (1 - fadeMin) * p, 0, 1)
			end
		end
		if isHovered then
			opacity = opacity * HOVER_OPACITY
		end
		-- Urgent blink: 500ms on / 500ms off square wave.
		if isUrgent and urgentBlink and animationsEnabled and not focused then
			local blinkOn = (atMs % 1000) < 500
			if not blinkOn then opacity = opacity * 0.15 end
		end
		-- Dim floating segments when mark_floating = "dim"
		if isFloating and not focused and markFloating == "dim" then
			opacity = opacity * 0.55
		end
		-- Scale length by entry progress.
		length = length * entryScale

		-- Pick fill color: urgent overrides focused/hovered
		local segFill
		if isUrgent and showUrgent and not focused then
			segFill = urgentColor
		elseif focused or isHovered then
			segFill = activeColor
		else
			segFill = inactiveColor
		end
		-- Border for floating segments when mark_floating = "border"
		local segBorder = nil
		local segBorderWidth = nil
		if isFloating and not focused and markFloating == "border" then
			segBorder = inactiveColor
			segBorderWidth = 1
		end

		-- Glow box for softness: render a second wider glow box behind the segment
		-- when active_softness > 0 and this is the focused segment.
		if focused and activeSoftness > 0 then
			local glowLen = math.floor(length * 1.3)
			segs[#segs + 1] = ui.box({
				key = "glow-" .. id,
				width = vertical and math.floor(effThickness * 1.5) or glowLen,
				height = vertical and glowLen or math.floor(effThickness * 1.5),
				radius = segmentRadius() + 2,
				fill = activeGlowColor,
				softness = activeSoftness,
				opacity = opacity * 0.6,
			})
		end

		segs[#segs + 1] = buildSegment(w, focused, isHovered, isUrgent, isFloating,
			math.max(1, math.floor(length)), opacity, segFill, segBorder, segBorderWidth, atMs, sliceIdx)
	end

	local hiddenAfter = #list - (first + shown - 1)
	if hiddenAfter > 0 and showOverflow then
		segs[#segs + 1] = ui.label({
			key = "overflow-after",
			text = "+" .. tostring(hiddenAfter),
			fontSize = effOverflowFont,
			color = overflowColor,
		})
	end

	local strip = nil
	if vertical then
		strip = ui.column(containerProps(), segs)
	else
		strip = ui.row(containerProps(), segs)
	end

	-- The bar centers each content-sized capsule, so cross-axis `align`
	-- alone cannot move the strip within the bar. Instead, an invisible
	-- spacer box on one side makes the capsule taller and the bar
	-- re-centers it, visibly nudging the strip (by ~offset/2) while the
	-- title stays centered in the outer row.
	local stripNode = strip
	if stripAlignment ~= "middle" and effAlignOffset > 0 then
		local nudger = ui.box({
			key = "strip-align-spacer",
			width = 1,
			height = effAlignOffset,
			opacity = 0,
		})
		if stripAlignment == "top" then
			stripNode = ui.column({ align = "center" }, { strip, nudger })
		else
			stripNode = ui.column({ align = "center" }, { nudger, strip })
		end
	end

	-- Fixed-width slot, always rendered when the title is enabled: the
	-- slot keeps occupying `focusedTitleMaxWidth` even for empty titles,
	-- so short/long/untitled focus switches never push the strip around.
	if not showFocusedTitle then
		barWidget.render(stripNode)
	else
		local desired = getDesiredPayload(list)
		local titleOpacity = updateTitleState(desired, atMs)
		local payload = titleRendered or desired
		local titleFirst = focusedTitlePosition == "left"
		if not vertical and stripAlignment ~= "middle" then
			-- Stacked caption: the title fills the freed space under the
			-- top-aligned strip (or above the bottom-aligned one) instead
			-- of sitting beside it. Fixed width keeps the column stable.
			local caption = buildTitleBlock(payload, titleOpacity, "center", atMs)
			-- segment_gap = 0 joins the segments; it must not glue the
			-- caption to the strip too.
			local captionGap = math.max(1, effGap)
			if stripAlignment == "top" then
				barWidget.render(ui.column({ gap = captionGap, align = "center" }, { strip, caption }))
			else
				barWidget.render(ui.column({ gap = captionGap, align = "center" }, { caption, strip }))
			end
			if transitionStartMs ~= nil and rawProgress >= 1 then
				transitionStartMs = nil
				transitionFrom = {}
			end
			refreshInterval()
			return
		end
		-- Side-by-side title. Text is centered within the fixed-width slot.
		local block = buildTitleBlock(payload, titleOpacity, "center", atMs)
		if vertical then
			if titleFirst then
				barWidget.render(ui.column({ gap = effTitleOuterGap, align = "center" }, { block, stripNode }))
			else
				barWidget.render(ui.column({ gap = effTitleOuterGap, align = "center" }, { stripNode, block }))
			end
		else
			if titleFirst then
				barWidget.render(ui.row({ gap = effTitleOuterGap, align = "center" }, { block, stripNode }))
			else
				barWidget.render(ui.row({ gap = effTitleOuterGap, align = "center" }, { stripNode, block }))
			end
		end
	end

	if transitionStartMs ~= nil and rawProgress >= 1 then
		transitionStartMs = nil
		transitionFrom = {}
	end
	refreshInterval()
end

-- ── Wiring ────────────────────────────────────────────────────────────────
-- No tick needed: every snapshot arrives via watch and renders immediately.
noctalia.state.watch("strip_windows", function(value)
	if type(value) == "table" then
		acceptSnapshot(value)
	end
	render()
end)

pcall(function()
	local v = noctalia.state.get("strip_windows")
	if type(v) == "table" then
		winSnapshot = v
		lastFocusedId = focusedId(wins())
		transitionTargetId = lastFocusedId
		-- Seed knownIds from initial snapshot.
		for _, w in ipairs(wins()) do
			knownIds[tostring(w.id or "")] = true
		end
		if showFocusedTitle then
			titleRendered = getDesiredPayload(wins())
		end
	end
end)

noctalia.setUpdateInterval(IDLE_INTERVAL_MS)

function update()
	local needsRender = transitionStartMs ~= nil
		or titlePhase ~= nil
		or marqueeIsActive()
	if not needsRender then
		-- Check hover-grow and enter/exit
		local atMs = nowMs()
		if hasActiveHoverAnim(atMs) or hasActiveEnterExit(atMs) then
			needsRender = true
		end
	end
	if needsRender then render() end
end

function onClick()
	-- Clicking the gaps between segments focuses the next window.
	local list = wins()
	if #list == 0 then return end
	local idx = 1
	for i, w in ipairs(list) do
		if w.focused then idx = i break end
	end
	requestFocus(list[(idx % #list) + 1].id)
end

-- Scroll cycles focus across the strip (one window per flick gesture).
function onScroll(axis, steps, startsGesture)
	if not startsGesture then return end
	local list = wins()
	if #list == 0 then return end
	local idx = 1
	for i, w in ipairs(list) do
		if w.focused then idx = i break end
	end
	local rawDir = (steps or 0) > 0 and 1 or -1
	local dir = scrollDirectionInverted and -rawDir or rawDir
	requestFocus(list[((idx - 1 + dir) % #list) + 1].id)
end

function onIpc(event, _payload)
	if event == "dump" then
		noctalia.log("strip dump wins=" .. tostring(#wins()) .. " tombs=" .. tostring(#tombstones))
	end
end

-- Re-read all config and re-render when the user changes settings.
-- Also clears the icon cache because icon sizes or the show_focused_icon flag
-- may have changed, making cached paths stale.
function onConfigChanged()
	readConfig()
	computeScaledSizes()
	iconCache = {}
	iconCacheOrder = {}
	tooltipActive = false
	-- Reset title state so a stale payload from before the config change
	-- does not remain visible with old font/color settings.
	titleRendered = nil
	titlePending = nil
	titlePhase = nil
	titlePhaseStartMs = nil
	-- Reset marquee.
	marqueeOffset = 0
	marqueeDir = 1
	marqueeHoldUntil = 0
	marqueeLastTitle = nil
	-- Reset hover-grow.
	hoverAmounts = {}
	-- Reset entrance/exit.
	tombstones = {}
	tombstoneMap = {}
	enterStart = {}
	render()
end

render()
