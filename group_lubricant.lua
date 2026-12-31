-- V3.2.0：黑名单组执行器。整段粘贴到每组 Moon，不加 /c。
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
    MIN_RUN_SECONDS = 10,             -- 首批观察和时间片的下限；补够、拉黑或停机立即停止
    STARTUP_GRACE_SECONDS = 30,       -- 首次搬料宽限，另加无进展窗口，防止在途撤单
    SHORTAGE_GRACE_SECONDS = 15,      -- 已有进展后的断料宽限；首批仍受搬料和制作时间保护
    STALL_SECONDS = 30,               -- 无进展基础窗口，增大可容忍更慢的到货
    SLOW_RECIPE_FACTOR = 3,           -- 慢配方至少等待若干倍单次制作时间
    COOLDOWN_SECONDS = 60,            -- 首批超时或齐料停滞，实际换单后旧任务冷却时间
    MAX_RUN_SECONDS = 180,           -- 有其他可做任务才轮换；0 关闭，慢配方保护优先
    MAX_RETRY_FACTOR = 4,           -- 首批无进展且让位后，下次宽限翻倍到此上限
    PICKUP_SECONDS = 120,           -- 读不到配送时，库存降幅与首批请求相符才延长等待
    DELIVERY_SECONDS = 300,         -- 已派送、等待运力或连续空换时的较长保护窗口，单位游戏秒
    ACTIVE_SAMPLE_SECONDS = 5,     -- 正常连续出货时降低设备读取频率，停机和需求仍每轮检查
    WIRE_LIMIT = 128,               -- 每种颜色检查的连接点上限，超限后忽略该线的设备反馈
    SPREAD_GROUPS = true,           -- 轮询首次按 Moon 的 uid 分散起点
    SELECTION_MODE = "round_robin",   -- round_robin轮流；largest_deficit优先最大缺口

    REQUEST_BOXES = 1,              -- 无法读取输出线上的请求箱数时，沿用此值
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
    STATE_VERSION = 320,             -- 改状态结构时增加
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
    var.next_read=nil
    var.samples=nil
    var.feedback=nil
    var.empty_starts=0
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
-- 旧配方仍在排空时，新单可能刚被别组补足、拉黑或抢走原料。恢复仍合法的旧单，
-- 避免已经撤销新单却还让旧单冷却。只保存上一单，开始发新请求后立即丢弃。
if job and job.phase=="drain" and job.resume then
    local old=job.resume
    local flag=green[job.key]
    local r=force.recipes[job.data.name]
    local valid=red[job.key]>0 and not (flag>0 or (C.BLACKLIST_NONZERO and flag<0)) and r and r.enabled
    local boxes=var.feedback and var.feedback.boxes or 0
    if boxes==0 then boxes=math.max(1,math.floor(C.REQUEST_BOXES)) end
    for ingredient,amount in pairs(job.data.solids) do
        if -red[ingredient]<amount*boxes then valid=false end
    end
    if not valid and var.output_recipe==old.data.name then
        var.cooldowns[old.key]=nil
        var.retry[old.key]=job.old_retry
        var.empty_starts=job.old_empty
        var.last_switch=job.old_switch
        var.cursor=old.key
        old.last_block=tick
        old.assigned_at=nil
        old.last_delivery=nil
        job=old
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
local status=defs and defs.entity_status
for _,e in ipairs(units) do
    local ok,r,q=pcall(e.get_recipe)
    if ok then
        local id=e.unit_number
        local name=r and r.name or ""
        local old=var.samples and var.samples[id]
        local done,progress=e.products_finished or 0,e.crafting_progress or 0
        samples[id]={name=name,done=done,progress=progress}
        if job and job.phase=="run" and name==job.data.name and (not q or q.name=="normal") then
            fb.matched=fb.matched+1
            if old and old.name==name then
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
-- 只核对当前订单的普通品质固体。甲箱的铁板和乙箱的齿轮不能拼成同一台机器的一套。
-- 已指派给本箱的在途物品仅用于保护等待，不把它当作已经交货，也不再广播为可用库存。
if job and #inputs>0 and next(job.data.solids) and not fb.finished and defs and defs.inventory and defs.inventory.chest then
    -- 若另一种关键料根本没货，单独一趟无关紧要的配送不能锁住整组五分钟。
    -- 箱内加在途必须覆盖所有断供项，其他项至少还可从公共库存领取。
    local short={}
    for key,amount in pairs(job.data.solids) do
        if -red[key]<amount*#inputs then short[key]=true end
    end
    local point_id=defs.logistic_member_index and defs.logistic_member_index.logistic_container
    for _,box in ipairs(inputs) do
        local ok,inv=pcall(box.get_inventory,defs.inventory.chest)
        if ok and inv and inv.valid then
            local shipping={}
            if point_id then
                local readable,point=pcall(box.get_logistic_point,point_id)
                if readable and point and point.valid then
                    fb.routes=fb.routes+1
                    local network=point.logistic_network
                    if not network or not network.valid or network.all_logistic_robots==0 then
                        fb.offline=fb.offline+1
                    elseif network.available_logistic_robots==0 then
                        fb.busy=fb.busy+1
                    end
                    for _,v in ipairs(point.targeted_items_deliver or {}) do
                        if v.quality=="normal" and job.data.solids["#"..v.name] then
                            shipping[v.name]=(shipping[v.name] or 0)+v.count
                        end
                    end
                end
            end
            local ready,covered,possible,fill,inbound=true,true,true,0,0
            for ingredient,amount in pairs(job.data.solids) do
                local name=string.sub(ingredient,2)
                local read,held=pcall(inv.get_item_count,{name=name,quality="normal"})
                if not read then ok=false break end
                local flying=shipping[name] or 0
                if held<amount then
                    ready=false
                    inbound=inbound+math.min(amount-held,flying)
                end
                if held+flying<amount then
                    covered=false
                    if short[ingredient] then possible=false end
                end
                fill=fill+math.min(held,amount)
            end
            if ok then
                fb.readers=fb.readers+1
                if ready then fb.ready=fb.ready+1 end
                if covered and not ready then fb.covered=fb.covered+1 end
                fb.inbound=fb.inbound+inbound
                if possible and inbound>0 then fb.useful=true end
                fb.fill=fb.fill+fill
            end
        end
    end
end
-- 优先采用完整读出的箱数。设备不可识别时，沿用原脚本顶部的箱数和信号判断。
local boxes=fb.boxes>0 and fb.boxes or math.max(1,math.floor(C.REQUEST_BOXES))
local blind=fb.routes==0 or fb.routes<fb.boxes or fb.readers<fb.boxes
local normal=math.max(1,math.floor(C.NORMAL_ROUNDS))
local plenty=math.max(normal,math.floor(C.PLENTY_ROUNDS))
local coverage=plenty
local dry_inputs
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
            -- 箱子不可读时，比较第一次发单前的余量与本次降幅。够解释为本组取货
            -- 才延长一次，整网库存突然大幅丢失不能当作送货。上限固定，不靠抖动续期。
            local pickup=job.pickup
            if pickup and blind and not job.produced and not job.picked
               and tick-pickup.tick<=C.STARTUP_GRACE_SECONDS*60 and signal<=0 and -signal<amount*boxes then
                local delta=pickup.stock[ingredient]+signal
                if delta>0 and delta<=pickup.crafts*amount*pickup.boxes then job.picked=true end
            end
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
        -- 下单前仍要尊重上游补库。下单后先保住整套首件，不能因别人交货、
        -- 在途料从公共库存消失或原料临时变成正缺口就撤单。上游也须实际可做才接替。
        if job.phase=="drain" or job.phase=="prime" then
            if job.phase=="drain" and available==0 then
                job=nil
            elseif tick>=job.ready_at then
                -- 低储备多箱还没拼出一套、且确有配送时，短暂延长停臂。分散到货不能无限停臂。
                local assembling=job.phase=="prime" and fb.ready==0 and fb.useful
                    and tick<job.ready_at+C.STARTUP_GRACE_SECONDS*60
                if not assembling then
                    job.phase="run"
                    job.resume=nil
                    job.old_switch=nil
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
            end
        else
            job.missing=missing
            if missing then
                job.short_since=job.short_since or tick
                var.issues[job.key]="缺料 "..missing
            else
                job.short_since=nil
                var.issues[job.key]=nil
            end
            -- 一旦见过本组机器，本单就不再以公共缺口推断首件，防止一次漏读误放行。
            -- 没有机器反馈时只把缺口新低当作估计，也不允许它跳过最初的搬料窗口。
            if fb.machines>0 then job.observed=true end
            progressed=fb.finished or (not job.observed and deficit<job.best_deficit)
            job.best_deficit=math.min(deficit,job.best_deficit)
            if progressed then
                job.delivery_wait=math.min(C.STALL_SECONDS*math.max(1,C.MAX_RETRY_FACTOR),
                    (tick-job.last_progress)/60*1.5)
                job.last_progress=tick
                job.has_progress=true
                var.retry[job.key]=nil
                if fb.finished then
                    job.produced=true
                    job.max_fill=0
                    job.had_ready=nil
                    job.pickup=nil
                    job.last_finish=tick
                    job.assigned_at=nil
                    job.last_delivery=nil
                    job.last_block=nil
                    var.empty_starts=0
                end
            end
            -- 只为真实新增的到箱原料留出交接时间。取空再放回相同数量不续期。
            if fb.fill>(job.max_fill or 0) or (fb.ready>0 and not job.had_ready) then
                if fb.ready>0 then job.had_ready=true end
                job.max_fill=math.max(fb.fill,job.max_fill or 0)
                job.last_fill=tick
            end
            if fb.moving then job.last_motion=tick end
            local cycle=job.data.energy/speed
            local grace=math.max(C.SHORTAGE_GRACE_SECONDS,cycle)
            local base_wait=math.max(C.STALL_SECONDS,cycle*C.SLOW_RECIPE_FACTOR,cycle)
            local observation=math.max(base_wait,job.delivery_wait or 0)
            local startup=C.STARTUP_GRACE_SECONDS*(var.retry[job.key] or 1)
            local elapsed=tick-job.started
            local first_window=math.max(C.MIN_RUN_SECONDS,startup+base_wait)
            -- 连续两次没有等到本组首件，整组放慢重选。即使广播有几百个不同目标，
            -- 第三张新单也能获得完整长窗口，不能靠不断换新品绕过单品重试保护。
            if (var.empty_starts or 0)>=2 and not job.produced then
                first_window=math.max(first_window,C.DELIVERY_SECONDS)
            end
            local initial=not job.produced and elapsed<first_window*60
            local since=tick-math.max(job.last_progress,job.last_motion or 0)
            stalled=not initial and elapsed>=(startup+observation)*60 and since>=observation*60
            local timeslice=C.MAX_RUN_SECONDS>0 and elapsed>=math.max(C.MIN_RUN_SECONDS,
                C.MAX_RUN_SECONDS,startup+observation)*60
            local dry=fb.machines>0 and fb.dry==fb.machines
            local jam=fb.machines>0 and fb.blocked==fb.machines
            -- 全组断电、出料堵死、物流网没有机器人时，换另一张订单也无法解决。
            -- 恢复后重新给搬运时间，不能把断电期间当成一次失败配送。
            local offline=fb.boxes>0 and fb.offline==fb.boxes and fb.ready==0 and not dry
            if jam or offline then
                job.last_block=tick
                fb.hold=jam and "机器停电、停用或出料堵塞" or "物流网暂不可用"
            elseif job.last_block and not fb.finished and tick-job.last_block<C.STARTUP_GRACE_SECONDS*60 then
                fb.hold="恢复后等料"
            end
            -- 在途保护从开机、上次真实完工或恢复起算。指派反复变化、原料名称变化、
            -- 外组交货都不能刷新上限。到货临界点另留一轮交接时间，避免刚落箱就退料。
            local age=tick-math.max(job.started,job.last_finish or 0,job.last_block or 0)
            -- 第一次真正派送可能晚于下单数分钟。派单起点只记一次，短暂漏读容忍几秒，
            -- 反复派单/取消不能无限重开计时，只有真实完工才开始下一批。
            if fb.useful then
                job.assigned_at=job.assigned_at or tick
                job.last_delivery=tick
            end
            local dispatch=age<C.DELIVERY_SECONDS*60
            local carrying=job.last_delivery and tick-job.last_delivery<grace*60
                and tick-job.assigned_at<C.DELIVERY_SECONDS*60
            local queueing=fb.boxes>0 and fb.readers==fb.boxes and fb.ready==0
                and (fb.busy+fb.offline==fb.boxes or (fb.fill==0 and not missing and not job.produced
                    and not job.last_fill and not job.last_motion))
            if not fb.hold and not dry then
                -- 低电、低速机器可能隔几次采样才推进一次，不能恰好在时间片边界切断。
                if not fb.finished and job.last_motion and tick-job.last_motion<grace*60 then
                    fb.hold=fb.moving and "本组正在制作" or "等待本轮制作"
                elseif not fb.finished and job.last_fill and tick-job.last_fill<grace*60 then
                    fb.hold="到货交接"
                elseif not fb.finished and carrying then
                    fb.hold=fb.covered>0 and "一套原料配送中" or "部分原料配送中"
                elseif job.picked and blind and not job.produced and age<C.PICKUP_SECONDS*60 then
                    fb.hold="等疑似在途的首批原料"
                elseif not fb.finished and dispatch and queueing then
                    fb.hold="等待机器人接单"
                end
            end
            -- 时间片让位须避开未完成的制作。生产后再断料，至少从最后一次本组进展
            -- 算起给足一轮。无反馈时仍以独立断料时钟收敛，公共缺口不能无限续期。
            waiting_first=not job.has_progress and not stalled
            if (protected and job.produced) or (timeslice and fb.finished) then
                can_yield=true
            elseif missing then
                local start=math.max(job.short_since,job.last_finish or 0,job.last_motion or 0)
                can_yield=not initial and tick-start>=grace*60
            else
                can_yield=not initial and (stalled or timeslice)
            end
            if fb.hold then
                can_yield=false
                stalled=false
            end
            if dry then
                var.issues[job.key]="本组机器缺流体"
                dry_inputs=job.data.fluids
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
                                selected={name=name,energy=math.max(0.001,r.energy),yield=yield,solids={},fluids={}}
                                for _,v in ipairs(r.ingredients) do
                                    if v.type=="item" then
                                        local ingredient="#"..v.name
                                        local solids=selected.solids
                                        solids[ingredient]=(solids[ingredient] or 0)+v.amount
                                    elseif v.type=="fluid" then
                                        selected.fluids[v.name]=true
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
                    local per_box=math.floor(stock/(amount*boxes))
                    rounds=math.min(rounds,per_box)
                    if per_box==0 then
                        missing=ingredient
                        break
                    end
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
        local old_retry,old_empty,old_switch=job and var.retry[job.key],var.empty_starts,var.last_switch
        -- 记录最近一次让位的原因和实际启用时长，方便现场区分物流超时与正常轮换。
        if job then
            local reason="时间片"
            if dry_inputs then reason="机器缺流体"
            elseif not job.has_progress then reason="首批超时"
            elseif job.missing then reason="生产中缺料"
            elseif stalled then reason="产出停滞" end
            if not job.has_progress then
                var.empty_starts=math.min(2,(var.empty_starts or 0)+1)
            else
                var.empty_starts=0
            end
            var.last_switch={from=job.key,to=choice,reason=reason,seconds=math.floor((tick-job.started)/60)}
        end
        -- 首批超时无论公共库存是否充足都要冷却并延长下次宽限，避免两张单反复互换。
        -- 已有进展的普通断料仍可在原料补齐后重新参选。
        if job and ((stalled and not job.missing) or not job.has_progress) then
            var.cooldowns[job.key]=tick+math.max(delay,C.COOLDOWN_SECONDS*60)
            var.issues[job.key]="无进展，已让位冷却"
            if not job.has_progress then
                local factor=(var.retry[job.key] or 1)*2
                var.retry[job.key]=math.min(math.max(1,C.MAX_RETRY_FACTOR),factor)
            end
        end
        stalled=false
        waiting_first=false
        progressed=false
        fb.hold=nil
        var.next_read=nil
        local data=var.cache[choice].data
        -- 同配方恢复无需排空；不同配方先停料并保持旧配方，让出料臂有时间清理。
        local same=var.output_recipe==data.name
        local previous=job
        job={key=choice,data=data,phase=same and "run" or "drain",
             ready_at=tick+C.DRAIN_SECONDS*60,started=tick,last_progress=tick,
             best_deficit=demands[choice],observed=fb.machines>0}
        if previous and not same then
            job.resume=previous
            job.old_retry=old_retry
            job.old_empty=old_empty
            job.old_switch=old_switch
        end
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
    -- 正常有运力时沿用完整产能缓存。仅当发单前已确认运力紧张时先领一套，
    -- 不能因第一批机器人刚出发、空闲数变成零就反向缩单。开工或运力恢复立即解除。
    if not job.requested and fb.boxes>0 and fb.busy+fb.offline==fb.boxes then job.thin=true end
    if job.produced or job.last_motion or (fb.readers>0 and fb.busy+fb.offline<fb.readers) then
        job.thin=nil
    end
    if job.phase=="prime" or stalled or (job.missing and red[job.missing]>0)
       or job.thin or (fb.boxes>0 and fb.offline==fb.boxes)
       or (fb.machines>0 and fb.blocked==fb.machines) then
        available=1
    elseif job.missing then
        local remaining=math.ceil(red[job.key]/job.data.yield/boxes)
        available=math.min(remaining,progressed and 1 or job.requested or 1)
    end
    crafts=math.min(crafts,available)
    -- 预备一套后首次放大也属于新派单。只记录这次放大，后续库存抖动不重启计时。
    if blind and (not job.requested or
       (job.phase=="run" and job.started==tick and job.requested<crafts and not job.picked)) then
        local stock={}
        for ingredient,_ in pairs(job.data.solids) do stock[ingredient]=math.max(0,-red[ingredient]) end
        job.pickup={tick=tick,crafts=crafts,boxes=boxes,stock=stock}
    end
    job.requested=crafts
    for ingredient,amount in pairs(job.data.solids) do
        result["red/"..ingredient]=math.ceil(amount*crafts)
    end
    var.request_crafts=crafts
    if job.phase=="run" then result["green/@signal-A"]=1 end
    if job.phase=="prime" then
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
    elseif not job.has_progress then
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
