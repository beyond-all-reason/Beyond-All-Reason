-- Stands in for common/user_files.lua, over the files a spec sets up and the writes it collects by path.

local ABSENT, DAMAGED, OK = "absent", "damaged", "ok"

---@param files table<string, string|false>
---@param writes table<string, string>
return function(files, writes)
	return {
		ABSENT = ABSENT,
		DAMAGED = DAMAGED,
		OK = OK,

		Read = function(path, decode)
			local contents = files[path]
			if contents == nil then
				contents = writes[path]
			end
			if not contents then
				return nil, ABSENT
			end

			local decoded, value = pcall(decode, contents)
			if not decoded or value == nil then
				return nil, DAMAGED
			end

			return value, OK
		end,

		Write = function(path, contents)
			writes[path] = contents

			return true
		end,
	}
end
