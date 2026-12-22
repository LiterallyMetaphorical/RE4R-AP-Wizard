-- Run from the repository root with Lua 5.3+.
local ctx = { bridge = { acknowledged_guid_keys = {}, pending_checks = {} } }
local stock, registered, messages, hooks = {}, {}, {}, {}
local manager, setting = {}, {}
local function hash(id) return 0x80000000 + id end
local function count_logs(part)
    local count = 0
    for _, line in ipairs(messages) do
        if line:find(part, 1, true) then count = count + 1 end
    end
    return count
end

-- Loading a save replaces current stock independently of the item catalog.
-- A missing key and a depleted row both read as zero. Only the latter accepts addStock.
local blocked, bad_max, ignore_register, ignore_reduce = {}, {}, {}, {}
function manager:get_field(name)
    if name == "_CurrStockTable" then
        return { call = function(_, method, key)
            assert(method == "ContainsKey")
            return stock[key] ~= nil
        end }
    end
end
function manager:call(method, id, value)
    if method == "isEnableUpdateFlag" then return id < 4 end
    if method == "getHash" then return hash(id) end
    if method == "getCurrStock" then return stock[hash(id)] or 0 end
    if method == "addStock" then
        if stock[hash(id)] and not blocked[id] then
            stock[hash(id)] = math.min(1, stock[hash(id)] + value)
        end
    elseif method == "reduceStock" and not ignore_reduce[id] then
        stock[hash(id)] = stock[hash(id)] - value
    elseif method == "getShopItemSetting" then
        local config = { get_EnableStockSetting = true, get_MaxStock = bad_max[id] or 1,
            get_DefaultStock = 0 }
        setting[id] = { call = function(_, key) return config[key] end }
        local row = { get_ItemId = id, get_StockSetting = setting[id] }
        return { call = function(_, key) return row[key] end }
    elseif method == "registerStockSetting" then
        registered[#registered + 1] = id
        assert(value == setting[id] and stock[hash(id)] == nil)
        if not ignore_register[id] then stock[hash(id)] = value:call("get_DefaultStock") end
    end
end

log = { info = function(line) messages[#messages + 1] = line end }
sdk = {
    get_managed_singleton = function(name)
        if name == "chainsaw.InGameShopManager" then return manager end
    end,
    find_type_definition = function(name)
        if name == "chainsaw.gui.shop.InGameShopGuiState_Enter" then
            return { get_method = function(_, method) return method end }
        elseif name == "chainsaw.InGameShopManager" then
            return { get_method = function(_, method)
                if method == "notifyPurchaseItem" or method == "getPurchasableItems" then return method end
            end }
        end
    end,
    to_int64 = function(n) return n end,
    to_managed_object = function(value) return value end,
    hook = function(method, pre, post)
        hooks[method] = method == "getPurchasableItems" and post or pre
    end,
    PreHookResult = { CALL_ORIGINAL = 0 },
}
dofile("assets/Lua/ArchipelagoRE4R/merchant.lua")(ctx)
local rows, slots = {}, {}
for i = 1, 13 do
    rows[i] = { item_id = i, classification = i <= 8 and "FILLER" or "USEFUL" }
end
for i = 1, 45 do
    slots[i] = { index = i, location_code = i, identity = "check" .. i,
        unlock_chapter = math.ceil(i / 3), classification = "FILLER" }
end
local ack = ctx.bridge.acknowledged_guid_keys
ack.check4, ack.check5, ack.check12 = true, true, true
ctx.merchant_configure({ rows = rows, slots = slots })
ctx.merchant_on_connected()
assert(#registered == 0 and count_logs("restocked") == 0, "false restock on connect")
hooks.enter()
assert(ctx.merchant.backlog == 1 and #registered == 8)
for i = 1, 13 do assert(stock[hash(i)] == (i <= 8 and 1 or nil)) end
assert(count_logs("8 row(s) restocked") == 1)
hooks.enter()
assert(#registered == 8 and count_logs("restocked") == 1, "duplicate repair")

-- The Buy list keeps the eight active offers and the ordinary item.
local list = {}
for i = 1, 14 do
    local item = { get_ItemId = i, get_CurrStock = stock[hash(i)] or 0 }
    list[i] = { call = function(_, key) return item[key] end }
end
function list:call(method, index)
    if method == "get_Count" then return #self end
    if method == "get_Item" then return self[index + 1] end
    if method == "RemoveAt" then table.remove(self, index + 1) end
end
hooks.getPurchasableItems(list)
assert(#list == 9 and list[9]:call("get_ItemId") == 14)
for i = 1, 8 do assert(list[i]:call("get_CurrStock") == 1) end

-- A purchase rotates in the waiting check. A later acknowledgement frees a row.
stock[hash(1)] = 0
hooks.notifyPurchaseItem({ [4] = 1, [5] = 1, [6] = 500 })
assert(#ctx.bridge.pending_checks == 1 and ctx.bridge.pending_checks[1].key == "check1")
assert(count_logs("purchase hook error") == 0)
ack.check1 = true
ctx.merchant_reconcile_sold_out()
assert(ctx.merchant.backlog == 0 and stock[hash(1)] == 1 and #registered == 8)
assert(ctx.merchant.slots_by_item[1].identity == "check2")
ack.check2, ignore_reduce[8] = true, true
ctx.merchant_reconcile_sold_out()
assert(stock[hash(8)] == 1 and count_logs("emptied") == 0)
ignore_reduce[8] = nil
ctx.merchant_reconcile_sold_out()
assert(stock[hash(8)] == 0 and count_logs("emptied") == 1)

-- Existing, incompatible and unrepairable rows must not hide a successful neighbor.
stock[hash(1)], blocked[1] = 0, true
stock[hash(2)], bad_max[2] = nil, 0
stock[hash(3)], ignore_register[3] = nil, true
stock[hash(4)] = nil
messages, registered = {}, {}
hooks.enter()
assert(#registered == 2 and registered[1] == 3 and registered[2] == 4)
assert(stock[hash(1)] == 0 and not stock[hash(2)] and not stock[hash(3)])
assert(stock[hash(4)] == 1 and count_logs("1 row(s) restocked") == 1)
assert(count_logs("stock mismatch") == 1 and count_logs("key present=true") == 1)
ctx.merchant_reconcile_sold_out()
assert(count_logs("stock mismatch") == 1 and count_logs("restocked") == 1)

-- Reopening after loading another save checks the new table, never a cached key.
stock, registered, blocked, bad_max, ignore_register = {}, {}, {}, {}, {}
hooks.enter()
assert(#registered == 7 and stock[hash(7)] == 1 and stock[hash(8)] == nil)
assert(#ctx.bridge.pending_checks == 1)

-- Creating an entry is insufficient when the second addStock also fails.
stock[hash(1)], blocked[1], messages = nil, true, {}
hooks.enter()
assert(#registered == 8 and stock[hash(1)] == 0)
assert(count_logs("restocked") == 0 and count_logs("stock mismatch") == 1)
blocked[1] = nil
hooks.enter()
assert(#registered == 8 and stock[hash(1)] == 1)

-- A room without Buy checks leaves the normal shop alone.
ctx.merchant_configure({ slots = {} })
hooks.enter()
assert(stock[hash(1)] == 1 and #registered == 8 and #ctx.bridge.pending_checks == 1)
