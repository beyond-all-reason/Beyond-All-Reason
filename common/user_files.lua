-- Reads and writes users' files without losing them to a failed or interrupted write.

if not io or not os then
	return
end

if not VFS then
	Spring.Log("user_file", LOG.ERROR, "No VFS present when loading user_files.")
	return
end

local SUFFIX_PENDING = ".pending"
local SUFFIX_BACKUP = ".backup"
local SUFFIX_DAMAGED = ".damaged"

local STATUS_OK = "ok"
local STATUS_ABSENT = "absent"
local STATUS_DAMAGED = "damaged"

local RECOVERY_ORDERED = { SUFFIX_PENDING, SUFFIX_BACKUP } -- newest first

---@param path string
---@param decode nil|fun(contents: string): any
---@return nil|any value
---@return "ok"|"absent"|"damaged" status
local function readFile(path, decode)
	local contents = VFS.LoadFile(path)

	if not contents then
		return nil, VFS.FileExists(path) and STATUS_DAMAGED or STATUS_ABSENT
	end

	if contents:match("^%s*$") then
		return nil, STATUS_ABSENT
	end

	if not decode then
		return contents, STATUS_OK
	end

	local decoded, value = pcall(decode, contents)

	if not decoded or value == nil then
		return nil, STATUS_DAMAGED
	end

	return value, STATUS_OK
end

---Reads a file, optionally through a decoder.
---@param path string
---@param decode nil|fun(contents: string): any a decoder such as Json.decode
---@return nil|any value the contents, or whatever the decoder made of them
---@return "ok"|"absent"|"damaged" status
local function read(path, decode)
	if VFS.FileExists(path) then
		return readFile(path, decode)
	end

	-- Without a pending copy no write was interrupted: the user deleted the file.
	if not VFS.FileExists(path .. SUFFIX_PENDING) then
		return nil, STATUS_ABSENT
	end

	for _, suffix in ipairs(RECOVERY_ORDERED) do
		local value, status = readFile(path .. suffix, decode)
		if status == STATUS_OK then
			return value, status
		end
	end

	return nil, STATUS_ABSENT
end

---Renames the file to `<path>.damaged`, or `<path>.damaged.2` and up when that is taken.
---@param path string
---@return string? damagedPath `nil` the file could not be renamed
local function renameDamagedFile(path)
	local target = path .. SUFFIX_DAMAGED
	local count = 1
	while VFS.FileExists(target) do
		count = count + 1
		target = path .. SUFFIX_DAMAGED .. "." .. count
	end

	return os.rename(path, target) and target or nil
end

---Reads the backup and, when no file is at `path`, puts it back there.
---@param path string
---@param decode nil|fun(contents: string): any a decoder such as Json.decode
---@return nil|any value the contents, or whatever the decoder made of them
---@return "ok"|"absent"|"damaged" status
local function restoreBackup(path, decode)
	local backup = path .. SUFFIX_BACKUP
	local value, status = readFile(backup, decode)

	if status == STATUS_OK and not VFS.FileExists(path) then
		os.rename(backup, path)
	end

	return value, status
end

---@param path string
---@param pending string
---@param options nil|{ backup: boolean }
---@return boolean written
local function commit(path, pending, options)
	local backup = path .. SUFFIX_BACKUP
	os.remove(backup)
	local hasBackup = os.rename(path, backup) ~= nil

	-- The engine refuses os.rename outside the write directory, but not io.open.
	if os.rename(pending, path) == nil then
		-- If the old file cannot be put back, a read recovers the pending copy.
		if not hasBackup or os.rename(backup, path) then
			os.remove(pending)
		end

		return false
	end

	if options and options.backup == false then
		os.remove(backup)
	end

	return true
end

---@class UserFileWriter
---@field write fun(self: UserFileWriter, text: string) writes, as a file handle does
---@field close fun(self: UserFileWriter): boolean puts the finished result in place
---@field abort fun(self: UserFileWriter) discards it, leaving the file as it was

---Opens a write that only reaches `path` once it is closed cleanly.
---@param path string
---@param options nil|{ backup: boolean } backup = false skips the rotation
---@return UserFileWriter? writer `nil` the file could not be opened
local function open(path, options)
	local pending = path .. SUFFIX_PENDING
	local file = io.open(pending, "w")
	if not file then
		return nil
	end

	local failed = false
	local writer = {}

	function writer:write(text)
		if file and not file:write(text) then
			failed = true
		end
	end

	function writer:abort()
		if not file then
			return
		end

		file:close()
		file = nil

		os.remove(pending)
	end

	function writer:close()
		if not file then
			return false
		end

		local closed = file:close()
		file = nil

		if failed or not closed then
			os.remove(pending)
			return false
		end

		return commit(path, pending, options)
	end

	return writer
end

---Writes a file into a *.pending copy, keeping the previous copy as *.backup.
---@param path string
---@param contents string
---@param options nil|{ backup: boolean } backup = false skips the rotation
---@return boolean written
local function write(path, contents, options)
	local writer = open(path, options)
	if not writer then
		return false
	end

	writer:write(contents)

	return writer:close()
end

return {
	Read = read,
	Write = write,
	Open = open,
	RenameDamagedFile = renameDamagedFile,
	RestoreBackup = restoreBackup,

	OK = STATUS_OK,
	ABSENT = STATUS_ABSENT,
	DAMAGED = STATUS_DAMAGED,
}
