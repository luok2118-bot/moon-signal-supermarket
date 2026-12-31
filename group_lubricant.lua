-- V3.1.1：黑名单组执行器。整段粘贴到每组 Moon，不加 /c。
-- 输入红：V3主Moon缺口和原料广播；输入绿：本组黑名单常量（物品非零=禁止）。
-- 输出绿：配方+A启停；输出红：各请求箱的原料请求。没有回传线路。

-- ==================== 可调整参数 ====================
local C = {
    GROUP_NAME = "润滑油组1",           -- 只用于状态说明，不参与寻址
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
    STARTUP_GRACE_SECONDS = 30,       -- 首次搬料宽限，另加无进展窗口，防止在途撤单
    SHORTAGE_GRACE_SECONDS = 15,      -- 已有进展后的断料宽限；首批仍受搬料和制作时间保护
    STALL_SECONDS = 30,               -- 无进展基础窗口，增大可容忍更慢的到货
    SLOW_RECIPE_FACTOR = 3,           -- 慢配方至少等待若干倍单次制作时间
    COOLDOWN_SECONDS = 60,            -- 首批超时或齐料停滞，实际换单后旧任务冷却时间
    MAX_RUN_SECONDS = 180,           -- 有其他可做任务才轮换；0 关闭，慢配方保护优先
    MAX_RETRY_FACTOR = 4,           -- 首批无进展且让位后，下次宽限翻倍到此上限
    SPREAD_GROUPS = true,           -- 轮询首次按 Moon 的 uid 分散起点
    SELECTION_MODE = "round_robin",   -- round_robin轮流；largest_deficit优先最大缺口

    REQUEST_BOXES = 1,              -- 接本组请求线的箱数，按箱分摊原料与剩余缺口
    -- 以下四项仅用于多箱组。按最缺的固体原料折算每箱能做多少轮，不受成品缺口大小影响。
    NORMAL_ROUNDS = 3,               -- 每箱不足此轮数时，优先让给储备更足的目标
    PLENTY_ROUNDS = 10,              -- 每箱达到此轮数时优先级最高，同档沿用轮询或最大缺口
    MAX_SUPPLY_SKIPS = 3,            -- 齐料候选被跳过这么多次后优先处理，防止小批量长期等候
    PRIME_SECONDS = 5,               -- 低储备开工前先每箱请求一套，A=0 暂停进料。设 0 关闭
    REQUEST_MODE = "seconds",        -- seconds按产能备料；crafts按固定制作次数
    BUFFER_SECONDS = 10,              -- seconds模式：每台预存约几秒的原料
    FIXED_CRAFTS = 20,                -- crafts模式：每个请求箱备多少次制作
    SPEED_MULTIPLIER = 1.0,           -- 实际速度/该品质基础速度；有插件塔/插件请自行估计
    MIN_REQUEST_CRAFTS = 5,           -- 正常缓存下限；收尾、缺料和限额可降到一轮
    MAX_REQUEST_CRAFTS = 200,         -- 最多备料轮数；不再固定上限20
    MAX_REQUEST_PER_ITEM = 2000,      -- 每种原料请求上限，但至少满足单次制作

    -- 只登记实际接好的流体。默认空表，纯固体组直接跳过流体配方。
    -- 本组所有三级组装机都接润滑油管。蓝带需要的红带和齿轮走请求箱，润滑油只走管道。
    -- 仍可做纯固体配方；若想专用，把其他目标加进本组绿线黑名单。
    FLUID_INPUTS = {["lubricant"]=true},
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
    STATE_VERSION = 311,             -- 改状态结构时增加
}
-- ==================== 以下为程序 ====================
-- 先设 delay，保证所有提前返回的分支都按同一节奏检查恢复条件。
delay=math.max(1,math.floor(C.POLL_TICKS))
local tick=game.tick
local reset=red["@signal-R"]>0 or green[C.LOCAL_RESET_SIGNAL]>0
-- Moon 保存代码后仍可能保留 var。跨版本、改组名或 R 复位都要丢弃旧任务和原料表。
if reset or var.schema~=C.STATE_VERSION or var.group_name~=C.GROUP_NAME then
    var={schema=C.STATE_VERSION,group_name=C.GROUP_NAME,cache={},cooldowns={},retry={},
         output_recipe="",cursor="",heartbeat=-1,heartbeat_tick=tick,issues={}}
end

-- 只读取机器原型、已解锁配方和表面属性。游戏对象留在本轮局部变量，避免读档失效。
local force=_api and _api.game and _api.game.forces[C.FORCE_NAME]
local p=_api and _api.prototypes
local surface=_api and _api.game and _api.game.surfaces[C.SURFACE_NAME]
local machine=p and p.entity and p.entity[C.MACHINE_NAME]
local registry=_api and _api.global and _api.global.signals
local beat=red["@signal-T"]
local count=red["@signal-N"]
-- 只要心跳值变了就算收到更新，允许计数回绕。用游戏 tick 差处理漏采和轮询间隔变化。
if beat~=var.heartbeat then
    var.heartbeat=beat
    var.heartbeat_tick=tick
end

-- 联锁先于一切任务计时。旧版正缺口没有原料信息，必须拒绝，避免误认为库存为零。
local stop_reason
if reset then stop_reason="复位停机"
elseif not force or not p or not p.item or not surface or not machine or not machine.crafting_categories then
    stop_reason="接口/阵营/表面/机器型号配置错误"
elseif red["@signal-V"]~=3 then stop_reason="没有收到V3主广播"
elseif red["@signal-E"]<=0 then stop_reason="主调度未启用"
elseif beat<=0 or tick-var.heartbeat_tick>C.MASTER_TIMEOUT_SECONDS*60 then stop_reason="主心跳失联"
elseif green[C.LOCAL_STOP_SIGNAL]>0 then stop_reason="本组S暂停"
elseif count<0 or count>C.MAX_CHECKED_TARGETS then stop_reason="目标数量异常"
elseif count==0 then
    -- 全厂无需求，丢弃旧冷却和诊断，避免下一批同名订单继承上次缺料惩罚。
    var.cooldowns={}
    var.retry={}
    var.issues={}
    var.cache={}
    stop_reason="暂无缺口"
end

-- 停机和排空时只保留旧配方；运行时仅输出本轮最终配方。
-- 配方被模组移除后，继续输出旧名称可能导致无效信号。
if var.output_recipe~="" and force and not force.recipes[var.output_recipe] then
    var.output_recipe=""
end
local result={["green/@signal-A"]=0}
var.request_crafts=0
if stop_reason then
    var.current=nil
    var.status=stop_reason
    if var.output_recipe~="" then result["green/~"..var.output_recipe]=1 end
    out=result
    return
end

-- 同一估算速度同时用于备料量和观察时间。供电和插件效果无法从现有线路精确得知。
-- 品质名拼错时原型方法可能抛错。捕获该调用，避免上轮的 A=1 和请求滞留。
local speed_ok,base_speed=pcall(machine.get_crafting_speed,C.MACHINE_QUALITY)
if not speed_ok or type(base_speed)~="number" or base_speed<=0 or C.SPEED_MULTIPLIER<=0 then
    var.current=nil
    var.status="检查机器品质和速度倍率"
    out=result
    return
end
local speed=math.max(0.01,base_speed*C.SPEED_MULTIPLIER)
local boxes=math.max(1,math.floor(C.REQUEST_BOXES))
local normal=math.max(1,math.floor(C.NORMAL_ROUNDS))
local plenty=math.max(normal,math.floor(C.PLENTY_ROUNDS))
local coverage=plenty
local job=var.current
local can_yield=false
local stalled=false
local progressed=false
local available
local waiting_first=false
if job then
    local deficit=red[job.key]
    local flag=green[job.key]
    local blocked=flag>0 or (C.BLACKLIST_NONZERO and flag<0)
    local recipe=force.recipes[job.data.name]
    -- 信号可能从正缺口直接变为负库存。完成、撤单、拉黑或科技失效都立即停止。
    if deficit<=0 or blocked or not recipe or not recipe.enabled then
        if deficit<=0 then var.retry[job.key]=nil end
        job=nil
    else
        -- 同线每箱收到相同请求。需求按箱向上取整，库存按整组向下取整，分别计算。
        -- 正信号表示原料自己正在补库；零或余量不足也可能是机器人刚取走了在途货。
        available=math.ceil(deficit/job.data.yield/boxes)
        local protected=false
        local missing
        for ingredient,amount in pairs(job.data.solids) do
            local signal=red[ingredient]
            if signal>0 then
                protected=true
                missing=ingredient
                available=0
                break
            end
            local per_box=math.floor(-signal/(amount*boxes))
            coverage=math.min(coverage,per_box)
            if per_box==0 then missing=ingredient end
            available=math.min(available,per_box)
        end
        -- 机器人取走最后一批原料时，该原料也可能立刻触发自己的补库目标。
        -- 尚未发单时让上游先做；已经发出的首批只保留一套，给在途料一次完成机会。
        -- 一旦成品缺口创新低，原料仍在补库就停止下游继续领料。
        if protected and (not job.requested or job.has_progress or deficit<job.best_deficit) then
            job=nil
        elseif job.phase=="drain" or job.phase=="prime" then
            -- 排空时尚未发请求，要重验库存。预备时机器人可能已取货，保持这一套请求。
            if job.phase=="drain" and available==0 then
                job=nil
            elseif tick>=job.ready_at then
                -- 预备结束再计生产时间，避免把主动停臂的几秒当作生产停滞。
                job.phase="run"
                if missing then
                    waiting_first=true
                    job.missing=missing
                    job.short_since=tick
                    var.issues[job.key]="缺料 "..missing
                end
                job.started=tick
                job.last_progress=tick
                job.best_deficit=deficit
            end
        else
            -- 断料单独计时。即使其他组交货、短缺的原料换了种类，也不能给本组续期。
            -- 只有整组重新齐料才清零，避免一次短途取货就触发换配方。
            job.missing=missing
            if missing then
                job.short_since=job.short_since or tick
                var.issues[job.key]="缺料 "..missing
            else
                job.short_since=nil
                var.issues[job.key]=nil
            end
            -- 公共库存抖动不续期；只有缺口创新低才重置计时。
            if deficit<job.best_deficit then
                -- 断续供货时，用实际两次进展间隔留出半个周期余量；上限防止一次长停永久拖慢轮换。
                job.delivery_wait=math.min(C.STALL_SECONDS*math.max(1,C.MAX_RETRY_FACTOR),
                    (tick-job.last_progress)/60*1.5)
                progressed=true
                job.best_deficit=deficit
                job.last_progress=tick
                job.has_progress=true
                var.retry[job.key]=nil
            end
            -- 首件先等搬料再等制作。慢配方至少给一整轮，时间片也不得提前中断这段保护。
            local cycle=job.data.energy/speed
            local observation=math.max(C.STALL_SECONDS,job.delivery_wait or 0,
                cycle*C.SLOW_RECIPE_FACTOR,cycle)
            local startup=C.STARTUP_GRACE_SECONDS*(var.retry[job.key] or 1)
            local elapsed=tick-job.started
            stalled=elapsed>=(startup+observation)*60 and tick-job.last_progress>=observation*60
            local timeslice=C.MAX_RUN_SECONDS>0 and elapsed>=math.max(C.MIN_RUN_SECONDS,
                C.MAX_RUN_SECONDS,startup+observation)*60

            -- 取货后公共库存可能先归零，成品稍后才到。首批缺料不能绕过搬料和制作窗口。
            -- 有过进展后恢复较短的断料宽限；没有可替代目标时仍保留当前单。
            waiting_first=not job.has_progress and not stalled
            if missing then
                local grace=math.max(C.SHORTAGE_GRACE_SECONDS,cycle)
                can_yield=not waiting_first and tick-job.short_since>=grace*60
            else
                can_yield=stalled or timeslice
            end
        end
    end
end

-- 稳定运行只查本配方。需要选单时再遍历广播，跳过全部负数库存。
if not job or (can_yield and count>1) then
    local demands={}
    local keys={}
    -- 前面的 T/N 已刷新 Moon 0.1.12 输入。只查看代理的缓存字段，保留类型前缀。
    -- 直接遍历代理会先缩写所有信号，连本应跳过的同名配方也可能触发 control.lua:98。
    local cache,stamp
    if registry then
        for field,value in next,red do
            if field=="_cache" then cache=value end
            if field=="_cache_tick" then stamp=value end
        end
    end
    local iter,state,first=next,cache,nil
    if stamp~=tick or type(cache)~="table" then
        -- 其他构建走标准输入迭代，解析失败时撤销上轮请求，下一次轮询自动重试。
        local ok
        ok,iter,state,first=pcall(pairs,red)
        if not ok then
            var.current=nil
            var.status="广播红线信号解析失败"
            out=result
            return
        end
    end
    for signal,value in iter,state,first do
        if value>0 then
            local key=signal
            if string.sub(key,1,7)=="normal/" then key=string.sub(key,8) end
            if string.sub(key,1,1)~="#" then key="#"..key end
            if (not registry or registry[key]) and p.item[string.sub(key,2)] and not demands[key] then
                demands[key]=value
                keys[#keys+1]=key
            end
        end
    end
    -- 只在选单时核对广播完整性。缺口数不符时清输出，等下一份完整广播再试。
    if #keys~=count then
        var.current=nil
        var.status="缺口广播数量不符"
        out=result
        return
    end
    -- 清理已撤销目标，长期增删目标也不会无限积累缓存；冷却以绝对 tick 计时。
    for key,until_tick in pairs(var.cooldowns) do
        if tick>=until_tick or not demands[key] then var.cooldowns[key]=nil end
    end
    for key in pairs(var.cache) do
        if not demands[key] then
            var.cache[key]=nil
            var.retry[key]=nil
            var.issues[key]=nil
        end
    end
    -- 排序后从上次目标的下一项开始，避免固定排第一的物品垄断。首次用 uid 错开各组。
    -- 即使目标列表增删，也按物品名继续轮询，不依赖不稳定的数组下标。
    table.sort(keys)
    local start=1
    if var.cursor=="" and C.SPREAD_GROUPS then
        start=1+(tonumber(uid) or 0)%#keys
    else
        for i,key in ipairs(keys) do
            if key>var.cursor then
                start=i
                break
            end
        end
    end
    local lookup_budget=math.max(1,math.floor(C.MAX_NEW_LOOKUPS_PER_POLL))
    -- 让负缓存覆盖至少一轮全表检查，避免前几项反复过期饿死后面的目标。
    local cache_ticks=math.max(C.CACHE_SECONDS*60,(math.ceil(#keys/lookup_budget)+1)*delay)
    local new_lookups=0
    local choice
    local chosen_crafts,chosen_coverage
    local best_rank=0
    local eligible={}
    local pending=false
    local largest=C.SELECTION_MODE=="largest_deficit"
    for offset=0,#keys-1 do
        local key=keys[1+(start-1+offset)%#keys]
        local flag=green[key]
        local forbidden=flag>0 or (C.BLACKLIST_NONZERO and flag<0)
        -- 本组名单和冷却先过滤，节省查询预算。当前任务不参与候选，避免“切给自己”。
        if not forbidden and not var.cooldowns[key] and (not job or key~=job.key) then
            local entry=var.cache[key]
            if not entry or tick-entry.checked>=cache_ticks then
                if new_lookups<lookup_budget then
                    new_lookups=new_lookups+1
                    local item=string.sub(key,2)
                    -- 显式路线优先，指定失效时等待修正；避免擅自改用原料或管路不同的配方。
                    local override=C.RECIPE_OVERRIDES[item]
                    local names={override or item}
                    local selected=nil
                    local name_index=1
                    while name_index<=#names do
                        local name=names[name_index]
                        local r=force.recipes[name]
                        if r and r.enabled and not r.hidden and not C.RECIPE_BLOCKLIST[name] then
                            -- 机器必须支持配方分类、固定配方约束和原料槽数。
                            local fit=false
                            for _,cat in ipairs(r.categories) do
                                if machine.crafting_categories[cat] then fit=true end
                            end
                            if machine.fixed_recipe and machine.fixed_recipe.name~=name then fit=false end
                            if machine.ingredient_count and #r.ingredients>machine.ingredient_count then fit=false end
                            -- 只计保证产出的目标物品。多产物默认跳过，防止无人回收的副产物堵机。
                            local yield=0
                            for _,v in ipairs(r.products) do
                                if v.type=="item" and v.name==item then
                                    if v.amount and (not v.probability or v.probability==1) then yield=yield+v.amount end
                                end
                            end
                            if yield<=0 or (#r.products>1 and not C.ALLOW_MULTI_PRODUCT) then fit=false end
                            -- 流体只校验已接管路；物流网络没有罐内读数，不能推断压力或余量。
                            local has_fluid=false
                            for _,v in ipairs(r.ingredients) do
                                if v.type=="fluid" then
                                    has_fluid=true
                                    if not C.FLUID_INPUTS[v.name] then fit=false end
                                elseif v.type=="item" and registry and not registry["#"..v.name] then
                                    -- 有物品原型也不一定有可用物品信号，避免后面按不存在的键读库存。
                                    fit=false
                                end
                            end
                            for _,v in ipairs(r.products) do
                                if v.type=="fluid" then
                                    has_fluid=true
                                    if not C.FLUID_OUTPUTS[v.name] then fit=false end
                                end
                            end
                            if has_fluid and next(C.FLUID_RECIPE_ALLOWLIST)
                               and not C.FLUID_RECIPE_ALLOWLIST[name] then
                                fit=false
                            end
                            -- 配方和机器各自的星球限制都必须满足。
                            local limits={machine.surface_conditions or {},r.prototype.surface_conditions or {}}
                            for _,conditions in ipairs(limits) do
                                for _,v in ipairs(conditions) do
                                    local actual=surface.get_property(v.property)
                                    if (v.min and actual<v.min) or (v.max and actual>v.max) then fit=false end
                                end
                            end
                            if fit then
                                -- 仅缓存序列化所需字段。相同原料合并后再核算，不能把同一库存用两次。
                                selected={name=name,energy=math.max(0.001,r.energy),yield=yield,solids={}}
                                for _,v in ipairs(r.ingredients) do
                                    if v.type=="item" then
                                        local ingredient="#"..v.name
                                        local solids=selected.solids
                                        solids[ingredient]=(solids[ingredient] or 0)+v.amount
                                    end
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
                    -- 缓存兼容性（包括查无配方），原料库存每次重读，补料恢复无需等缓存过期。
                    entry={checked=tick,data=selected or false,skips=entry and entry.skips or 0}
                    var.cache[key]=entry
                    if selected then var.issues[key]=nil
                    else var.issues[key]="无已解锁且兼容的配方/流体条件，或原料信号未登记" end
                else
                    pending=true
                    entry=nil
                end
            end
            if entry and entry.data and force.recipes[entry.data.name]
               and force.recipes[entry.data.name].enabled then
                local data=entry.data
                -- 先比较库存覆盖轮数，再用实际需求限制请求量，小尾单也能正常参选。
                local rounds=math.huge
                -- 缺任一固体就跳过整张新单，避免缺一块绿板却搬走所有铁板和齿轮。
                local missing
                for ingredient,amount in pairs(data.solids) do
                    local stock=math.max(0,-red[ingredient])
                    -- 每个箱子至少要分到一套。库存不足整组一轮时，先试下一张单。
                    local per_box=math.floor(stock/(amount*boxes))
                    rounds=math.min(rounds,per_box)
                    if per_box==0 then
                        missing=ingredient
                        break
                    end
                end
                if missing then
                    var.issues[key]="缺料 "..missing
                else
                    var.issues[key]=nil
                    -- 同一请求线只能发一种请求量。优先选择材料富余的配方，降低分散风险。
                    local rank=3
                    if boxes>1 then
                        eligible[key]=entry
                        if entry.skips>=math.max(1,C.MAX_SUPPLY_SKIPS) then
                            rank=4
                        elseif rounds<normal then
                            rank=1
                        elseif rounds<plenty then
                            rank=2
                        end
                    end
                    if rank>best_rank or (rank==best_rank and largest and demands[key]>demands[choice]) then
                        choice=key
                        best_rank=rank
                        chosen_coverage=rounds
                        chosen_crafts=math.min(rounds,math.ceil(demands[key]/data.yield/boxes))
                    end
                    if not largest and (boxes==1 or rank==4) then break end
                end
            end
        end
    end
    -- 只有通过名单、配方、冷却和整组原料检查的候选才能接替。没找到就继续等，
    -- 后续轮询仍会检查新增需求、补料和名单变化，无需重新计时。
    -- 新查配方预算有限。较弱的候选先等下一轮查完，避免只看前几种就抢走稀缺原料。
    if choice and (not pending or best_rank>=3) then
        -- 只在实际派单时累计让位次数，等待和轮询本身不会抬高优先级。
        for key,entry in pairs(eligible) do
            if key==choice then
                entry.skips=0
            else
                entry.skips=math.min(entry.skips+1,math.max(1,C.MAX_SUPPLY_SKIPS))
            end
        end
        -- 记录最近一次让位的原因和实际启用时长，方便现场区分物流超时与正常轮换。
        if job then
            local reason="时间片"
            if not job.has_progress then reason="首批超时"
            elseif job.missing then reason="生产中缺料"
            elseif stalled then reason="产出停滞" end
            var.last_switch={from=job.key,to=choice,reason=reason,seconds=math.floor((tick-job.started)/60)}
        end
        -- 首批超时无论公共库存是否充足都要冷却并延长下次宽限，避免两张单反复互换。
        -- 已有进展的普通断料仍可在原料补齐后重新参选。
        if job and stalled and (not job.missing or not job.has_progress) then
            var.cooldowns[job.key]=tick+math.max(delay,C.COOLDOWN_SECONDS*60)
            var.issues[job.key]="无进展，已让位冷却"
            if not job.has_progress then
                local factor=(var.retry[job.key] or 1)*2
                var.retry[job.key]=math.min(math.max(1,C.MAX_RETRY_FACTOR),factor)
            end
        end
        stalled=false
        waiting_first=false
        local data=var.cache[choice].data
        -- 同配方恢复无需排空；不同配方先停料并保持旧配方，让出料臂有时间清理。
        local same=var.output_recipe==data.name
        job={key=choice,data=data,phase=same and "run" or "drain",
             ready_at=tick+C.DRAIN_SECONDS*60,started=tick,last_progress=tick,
             best_deficit=demands[choice]}
        var.cursor=choice
        coverage=chosen_coverage
        available=chosen_crafts
    end
end

-- 只在首次发单且整组原料偏少时预备一次。请求箱仍按红线收货，绿线 A 暂停机器和
-- 进料臂，减少最早到货的箱子被立刻取空又补货的机会。时间到即启动，不假定已全部送达。
if job and job.phase=="run" and not job.requested and boxes>1 and coverage<normal and C.PRIME_SECONDS>0 then
    job.phase="prime"
    job.ready_at=tick+math.ceil(C.PRIME_SECONDS*60)
end
var.current=job
if job and (job.phase=="run" or job.phase=="prime") then
    var.output_recipe=job.data.name
    -- 先算每箱正常产能缓存。固定轮数也受缺口、实际原料和物品上限约束。
    local crafts=C.FIXED_CRAFTS
    if C.REQUEST_MODE=="seconds" then
        crafts=math.ceil(C.BUFFER_SECONDS*speed/job.data.energy)
    end
    local maximum=math.max(1,math.floor(C.MAX_REQUEST_CRAFTS))
    local minimum=math.max(1,math.min(maximum,math.floor(C.MIN_REQUEST_CRAFTS)))
    crafts=math.max(minimum,math.min(maximum,math.floor(crafts)))
    -- 一种原料触顶时同步缩小整套请求，避免其他原料挤占运力。
    for _,amount in pairs(job.data.solids) do
        crafts=math.min(crafts,math.max(1,math.floor(C.MAX_REQUEST_PER_ITEM/amount)))
    end
    -- 没有替代任务时一直等。无进展窗口到期后每箱留一套，减少占料并接住迟到的配送。
    -- 宽限期间保留已有请求；有进展时重新核算，始终受剩余需求限制。
    if job.phase=="prime" or stalled or (job.missing and red[job.missing]>0) then
        available=1
    elseif job.missing then
        local remaining=math.ceil(red[job.key]/job.data.yield/boxes)
        available=math.min(remaining,progressed and 1 or job.requested or 1)
    end
    crafts=math.min(crafts,available)
    job.requested=crafts
    for ingredient,amount in pairs(job.data.solids) do
        result["red/"..ingredient]=math.ceil(amount*crafts)
    end
    var.request_crafts=crafts
    if job.phase=="run" then result["green/@signal-A"]=1 end
    if job.phase=="prime" then
        var.status=C.GROUP_NAME.."：每箱预备一套 "..job.data.name
    elseif job.missing then
        local seconds=math.floor((tick-job.short_since)/60)
        local label=waiting_first and "：等首批到货 " or "：等料 "
        var.status=C.GROUP_NAME..label..job.missing.." "..seconds.."秒"
    elseif stalled then
        var.status=C.GROUP_NAME.."：等待产出，保留一轮 "..job.data.name
    else
        var.status=C.GROUP_NAME.."：生产 "..job.data.name
    end
elseif job then
    var.status=C.GROUP_NAME.."：换配方停料等待"
else
    var.status=C.GROUP_NAME.."：等待可用任务（检查缺料/名单/冷却/配方）"
end
-- 统一在状态更新后写一次配方。提前写旧键会在切换首秒同时输出两个配方。
if var.output_recipe~="" then result["green/~"..var.output_recipe]=1 end
out=result
