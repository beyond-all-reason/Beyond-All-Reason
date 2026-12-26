-- Reading and writing user files in common/user_files.lua.

local Sandbox = VFS.Include("spec/common/user_file_sandbox.lua")

local PATH = "LuaUI/Config/thing.json"
local PENDING = PATH .. ".pending"
local BACKUP = PATH .. ".backup"

local sandbox, UserFile

local function files()
	return sandbox.files
end

before_each(function()
	sandbox = Sandbox.new()
	UserFile = sandbox:include("common/user_files.lua")
end)

describe("reading", function()
	it("returns the contents of a file", function()
		files()[PATH] = "hello"

		local value, status = UserFile.Read(PATH)

		assert.are.equal("hello", value)
		assert.are.equal(UserFile.OK, status)
	end)

	it("returns whatever the decoder made of them", function()
		files()[PATH] = '{"a":1}'

		local value, status = UserFile.Read(PATH, Sandbox.Json.decode)

		assert.are.equal(1, value.a)
		assert.are.equal(UserFile.OK, status)
	end)

	it("is absent when there is no file", function()
		local value, status = UserFile.Read(PATH)

		assert.is_nil(value)
		assert.are.equal(UserFile.ABSENT, status)
	end)

	it("is absent when the file holds only whitespace", function()
		files()[PATH] = "  \n\t "

		local _, status = UserFile.Read(PATH)

		assert.are.equal(UserFile.ABSENT, status)
	end)

	it("is damaged when the file is listed but cannot be loaded", function()
		files()[PATH] = "hello"
		sandbox.unreadable = PATH

		local _, status = UserFile.Read(PATH)

		assert.are.equal(UserFile.DAMAGED, status)
	end)

	it("is damaged when the decoder raises", function()
		files()[PATH] = "{not json"

		local _, status = UserFile.Read(PATH, Sandbox.Json.decode)

		assert.are.equal(UserFile.DAMAGED, status)
	end)

	it("is damaged when the decoder returns nothing", function()
		files()[PATH] = "anything"

		local _, status = UserFile.Read(PATH, function()
			return nil
		end)

		assert.are.equal(UserFile.DAMAGED, status)
	end)
end)

describe("reading after an interrupted write", function()
	it("recovers the pending copy when nothing is at the path", function()
		files()[PENDING] = "new"
		files()[BACKUP] = "old"

		local value, status = UserFile.Read(PATH)

		assert.are.equal("new", value)
		assert.are.equal(UserFile.OK, status)
	end)

	it("falls back to the backup when the pending copy is unusable", function()
		files()[PENDING] = '{"half'
		files()[BACKUP] = '{"whole":true}'

		local value, status = UserFile.Read(PATH, Sandbox.Json.decode)

		assert.is_true(value.whole)
		assert.are.equal(UserFile.OK, status)
	end)

	it("does not bring back a file the user deleted", function()
		files()[BACKUP] = "old"

		local value, status = UserFile.Read(PATH)

		assert.is_nil(value)
		assert.are.equal(UserFile.ABSENT, status)
	end)

	it("leaves the recovered copies where they are", function()
		files()[PENDING] = "new"

		UserFile.Read(PATH)

		assert.are.equal("new", files()[PENDING])
		assert.is_nil(files()[PATH])
	end)

	it("does not reinstate anything over a file the user emptied", function()
		files()[PATH] = ""
		files()[BACKUP] = "old"

		local value, status = UserFile.Read(PATH)

		assert.is_nil(value)
		assert.are.equal(UserFile.ABSENT, status)
	end)

	it("does not reinstate anything over a file the user broke", function()
		files()[PATH] = "{not json"
		files()[BACKUP] = '{"whole":true}'

		local value, status = UserFile.Read(PATH, Sandbox.Json.decode)

		assert.is_nil(value)
		assert.are.equal(UserFile.DAMAGED, status)
	end)
end)

describe("renaming a damaged file", function()
	it("keeps its contents through the writes after it", function()
		files()[PATH] = "{not json"

		local damagedPath = UserFile.RenameDamagedFile(PATH)
		UserFile.Write(PATH, "first")
		UserFile.Write(PATH, "second")

		assert.are.equal("{not json", files()[damagedPath])
	end)

	it("does not replace an earlier damaged file", function()
		files()[PATH] = "first damage"
		local firstPath = UserFile.RenameDamagedFile(PATH)
		files()[PATH] = "second damage"
		local secondPath = UserFile.RenameDamagedFile(PATH)

		assert.are.equal("first damage", files()[firstPath])
		assert.are.equal("second damage", files()[secondPath])
	end)

	it("returns nil when the file cannot be renamed", function()
		files()[PATH] = "{not json"
		sandbox.refuseRename = PATH

		assert.is_nil(UserFile.RenameDamagedFile(PATH))
		assert.are.equal("{not json", files()[PATH])
	end)
end)

describe("restoring the backup", function()
	it("puts it back at the path", function()
		files()[BACKUP] = '{"whole":true}'

		local value, status = UserFile.RestoreBackup(PATH, Sandbox.Json.decode)

		assert.is_true(value.whole)
		assert.are.equal(UserFile.OK, status)
		assert.are.equal('{"whole":true}', files()[PATH])
	end)

	it("does not replace a file at the path", function()
		files()[PATH] = "{not json"
		files()[BACKUP] = '{"whole":true}'

		local value = UserFile.RestoreBackup(PATH, Sandbox.Json.decode)

		assert.is_true(value.whole)
		assert.are.equal("{not json", files()[PATH])
	end)

	it("leaves a damaged backup where it is", function()
		files()[BACKUP] = "{not json"

		local value, status = UserFile.RestoreBackup(PATH, Sandbox.Json.decode)

		assert.is_nil(value)
		assert.are.equal(UserFile.DAMAGED, status)
		assert.are.equal("{not json", files()[BACKUP])
		assert.is_nil(files()[PATH])
	end)
end)

describe("writing", function()
	it("puts the contents at the path", function()
		assert.is_true(UserFile.Write(PATH, "new"))
		assert.are.equal("new", files()[PATH])
	end)

	it("keeps the previous file alongside it", function()
		files()[PATH] = "old"

		UserFile.Write(PATH, "new")

		assert.are.equal("new", files()[PATH])
		assert.are.equal("old", files()[BACKUP])
	end)

	it("leaves no pending file behind", function()
		UserFile.Write(PATH, "new")

		assert.is_nil(files()[PENDING])
	end)

	it("removes the copy when asked not to keep one", function()
		files()[PATH] = "old"

		UserFile.Write(PATH, "new", { backup = false })

		assert.are.equal("new", files()[PATH])
		assert.is_nil(files()[BACKUP])
	end)

	it("replaces the copy left by the write before it", function()
		files()[PATH] = "first"
		UserFile.Write(PATH, "second")
		UserFile.Write(PATH, "third")

		assert.are.equal("third", files()[PATH])
		assert.are.equal("second", files()[BACKUP])
	end)
end)

describe("writing that fails", function()
	it("touches nothing when the file cannot be opened", function()
		files()[PATH] = "old"
		sandbox.refuseOpen = PENDING

		assert.is_false(UserFile.Write(PATH, "new"))
		assert.are.equal("old", files()[PATH])
		assert.is_nil(files()[PENDING])
	end)

	it("leaves the old file alone when the write itself fails", function()
		files()[PATH] = "old"
		sandbox.failWrite = PENDING

		assert.is_false(UserFile.Write(PATH, "new"))
		assert.are.equal("old", files()[PATH])
		assert.is_nil(files()[PENDING])
	end)

	it("leaves the old file alone when the close fails", function()
		files()[PATH] = "old"
		sandbox.failClose = PENDING

		assert.is_false(UserFile.Write(PATH, "new"))
		assert.are.equal("old", files()[PATH])
		assert.is_nil(files()[PENDING])
	end)

	it("puts the old file back when the rename is refused", function()
		files()[PATH] = "old"
		sandbox.refuseRename = PATH

		assert.is_false(UserFile.Write(PATH, "new"))
		assert.are.equal("old", files()[PATH])
		assert.is_nil(files()[PENDING])
		assert.is_nil(files()[BACKUP])
	end)

	it("stays recoverable when the old file cannot be put back", function()
		files()[PATH] = "old"
		sandbox.refuseRenameTo = PATH

		assert.is_false(UserFile.Write(PATH, "new"))
		assert.are.equal("new", UserFile.Read(PATH))
		assert.are.equal("old", files()[BACKUP])
	end)

	it("leaves nothing behind when a first write is refused", function()
		sandbox.refuseRename = PATH

		assert.is_false(UserFile.Write(PATH, "new"))
		assert.is_nil(files()[PATH])
		assert.is_nil(files()[PENDING])
		assert.is_nil(files()[BACKUP])
	end)
end)

describe("writing a piece at a time", function()
	it("puts the pieces in place in order", function()
		local writer = UserFile.Open(PATH)
		writer:write("one ")
		writer:write("two")

		assert.is_true(writer:close())
		assert.are.equal("one two", files()[PATH])
	end)

	it("keeps nothing at the path until it is closed", function()
		files()[PATH] = "old"

		local writer = UserFile.Open(PATH)
		writer:write("new")

		assert.are.equal("old", files()[PATH])

		writer:close()

		assert.are.equal("new", files()[PATH])
	end)

	it("leaves the file as it was when the write is abandoned", function()
		files()[PATH] = "old"

		local writer = UserFile.Open(PATH)
		writer:write("half")
		writer:abort()

		assert.are.equal("old", files()[PATH])
		assert.is_nil(files()[PENDING])
	end)

	it("does not write anything after it has been abandoned", function()
		local writer = UserFile.Open(PATH)
		writer:abort()

		assert.is_false(writer:close())
		assert.is_nil(files()[PATH])
	end)

	it("reports a refused rename", function()
		files()[PATH] = "old"
		sandbox.refuseRename = PATH

		local writer = UserFile.Open(PATH)
		writer:write("new")

		assert.is_false(writer:close())
		assert.are.equal("old", files()[PATH])
	end)
end)
