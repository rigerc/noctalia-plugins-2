--!nonstrict
-- SPDX-License-Identifier: MIT
-- Transmission RPC transport and normalization.
-- This module owns protocol selection, session-token replay, and response parsing.
-- It never publishes credentials, raw endpoint bodies, or unvetted URLs.

local Rpc = {}

local SESSION_ID_PATTERN = "<code>X%-Transmission%-Session%-Id:%s*([A-Za-z0-9]+)</code>"
local HEX40_PATTERN = "^" .. string.rep("[0-9A-Fa-f]", 40) .. "$"
local MAGNET_BTih_PATTERN = "xt=urn:btih:([A-Za-z0-9]+)"

local TORRENT_FIELDS_LEGACY = {
	"hashString",
	"name",
	"status",
	"percentDone",
	"rateDownload",
	"rateUpload",
	"eta",
	"error",
	"errorString",
}

local TORRENT_FIELDS_MODERN = {
	"hash_string",
	"name",
	"status",
	"percent_done",
	"rate_download",
	"rate_upload",
	"eta",
	"error",
	"error_string",
}

local STATUS_MAP = {
	[0] = "paused",
	[1] = "queued_check",
	[2] = "checking",
	[3] = "queued_download",
	[4] = "downloading",
	[5] = "queued_seed",
	[6] = "seeding",
}

local function trim(value)
	if type(value) ~= "string" then
		return ""
	end
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function isPlainTable(value)
	return type(value) == "table"
end

local function sanitizeUrl(raw)
	local value = trim(raw)
	if value == "" then
		return nil, "invalid_url"
	end
	local authority = value:match("^https?://([^/?#]+)")
	if not authority or authority:find("[%s@\\]") or value:find("[%c%s]") then
		return nil, "invalid_url"
	end
	return value, nil
end

local function classifyHttp(status)
	if status == 401 then
		return "credentials"
	end
	if status == 403 or status == 421 then
		return "access"
	end
	if status == 404 then
		return "path"
	end
	if status == 409 then
		return "handshake"
	end
	if status >= 300 and status < 400 then
		return "redirect"
	end
	if status >= 500 then
		return "transient"
	end
	return "protocol"
end

local function logFailure(kind, status, detail)
	local parts = { "[transmission] rpc failure kind=", tostring(kind) }
	if status ~= nil then
		table.insert(parts, " status=")
		table.insert(parts, tostring(status))
	end
	if detail ~= nil and detail ~= "" then
		table.insert(parts, " detail=")
		table.insert(parts, tostring(detail))
	end
	noctalia.log(table.concat(parts))
end

local function clientDebug(client, message)
	if client.debug then
		noctalia.log("[transmission:rpc] " .. message)
	end
end

local function parseJson(body)
	local decoded, err = noctalia.json.decode(body)
	if decoded == nil then
		return nil, tostring(err or "decode")
	end
	return decoded, nil
end

local function extractSessionId(body)
	if type(body) ~= "string" then
		return nil
	end
	local token = body:match(SESSION_ID_PATTERN)
	if type(token) ~= "string" then
		return nil
	end
	if #token < 8 or #token > 256 then
		return nil
	end
	if not token:match("^[A-Za-z0-9]+$") then
		return nil
	end
	return token
end

local function isLegacyMethodError(body)
	local decoded = parseJson(body)
	if not isPlainTable(decoded) then
		return false
	end
	local result = decoded.result
	return type(result) == "string" and result:lower() == "method name not recognized"
end

local function normalizeHash(hash)
	if type(hash) ~= "string" then
		return nil
	end
	local value = trim(hash)
	if not value:match(HEX40_PATTERN) then
		return nil
	end
	return value:lower()
end

local function normalizeMagnet(raw)
	local value = trim(raw)
	if value == "" or not value:lower():match("^magnet:%?") then
		return nil, "invalid_input"
	end
	return value, nil
end

local function base32ToHex(value)
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
	local bits = 0
	local bitCount = 0
	local bytes = {}
	for i = 1, #value do
		local ch = value:sub(i, i):upper()
		local idx = alphabet:find(ch, 1, true)
		if not idx then
			return nil
		end
		-- each base32 digit carries 5 bits; accumulate until a full byte is available
		bits = bits * 32 + (idx - 1)
		bitCount += 5
		if bitCount >= 8 then
			bitCount -= 8
			local byte = math.floor(bits / (2 ^ bitCount)) % 256
			table.insert(bytes, byte)
			bits = bits % (2 ^ bitCount)
		end
	end
	if #bytes < 20 then
		return nil
	end
	local out = {}
	for i = 1, 20 do
		table.insert(out, string.format("%02x", bytes[i]))
	end
	return table.concat(out)
end

local function magnetHash(magnet)
	if type(magnet) ~= "string" then
		return nil
	end
	local xt = magnet:match(MAGNET_BTih_PATTERN)
	if type(xt) ~= "string" then
		xt = magnet:lower():match(MAGNET_BTih_PATTERN)
	end
	if type(xt) ~= "string" then
		return nil
	end
	if #xt == 40 and xt:match(HEX40_PATTERN) then
		return xt:lower()
	end
	if #xt == 32 and xt:match("^[A-Za-z2-7]+$") then
		return base32ToHex(xt)
	end
	return nil
end

local function normalizeEta(value)
	if type(value) ~= "number" then
		return nil
	end
	if value < 0 or value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	return math.floor(value)
end

local function normalizeRate(value)
	if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge then
		return 0
	end
	return math.floor(value)
end

local function normalizePercent(value)
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	if value < 0 then
		return 0
	end
	if value > 1 then
		return 1
	end
	return value
end

local function normalizeStatus(status)
	if type(status) ~= "number" then
		return "unknown", false, 99
	end
	local mapped = STATUS_MAP[status]
	if mapped == nil then
		return "unknown", false, 99
	end
	local writable = status == 0 or status == 3 or status == 4 or status == 5 or status == 6
	return mapped, writable, status
end

local function pick(obj, snake, camel)
	local v = obj[snake]
	if v ~= nil then
		return v
	end
	return obj[camel]
end

local function normalizeRow(raw)
	if not isPlainTable(raw) then
		return nil, "protocol"
	end
	local hash = normalizeHash(pick(raw, "hash_string", "hashString"))
	local name = raw.name
	local statusCode = raw.status
	if hash == nil or type(name) ~= "string" or name == "" or type(statusCode) ~= "number" then
		return nil, "protocol"
	end
	local status, writable, rawStatus = normalizeStatus(statusCode)
	local errorCode = raw.error
	local errorString = pick(raw, "error_string", "errorString")
	local hasError = type(errorCode) == "number" and errorCode ~= 0
	return {
		hash = hash,
		name = name,
		status = status,
		rawStatus = rawStatus,
		writable = writable,
		percent = normalizePercent(pick(raw, "percent_done", "percentDone")),
		rateDown = normalizeRate(pick(raw, "rate_download", "rateDownload")),
		rateUp = normalizeRate(pick(raw, "rate_upload", "rateUpload")),
		eta = normalizeEta(raw.eta),
		hasError = hasError,
		errorString = hasError and type(errorString) == "string" and errorString or "",
	}, nil
end

local function normalizeRows(arguments)
	if not isPlainTable(arguments) then
		return nil, "protocol"
	end
	local torrents = arguments.torrents
	if type(torrents) ~= "table" then
		return nil, "protocol"
	end
	local rows = {}
	local seen = {}
	for _, raw in ipairs(torrents) do
		local row, err = normalizeRow(raw)
		if row == nil then
			return nil, err
		end
		if seen[row.hash] then
			return nil, "protocol"
		end
		seen[row.hash] = true
		table.insert(rows, row)
	end
	return rows, nil
end

local function normalizeSummary(arguments)
	if not isPlainTable(arguments) then
		return nil, "protocol"
	end
	local active = pick(arguments, "active_torrent_count", "activeTorrentCount")
	local total = pick(arguments, "torrent_count", "torrentCount")
	local down = pick(arguments, "download_speed", "downloadSpeed")
	local up = pick(arguments, "upload_speed", "uploadSpeed")
	if type(active) ~= "number" or type(total) ~= "number" or type(down) ~= "number" or type(up) ~= "number" then
		return nil, "protocol"
	end
	return {
		active = math.max(0, math.floor(active)),
		total = math.max(0, math.floor(total)),
		down = normalizeRate(down),
		up = normalizeRate(up),
	}, nil
end

local function normalizeVersion(arguments)
	if not isPlainTable(arguments) then
		return nil, "protocol"
	end
	local version = arguments.version
	if type(version) ~= "string" or version == "" then
		return nil, "protocol"
	end
	-- rpc-version is an integer (17 on Transmission 4.0); absent on pre-1.50 servers
	local rpcVersion = arguments.rpc_version
	if type(rpcVersion) ~= "number" then
		rpcVersion = arguments["rpc-version"]
	end
	if type(rpcVersion) ~= "number" then
		rpcVersion = nil
	end
	return { version = version, rpcVersion = rpcVersion }, nil
end

local function normalizeAdd(arguments)
	if not isPlainTable(arguments) then
		return nil, "protocol"
	end
	local added = arguments["torrent-added"] or arguments.torrent_added
	local duplicate = arguments["torrent-duplicate"] or arguments.torrent_duplicate
	local item = added
	local outcome = "added"
	if isPlainTable(duplicate) then
		item = duplicate
		outcome = "duplicate"
	elseif not isPlainTable(added) then
		return nil, "protocol"
	end
	local hash = normalizeHash(pick(item, "hash_string", "hashString"))
	return { outcome = outcome, hash = hash }, nil
end

local function legacyMethod(method)
	return (method:gsub("_", "-"))
end

local function modernPayload(method, arguments, id)
	return {
		jsonrpc = "2.0",
		method = method,
		params = arguments,
		id = id,
	}
end

local function legacyPayload(method, arguments, tag)
	return {
		method = legacyMethod(method),
		arguments = arguments,
		tag = tag,
	}
end

local function validateModern(response, expectedId)
	if not isPlainTable(response) then
		return nil, "protocol"
	end
	if response.jsonrpc ~= "2.0" then
		return nil, "protocol"
	end
	if response.id ~= expectedId then
		return nil, "protocol"
	end
	local hasResult = response.result ~= nil
	local hasError = response.error ~= nil
	if hasResult == hasError then
		return nil, "protocol"
	end
	if hasError then
		if not isPlainTable(response.error) then
			return nil, "protocol"
		end
		return nil, "rpc"
	end
	if not isPlainTable(response.result) then
		return nil, "protocol"
	end
	return response.result, nil
end

local function validateLegacy(response, expectedTag)
	if not isPlainTable(response) then
		return nil, "protocol"
	end
	if response.tag ~= expectedTag then
		return nil, "protocol"
	end
	local result = response.result
	if result ~= "success" then
		return nil, "rpc"
	end
	if not isPlainTable(response.arguments) then
		return nil, "protocol"
	end
	return response.arguments, nil
end

local function decodeResponse(protocol, body, expectedId)
	local decoded, err = parseJson(body)
	if decoded == nil then
		return nil, "protocol", err
	end
	if protocol == "modern" then
		local result, vErr = validateModern(decoded, expectedId)
		return result, vErr, nil
	end
	local result, vErr = validateLegacy(decoded, expectedId)
	return result, vErr, nil
end

local function resultFor(kind, arguments)
	if kind == "probe" then
		return normalizeVersion(arguments)
	end
	if kind == "summary" then
		return normalizeSummary(arguments)
	end
	if kind == "list" then
		if not isPlainTable(arguments) or type(arguments.torrents) ~= "table" then
			return nil, "protocol"
		end
		return { raw = arguments.torrents }, nil
	end
	if kind == "add" then
		return normalizeAdd(arguments)
	end
	if kind == "action" then
		return true, nil
	end
	return nil, "protocol"
end

local function methodFor(kind, protocol)
	if kind == "probe" then
		return protocol == "modern" and "session_get" or "session-get"
	end
	if kind == "summary" then
		return protocol == "modern" and "session_stats" or "session-stats"
	end
	if kind == "list" then
		return protocol == "modern" and "torrent_get" or "torrent-get"
	end
	if kind == "add" then
		return protocol == "modern" and "torrent_add" or "torrent-add"
	end
	if kind == "stop" then
		return protocol == "modern" and "torrent_stop" or "torrent-stop"
	end
	if kind == "start" then
		return protocol == "modern" and "torrent_start" or "torrent-start"
	end
	if kind == "remove" then
		return protocol == "modern" and "torrent_remove" or "torrent-remove"
	end
	return nil
end

local function argumentsFor(kind, protocol, input)
	if kind == "probe" then
		if protocol == "modern" then
			return { fields = { "version", "rpc_version" } }
		end
		return { fields = { "version", "rpc-version" } }
	end
	if kind == "summary" then
		return {}
	end
	if kind == "list" then
		local fields = {}
		local source = protocol == "modern" and TORRENT_FIELDS_MODERN or TORRENT_FIELDS_LEGACY
		for _, field in ipairs(source) do
			table.insert(fields, field)
		end
		return { fields = fields }
	end
	if kind == "add" then
		return { filename = input.magnet }
	end
	if kind == "stop" or kind == "start" then
		return { ids = { input.hash } }
	end
	if kind == "remove" then
		if protocol == "modern" then
			return { ids = { input.hash }, delete_local_data = false }
		end
		return { ids = { input.hash }, ["delete-local-data"] = false }
	end
	return nil
end

local function normalizeKind(kind)
	if kind == "stop" or kind == "start" or kind == "remove" then
		return "action"
	end
	return kind
end

function Rpc.sanitizeUrl(raw)
	return sanitizeUrl(raw)
end

function Rpc.normalizeMagnet(raw)
	return normalizeMagnet(raw)
end

function Rpc.normalizeHash(raw)
	return normalizeHash(raw)
end

function Rpc.magnetHash(magnet)
	return magnetHash(magnet)
end

function Rpc.statusLabel(status)
	return STATUS_MAP[status] or "unknown"
end

function Rpc.normalizeRow(raw)
	return normalizeRow(raw)
end

function Rpc.new(config)
	local url, urlErr = sanitizeUrl(config.url)
	local client = {
		url = url,
		urlError = urlErr,
		username = type(config.username) == "string" and config.username or "",
		password = type(config.password) == "string" and config.password or "",
		debug = config.debug == true,
		protocol = nil,
		sessionId = nil,
		requestId = 0,
		configRevision = 0,
	}
	return setmetatable(client, { __index = Rpc })
end

function Rpc:setConfig(config)
	local url, urlErr = sanitizeUrl(config.url)
	local username = type(config.username) == "string" and config.username or ""
	local password = type(config.password) == "string" and config.password or ""
	if self.url == url and self.username == username and self.password == password then
		return false
	end
	self.url = url
	self.urlError = urlErr
	self.username = username
	self.password = password
	self.protocol = nil
	self.sessionId = nil
	self.configRevision += 1
	return true
end

function Rpc:isConfigured()
	return self.url ~= nil
end

function Rpc:configError()
	return self.urlError
end

function Rpc:serverLabel()
	return self.url and self.url:match("^https?://([^/?#]+)") or ""
end

function Rpc:request(kind, input, cb, opts)
	local options = opts or {}
	if self.url == nil then
		cb({ ok = false, code = self.urlError or "invalid_url" })
		return
	end

	local protocol = options.protocol or self.protocol
	local allowLegacyFallback = options.allowLegacyFallback == true
	local configRevision = self.configRevision

	local function isCurrent()
		return configRevision == self.configRevision and (options.isCurrent == nil or options.isCurrent())
	end

	local function send(protocolName, replayed)
		if not isCurrent() then
			return
		end
		local id = self.requestId + 1
		self.requestId = id
		local args = argumentsFor(kind, protocolName, input)
		local method = methodFor(kind, protocolName)
		if args == nil or method == nil then
			cb({ ok = false, code = "protocol" })
			return
		end
		local payload = protocolName == "modern" and modernPayload(method, args, id) or legacyPayload(method, args, id)
		clientDebug(self, string.format("send kind=%s protocol=%s id=%d replay=%s", kind, protocolName, id, tostring(replayed)))
		local encoded, encodeErr = noctalia.json.encode(payload)
		if encoded == nil then
			logFailure("encode", nil, tostring(encodeErr))
			cb({ ok = false, code = "protocol" })
			return
		end

		local headers = { "Content-Type: application/json" }
		if self.sessionId ~= nil then
			table.insert(headers, "X-Transmission-Session-Id: " .. self.sessionId)
		end
		local request = {
			url = self.url,
			method = "POST",
			headers = headers,
			body = encoded,
			follow_redirects = false,
		}
		if self.username ~= "" or self.password ~= "" then
			request.basic_username = self.username
			request.basic_password = self.password
		end

		local accepted = noctalia.http(request, function(response)
			if not isCurrent() then
				return
			end
			if type(response) ~= "table" then
				logFailure("transport", nil, "missing_response")
				cb({ ok = false, code = "transport" })
				return
			end
			local status = response.status
			local body = response.body
			if response.ok ~= true or type(status) ~= "number" or status < 200 or status >= 300 then
				if status == 409 and not replayed then
					local token = extractSessionId(body)
					if token == nil then
						logFailure("handshake", status, "missing_token")
						cb({ ok = false, code = "handshake", status = status })
						return
					end
					self.sessionId = token
					clientDebug(self, "session token acquired from 409; replaying request")
					send(protocolName, true)
					return
				end
				local code = type(status) == "number" and status >= 300 and classifyHttp(status) or "transport"
				if status == 409 then
					logFailure(code, status, "replay_rejected")
				else
					logFailure(code, status, kind)
				end
				cb({ ok = false, code = code, status = status })
				return
			end

			local resultArgs, vErr, decodeDetail = decodeResponse(protocolName, body, id)
			if resultArgs == nil then
				if allowLegacyFallback and protocolName == "modern" and isLegacyMethodError(body) then
					clientDebug(self, "server rejects modern methods; retrying as legacy")
					send("legacy", false)
					return
				end
				logFailure(vErr or "protocol", status, decodeDetail or kind)
				cb({ ok = false, code = vErr or "protocol", status = status })
				return
			end

			local normalized, nErr = resultFor(normalizeKind(kind), resultArgs)
			if normalized == nil then
				logFailure(nErr or "protocol", status, kind)
				cb({ ok = false, code = nErr or "protocol", status = status })
				return
			end

			if kind == "probe" then
				self.protocol = protocolName
			end
			clientDebug(self, string.format("ok kind=%s protocol=%s id=%d", kind, protocolName, id))
			cb({ ok = true, protocol = protocolName, value = normalized, status = status })
		end)

		if accepted == false then
			logFailure("start_failed", nil, kind)
			cb({ ok = false, code = "start_failed" })
		end
	end

	if protocol == "modern" or protocol == "legacy" then
		send(protocol, false)
		return
	end

	-- Unknown protocol: probe modern first. If server reports legacy method error, retry as legacy.
	send("modern", false)
end

function Rpc:probe(cb, isCurrent)
	self:request("probe", {}, cb, { protocol = "modern", allowLegacyFallback = true, isCurrent = isCurrent })
end

return Rpc
