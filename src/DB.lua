local _, ns = ...

local DB = {}
ns.DB = DB

DB.defaults = {
	schema = 1,
	settings = { enabled = true, memories = true, debounceCap = 5, retention = 1000, triggers = {} },
	captures = {},
	visited = {},
	records = {},
}

local function copy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = copy(x)
	end
	return out
end

local function fill(dst, src)
	for k, v in pairs(src) do
		if dst[k] == nil then
			dst[k] = copy(v)
		elseif type(dst[k]) == "table" and type(v) == "table" then
			fill(dst[k], v)
		end
	end
end

local function clamp(value, min, max, default)
	if type(value) ~= "number" or value ~= value then
		return default
	end
	return math.max(min, math.min(max, value))
end

local function snapHalf(value)
	return math.floor(value * 2 + 0.5) / 2
end

function DB.Init(saved)
	local db = type(saved) == "table" and saved or {}
	if type(db.schema) ~= "number" then
		db.schema = nil
	end
	for _, key in ipairs({ "settings", "captures", "visited", "records" }) do
		if type(db[key]) ~= "table" then
			db[key] = nil
		end
	end
	fill(db, DB.defaults)
	if type(db.settings.triggers) ~= "table" then
		db.settings.triggers = {}
	end

	local triggers = ns.Triggers and ns.Triggers.All() or {}
	for _, def in ipairs(triggers) do
		if type(db.settings.triggers[def.key]) ~= "table" then
			db.settings.triggers[def.key] = { enabled = def.default.enabled, delay = def.default.delay }
		end
	end

	-- A newer schema keeps its data as written.
	if db.schema > DB.defaults.schema then
		return db
	end

	local settings = db.settings
	if type(settings.memories) ~= "boolean" then
		settings.memories = true
	end
	settings.debounceCap = math.floor(clamp(settings.debounceCap, 2, 10, 5) + 0.5)
	settings.retention = math.floor(clamp(settings.retention, 100, 5000, 1000) / 100 + 0.5) * 100
	for key, entry in pairs(settings.triggers) do
		if type(entry) == "table" then
			entry.delay = snapHalf(clamp(entry.delay, 0, 5, 1))
			if type(entry.enabled) ~= "boolean" then
				local def = ns.Triggers and ns.Triggers.Get(key)
				entry.enabled = def and def.default.enabled or false
			end
		end
	end
	return db
end

-- Releases up to 0.3.2 keyed a character as "Name-Realm". Only that exact key is adopted: characters of one realm can
-- share a first name, so a key with an empty realm ("Name-") can hold the data of more than one character.
-- The old key stays in place and the GUID table is never overwritten.
function DB.AdoptLegacy(db)
	local guid = ns.CharKey()
	local name = UnitName and ns.Safe(UnitName("player"))
	local realm = GetRealmName and ns.Safe(GetRealmName())
	if
		not guid
		or type(db) ~= "table"
		or db.schema > DB.defaults.schema
		or type(name) ~= "string"
		or name == ""
		or type(realm) ~= "string"
		or realm == ""
	then
		return false
	end
	local old = name .. "-" .. realm
	local adopted = false
	for _, field in ipairs({ "visited", "records" }) do
		local tbl = db[field]
		if type(tbl) == "table" and type(tbl[old]) == "table" and tbl[guid] == nil then
			tbl[guid] = copy(tbl[old])
			adopted = true
		end
	end
	return adopted
end

function DB.Trim(db)
	local captures = db.captures
	while #captures > db.settings.retention do
		table.remove(captures, 1)
	end
end

function DB.AppendCapture(db, record)
	db.captures[#db.captures + 1] = record
	DB.Trim(db)
end
