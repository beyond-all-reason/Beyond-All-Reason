-- Reading and writing a JSON list in common/json_doctor.lua.
--
-- The file is written by hand as often as by us, so most of these are shapes a
-- player can produce with a text editor and a mistake.

local Sandbox = VFS.Include("spec/common/user_file_sandbox.lua")

local PATH = "LuaUI/Config/thing.json"
local KEY = "savedThings"

local sandbox, JsonDoctor

local function given(text)
	sandbox.files[PATH] = text
	return JsonDoctor.Read(PATH, KEY)
end

local function written()
	return Sandbox.Json.decode(sandbox.files[PATH])
end

before_each(function()
	sandbox = Sandbox.new()
	JsonDoctor = sandbox:include("common/json_doctor.lua")
end)

describe("reading a list", function()
	it("is absent when there is no file", function()
		local reading = JsonDoctor.Read(PATH, KEY)

		assert.are.equal(JsonDoctor.ABSENT, reading.status)
		assert.are.same({}, reading.entries)
	end)

	it("reads the records in file order", function()
		local reading = given('{"savedThings":[{"n":1},{"n":2},{"n":3}]}')

		assert.are.equal(JsonDoctor.OK, reading.status)
		assert.are.equal(3, #reading.entries)
		assert.are.equal(2, reading.entries[2].n)
	end)

	it("says where each record sat", function()
		local reading = given('{"savedThings":[{"n":1},{"n":2}]}')

		assert.are.same({ 1, 2 }, reading.entryIndices)
	end)

	it("treats an empty document as an empty list", function()
		local reading = given("{}")

		assert.are.equal(JsonDoctor.OK, reading.status)
		assert.are.same({}, reading.entries)
	end)

	it("treats a document with other keys but no list as an empty list", function()
		local reading = given('{"version":2}')

		assert.are.equal(JsonDoctor.OK, reading.status)
		assert.are.same({}, reading.entries)
	end)
end)

describe("reading a list with holes in it", function()
	it("closes a gap left by a null", function()
		local reading = given('{"savedThings":[{"n":1},null,{"n":3}]}')

		assert.are.equal(JsonDoctor.OK, reading.status)
		assert.are.equal(2, #reading.entries)
		assert.are.equal(3, reading.entries[2].n)
	end)

	it("reports the gap as a repair", function()
		local reading = given('{"savedThings":[{"n":1},null,{"n":3}]}')

		assert.are.same({ JsonDoctor.REPAIR_GAP }, reading.repairs)
	end)

	it("keeps the index each record really had", function()
		local reading = given('{"savedThings":[{"n":1},null,{"n":3}]}')

		assert.are.same({ 1, 3 }, reading.entryIndices)
	end)

	it("does not call a trailing null a gap", function()
		local reading = given('{"savedThings":[{"n":1},null]}')

		assert.are.equal(JsonDoctor.OK, reading.status)
		assert.are.same({}, reading.repairs)
		assert.are.equal(1, #reading.entries)
	end)
end)

describe("reading items that are not records", function()
	it("sets them aside rather than dropping them", function()
		local reading = given('{"savedThings":[{"n":1},"junk",7]}')

		assert.are.equal(JsonDoctor.OK, reading.status)
		assert.are.equal(1, #reading.entries)
		assert.are.same({ "junk", 7 }, reading.setAside)
	end)

	it("says where each of those sat", function()
		local reading = given('{"savedThings":[{"n":1},"junk",7]}')

		assert.are.same({ 2, 3 }, reading.setAsideIndices)
	end)
end)

describe("refusing a file it cannot read", function()
	it("is damaged when the file is not JSON", function()
		local reading = given("{not json")

		assert.are.equal(JsonDoctor.DAMAGED, reading.status)
	end)

	it("is damaged when the list is not a list", function()
		local reading = given('{"savedThings":"nope"}')

		assert.are.equal(JsonDoctor.DAMAGED, reading.status)
	end)

	it("is damaged when the list is keyed by name", function()
		local reading = given('{"savedThings":{"a":{"n":1}}}')

		assert.are.equal(JsonDoctor.DAMAGED, reading.status)
	end)

	it("is damaged for a huge sparse key rather than walking to it", function()
		local reading = given('{"savedThings":{"1000000000":{}}}')

		assert.are.equal(JsonDoctor.DAMAGED, reading.status)
	end)
end)

describe("writing", function()
	it("writes the list into an absent file", function()
		local reading = JsonDoctor.Read(PATH, KEY)

		assert.is_true(JsonDoctor.Write(PATH, KEY, { { n = 1 } }, reading))
		assert.are.equal(1, written()[KEY][1].n)
	end)

	it("round-trips what it read", function()
		local reading = given('{"savedThings":[{"n":1},{"n":2}]}')

		assert.is_true(JsonDoctor.Write(PATH, KEY, reading.entries, reading))
		assert.are.equal(2, #written()[KEY])
	end)

	it("puts back the keys it does not read", function()
		local reading = given('{"version":2,"savedThings":[{"n":1}]}')

		JsonDoctor.Write(PATH, KEY, reading.entries, reading)

		assert.are.equal(2, written().version)
		assert.are.equal(1, #written()[KEY])
	end)

	it("keeps the previous file alongside the new one", function()
		local reading = given('{"savedThings":[{"n":1}]}')

		JsonDoctor.Write(PATH, KEY, {}, reading)

		assert.is_not_nil(sandbox.files[PATH .. ".backup"])
	end)
end)

describe("refusing to write", function()
	it("will not write over a damaged file", function()
		local reading = given("{not json")

		assert.is_false(JsonDoctor.Write(PATH, KEY, { { n = 1 } }, reading))
		assert.are.equal("{not json", sandbox.files[PATH])
	end)

	it("will not write without a reading of the file", function()
		sandbox.files[PATH] = "{not json"

		assert.is_false(JsonDoctor.Write(PATH, KEY, { { n = 1 } }))
		assert.are.equal("{not json", sandbox.files[PATH])
	end)

	it("says so when it is asked to write without one", function()
		JsonDoctor.Write(PATH, KEY, {})

		assert.are.equal(1, #sandbox.logs)
	end)

	it("will not write on a status it does not recognise", function()
		assert.is_false(JsonDoctor.Write(PATH, KEY, {}, { status = "fine, honest" }))
		assert.is_nil(sandbox.files[PATH])
	end)
end)
