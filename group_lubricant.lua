-- V3.3.0：黑名单组执行器。整段粘贴到每组 Moon，不加 /c。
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
    MIN_RUN_SECONDS = 10,             -- 正常完工轮换的最短运行时间
    STARTUP_GRACE_SECONDS = 30,       -- 设备和运力恢复后的观察期，不会解锁首件
    SHORTAGE_GRACE_SECONDS = 15,      -- 备料断供或已出货后缺料的确认时间
    STALL_SECONDS = 30,               -- 长期停滞后缩小缓存，不作为换单理由
    SLOW_RECIPE_FACTOR = 3,           -- 慢配方保留足够的正常制作时间
    COOLDOWN_SECONDS = 60,            -- 确认备料断供或缺液并让位后，短暂避开该目标
    MAX_RUN_SECONDS = 180,            -- 达到时间片后只在实际完工、运力可用时轮换，0 关闭
    PEER_LIMIT = 128,                 -- 核对同物流网首批请求时最多查看的 Moon 记录数
    ACTIVE_SAMPLE_SECONDS = 5,     -- 正常连续出货时降低设备读取频率，停机和需求仍每轮检查
    WIRE_LIMIT = 128,               -- 每种颜色检查的连接点上限，超限后忽略该线的设备反馈
    SPREAD_GROUPS = true,           -- 轮询首次按 Moon 的 uid 分散起点
    SELECTION_MODE = "round_robin",   -- round_robin轮流；largest_deficit优先最大缺口

    REQUEST_BOXES = 1,              -- 无法读取输出线上的请求箱数时，沿用此值
    -- 以下四项仅用于多箱组。按最缺的固体原料折算每箱能做多少轮，不受成品缺口大小影响。
    NORMAL_ROUNDS = 3,               -- 每箱不足此轮数时，优先让给储备更足的目标
    PLENTY_ROUNDS = 10,              -- 每箱达到此轮数时优先级最高，同档沿用轮询或最大缺口
    MAX_SUPPLY_SKIPS = 3,            -- 齐料候选被跳过这么多次后优先处理，防止小批量长期等候
    PRIME_SECONDS = 5,               -- 仅无箱反馈且多箱低储备时定时预备。可读箱时以齐套为准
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
    STATE_VERSION = 330,             -- 改状态结构时增加
}
-- ==================== 以下为程序 ====================
-- 先设 delay，保证所有提前返回的分支都按同一节奏检查恢复条件。
delay=math.max(1,math.floor(C.POLL_TICKS))
local tick=game.tick
local reset=red["@signal-R"]>0 or green[C.LOCAL_RESET_SIGNAL]>0
-- Moon 保存代码后仍可能保留 var。跨版本、改组名或 R 复位都要丢弃旧任务和原料表。
if reset or var.schema~=C.STATE_VERSION or var.group_name~=C.GROUP_NAME then
    var={schema=C.STATE_VERSION,group_name=C.GROUP_NAME,cache={},cooldowns={},
         output_recipe="",cursor="",heartbeat=-1,heartbeat_tick=tick,issues={}}
end

-- 先验机器原型、已解锁配方和表面属性。游戏对象留在本轮局部变量，避免读档失效。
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
var.moon_supply_v33=nil
if stop_reason then
    var.current=nil
    var.next_read=nil
    var.samples=nil
    var.feedback=nil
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
-- 只沿本 Moon 已有的输出线读设备。false 禁止创建接口，不查地图、不改实体或线路。
-- 两色分别检查，逐个连接点去重。遇到另一个 Moon、跨阵营、残缺或超大网络时，
-- 整条线放弃取样，不能把只数到一半的请求箱当成整组，也不能算入别组机器。
local job=var.current
-- 载入存档时模组可能删掉了物品信号。先校验当前单和回退单，再访问输入代理，
-- 避免旧缓存用 #物品 去读取只剩 ~配方 的名字，触发 Moon 的信号缩写异常。
if job and registry then
    for i,order in ipairs({job,job.resume}) do
        local valid=registry[order.key]
        for key,_ in pairs(order.data.solids) do
            if not registry[key] then valid=false break end
        end
        if not valid then
            var.cache[order.key]=nil
            var.issues[order.key]="物品信号已失效"
            if i==1 then job=nil break end
            job.resume=nil
        end
    end
end
local defs=_api.defines
local nodes=_api.global and _api.global.combinators
local root=nodes and nodes[uid] and nodes[uid].e
local inputs,units={},{}
local fb={boxes=0,machines=0,matched=0,ready=0,inbound=0,covered=0,fill=0,
          blocked=0,dry=0,moving=false,finished=false,readers=0,routes=0,busy=0,offline=0}
-- 连续出货时只需低频看设备。缺料、到期、首批和换单仍逐秒查，任何时刻都要先验联锁。
local sample=true
if job and job.phase=="run" and job.produced and var.next_read and tick<var.next_read
   and tick-job.last_progress<C.STALL_SECONDS*60
   and (C.MAX_RUN_SECONDS<=0 or tick-job.started<(C.MAX_RUN_SECONDS-C.ACTIVE_SAMPLE_SECONDS)*60)
   and red[job.key]>0 and var.feedback then
    sample=false
    for ingredient,amount in pairs(job.data.solids) do
        if -red[ingredient]<amount*math.max(1,var.feedback.boxes) then sample=true break end
    end
end
if not sample then
    -- 不重复消费上次的完工、到货或堵塞事件。箱数沿用到下一次完整取样。
    fb.boxes=var.feedback.boxes
else
    fb.tick=tick
    var.feedback=fb
    var.next_read=nil
end
if sample and root and root.valid and root.unit_number==uid and defs and defs.wire_connector_id then
    local ids=defs.wire_connector_id
    for color=1,2 do
        local connector=ids.combinator_output_red
        if color==2 then connector=ids.combinator_output_green end
        local ok,port=pcall(root.get_wire_connector,connector,false)
        if ok and port and port.valid then
            local queue,seen,found,used={{port,root}},{[uid]={[connector]=true}},{},{}
            local index=1
            while ok and index<=#queue do
                local entry=queue[index]
                local node,owner=entry[1],entry[2]
                index=index+1
                -- 多端口中继按连接点遍历，同一设备只能计入一次。
                if not used[owner.unit_number] then
                    used[owner.unit_number]=true
                    if color==1 and owner.type=="logistic-container" and owner.prototype.logistic_mode=="requester" then
                        found[#found+1]=owner
                    elseif color==2 and owner.type=="assembling-machine" and owner.name==C.MACHINE_NAME then
                        found[#found+1]=owner
                    end
                end
                local links=node.real_connections
                if not links then ok=false break end
                for _,edge in ipairs(links) do
                    local other=edge.target
                    local e=other and other.valid and other.owner
                    local id=e and e.valid and e.unit_number
                    if not id or e.force~=root.force or e.surface~=root.surface then
                        ok=false
                        break
                    end
                    local pin=other.wire_connector_id
                    local pins=seen[id]
                    if not pins or not pins[pin] then
                        if id==uid or nodes[id] or e.name=="mlc" or #queue>=C.WIRE_LIMIT then
                            ok=false
                            break
                        end
                        pins=pins or {}
                        seen[id]=pins
                        pins[pin]=true
                        queue[#queue+1]={other,e}
                    end
                end
            end
            if ok then
                if color==1 then inputs=found else units=found end
            else
                fb.partial=true
            end
        end
    end
end
if sample then fb.boxes=#inputs end
fb.machines=#units
-- 保存的快照只有编号、配方名和数值。更换机器、配方变化或计数回绕时重新建基线。
-- 公共产量可能来自别的组。只认本组同配方的完工增量，制作进度增加只表示仍在做。
local samples={}
-- 只在现有配方已经开放相应流体输入时检查本机存量。纯固体配方可能收起流体口，
-- 此时读到零不能证明管道断供，不能把润滑油配方永久禁掉。
local fluid_levels={}
local inspect_fluid=next(C.FLUID_INPUTS) and (not job or job.phase~="run" or red[job.key]<=0 or green[job.key]~=0)
local status=defs and defs.entity_status
for _,e in ipairs(units) do
    local ok,r,q=pcall(e.get_recipe)
    if ok then
        local id=e.unit_number
        local name=r and r.name or ""
        if inspect_fluid and r then
            local seen={}
            for _,v in ipairs(r.ingredients) do
                if v.type=="fluid" and C.FLUID_INPUTS[v.name] and not seen[v.name] then
                    seen[v.name]=true
                    local read,amount=pcall(e.get_fluid_count,v.name)
                    if read and type(amount)=="number" then
                        local level=fluid_levels[v.name] or {n=0,peak=0}
                        level.n=level.n+1
                        level.peak=math.max(level.peak,amount)
                        fluid_levels[v.name]=level
                    end
                end
            end
        end
        local old=var.samples and var.samples[id]
        local done,progress=e.products_finished or 0,e.crafting_progress or 0
        samples[id]={name=name,done=done,progress=progress,tick=tick}
        if job and job.phase=="run" and name==job.data.name and (not q or q.name=="normal") then
            fb.matched=fb.matched+1
            -- 新配方可能在第一次采样前就完成。必须由同一台机器的开机基线证明，
            -- 旧配方的进度不能冒充新进度，替换机器或计数回绕时重建基线。
            if old and old.tick==job.started and (old.name=="" or old.name==name) and done>old.done then
                fb.finished=true
            elseif old and old.name==name then
                if done>old.done then
                    fb.finished=true
                elseif done==old.done then
                    -- 同一件只承认进度新高。进度条反复从零回到旧值不代表有新产出。
                    if progress>old.progress then fb.moving=true end
                    samples[id].progress=math.max(old.progress,progress)
                end
            elseif progress>0 then
                fb.moving=true
            end
            local state=e.status
            if status and state then
                if state==status.no_power or state==status.not_plugged_in_electric_network
                   or state==status.full_output or state==status.disabled_by_control_behavior then
                    fb.blocked=fb.blocked+1
                elseif state==status.fluid_ingredient_shortage then
                    fb.dry=fb.dry+1
                end
            end
        end
    end
end
if sample then var.samples=samples end
if fb.finished and fb.blocked==0 and fb.dry==0 and not fb.partial then
    var.next_read=tick+math.max(1,C.ACTIVE_SAMPLE_SECONDS)*60
end
-- 只在本轮保留物流网引用。按实际网络分别核料，甲网的库存不能配给乙网。
-- 只有允许从缓冲箱取货的那部分请求箱可以使用缓冲库存。机器人数量不参与库存计算。
local pools={}
local per_box_limit={}
local sensor=defs and defs.inventory and defs.inventory.chest
local point_id=defs and defs.logistic_member_index and defs.logistic_member_index.logistic_container
local check_items=job and next(job.data.solids) and not fb.finished
local inspected=job
local need_supply=not job or job.phase=="drain" or red[job.key]<=0 or green[job.key]~=0
local short={}
if job and sample then
    for key,amount in pairs(job.data.solids) do
        if -red[key]<amount*#inputs then short[key]=true end
    end
end
-- 对正常出货的机器，仅在准备轮换时再查运力。其他时候只更新计数。
local due=job and C.MAX_RUN_SECONDS>0 and tick-job.started>=C.MAX_RUN_SECONDS*60
need_supply=need_supply or (job and (job.lost_since or (job.produced and (due or next(short) or fb.dry>0))))
if sample and (not fb.finished or due or need_supply or next(short)) then
    for _,box in ipairs(inputs) do
        local point,pool
        if point_id then
            local ok,value=pcall(box.get_logistic_point,point_id)
            if ok and value and value.valid then
                point=value
                fb.routes=fb.routes+1
                local net=point.logistic_network
                if not net or not net.valid then
                    fb.offline=fb.offline+1
                    fb.disconnected=true
                else
                    if net.all_logistic_robots==0 then
                        fb.offline=fb.offline+1
                    elseif net.available_logistic_robots==0 then
                        fb.busy=fb.busy+1
                    end
                    if net.network_id then
                        local id=net.network_id
                        pool=pools[id]
                        if not pool then
                            pool={net=net,count=0,plain=0,claimed={},pending={},supply={}}
                            pools[id]=pool
                        end
                        pool.count=pool.count+1
                        if not box.request_from_buffers then pool.plain=pool.plain+1 end
                    end
                end
            end
        end
        if check_items and sensor then
            local ok,inv=pcall(box.get_inventory,sensor)
            if ok and inv and inv.valid then
                -- 每个请求箱单独验一整套普通品质原料。已在途只保护请求，不算到货。
                local shipping,outgoing={},{}
                if point then
                    -- 箱内已经被指派取走的旧料随时可能消失，不能算入本次开机所需的一套。
                    for _,v in ipairs(point.targeted_items_pickup or {}) do
                        if v.quality=="normal" and job.data.solids["#"..v.name] then
                            outgoing[v.name]=(outgoing[v.name] or 0)+v.count
                        end
                    end
                    for _,v in ipairs(point.targeted_items_deliver or {}) do
                        if v.quality=="normal" and job.data.solids["#"..v.name] then
                            shipping[v.name]=(shipping[v.name] or 0)+v.count
                        end
                    end
                end
                local ready,covered,possible,fill,inbound=true,true,true,0,0
                for key,amount in pairs(job.data.solids) do
                    local name=string.sub(key,2)
                    local read,held=pcall(inv.get_item_count,{name=name,quality="normal"})
                    if not read then ok=false break end
                    held=math.max(0,held-(outgoing[name] or 0))
                    local flying=shipping[name] or 0
                    if held<amount then
                        ready=false
                        inbound=inbound+math.min(amount-held,flying)
                    end
                    if held+flying<amount then
                        covered=false
                        -- 已经发出请求后，只要还有一个箱子能补齐，就不因整组余量下降而放弃。
                        -- 备料期间也可能被别组抢空。按物流网缓存这一轮的实时可用量。
                        local free=math.max(0,-red[key])
                        if job.phase=="stage" and pool and free>0 then
                            if pool.supply[key]==nil then
                                local read,n=pcall(pool.net.get_supply_counts,{name=name,quality="normal"})
                                if read and n then
                                    local base=(n.storage or 0)+(n["active-provider"] or 0)+(n["passive-provider"] or 0)
                                    pool.supply[key]={base=base,buffer=n.buffer or 0}
                                else pool.supply[key]=false end
                            end
                            local stock=pool.supply[key]
                            if stock then
                                free=math.min(free,stock.base+(box.request_from_buffers and stock.buffer or 0))
                            end
                        end
                        if held+flying+free<amount then
                            possible=false
                            fb.supply_gap=key
                        end
                    end
                    if pool and job.requested then
                        -- 只对尚未拿到、也尚未派送的量保留名额，防止同一趟货扣两遍。
                        pool.pending[key]=(pool.pending[key] or 0)+math.max(0,amount*job.requested-held-flying)
                    end
                    fill=fill+math.min(held,amount)
                end
                if ok then
                    fb.readers=fb.readers+1
                    if ready then fb.ready=fb.ready+1 end
                    if covered and not ready then fb.covered=fb.covered+1 end
                    fb.inbound=fb.inbound+inbound
                    if possible then
                        fb.can_bundle=true
                        if inbound>0 then fb.useful=true end
                    end
                    fb.fill=fb.fill+fill
                end
            end
        end
    end
end
local boxes=fb.boxes>0 and fb.boxes or math.max(1,math.floor(C.REQUEST_BOXES))
local busy=fb.boxes>0 and fb.offline+fb.busy==fb.boxes
local blind=fb.routes<boxes or fb.readers<boxes
-- 新单发出前会再次核对。物流机器人尚未接单时，公共库存可能还没扣掉另一组的请求。
-- 只读同版本子组在自己 var 里留下的短期记录，只匹配同一物流网。停机或失联后自动过期。
-- 稳定生产时跳过核对。限制遍历数量，避免大型存档里每轮扫描全部 Moon。
if need_supply and next(pools) and nodes then
    local checked=0
    for id,node in pairs(nodes) do
        checked=checked+1
        if checked>C.PEER_LIMIT then fb.peer_limit=true break end
        local peer=id~=uid and node.vars and node.vars.var
        local ticket=type(peer)=="table" and peer.schema==C.STATE_VERSION and peer.moon_supply_v33
        if type(ticket)=="table" and type(ticket.expires)=="number" and ticket.expires>=tick and type(ticket.nets)=="table" then
            for network,items in pairs(ticket.nets) do
                local pool=pools[network]
                if pool and type(items)=="table" then
                    for key,n in pairs(items) do
                        if type(n)=="number" and n>0 then pool.claimed[key]=(pool.claimed[key] or 0)+n end
                    end
                end
            end
        end
    end
end
local normal=math.max(1,math.floor(C.NORMAL_ROUNDS))
local plenty=math.max(normal,math.floor(C.PLENTY_ROUNDS))
local coverage=plenty
local can_yield,stalled,progressed=false,false,false
local dry_inputs,available
local waiting_first=false

-- 发货前复查真实可用库存。即使两组在同一帧看到相同广播，后发的组也要扣掉前组的名额。
if job and job.phase=="drain" then
    local flag=green[job.key]
    local r=force.recipes[job.data.name]
    local valid=red[job.key]>0 and not (flag>0 or (C.BLACKLIST_NONZERO and flag<0)) and r and r.enabled
    for ingredient,amount in pairs(job.data.solids) do
        -- 排空复核按网缓存，领取前检查真实供给，发出后仍须验实物。
        if per_box_limit[ingredient]==nil then
            local cap=fb.disconnected and 0 or math.huge
            for _,pool in pairs(pools) do
                local ok,n=pcall(pool.net.get_supply_counts,{name=string.sub(ingredient,2),quality="normal"})
                local claimed=pool.claimed[ingredient] or 0
                if ok and n then
                    local common=(n.storage or 0)+(n["active-provider"] or 0)+(n["passive-provider"] or 0)
                    cap=math.min(cap,math.floor((common+(n.buffer or 0)-claimed)/pool.count))
                    if pool.plain>0 then
                        cap=math.min(cap,math.floor((common-claimed)/pool.plain))
                    end
                elseif claimed>0 then
                    cap=math.min(cap,math.floor((-red[ingredient]-claimed)/boxes))
                end
            end
            per_box_limit[ingredient]=math.max(0,cap)
        end
        if -red[ingredient]<amount*boxes or per_box_limit[ingredient]<amount then
            valid=false
            var.issues[job.key]="发单复核缺料 "..ingredient
        end
    end
    for fluid,amount in pairs(job.data.fluids) do
        local level=fluid_levels[fluid]
        if level and level.n==fb.machines and level.peak<amount then
            valid=false
            var.issues[job.key]="发单复核缺流体 ="..fluid
        end
    end
    -- 排空期间新单失效可以回到仍合法的旧配方，新单没有发料、也没有改机器配方。
    if not valid then
        local old=job.resume
        if old and var.output_recipe==old.data.name then
            var.cooldowns[old.key]=nil
            var.last_switch=job.old_switch
            var.cursor=old.key
            old.last_block=tick
            job=old
        else
            job=nil
        end
    end
end

if job then
    local deficit=red[job.key]
    local flag=green[job.key]
    local blocked=flag>0 or (C.BLACKLIST_NONZERO and flag<0)
    local recipe=force.recipes[job.data.name]
    -- 补足、撤单、拉黑和失效优先于等待，不能让旧订单无限占用物流。
    if deficit<=0 or blocked or not recipe or not recipe.enabled then
        job=nil
    else
        available=math.ceil(deficit/job.data.yield/boxes)
        local protected,missing=false,nil
        for key,amount in pairs(job.data.solids) do
            local signal=red[key]
            local per_box=math.floor(math.max(0,-signal)/(amount*boxes))
            if job.phase=="drain" then
                per_box=math.min(per_box,math.floor(per_box_limit[key]/amount))
            end
            if signal>0 then protected=true end
            if per_box==0 and (not missing or signal>0) then missing=key end
            coverage=math.min(coverage,per_box)
            available=math.min(available,per_box)
        end
        job.missing=missing
        if missing then
            job.short_since=job.short_since or tick
            var.issues[job.key]="缺料 "..missing
        else
            job.short_since=nil
            var.issues[job.key]=nil
        end

        if job.phase=="drain" and tick>=job.ready_at then
            job.phase="start"
            job.resume=nil
            job.old_switch=nil
        end
        if job.phase=="stage" then
            local dry
            for fluid,amount in pairs(job.data.fluids) do
                local level=fluid_levels[fluid]
                if level and level.n==fb.machines and level.peak<amount then dry=fluid end
            end
            -- 红线已经请求原料，绿线仍锁住旧配方和进料臂。分散在多个箱子的部分原料
            -- 不可拼单，在途也不等于到货。进入实物核验后，偶尔读不到箱子也不能提前开机。
            if fb.ready>0 and not dry then
                job.phase="start"
            else
                if dry then fb.hold="等待流体 ="..dry
                elseif busy then fb.hold="等待机器人有空"
                elseif fb.inbound>0 then fb.hold="等在途原料落箱"
                elseif blind then fb.hold="等待请求箱反馈"
                elseif missing or fb.supply_gap then fb.hold="备料中断 "..(missing or fb.supply_gap)
                else fb.hold="等单箱齐套" end
                -- 只有持续断供、没有能补齐的配送且运力可用，才考虑在备料阶段放弃。
                -- 这时机器始终没有切到候选配方。运力恢复或配送闪断都重新观察。
                local shortage=not blind and not busy and (dry or ((missing or fb.supply_gap) and not fb.can_bundle))
                if shortage then job.lost_since=job.lost_since or tick else job.lost_since=nil end
                stalled=job.lost_since and tick-job.lost_since>=C.SHORTAGE_GRACE_SECONDS*60 or false
                can_yield=stalled
            end
        elseif job.phase=="prime" and (fb.ready>0 or tick>=job.ready_at) then
            -- 只有最初就无法读取箱子时才会使用定时预备。中途恢复读数就采用实物核验。
            job.phase="start"
        elseif job.phase=="run" then
            -- 公共缺口下降可能是别组交货。仅本组同一台机器、同一配方的完工计数增加
            -- 才能解除首件锁。时间片、估计产能、进度条和缺料都不能单独解除。
            -- 公共库存仅用于避免无传感器时把正常缓存缩成一套，绝不据此放开轮换。
            if fb.machines==0 and deficit<(job.best_deficit or deficit) then job.estimate=tick end
            job.best_deficit=math.min(job.best_deficit or deficit,deficit)
            progressed=fb.finished
            if progressed then
                job.produced=true
                job.last_progress=tick
                job.last_motion=nil
                job.last_block=nil
            end
            if fb.moving then job.last_motion=tick end
            local cycle=job.data.energy/speed
            local grace=math.max(C.SHORTAGE_GRACE_SECONDS,cycle)
            local elapsed=tick-job.started
            local dry=fb.machines>0 and fb.dry==fb.machines
            local jam=fb.machines>0 and fb.blocked==fb.machines
            if dry then
                dry_inputs=job.data.fluids
                job.dry_since=job.dry_since or tick
                var.issues[job.key]="本组机器缺流体"
            else job.dry_since=nil end
            if jam or busy or fb.useful then
                job.last_block=tick
                if jam then fb.hold="机器停电、停用或出料堵塞"
                elseif busy then fb.hold="等待机器人有空"
                else fb.hold="等待已分派的原料" end
            elseif not progressed and job.last_block and tick-job.last_block<C.STARTUP_GRACE_SECONDS*60 then
                fb.hold="运力或设备恢复，等待交接"
            elseif not progressed and job.last_motion and tick-job.last_motion<grace*60 then
                fb.hold=fb.moving and "本组正在制作" or "等待本轮制作"
            end
            waiting_first=not job.produced
            local timeout=math.max(C.STALL_SECONDS,cycle*C.SLOW_RECIPE_FACTOR,cycle)
            -- 停滞只用来收缩库存，绝不是换单依据。机器人排队、在途时不撤回请求。
            stalled=not fb.hold and elapsed>=(C.STARTUP_GRACE_SECONDS+timeout)*60
                and tick-math.max(job.last_progress,job.last_motion or 0,job.estimate or 0)>=timeout*60
            if job.produced and not fb.hold then
                -- 已有真实产出后，缺料需要持续且无有效派送。时间片只在本轮确认出货时交接。
                local gap=math.max(job.short_since or tick,job.last_progress,job.last_motion or 0)
                local timeslice=C.MAX_RUN_SECONDS>0 and elapsed>=math.max(C.MIN_RUN_SECONDS,
                    C.MAX_RUN_SECONDS,C.STARTUP_GRACE_SECONDS+timeout)*60
                can_yield=(timeslice and progressed) or (protected and progressed)
                    or (missing and tick-gap>=grace*60)
                    or (dry and tick-job.dry_since>=grace*60)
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
                            -- 先校验管路配置。实时流体余量只在机器已开放该输入时另行核实。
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
                                selected={name=name,energy=math.max(0.001,r.energy),yield=yield,solids={},fluids={}}
                                for _,v in ipairs(r.ingredients) do
                                    if v.type=="item" then
                                        local ingredient="#"..v.name
                                        local solids=selected.solids
                                        solids[ingredient]=(solids[ingredient] or 0)+v.amount
                                    elseif v.type=="fluid" then
                                        selected.fluids[v.name]=(selected.fluids[v.name] or 0)+v.amount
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
                    -- 配方缓存可跨存档保留，候选也必须在读取前重验信号是否仍登记。
                    if registry and not registry[ingredient] then
                        var.cache[key]=nil
                        missing=ingredient
                        break
                    end
                    local stock=math.max(0,-red[ingredient])
                    -- 每个箱子至少要分到一套。库存不足整组一轮时，先试下一张单。
                    if stock<amount*boxes then missing=ingredient break end
                    -- 候选的每种原料按网缓存，接口不可用时仍受主库存限制。
                    if per_box_limit[ingredient]==nil then
                        local cap=fb.disconnected and 0 or math.huge
                        for _,pool in pairs(pools) do
                            local ok,n=pcall(pool.net.get_supply_counts,{name=string.sub(ingredient,2),quality="normal"})
                            local claimed=pool.claimed[ingredient] or 0
                            if ok and n then
                                local common=(n.storage or 0)+(n["active-provider"] or 0)+(n["passive-provider"] or 0)
                                cap=math.min(cap,math.floor((common+(n.buffer or 0)-claimed)/pool.count))
                                if pool.plain>0 then
                                    cap=math.min(cap,math.floor((common-claimed)/pool.plain))
                                end
                            elseif claimed>0 then
                                cap=math.min(cap,math.floor((-red[ingredient]-claimed)/boxes))
                            end
                        end
                        per_box_limit[ingredient]=math.max(0,cap)
                    end
                    local per_box=math.min(math.floor(stock/(amount*boxes)),
                        math.floor(per_box_limit[ingredient]/amount))
                    rounds=math.min(rounds,per_box)
                    if per_box==0 then
                        missing=ingredient
                        break
                    end
                end
                -- 必须全部机器都能读到该输入，且没有一台够一轮，才能断定本组缺液。
                for fluid,amount in pairs(data.fluids) do
                    local level=fluid_levels[fluid]
                    if level and level.n==fb.machines and level.peak<amount then missing="="..fluid end
                end
                -- 全组缺同一种流体时，不能在两个都缺这种流体的配方之间来回切换。
                if dry_inputs then
                    for fluid in pairs(data.fluids) do
                        if dry_inputs[fluid] then missing="="..fluid end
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
        local last=var.last_switch
        local previous=job
        if job then
            local reason="时间片"
            if job.phase=="stage" then reason="备料断供，机器未换配方"
            elseif dry_inputs then reason="机器缺流体"
            elseif job.missing then reason="生产中缺料" end
            var.last_switch={from=job.key,to=choice,reason=reason,seconds=math.floor((tick-job.started)/60)}
            -- 只给确实无法备齐的候选或已生产后断油的任务冷却，机器人忙不会产生冷却。
            if job.phase=="stage" or dry_inputs then
                var.cooldowns[job.key]=tick+math.max(delay,C.COOLDOWN_SECONDS*60)
            end
        end
        stalled=false
        waiting_first=false
        progressed=false
        fb.hold=nil
        var.next_read=nil
        local data=var.cache[choice].data
        local same=var.output_recipe==data.name
        job={key=choice,data=data,phase=same and "start" or "drain",
             ready_at=tick+C.DRAIN_SECONDS*60,started=tick,last_progress=tick}
        if previous and previous.phase=="run" and not same then
            job.resume=previous
            job.old_switch=last
        end
        var.cursor=choice
        coverage=chosen_coverage
        available=chosen_crafts
    end
end

-- 先发物流请求，见到一箱齐料才发新配方。库存充足也可能排不到机器人。
-- 有现货可直接开机，省去固定预备时间。读不到设备时沿用原信号接口和首件锁。
if job and job.phase=="start" then
    local fresh=not job.requested
    if fresh then job.thin_stock=boxes>1 and coverage<normal end
    if next(job.data.solids) and fb.boxes>0 and (fb.ready==0 or job~=inspected) and sensor then
        job.phase="stage"
        fb.hold="等单箱齐套"
    elseif fresh and job.thin_stock and C.PRIME_SECONDS>0 and fb.boxes==0 then
        job.phase="prime"
        job.ready_at=tick+math.ceil(C.PRIME_SECONDS*60)
    else
        job.phase="run"
        job.best_deficit=red[job.key]
        job.started=tick
        job.last_progress=tick
        job.thin_stock=nil
        job.lost_since=nil
        waiting_first=true
    end
end
var.current=job
if job and job.phase~="drain" then
    if job.phase=="run" then var.output_recipe=job.data.name end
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
    -- 供料正常时直接请求原产能缓存。稀缺或发单前已经没运力的组先每箱请求一套。
    -- 已经发出的订单不因所有空闲机器人被派出而撤销，收尾始终按剩余需求封顶。
    if not job.requested and busy then job.thin=true end
    if job.produced or job.last_motion or (fb.routes>0 and fb.busy+fb.offline<fb.routes) then job.thin=nil end
    local remaining=math.ceil(red[job.key]/job.data.yield/boxes)
    if job.phase=="prime" or job.thin_stock or job.thin or stalled
       or (fb.machines>0 and fb.blocked==fb.machines) then
        available=1
    elseif job.missing then
        available=math.min(remaining,(progressed or red[job.missing]>0) and 1 or job.requested or 1)
    elseif job.phase=="stage" and job.requested then
        -- 主广播可能仍是旧值。第一箱没有齐套之前，不放大已核实的首批数量。
        available=math.min(remaining,job.requested)
    end
    crafts=math.min(crafts,available)
    -- 同帧竞争时仅给自己的 var 写入短期名额，不修改其他 Moon 或物流网。
    -- 备料时逐箱扣除已到和已经分派的原料。一旦开工，后续补给回到正常库存判断。
    if next(pools) and (job.phase=="stage" or not job.requested) then
        local ticket={expires=tick+2*delay,nets={}}
        for network,pool in pairs(pools) do
            local pending={}
            for key,amount in pairs(job.data.solids) do
                local issued=amount*crafts*pool.count
                if job.requested and pool.pending[key] then
                    issued=math.min(issued,math.max(0,pool.pending[key]+amount*(crafts-job.requested)*pool.count))
                end
                if issued>0 then pending[key]=issued end
            end
            if next(pending) then ticket.nets[network]=pending end
        end
        if next(ticket.nets) then var.moon_supply_v33=ticket end
    end
    job.requested=crafts
    for ingredient,amount in pairs(job.data.solids) do
        result["red/"..ingredient]=math.ceil(amount*crafts)
    end
    var.request_crafts=crafts
    if job.phase=="run" then result["green/@signal-A"]=1 end
    if job.phase=="stage" then
        var.status=C.GROUP_NAME.."：备料 "..job.data.name.."，"..(fb.hold or "等单箱齐套")
    elseif job.phase=="prime" then
        var.status=C.GROUP_NAME.."：每箱预备一套 "..job.data.name
    elseif fb.hold then
        var.status=C.GROUP_NAME.."："..fb.hold.." "..job.data.name
    elseif dry_inputs then
        var.status=C.GROUP_NAME.."：等流体 "..job.data.name
    elseif job.missing then
        local seconds=math.floor((tick-job.short_since)/60)
        local label=waiting_first and "：等首批到货 " or "：等料 "
        var.status=C.GROUP_NAME..label..job.missing.." "..seconds.."秒"
    elseif stalled then
        var.status=C.GROUP_NAME.."：等待产出，保留一轮 "..job.data.name
    elseif not job.produced then
        var.status=C.GROUP_NAME.."：等首件 "..job.data.name.." "..math.floor((tick-job.started)/60).."秒"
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
