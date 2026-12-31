-- V2.0：目标库存广播器。整段粘贴到主 Moon，不加 /c。
-- 输入红：机器人指令平台库存；输入绿：目标常量。
-- 输出红：成品正缺口 + E/R/T/V 协议信号。没有递归，没有组间派工。

-- ==================== 可调整参数 ====================
local C = {
    POLL_TICKS = 60,              -- 检查间隔，60 tick约1游戏秒
    START_RATIO = 0.50,           -- 库存严格低于目标的此比例才启动；启动后补到目标
    REQUIRE_ENABLE = true,       -- true：目标绿线必须有E>0；false：默认运行
    REQUIRE_STOCK_VALID = true,  -- true：库存红线必须有H>0，沿用V1接线
    ENABLE_SIGNAL = "@signal-E",
    RESET_SIGNAL = "@signal-R",  -- 目标绿线R>0：复位并广播停机；撤销后重新规划
    STOCK_VALID_SIGNAL = "@signal-H",
    MAX_TARGET_ITEMS = 200,      -- 最多处理的目标品种，超限停机而非静默丢目标
    MAX_TARGET_COUNT = 10000000, -- 单个目标上限，防止异常数值
    STATE_VERSION = 200,         -- 改状态结构时增加；普通调参不必改
}
-- ==================== 以下为程序 ====================
delay = math.max(1, math.floor(C.POLL_TICKS))
if var.schema ~= C.STATE_VERSION then
    var={schema=C.STATE_VERSION, active={}, status="初始化"}
end

local p=_api and _api.prototypes
local resetting=green[C.RESET_SIGNAL]>0
local enabled=(not C.REQUIRE_ENABLE or green[C.ENABLE_SIGNAL]>0)
local stock_ok=(not C.REQUIRE_STOCK_VALID or red[C.STOCK_VALID_SIGNAL]>0)
local result={
    ["red/@signal-V"]=2,
    ["red/@signal-T"]=game.tick % 2000000000 + 1,
}
if not p or not p.item or resetting or not enabled or not stock_ok then
    var.active={}
    if not p or not p.item then var.status="缺少_api.prototypes接口"
    elseif resetting then var.status="复位停机"
    elseif not enabled then var.status="E未启用"
    else var.status="库存线H缺失" end
    result["red/@signal-E"]=0
    result["red/@signal-R"]=resetting and 1 or 0
    out=result
    return
end

local targets={}
local keys={}
-- 目标线只允许普通品质物品；不要放recipe类型信号，避免Moon旧版遍历问题。
for signal,value in pairs(green) do
    local key=signal
    if string.sub(key,1,7)=="normal/" then key=string.sub(key,8) end
    local name=nil
    if string.sub(key,1,1)=="#" then name=string.sub(key,2)
    elseif not string.find(key,"/",1,true) then name=key end
    if name and p.item[name] and value>0 then
        local canonical="#"..name
        if not targets[canonical] then keys[#keys+1]=canonical end
        targets[canonical]=math.min(C.MAX_TARGET_COUNT,math.floor(value))
    end
end
if #keys>C.MAX_TARGET_ITEMS then
    var.active={}
    var.status="目标品种超过MAX_TARGET_ITEMS，已停机"
    result["red/@signal-E"]=0
    out=result
    return
end
table.sort(keys)
local active={}
local active_count=0
local ratio=math.max(0,math.min(1,C.START_RATIO))
for _,key in ipairs(keys) do
    local target=targets[key]
    local stock=math.max(0,red[key])
    local running=var.active[key]==true
    if stock>=target then running=false
    elseif not running and stock<target*ratio then running=true end
    if running then
        active[key]=true
        result["red/"..key]=target-stock
        active_count=active_count+1
    end
end
var.active=active
var.status="运行：目标"..tostring(#keys).."项，待补"..tostring(active_count).."项"
result["red/@signal-E"]=1
result["red/@signal-R"]=0
out=result
