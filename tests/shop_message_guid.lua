local ctx = { bridge = {} }
dofile("assets/Lua/ArchipelagoRE4R/merchant.lua")(ctx)

local guid_type = {
    get_full_name = function() return "System.Guid" end,
    get_valuetype_size = function() return 16 end,
}
local words = { 0x01234567, 0x89abcdef, 0xffffffff, 0x80000000 }
local guid = {
    get_type_definition = function() return guid_type end,
    read_dword = function(_, offset) return assert(words[1 + offset / 4]) end,
}

local function check_field(name, offset, size, valid, options)
    options = options or {}
    local field = {
        is_static = function() return options.static or false end,
        get_type = function() return options.field_type or guid_type end,
        get_offset_from_base = function() return offset end,
    }
    local owner = {
        get_field = function(_, key) return key == name and field or nil end,
        get_size = function() return size end,
    }
    local writes = {}
    local setting = {
        get_type_definition = function() return owner end,
        write_dword = function(_, at, value) writes[at] = value end,
    }
    local ok, err = pcall(ctx.merchant_set_message_guid, setting, name, options.value or guid)
    assert(ok == valid, err or "invalid field accepted")
    if valid then
        for i, word in ipairs(words) do
            local at = offset + (i - 1) * 4
            assert(writes[at] == word)
            writes[at] = nil
        end
    end
    assert(next(writes) == nil, "unexpected write outside the GUID field")
end

check_field("_NameMsgId", 24, 56, true)
check_field("_CaptionMsgId", 40, 56, true)
check_field("_CaptionMsgId", 16, 32, true)
check_field("_CaptionMsgId", 20, 32, false)
check_field("_NameMsgId", -4, 56, false)
check_field("_NameMsgId", 24, 56, false, { static = true })
check_field("_NameMsgId", 24, 56, false, { field_type = {
    get_full_name = guid_type.get_full_name,
    get_valuetype_size = function() return 32 end,
} })
local other_type = {
    get_full_name = function() return "System.Decimal" end,
    get_valuetype_size = guid_type.get_valuetype_size,
}
check_field("_CaptionMsgId", 16, 32, false, { field_type = other_type })
check_field("_CaptionMsgId", 16, 32, false, { value = {
    get_type_definition = function() return other_type end,
    read_dword = guid.read_dword,
} })
