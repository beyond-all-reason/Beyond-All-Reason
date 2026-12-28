-- Reads and writes a JSON file that stores a list of records under one named key.
-- A null in the list decodes to a gap, where ipairs would stop and a save would drop the rest.

local UserFile = require("common/user_files")
if not UserFile then
	return
end

local Json = Json or require("common/luaUtilities/json")
if not Json then
	return
end

local UserFileRead = UserFile.Read
local UserFileWrite = UserFile.Write
local USERFILE_OK = UserFile.OK
local USERFILE_ABSENT = UserFile.ABSENT
local USERFILE_DAMAGED = UserFile.DAMAGED

---@class JsonDoctorReading
---@field status "ok"|"absent"|"damaged"
---@field entries table[] the records, in file order and without gaps
---@field entryIndices number[] where each record sat in the file
---@field nonRecords any[] list items that are not records, kept verbatim
---@field nonRecordIndices number[] where each of those sat in the file
---@field repairs string[] what had to be put right to read the list
---@field document table everything in the file that is not the list

local REPAIR_GAP = "gap"

---Reads the list stored under `listKey`. `Write` refuses to replace a `damaged` file.
---@param path string
---@param listKey string the key the list is stored under
---@return JsonDoctorReading
local function read(path, listKey)
	---@type JsonDoctorReading
	local reading = {
		status = USERFILE_ABSENT,
		entries = {},
		entryIndices = {},
		nonRecords = {},
		nonRecordIndices = {},
		repairs = {},
		document = {},
	}

	local decoded, status = UserFileRead(path, Json.decode)

	if status == USERFILE_ABSENT then
		return reading
	end

	if status == USERFILE_DAMAGED or type(decoded) ~= "table" then
		reading.status = USERFILE_DAMAGED
		return reading
	end

	local list = decoded[listKey]

	-- A file without the list is not damaged. It could have other keys.
	if list == nil then
		list = {}
	end

	if type(list) ~= "table" then
		reading.status = USERFILE_DAMAGED
		return reading
	end

	decoded[listKey] = nil
	reading.document = decoded

	local count, highestIndex = 0, 0
	for key in pairs(list) do
		count = count + 1
		if type(key) == "number" and key > highestIndex then
			highestIndex = math.floor(key)
		end
	end

	if count > highestIndex then
		reading.status = USERFILE_DAMAGED
		return reading
	end

	if count < highestIndex then
		reading.repairs[#reading.repairs + 1] = REPAIR_GAP
	end

	for i = 1, highestIndex do
		local item = list[i]
		if item == nil then
			-- gap in a list
		elseif type(item) == "table" then
			reading.entries[#reading.entries + 1] = item
			reading.entryIndices[#reading.entryIndices + 1] = i
		else
			reading.nonRecords[#reading.nonRecords + 1] = item
			reading.nonRecordIndices[#reading.nonRecordIndices + 1] = i
		end
	end

	reading.status = USERFILE_OK

	return reading
end

---Writes the list back into the file the reading came from.
---@param path string
---@param listKey string
---@param entries any[] everything to write, including the non-records
---@param reading JsonDoctorReading the reading this write follows
---@return boolean written
local function write(path, listKey, entries, reading)
	-- Requiring a reading stops a caller from replacing a file it never looked at.
	if type(reading) ~= "table" or reading.status == nil then
		Spring.Log("json_doctor", LOG.ERROR, "Writing " .. path .. " without a reading of it.")
		return false
	end

	if reading.status ~= USERFILE_OK and reading.status ~= USERFILE_ABSENT then
		return false
	end

	local document = reading.document
	document[listKey] = entries

	local success, text = pcall(Json.encode, document)
	if not success or type(text) ~= "string" then
		return false
	end

	return UserFileWrite(path, text)
end

return {
	Read = read,
	Write = write,
	OK = USERFILE_OK,
	ABSENT = USERFILE_ABSENT,
	DAMAGED = USERFILE_DAMAGED,
	REPAIR_GAP = REPAIR_GAP,
}
