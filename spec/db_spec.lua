local wow = require("helpers.wow")

describe("DB", function()
	local ns

	before_each(function()
		wow.reset()
		ns = wow.load_addon({ "src/Init.lua", "src/DB.lua", "src/Triggers.lua", "src/triggers/Progress.lua" })
	end)

	it("fills defaults on first run", function()
		local db = ns.DB.Init(nil)
		assert.equal(1, db.schema)
		assert.is_true(db.settings.enabled)
		assert.is_true(db.settings.memories)
		assert.equal(5, db.settings.debounceCap)
		assert.equal(1000, db.settings.retention)
		assert.same({}, db.captures)
		assert.same({}, db.visited)
		assert.same({}, db.records)
	end)

	it("fills a setting for each registered trigger", function()
		local db = ns.DB.Init(nil)
		assert.same({ enabled = true, delay = 1.0 }, db.settings.triggers.levelUp)
	end)

	it("keeps existing values", function()
		local db = ns.DB.Init({
			settings = { enabled = false, retention = 300, triggers = { levelUp = { enabled = false, delay = 2 } } },
		})
		assert.is_false(db.settings.enabled)
		assert.equal(300, db.settings.retention)
		assert.same({ enabled = false, delay = 2 }, db.settings.triggers.levelUp)
		assert.equal(5, db.settings.debounceCap)
	end)

	it("clamps values", function()
		local db = ns.DB.Init({
			settings = { debounceCap = 99, retention = 5, triggers = { levelUp = { enabled = true, delay = 3.3 } } },
		})
		assert.equal(10, db.settings.debounceCap)
		assert.equal(100, db.settings.retention)
		assert.equal(3.5, db.settings.triggers.levelUp.delay)
		db = ns.DB.Init({ settings = { debounceCap = 0, retention = 9999, triggers = { levelUp = { delay = -4 } } } })
		assert.equal(2, db.settings.debounceCap)
		assert.equal(5000, db.settings.retention)
		assert.equal(0, db.settings.triggers.levelUp.delay)
		assert.is_true(db.settings.triggers.levelUp.enabled)
	end)

	it("replaces a non-number setting with its default", function()
		local db = ns.DB.Init({ settings = { debounceCap = "x" } })
		assert.equal(5, db.settings.debounceCap)
	end)

	it("keeps newer schema data unclamped", function()
		local db = ns.DB.Init({ schema = 2, settings = { retention = 5 } })
		assert.equal(2, db.schema)
		assert.equal(5, db.settings.retention)
	end)

	it("drops the oldest record at retention + 1", function()
		local db = ns.DB.Init({ settings = { retention = 100 } })
		for i = 1, 101 do
			ns.DB.AppendCapture(db, { n = i })
		end
		assert.equal(100, #db.captures)
		assert.equal(2, db.captures[1].n)
		assert.equal(101, db.captures[100].n)
	end)

	it("trims after the retention is lowered", function()
		local db = ns.DB.Init(nil)
		for i = 1, 300 do
			db.captures[i] = { n = i }
		end
		db.settings.retention = 100
		ns.DB.Trim(db)
		assert.equal(100, #db.captures)
		assert.equal(201, db.captures[1].n)
	end)
end)

describe("DB with corrupt saved data", function()
	it("replaces wrong-typed fields with defaults", function()
		wow.reset()
		local ns = wow.load_addon({ "src/Init.lua", "src/DB.lua", "src/Triggers.lua" })
		local db = ns.DB.Init({ schema = "1", settings = true, captures = "x", visited = 3 })
		assert.equal(1, db.schema)
		assert.equal(5, db.settings.debounceCap)
		assert.same({}, db.captures)
		db = ns.DB.Init({ settings = { triggers = 5, debounceCap = 2.4, retention = 150 } })
		assert.same({}, db.settings.triggers)
		assert.equal(2, db.settings.debounceCap)
		assert.equal(200, db.settings.retention)
	end)
end)

describe("DB character key", function()
	local ns

	before_each(function()
		wow.reset()
		ns = wow.load_addon({ "src/Init.lua", "src/DB.lua", "src/Triggers.lua", "src/triggers/Progress.lua" })
	end)

	describe("CharKey", function()
		it("is the player GUID and does not need the realm", function()
			_G.GetRealmName = function()
				return ""
			end
			assert.equal("Player-6946-0698079D", ns.CharKey())
		end)

		it("gives two characters with one first name two keys", function()
			local first = ns.CharKey()
			wow.guid = "Player-6946-00C129CC"
			assert.not_equal(first, ns.CharKey())
		end)

		it("is nil for a nil, empty, invalid or secret GUID", function()
			for _, bad in ipairs({ "", "Creature-0-1-2-3-4-5", "Player-1-xyz", 12 }) do
				wow.guid = bad
				assert.is_nil(ns.CharKey())
			end
			wow.guid = nil
			assert.is_nil(ns.CharKey())
			wow.guid = wow.secret("Player-6946-0698079D")
			assert.is_nil(ns.CharKey())
			_G.UnitGUID = nil
			assert.is_nil(ns.CharKey())
		end)
	end)

	describe("AdoptLegacy", function()
		local GUID = "Player-6946-0698079D"

		local function db(extra)
			local saved = ns.DB.Init(nil)
			for k, v in pairs(extra) do
				saved[k] = v
			end
			return saved
		end

		it("copies the exact Name-Realm key to the GUID key and keeps the old key", function()
			local saved = db({
				visited = { ["Kaelys-Ragnaros"] = { ["z:1"] = true } },
				records = { ["Kaelys-Ragnaros"] = { gold = 10 } },
			})
			assert.is_true(ns.DB.AdoptLegacy(saved))
			assert.same({ ["z:1"] = true }, saved.visited[GUID])
			assert.same({ gold = 10 }, saved.records[GUID])
			assert.same({ gold = 10 }, saved.records["Kaelys-Ragnaros"])
			assert.not_equal(saved.records["Kaelys-Ragnaros"], saved.records[GUID])
		end)

		it("does not overwrite an existing GUID table", function()
			local saved = db({ records = { ["Kaelys-Ragnaros"] = { gold = 10 }, [GUID] = { gold = 1 } } })
			assert.is_false(ns.DB.AdoptLegacy(saved))
			assert.same({ gold = 1 }, saved.records[GUID])
		end)

		it("never adopts a Name- key with an empty realm", function()
			_G.GetRealmName = function()
				return ""
			end
			local saved =
				db({ visited = { ["Kaelys-"] = { ["z:1"] = true } }, records = { ["Kaelys-"] = { gold = 10 } } })
			assert.is_false(ns.DB.AdoptLegacy(saved))
			assert.is_nil(saved.visited[GUID])
			assert.is_nil(saved.records[GUID])
			assert.is_table(saved.records["Kaelys-"])
		end)

		it("does not adopt a Name- key when the realm is full", function()
			local saved = db({ records = { ["Kaelys-"] = { gold = 10 } } })
			assert.is_false(ns.DB.AdoptLegacy(saved))
			assert.is_nil(saved.records[GUID])
		end)

		it("does nothing without a valid GUID, a name or a DB, or with a newer schema", function()
			local saved = db({ records = { ["Kaelys-Ragnaros"] = { gold = 10 } } })
			wow.guid = nil
			assert.is_false(ns.DB.AdoptLegacy(saved))
			wow.guid = "Player-6946-0698079D"
			assert.is_false(ns.DB.AdoptLegacy(nil))
			saved.schema = 99
			assert.is_false(ns.DB.AdoptLegacy(saved))
			saved.schema = 1
			local name = _G.UnitName
			_G.UnitName = function()
				return ""
			end
			assert.is_false(ns.DB.AdoptLegacy(saved))
			_G.UnitName = name
			assert.is_nil(saved.records[GUID])
		end)
	end)
end)
