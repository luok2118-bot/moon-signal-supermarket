-- V2.0：黑名单组执行器。整段粘贴到每组 Moon，不加 /c。
-- 输入红：V2主Moon缺口广播；输入绿：本组黑名单常量（物品非零=禁止）。
-- 输出绿：配方+A启停；输出红：各请求箱的原料请求。没有回传线路。

-- ==================== 可调整参数 ====================
local C = {
    GROUP_NAME = "普通组1",           -- 只用于状态说明，不参与寻址
    FORCE_NAME = "player",           -- 阵营内部名，通常player
    SURFACE_NAME = "nauvis",          -- 星球/表面内部名
    MACHINE_NAME = "assembling-machine-3", -- 本组机器型号
    MACHINE_QUALITY = "normal",       -- 用于基础速度估计；实际产物仍为普通品质
    POLL_TICKS = 60,                  -- 每秒运行一次，不用每tick执行
    BLACKLIST_NONZERO = true,         -- true：名单正负非零都禁止；false：仅正数禁止
    LOCAL_STOP_SIGNAL = "@signal-S",  -- 本组绿线S>0暂停；撤销后继续
    LOCAL_RESET_SIGNAL = "@signal-R", -- 本组绿线R>0清缓存/冷却并停机
    MASTER_TIMEOUT_SECONDS = 10,      -- 主心跳不变超过此时间，停机

    DRAIN_SECONDS = 2,                -- 换配方先停料、清请求的等待时间
    MIN_RUN_SECONDS = 10,             -- 时间片轮换前的最短运行；补够/拉黑/停机立即停止
    STARTUP_GRACE_SECONDS = 15,       -- 新任务搬料宽限时间
    STALL_SECONDS = 15,               -- 无成品缺口下降达到此时间，判断无进展
    SLOW_RECIPE_FACTOR = 3,           -- 慢配方至少等待若干倍单次制作时间
    COOLDOWN_SECONDS = 60,            -- 无进展后冷却，期间试别的目标
    MAX_RUN_SECONDS = 0,              -- 0：不强制轮换；>0：到时间片末尾换其他任务
    SELECTION_MODE = "round_robin",   -- round_robin轮流；largest_deficit优先最大缺口

    REQUEST_MODE = "seconds",        -- seconds按产能备料；crafts按固定制作次数
    BUFFER_SECONDS = 10,              -- seconds模式：每台预存约几秒的原料
    FIXED_CRAFTS = 20,                -- crafts模式：每个请求箱备多少次制作
    SPEED_MULTIPLIER = 1.0,           -- 实际速度/该品质基础速度；有插件塔/插件请自行估计
    MIN_REQUEST_CRAFTS = 5,           -- 最少备料轮数
    MAX_REQUEST_CRAFTS = 200,         -- 最多备料轮数；不再固定上限20
    MAX_REQUEST_PER_ITEM = 2000,      -- 每种原料请求上限，但至少满足单次制作

    -- 只登记实际接好的流体。默认空表，纯固体组直接跳过流体配方。
    FLUID_INPUTS = {},                -- 例如 {["lubricant"]=true}
    FLUID_OUTPUTS = {},               -- 例如 {["water"]=true}
    -- 多端口流体接法复杂时，可限定流体配方；空表表示按上述流体名称筛选。
    FLUID_RECIPE_ALLOWLIST = {},
    RECIPE_OVERRIDES = {},            -- 例如 {["processing-unit"]="processing-unit"}
    RECIPE_BLOCKLIST = {},            -- 配方内部名->true，额外禁用工艺
    ALLOW_ALTERNATE_SEARCH = false,   -- 默认省性能；true时同名配方不可用才搜索替代配方
    ALLOW_MULTI_PRODUCT = false,      -- 默认跳过多产物，避免副产物堵塞；可手动开启
    CACHE_SECONDS = 60,               -- 配方缓存寿命；修改配置后也可用R立即刷新
    MAX_CHECKED_TARGETS = 200,        -- 超过此数量停机，避免异常大任务表
    MAX_NEW_LOOKUPS_PER_POLL = 4,     -- 每次最多新查几种配方，分散开销
    STATE_VERSION = 201,             -- 改状态结构时增加
}
-- ==================== 以下为程序 ====================
delay=math.max(1,math.floor(C.POLL_TICKS))
local tick=game.tick
if var.schema~=C.STATE_VERSION or var.group_name~=C.GROUP_NAME then
    var={schema=C.STATE_VERSION,group_name=C.GROUP_NAME,cache={},cooldowns={},
         current=nil,output_recipe="",cursor="",heartbeat=-1,heartbeat_tick=tick,
         recipe_names=nil,status="初始化",issues={}}
end
local result={}
if var.output_recipe~="" then result["green/~"..var.output_recipe]=1 end
result["green/@signal-A"]=0

local force=_api and _api.game and _api.game.forces[C.FORCE_NAME]
local p=_api and _api.prototypes
local surface=_api and _api.game and _api.game.surfaces[C.SURFACE_NAME]
local machine=p and p.entity[C.MACHINE_NAME]
local resetting=red["@signal-R"]>0 or green[C.LOCAL_RESET_SIGNAL]>0
if resetting then
    var.current=nil;var.cache={};var.cooldowns={};var.recipe_names=nil;var.cursor=""
    var.status="复位停机"
    out=result
    return
end
local beat=red["@signal-T"]
if beat~=var.heartbeat then var.heartbeat=beat;var.heartbeat_tick=tick end
local stop_reason=nil
if not force or not p or not surface or not machine or not machine.crafting_categories then
    stop_reason="接口/阵营/表面/机器型号配置错误"
elseif red["@signal-V"]~=2 then stop_reason="没有收到V2主广播"
elseif red["@signal-E"]<=0 then stop_reason="主调度未启用"
elseif tick-var.heartbeat_tick>C.MASTER_TIMEOUT_SECONDS*60 then stop_reason="主心跳超时"
elseif green[C.LOCAL_STOP_SIGNAL]>0 then stop_reason="本组S暂停" end
if stop_reason then
    var.current=nil
    var.status=stop_reason
    out=result
    return
end

local demands={}
local keys={}
-- 此总线只有物品信号，不发送recipe信号。V1的pairs(recipe输入)错误不会出现。
for signal,value in pairs(red) do
    local key=signal
    if string.sub(key,1,7)=="normal/" then key=string.sub(key,8) end
    local name=nil
    if string.sub(key,1,1)=="#" then name=string.sub(key,2)
    elseif not string.find(key,"/",1,true) then name=key end
    if name and p.item[name] and value>0 then
        local canonical="#"..name
        if not demands[canonical] then keys[#keys+1]=canonical end
        demands[canonical]=value
    end
end
if #keys>C.MAX_CHECKED_TARGETS then
    var.current=nil;var.status="目标超过MAX_CHECKED_TARGETS";out=result;return
end
table.sort(keys)
for key,until_tick in pairs(var.cooldowns) do
    if tick>=until_tick then var.cooldowns[key]=nil end
end
for key,_ in pairs(var.cache) do
    if not demands[key] and (not var.current or var.current.key~=key) then
        var.cache[key]=nil
        var.issues[key]=nil
    end
end

-- 更新当前任务。缺口下降是公共库存增加的估计，不是机器完成反馈。
-- 进展以本任务开始后的最低缺口为准，而不是和上一次轮询比：
-- 否则成品被炮塔/装载器/下游配方持续消耗时，缺口会在高位来回抖动，
-- 每次小幅下降都被当成进展，任务会永远停在同一个物品上。
local job=var.current
if job then
    local blocked=green[job.key]
    blocked=(C.BLACKLIST_NONZERO and blocked~=0) or (not C.BLACKLIST_NONZERO and blocked>0)
    local recipe=force.recipes[job.data.name]
    if not demands[job.key] or blocked or not recipe or not recipe.enabled then
        var.current=nil
        var.status=blocked and "当前成品已拉黑" or "任务补够/取消/配方失效"
    elseif job.phase=="drain" then
        if tick>=job.ready_at then
            job.phase="run";job.started=tick;job.last_progress=tick
            job.last_deficit=demands[job.key]
            job.best_deficit=demands[job.key]
            var.output_recipe=job.data.name
        end
    else
        local deficit=demands[job.key]
        if job.best_deficit==nil then job.best_deficit=job.last_deficit or deficit end
        if deficit<job.best_deficit then
            job.best_deficit=deficit
            job.last_progress=tick
        end
        job.last_deficit=deficit
        local speed=math.max(0.01,(machine.get_crafting_speed(C.MACHINE_QUALITY) or 1)*C.SPEED_MULTIPLIER)
        local slow_wait=job.data.energy/speed*C.SLOW_RECIPE_FACTOR*60
        local stall_wait=math.max(C.STALL_SECONDS*60,slow_wait)
        local ready_to_test=tick-job.started>=(C.STARTUP_GRACE_SECONDS*60+stall_wait)
        local stalled=ready_to_test and tick-job.last_progress>=stall_wait
        local timeslice=C.MAX_RUN_SECONDS>0 and tick-job.started>=math.max(C.MIN_RUN_SECONDS,C.MAX_RUN_SECONDS)*60
        if stalled or timeslice then
            var.cooldowns[job.key]=tick+(stalled and C.COOLDOWN_SECONDS*60 or delay)
            var.current=nil
            var.status=stalled and "无进展，已进入冷却" or "时间片结束"
        end
    end
end

-- 仅在需要选新任务时查配方；有效运行期间不扫描候选或全部配方。
if not var.current then
    local order={}
    if C.SELECTION_MODE=="largest_deficit" then
        for _,key in ipairs(keys) do
            local pos=#order+1
            for i,other in ipairs(order) do
                if demands[key]>demands[other] then pos=i;break end
            end
            table.insert(order,pos,key)
        end
    else
        for _,key in ipairs(keys) do if key>var.cursor then order[#order+1]=key end end
        for _,key in ipairs(keys) do if key<=var.cursor then order[#order+1]=key end end
    end
    local new_lookups=0
    for _,key in ipairs(order) do
        local forbidden=green[key]
        forbidden=(C.BLACKLIST_NONZERO and forbidden~=0) or (not C.BLACKLIST_NONZERO and forbidden>0)
        if not forbidden and not var.cooldowns[key] then
            local entry=var.cache[key]
            if not entry or tick-entry.checked>=C.CACHE_SECONDS*60 then
                if new_lookups<C.MAX_NEW_LOOKUPS_PER_POLL then
                    new_lookups=new_lookups+1
                    local item=string.sub(key,2)
                    local override=C.RECIPE_OVERRIDES[item]
                    local names={override or item}
                    local selected=nil
                    local name_index=1
                    while name_index<=#names do
                        local name=names[name_index]
                        local r=force.recipes[name]
                        if r and r.enabled and not r.hidden and not C.RECIPE_BLOCKLIST[name] then
                            local fit=false
                            for _,cat in ipairs(r.categories) do if machine.crafting_categories[cat] then fit=true end end
                            if machine.fixed_recipe and machine.fixed_recipe.name~=name then fit=false end
                            if machine.ingredient_count and #r.ingredients>machine.ingredient_count then fit=false end
                            local yield=0
                            for _,v in ipairs(r.products) do
                                if v.type=="item" and v.name==item then
                                    if v.amount and (not v.probability or v.probability==1) then yield=yield+v.amount end
                                end
                            end
                            if yield<=0 or (#r.products>1 and not C.ALLOW_MULTI_PRODUCT) then fit=false end
                            local has_fluid=false
                            for _,v in ipairs(r.ingredients) do
                                if v.type=="fluid" then
                                    has_fluid=true
                                    if not C.FLUID_INPUTS[v.name] then fit=false end
                                end
                            end
                            for _,v in ipairs(r.products) do
                                if v.type=="fluid" then
                                    has_fluid=true
                                    if not C.FLUID_OUTPUTS[v.name] then fit=false end
                                end
                            end
                            if has_fluid and next(C.FLUID_RECIPE_ALLOWLIST) and not C.FLUID_RECIPE_ALLOWLIST[name] then fit=false end
                            for _,conditions in ipairs({machine.surface_conditions or {},r.prototype.surface_conditions or {}}) do
                                for _,v in ipairs(conditions) do
                                    local actual=surface.get_property(v.property)
                                    if (v.min and actual<v.min) or (v.max and actual>v.max) then fit=false end
                                end
                            end
                            if fit then
                                selected={name=name,energy=math.max(0.001,r.energy),ingredients={}}
                                for _,v in ipairs(r.ingredients) do
                                    selected.ingredients[#selected.ingredients+1]={type=v.type,name=v.name,amount=v.amount}
                                end
                                break
                            end
                        end
                        -- 常见的同名配方先检查成功即退出；只有失败才建立替代配方索引。
                        if name_index==1 and not override and C.ALLOW_ALTERNATE_SEARCH then
                            if not var.recipe_names then
                                var.recipe_names={}
                                for recipe_name,_ in pairs(force.recipes) do
                                    var.recipe_names[#var.recipe_names+1]=recipe_name
                                end
                                table.sort(var.recipe_names)
                            end
                            for _,recipe_name in ipairs(var.recipe_names) do
                                if recipe_name~=item then names[#names+1]=recipe_name end
                            end
                        end
                        name_index=name_index+1
                    end
                    entry={checked=tick,data=selected or false}
                    var.cache[key]=entry
                    if selected then var.issues[key]=nil
                    else var.issues[key]="无已解锁且兼容的配方/流体条件" end
                else entry=nil end
            end
            if entry and entry.data and force.recipes[entry.data.name]
               and force.recipes[entry.data.name].enabled then
                local data=entry.data
                local same=var.output_recipe==data.name
                var.current={key=key,data=data,phase=same and "run" or "drain",
                    ready_at=tick+C.DRAIN_SECONDS*60,started=tick,last_progress=tick,
                    last_deficit=demands[key],best_deficit=demands[key]}
                var.cursor=key
                break
            end
        end
    end
end

-- 按当前任务重建全部输出。停止/换配方等待时红线请求自然清空。
job=var.current
if job and job.phase=="run" then
    var.output_recipe=job.data.name
    local speed=math.max(0.01,(machine.get_crafting_speed(C.MACHINE_QUALITY) or 1)*C.SPEED_MULTIPLIER)
    local crafts=C.FIXED_CRAFTS
    if C.REQUEST_MODE=="seconds" then crafts=math.ceil(C.BUFFER_SECONDS*speed/job.data.energy) end
    local maximum=math.max(1,math.floor(C.MAX_REQUEST_CRAFTS))
    local minimum=math.max(1,math.min(maximum,math.floor(C.MIN_REQUEST_CRAFTS)))
    crafts=math.max(minimum,math.min(maximum,math.floor(crafts)))
    for _,v in ipairs(job.data.ingredients) do
        if v.type=="item" then
            local amount=math.max(v.amount,math.min(C.MAX_REQUEST_PER_ITEM,math.ceil(v.amount*crafts)))
            local signal="red/#"..v.name
            result[signal]=(result[signal] or 0)+amount
        end
    end
    result["green/@signal-A"]=1
    var.status=C.GROUP_NAME.."：生产 "..job.data.name
    var.request_crafts=crafts
elseif job then var.status=C.GROUP_NAME.."：换配方停料等待"
else var.status=C.GROUP_NAME.."：等待可用任务（检查名单/冷却/配方）" end
if var.output_recipe~="" then result["green/~"..var.output_recipe]=1 end
out=result
