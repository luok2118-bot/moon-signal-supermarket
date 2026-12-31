-- Offline tests. Do not paste into Moon.
local master_source=assert(io.open('master.lua')):read('*a')
local group_source=assert(io.open('group.lua')):read('*a')
local n=0
local function check(c,m) assert(c,m);n=n+1 end
local function signals(t)
    return setmetatable(t or {},{
        __index=function(self,k) return rawget(self,'normal/'..k) or 0 end,
        __pairs=function(self)
            for k,_ in next,self do if k:find('~',1,true) then error('Moon recipe-input iteration bug') end end
            return next,self,nil
        end})
end
local function material(name,amount,kind) return {name=name,amount=amount,type=kind or 'item'} end
local function recipe(name,ingredients,products,categories,energy)
    return {name=name,enabled=true,hidden=false,energy=energy or .5,ingredients=ingredients,
        products=products,categories=categories or {'crafting'},prototype={surface_conditions={}}}
end
local function fixture(source)
    local recipes={
        ['copper-cable']=recipe('copper-cable',{material('copper-plate',1)},{material('copper-cable',2)}),
        ['iron-stick']=recipe('iron-stick',{material('iron-plate',1)},{material('iron-stick',2)}),
        ['rail']=recipe('rail',{material('iron-stick',1),material('steel-plate',1),material('stone',1)},{material('rail',2)}),
        ['inserter']=recipe('inserter',{material('electronic-circuit',1),material('iron-gear-wheel',1),material('iron-plate',1)},
            {material('inserter',1)}),
        ['express-transport-belt']=recipe('express-transport-belt',
            {material('iron-gear-wheel',10),material('fast-transport-belt',1),material('lubricant',20,'fluid')},
            {material('express-transport-belt',1)},{'crafting-with-fluid'}),
        ['alias-recipe']=recipe('alias-recipe',{material('iron-plate',2)},{material('alias-item',1)}),
        ['slow-item']=recipe('slow-item',{material('iron-plate',1)},{material('slow-item',1)},nil,120),
        ['locked-item']=recipe('locked-item',{material('iron-plate',1)},{material('locked-item',1)}),
        ['alien-item']=recipe('alien-item',{material('iron-plate',1)},{material('alien-item',1)},{'alien-category'}),
        ['multi-item']=recipe('multi-item',{material('iron-plate',1)},{material('multi-item',1),material('stone',1)}),
    }
    recipes['locked-item'].enabled=false
    local items={}
    for _,r in pairs(recipes)do
        for _,list in ipairs({r.ingredients,r.products})do
            for _,v in ipairs(list)do if v.type=='item'then items[v.name]={} end end
        end
    end
    local counts={recipe_scans=0}
    setmetatable(recipes,{__pairs=function(t)counts.recipe_scans=counts.recipe_scans+1;return next,t,nil end})
    local machine={crafting_categories={crafting=true,['crafting-with-fluid']=true},ingredient_count=255,
        get_crafting_speed=function()return 1.25 end}
    local env=setmetatable({var={},out={},game={tick=0},red=signals(),green=signals(),
        counts=counts,_api={game={forces={player={recipes=recipes}},surfaces={nauvis={get_property=function()return 1000 end}}},
        prototypes={item=items,fluid={lubricant={}},entity={['assembling-machine-3']=machine}}}}, {__index=_G})
    local fn=assert(load(source,'moon-v3','t',env))
    local function run(tick,red,green)
        env.game.tick=tick
        if red then env.red=signals(red)end
        if green then env.green=signals(green)end
        fn();return env.out
    end
    return env,run
end
local function bus(targets,tick)
    local b={['@signal-E']=1,['@signal-V']=3,['@signal-T']=tick+1,['@signal-N']=0}
    for _,name in ipairs({'iron-plate','copper-plate','iron-stick','stone','steel-plate',
                           'electronic-circuit','iron-gear-wheel','fast-transport-belt'}) do
        b['#'..name]=-10000
    end
    for k,v in pairs(targets) do
        b[k]=v
        if v>0 then b['@signal-N']=b['@signal-N']+1 end
    end
    return b
end
local function to_wire(output,color)
    local r={}
    local prefix=color..'/'
    for k,v in pairs(output)do if k:sub(1,#prefix)==prefix then r[k:sub(#prefix+1)]=v end end
    return r
end

do
    local e,run=fixture(master_source)
    local o=run(0,{}, {['@signal-E']=1,['#rail']=100})
    check(o['red/@signal-E']==0,'H missing stops master')
    o=run(60,{['@signal-H']=1}, {['#rail']=100})
    check(o['red/@signal-E']==0,'E missing stops master')
    o=run(120,{['@signal-H']=1,['#rail']=50},{['@signal-E']=1,['#rail']=100})
    check(not o['red/#rail'],'exact 50% boundary does not start')
    o=run(180,{['@signal-H']=1,['#rail']=49})
    check(o['red/#rail']==51,'below threshold activates deficit')
    o=run(240,{['@signal-H']=1,['#rail']=80})
    check(o['red/#rail']==20,'active target continues above threshold')
    o=run(300,{['@signal-H']=1,['#rail']=100})
    check(not o['red/#rail'],'target reached removes demand')
    o=run(360,{['@signal-H']=1,['#rail']=80})
    check(not o['red/#rail'],'hysteresis prevents immediate restart')
    o=run(420,{['@signal-H']=1,['#rail']=0},{['@signal-E']=1,['@signal-R']=1,['#rail']=100})
    check(o['red/@signal-R']==1 and next(e.var.active)==nil,'R clears active state and broadcasts reset')
    o=run(480,{['@signal-H']=1},{['@signal-E']=1,['normal/#rail']=100})
    check(o['red/#rail']==100 and o['red/@signal-V']==3,'normal-quality typed signal and V3 header')
    check(o['red/@signal-T']~=0,'master heartbeat is nonzero')
    o=run(540,{['@signal-H']=1},{['@signal-E']=1})
    check(not o['red/#rail'] and next(e.var.active)==nil,'removed targets clear old outputs and state')
    check(e.counts.recipe_scans==0,'master never scans recipes')
end
do
    local e,run=fixture(group_source)
    local o=run(0,{}, {})
    check(o['green/@signal-A']==0,'no broadcast is idle')
    local d={['#inserter']=100}
    o=run(60,bus(d,60))
    check(e.var.current and e.var.current.data.name=='inserter','directly selects final inserter')
    check(o['green/@signal-A']==0,'new recipe drains before feed')
    o=run(180,bus(d,180))
    check(o['green/~inserter']==1 and o['green/@signal-A']==1,'starts final recipe without prerequisite crafting')
    check(o['red/#electronic-circuit']==25 and o['red/#iron-gear-wheel']==25,'requests external intermediates for 10sec buffer')
    check(not o['green/~copper-cable'],'does not recurse to copper cable')
    check(e.counts.recipe_scans==0,'same-name recipe avoids global recipe scan')
    check(not e.var.issues['#inserter'],'valid recipe has no false issue')
    o=run(240,bus(d,240),{['#inserter']=1})
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'],'live positive blacklist stops and clears requests')
    o=run(300,bus(d,300),{['#inserter']=-1})
    check(o['green/@signal-A']==0,'negative blacklist also blocks by default')
    o=run(360,bus(d,360),{})
    check(o['green/@signal-A']==1,'removing blacklist resumes same recipe without drain')
    o=run(420,bus({},420))
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'],'target completion stops feed immediately')
end
do
    local e,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=100}
    run(0,bus(d,0));run(120,bus(d,120))
    local o=run(3660,bus(d,3660))
    check(e.var.current.key=='#inserter','startup+stall window not yet expired')
    o=run(3720,bus(d,3720))
    check(e.var.cooldowns['#inserter'] and e.var.current.key=='#rail','starved job cools and switches to other final product')
    o=run(3840,bus(d,3840))
    check(o['green/~rail']==1 and o['green/@signal-A']==1,'replacement job actually runs')
    run(3900,bus({['#inserter']=100},3900))
    check(e.var.current==nil,'cooled task not immediately retried when others disappear')
    run(7320,bus({['#inserter']=100},7320))
    check(e.var.current and e.var.current.key=='#inserter','cooldown expiry permits retry')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#rail']=100},0));run(120,bus({['#rail']=100},120))
    run(1900,bus({['#rail']=90},1900))
    run(1920,bus({['#rail']=90},1920))
    check(e.var.current and not e.var.cooldowns['#rail'],'stock progress resets stall timer')
    for t=1980,6000,60 do run(t,bus({['#rail']=90-(t-1920)/60*.1},t))end
    check(e.var.current and e.var.current.key=='#rail','continuous progress holds recipe beyond old V1 lease')
    local old=e.red
    run(6661,old)
    check(e.var.current==nil and e.out['green/@signal-A']==0,'frozen master heartbeat stops group')
end
do
    -- 外部消耗场景：缺口在高位来回抖动，旧逻辑把每次小幅回落都当进展，永远不换任务。
    local e,run=fixture(group_source)
    run(0,bus({['#rail']=100},0));run(120,bus({['#rail']=100},120))
    local i=0
    for t=180,3780,60 do
        i=i+1
        local d=(i%2==1) and 99 or 100
        run(t,bus({['#rail']=d,['#slow-item']=10},t))
    end
    check(e.var.current.key=='#slow-item' and e.var.cooldowns['#rail']~=nil,
        'consumption oscillation no longer counts as endless progress')
    run(7380,bus({['#rail']=100},7380))
    check(e.var.current and e.var.current.key=='#rail','cooldown expiry still retries consumed item')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#express-transport-belt']=20,['#rail']=20},0))
    check(e.var.current and e.var.current.key=='#rail','unplumbed blue-belt task skipped for compatible rail')
    check(e.var.issues['#express-transport-belt']~=nil,'incompatible fluid recipe reported')
    local source=group_source:gsub('FLUID_INPUTS = %{%}', 'FLUID_INPUTS = {["lubricant"]=true}',1)
    local e2,r2=fixture(source)
    r2(0,bus({['#express-transport-belt']=20},0));local o=r2(120,bus({['#express-transport-belt']=20},120))
    check(o['green/~express-transport-belt']==1,'registered lubricant group accepts blue belt')
    check(o['red/#fast-transport-belt']~=nil and not o['red/=lubricant'],'request solids only; fluid uses pipes')
end
do
    local alternate_source=group_source:gsub('ALLOW_ALTERNATE_SEARCH = false','ALLOW_ALTERNATE_SEARCH = true',1)
    local e,run=fixture(alternate_source)
    run(0,bus({['#alias-item']=10},0))
    check(e.var.current and e.var.current.data.name=='alias-recipe','different recipe name found by cached alternate lookup')
    check(e.counts.recipe_scans==1,'alternate name index built once')
    run(120,bus({['#alias-item']=10},120));run(180,bus({['#alias-item']=9},180))
    check(e.counts.recipe_scans==1,'active production never rescans recipe catalogue')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#locked-item']=10,['#alien-item']=10,['#multi-item']=10},0))
    check(not e.var.current,'locked, wrong-machine, and multi-product tasks skipped')
    check(e.var.issues['#locked-item'] and e.var.issues['#alien-item'],'unavailable recipes recorded')
    e._api.game.forces.player.recipes['locked-item'].enabled=true
    run(60,bus({['#locked-item']=10},60),{['@signal-R']=1})
    check(next(e.var.cache)==nil,'local reset clears negative recipe cache')
    run(120,bus({['#locked-item']=10},120),{})
    check(e.var.current and e.var.current.key=='#locked-item','research change recognized after reset')
    run(180,bus({['#locked-item']=10},180),{['@signal-S']=1})
    check(not e.var.current and e.out['green/@signal-A']==0,'local S pauses')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#slow-item']=10},0));run(120,bus({['#slow-item']=10},120))
    run(3000,bus({['#slow-item']=10},3000))
    check(e.var.current and not e.var.cooldowns['#slow-item'],'slow recipe receives extended stall allowance')
    local source=group_source:gsub('REQUEST_MODE = "seconds"','REQUEST_MODE = "crafts"',1)
        :gsub('FIXED_CRAFTS = 20','FIXED_CRAFTS = 100',1)
    local e2,r2=fixture(source)
    r2(0,bus({['#rail']=200},0));local o=r2(120,bus({['#rail']=200},120))
    check(o['red/#iron-stick']==100,'fixed buffer can exceed old limit20')
    check(e2.var.current.key=='#rail','request buffer is not a production task quota')
end
do
    local em,rm=fixture(master_source)
    local eg,rg=fixture(group_source)
    local stock={['@signal-H']=1,['#rail']=0,['#steel-plate']=4,['#iron-stick']=4,['#stone']=4}
    local targets={['@signal-E']=1,['#rail']=10}
    local o=rm(0,stock,targets);rg(0,to_wire(o,'red'),{})
    o=rm(120,stock,targets);rg(120,to_wire(o,'red'),{})
    check(eg.out['green/~rail']==1 and eg.out['red/#iron-stick'],'master-to-group real protocol integration')
    stock['#rail']=10
    o=rm(180,stock,targets);rg(180,to_wire(o,'red'),{})
    check(eg.out['green/@signal-A']==0,'master completion propagates stop to group')
end
-- V3 集成：用主控实际输出驱动组，缺料时禁止发出任何半套请求。
local function system(source)
    local master,broadcast=fixture(master_source)
    local group,consume=fixture(source or group_source)
    local function step(second,stock,targets,flags)
        local frame=broadcast(second*60,stock,targets)
        return consume(second*60,to_wire(frame,'red'),flags or {}),frame
    end
    return group,step,master
end

do
    local group,step=system()
    local stock={['@signal-H']=1,['#iron-plate']=900,['#iron-gear-wheel']=9,
        ['rare/#electronic-circuit']=999,['#electronic-circuit']=-4}
    local targets={['@signal-E']=1,['#inserter']=100}
    local o,frame=step(0,stock,targets)
    check(not group.var.current and not o['red/#iron-plate'],'no partial order when missing circuits')
    check(group.var.issues['#inserter']=='缺料 #electronic-circuit','diagnostic identifies bottleneck')
    check(frame['red/#iron-plate']==-900 and not frame['red/#electronic-circuit'],
        'negative stock and other qualities excluded')
    stock['#electronic-circuit']=nil
    stock['normal/#electronic-circuit']=2
    step(1,stock,targets)
    o=step(3,stock,targets)
    check(o['red/#iron-plate']==2 and o['red/#iron-gear-wheel']==2 and o['red/#electronic-circuit']==2,
        'two complete sets cap every ingredient')
    stock['normal/#electronic-circuit']=nil
    for second=4,62 do
        o=step(second,stock,targets)
        assert(o['red/#electronic-circuit']==2 and o['green/@signal-A']==1,'protect in-flight material')
    end
    o=step(63,stock,targets)
    check(o['red/#iron-plate']==1 and group.var.current.key=='#inserter' and not group.var.cooldowns['#inserter'],
        'material loss holds the only order without cooldown')
    o=step(300,stock,targets)
    check(o['red/#electronic-circuit']==1 and o['green/@signal-A']==1 and group.var.request_crafts==1,
        'persistent shortage keeps one request without restarting')
    stock['#inserter']=1
    stock['#electronic-circuit']=90
    o=step(301,stock,targets)
    check(o['red/#iron-plate']==9,'recovery follows new limiting ingredient')
    stock['#inserter']=99
    o=step(302,stock,targets)
    check(o['red/#iron-plate']==1,'tail below minimum buffer')
    stock['@signal-H']=nil
    o=step(303,stock,targets)
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'] and group.var.request_crafts==0,
        'stock disconnect clears requests and diagnostics')
end

do
    local g,step=system()
    local stock={['@signal-H']=1,['#iron-plate']=1,['#iron-gear-wheel']=1,
        ['#iron-stick']=40,['#steel-plate']=40,['#stone']=40}
    local goals={['@signal-E']=1,['#inserter']=200,['#rail']=5}
    step(0,stock,goals)
    local o=step(2,stock,goals)
    check(o['green/~rail']==1 and o['red/#stone']==3,'skip unavailable job and round multi-yield up')
    stock['#electronic-circuit']=1
    stock['#rail']=5
    o=step(3,stock,goals)
    check(o['green/@signal-A']==0 and not o['red/#stone'],'drain clears old order')
    o=step(5,stock,goals)
    check(o['green/~inserter']==1 and not o['green/~rail'] and o['green/@signal-A']==1,
        'never output two recipe signals during switch')
    goals['#inserter']=nil
    o=step(6,stock,goals)
    check(not g.var.current and not o['red/#iron-plate'],'live cancellation cleans up')
end

do
    -- 铁棒既是目标又是铁路的原料，补满后同一信号由正变负。
    local g,step=system()
    local stock={['@signal-H']=1,['#iron-plate']=10,['#iron-stick']=2,['#stone']=5,['#steel-plate']=5}
    local goals={['@signal-E']=1,['#iron-stick']=10,['#rail']=10}
    local o,frame=step(0,stock,goals,{['#iron-stick']=1})
    check(frame['red/#iron-stick']==8 and not g.var.current,'active target protected from downstream')
    stock['#iron-stick']=10
    o,frame=step(1,stock,goals)
    check(frame['red/#iron-stick']==-10 and g.var.current.key=='#rail','stock released at completion')
    stock['#stone']=0
    o=step(3,stock,goals)
    check(not g.var.current and not o['red/#steel-plate'],'recheck inputs before first request')
    stock['#stone']=4
    step(4,stock,goals)
    o=step(6,stock,goals)
    check(o['red/#stone']==4,'stock restoration invalidates no recipe cache')
    goals['@signal-R']=1
    o=step(7,stock,goals)
    check(not g.var.current and not next(g.var.cache) and not o['red/#stone'],'reset during production')
end

do
    local g,run=fixture(group_source)
    local d={['#inserter']=200,['#rail']=50}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#inserter']=199
    run(42*60,bus(d,42*60))
    run(81*60,bus(d,81*60))
    check(g.var.current.key=='#inserter','40 second delivery cadence protected after progress')
    for second=82,182 do
        if (second-2)%40==0 then d['#inserter']=d['#inserter']-1 end
        run(second*60,bus(d,second*60))
    end
    check(g.var.current.key=='#rail' and not g.var.cooldowns['#inserter'],'productive jobs yield fairly')
    local old=bus(d,200)
    old['@signal-V']=2
    check(run(183*60,old)['green/@signal-A']==0 and not g.var.current,'old protocol refused')
    old['@signal-V']=3
    old['@signal-N']=1
    run(184*60,old)
    check(not g.var.current,'incomplete frame rejected')
    old['@signal-T']=0
    old['@signal-N']=2
    run(185*60,old)
    check(not g.var.current,'absent heartbeat refused')
end

do
    local g,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=10,['#stone']=0}
    run(0,bus(d,0))
    run(120,bus(d,120))
    local o=run(62*60,bus(d,62*60))
    check(o['red/#iron-plate']==1 and o['green/@signal-A']==1 and not g.var.cooldowns['#inserter'],
        'incomplete alternative does not release job or trigger cooldown')
    d['#stone']=-1
    run(63*60,bus(d,63*60))
    check(g.var.retry['#inserter']==2 and g.var.current.key=='#rail','late alternative triggers extended retry')
    run(65*60,bus(d,65*60))
    run(125*60,bus(d,125*60))
    run(127*60,bus(d,127*60))
    run(188*60,bus(d,188*60))
    check(g.var.current.key=='#inserter','second attempt exceeds original timeout')
    d['#inserter']=99
    run(200*60,bus(d,200*60))
    check(not g.var.retry['#inserter'],'first progress clears retry penalty')
end

do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
    local g,run=fixture(source)
    local d={['#rail']=17}
    run(0,bus(d,0))
    check(run(120,bus(d,120))['red/#stone']==3,'nine crafts shared across four identical boxes')
    source=group_source:gsub('FLUID_INPUTS = %{%}', 'FLUID_INPUTS = {["lubricant"]=true}',1)
        :gsub('MAX_REQUEST_PER_ITEM = 2000','MAX_REQUEST_PER_ITEM = 24',1)
    g,run=fixture(source)
    d={['#express-transport-belt']=100,['#iron-gear-wheel']=-9}
    run(0,bus(d,0))
    check(not g.var.current,'nine gears cannot fund a ten gear recipe')
    d['#iron-gear-wheel']=-1000
    run(60,bus(d,60))
    local o=run(180,bus(d,180))
    check(o['red/#iron-gear-wheel']==20 and o['red/#fast-transport-belt']==2,
        'per-item cap scales all ingredients in whole sets')
end

do
    local source=group_source:gsub('SELECTION_MODE = "round_robin"','SELECTION_MODE = "largest_deficit"',1)
    local g,run=fixture(source)
    run(0,bus({['#inserter']=80,['#rail']=700,['#slow-item']=1000,['#iron-plate']=0},0))
    check(g.var.current.key=='#rail','largest deficit only among feasible recipes')
    local slow,advance=fixture(group_source)
    advance(0,bus({['#slow-item']=1},0))
    advance(120,bus({['#slow-item']=1},120))
    local d={['#slow-item']=1,['#rail']=1}
    advance(200*60,bus(d,200*60))
    check(slow.var.current.key=='#slow-item','slow production protected from time slice')
    advance(320*60,bus(d,320*60))
    check(slow.var.current.key=='#rail','long stall eventually yields')
end

-- 200 个目标中仅最后一个可做，每轮只查四个，短缓存配置也必须能查到末项。
do
    local source=group_source:gsub('CACHE_SECONDS = 60','CACHE_SECONDS = 1',1)
    local g,run=fixture(source)
    local d={['#rail']=12}
    for i=1,199 do
        local name=string.format('blocked-%03d',i)
        d['#'..name]=1
        g._api.prototypes.item[name]={}
    end
    for second=0,49 do
        run(second*60,bus(d,second*60))
        local count=0
        for _ in pairs(g.var.cache) do count=count+1 end
        assert(count<=(second+1)*4,'lookup budget exceeded')
    end
    check(g.var.current and g.var.current.key=='#rail','bounded lookup reaches last target')
    local m,master=fixture(master_source)
    m._api.prototypes.item=g._api.prototypes.item
    d['@signal-E']=1
    d['#inserter']=1
    check(master(0,{['@signal-H']=1},d)['red/@signal-E']==0,'201 targets stop master')
end

-- 在途取货导致库存归零可以等待；原料变成需要补库的成品时，保留在途首件，出货后让给上游。
do
    local g,step=system()
    local goals={['@signal-E']=1,['#rail']=50,['#iron-stick']=10}
    local stock={['@signal-H']=1,['#iron-stick']=10,['#iron-plate']=30,['#stone']=30,['#steel-plate']=30}
    step(0,stock,goals)
    check(step(2,stock,goals)['red/#iron-stick']==10,'inactive target available to downstream')
    stock['#iron-stick']=2
    local o=step(3,stock,goals)
    check(g.var.current.key=='#rail' and o['red/#iron-stick']==1,'keep one kit for the already issued order')
    stock['#rail']=2
    o=step(4,stock,goals)
    check(g.var.current.key=='#iron-stick' and not o['red/#iron-stick'],'replenishment preempts downstream after delivery')
    o=step(6,stock,goals)
    check(o['red/#iron-plate']==4 and not o['green/~rail'],'upstream ingredient is explicitly targeted')
    g._api.prototypes.entity['assembling-machine-3'].get_crafting_speed=function() error('bad quality') end
    o=step(7,stock,goals)
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'],'bad speed lookup releases outputs')
end

-- 模拟读档重建普通表。每个字段必须能单独保存，不能引用游戏对象、函数或代理表。
local function copy_saved(value)
    if type(value)~='table' then
        assert(type(value)=='number' or type(value)=='string' or type(value)=='boolean')
        return value
    end
    assert(not getmetatable(value),'persistent proxy table')
    local copy={}
    for key,field in pairs(value) do copy[key]=copy_saved(field) end
    return copy
end
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100}
    run(0,bus(d,0))
    local saved=copy_saved(g.var)
    g,run=fixture(group_source)
    g.var=saved
    check(run(60,bus(d,60))['green/@signal-A']==0,'reload preserves drain')
    run(120,bus(d,120))
    saved=copy_saved(g.var)
    g,run=fixture(group_source)
    g.var=saved
    d['#iron-plate']=0
    check(run(180,bus(d,180))['red/#iron-plate']==25,'reload preserves outstanding requests')
    g.var.schema=201
    check(run(240,bus(d,240))['green/@signal-A']==0,'old state cannot bypass new stock checks')
end

do
    local g,run=fixture(group_source)
    local ingredients=g._api.game.forces.player.recipes.inserter.ingredients
    ingredients[#ingredients+1]=material('iron-plate',2)
    local d={['#inserter']=50,['#iron-plate']=-2}
    run(0,bus(d,0))
    check(not g.var.current,'duplicate ingredient quantities are summed')
    d['#iron-plate']=-8
    run(60,bus(d,60))
    local o=run(180,bus(d,180))
    check(o['red/#iron-plate']==6 and o['red/#iron-gear-wheel']==2,'merged materials cap complete sets')
end

-- 润滑油组独立交付，同一段调度代码的专用配置，按实际交付文件运行。
do
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    local marker='-- ==================== 以下为程序'
    check(oil:sub(assert(oil:find(marker,1,true)))==group_source:sub(assert(group_source:find(marker,1,true))),
        'oil preset scheduler stays in sync')
    local g,step=system(oil)
    local goals={['@signal-E']=1,['#express-transport-belt']=100}
    local stock={['@signal-H']=1,['#fast-transport-belt']=15,['#iron-gear-wheel']=9}
    local o=step(0,stock,goals)
    check(not g.var.current and not o['red/#fast-transport-belt'],'blue belt missing gears')
    stock['#iron-gear-wheel']=27
    stock['#fast-transport-belt']=0
    step(1,stock,goals)
    check(not g.var.current,'blue belt missing red belts')
    stock['#fast-transport-belt']=12
    step(2,stock,goals)
    o=step(4,stock,goals)
    check(o['green/~express-transport-belt']==1 and o['red/#iron-gear-wheel']==20
        and o['red/#fast-transport-belt']==2,'oil preset sizes whole blue belt kits')
    check(not o['red/=lubricant'] and not o['red/#lubricant'],'no fluid shipment')
    local plain,plain_step=system()
    plain_step(0,stock,goals)
    check(not plain.var.current,'ordinary group skips blue belts')
    goals['#rail']=10
    stock['#iron-stick']=20
    stock['#steel-plate']=20
    stock['#stone']=20
    step(64,stock,goals)
    o=step(66,stock,goals)
    check(o['green/~rail']==1 and not o['green/~express-transport-belt']
        and not o['red/#iron-gear-wheel'],'stalled oil recipe yields to solid task')
    local other,other_step=system(oil)
    other._api.game.forces.player.recipes['express-transport-belt'].ingredients[3].name='water'
    goals['#rail']=nil
    other_step(0,stock,goals)
    check(not other.var.current,'unconnected fluid refused by oil preset')
end

-- Moon 0.1.12 的输入迭代先缩写整张表。模拟英雄炮塔只有同名配方登记的存档。
do
    local hero='hero-turret-1-for-gun-turret'
    local registry={['~'..hero]=true,['#inserter']=true,['#iron-plate']=true,
        ['#iron-gear-wheel']=true,['#electronic-circuit']=true,['#rail']=true,
        ['#stone']=true,['#steel-plate']=true,['#iron-stick']=true}
    local function install(env)
        env._api.global={signals=registry}
        env._api.prototypes.item[hero]={hidden=true}
        env.pairs=function(t)
            if rawget(t,'_cache') then
                error('MOD BUG - signal string/abbrev mismatch: #'..hero..' != ~'..hero)
            end
            return pairs(t)
        end
    end
    local function wire(env,values)
        return setmetatable({_cache_tick=-1,_cache={}},{
            __index=function(t,key)
                if key:sub(1,1)=='#' and not registry[key] then error('Unknown signal: '..key) end
                t._cache_tick=env.game.tick
                t._cache=values
                return values[key] or 0
            end})
    end
    local m,send=fixture(master_source)
    install(m)
    local stock={['@signal-H']=1,['#'..hero]=3,['#iron-plate']=2,
        ['#iron-gear-wheel']=8,['#electronic-circuit']=6,['~inserter']=99}
    m.red=wire(m,stock)
    m.green=wire(m,{['@signal-E']=1,['#'..hero]=10,['#inserter']=5,['~inserter']=40})
    local ok,err=pcall(m.pairs,m.red)
    check(not ok and err:find('#'..hero..' != ~'..hero,1,true),'reproduce signal abbreviation mismatch')
    local output=send(0)
    check(output['red/#inserter']==5 and output['red/@signal-N']==1,'valid target survives collision')
    check(m.var.skipped_targets['#'..hero] and not output['red/#'..hero]
        and not output['red/~'..hero],'hidden item is diagnosed and never broadcast')
    check(output['red/#iron-plate']==-2 and not output['red/~inserter'],'keep typed stock, skip recipe')
    for _,source in ipairs({group_source,assert(io.open('group_lubricant.lua')):read('*a')}) do
        local g,run=fixture(source)
        install(g)
        local frame=to_wire(output,'red')
        frame['~inserter']=9
        frame['#'..hero]=-2
        g.red=wire(g,frame)
        run(0)
        local o=run(120)
        check(o['green/~inserter']==1 and o['red/#iron-plate']==2,'typed demand and stock survive collision')
        g.red=signals({['@signal-V']=3,['@signal-E']=1,['@signal-T']=5,['@signal-N']=1,
            ['#rail']=1,['~rail']=1})
        o=run(180)
        check(o['green/@signal-A']==0 and not o['red/#iron-plate'] and not g.var.current,
            'failed enumeration clears previous order')
    end
    -- 原料本身缺登记时，跳过这一配方，后面的齐料目标仍能被选择。
    local g,run=fixture(group_source)
    install(g)
    g._api.game.forces.player.recipes.inserter.ingredients[1].name=hero
    g.red=wire(g,bus({['#inserter']=10,['#rail']=10},0))
    run(0)
    check(g.var.current.key=='#rail' and g.var.issues['#inserter'],'unregistered ingredient skipped')
    m.red=signals({['@signal-H']=1,['~inserter']=10})
    output=send(60)
    check(output['red/@signal-E']==0 and not output['red/#inserter'],'unreadable inventory stops master')
    m.red=wire(m,stock)
    output=send(120)
    check(output['red/@signal-E']==1 and output['red/#inserter']==5,'recover after wire repair')
end

-- 开工后断料与开工前缺料不同。前者可能只是机器人刚取货，暂时保留请求。
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=100}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    check(g.var.current.short_since==180 and g.var.current.missing=='#electronic-circuit',
        'record exact missing ingredient and start tick')
    -- 另一组出货、短缺品种变化和重新读档，都不应重置持续缺料时间。
    local saved=copy_saved(g.var)
    g,run=fixture(group_source)
    g.var=saved
    d['#electronic-circuit']=-50
    d['#iron-plate']=0
    d['#inserter']=75
    local o=run(17*60,bus(d,17*60))
    check(o['green/~inserter']==1 and o['green/@signal-A']==1 and g.var.current.short_since==180,
        'honor grace and persist shortage across reload and changed bottleneck')
    d['#inserter']=60
    o=run(18*60,bus(d,18*60))
    check(g.var.current.key=='#rail' and o['green/@signal-A']==0 and not o['red/#iron-plate'],
        'at 15 seconds a viable replacement takes over despite external production')
    o=run(20*60,bus(d,20*60))
    check(o['green/~rail']==1 and not o['green/~inserter'] and o['red/#stone']>0,
        'replacement starts with clean outputs')
end
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=50}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    d['#electronic-circuit']=-8
    local o=run(17*60,bus(d,17*60))
    check(o['red/#electronic-circuit']==8 and not g.var.current.short_since and not g.var.issues['#inserter'],
        'partial restock reduces request and clears shortage')
    d['#electronic-circuit']=0
    o=run(18*60,bus(d,18*60))
    check(g.var.current.short_since==18*60 and o['green/~inserter']==1,'new outage gets a fresh grace period')
    d['#rail']=nil
    for t=19,78 do
        d['#inserter']=100-(t-18)
        o=run(t*60,bus(d,t*60))
        if t<78 then assert(o['green/@signal-A']==1,'solo in-flight protection ended early') end
    end
    check(g.var.current.short_since==18*60 and o['red/#iron-plate']==1 and o['green/@signal-A']==1,
        'external deliveries do not reset shortage or cancel the sole job')
    d['#electronic-circuit']=-3
    o=run(79*60,bus(d,79*60))
    check(o['red/#iron-plate']==3 and o['green/@signal-A']==1,'resupply restores the running job immediately')
end
do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
    local g,run=fixture(source)
    local d={['#inserter']=40,['#electronic-circuit']=-3}
    run(0,bus(d,0))
    check(not g.var.current and g.var.issues['#inserter'],'four boxes cannot start on three kits')
    d['#electronic-circuit']=-4
    run(60,bus(d,60))
    d['#electronic-circuit']=-3
    local o=run(180,bus(d,180))
    check(not g.var.current and not o['red/#iron-plate'],'drain rechecks all four boxes')
    d['#electronic-circuit']=-11
    run(240,bus(d,240))
    o=run(360,bus(d,360))
    check(o['green/@signal-A']==0 and o['red/#electronic-circuit']==1 and o['red/#iron-plate']==1,
        'low stock starts with a single kit while feed arms are stopped')
    o=run(660,bus(d,660))
    check(o['green/@signal-A']==1 and o['red/#electronic-circuit']==2 and o['red/#iron-plate']==2,
        'eleven kits yield only two full rounds per box')
    d['#electronic-circuit']=-3
    d['#rail']=100
    run(720,bus(d,720))
    run(27*60,bus(d,27*60))
    check(g.var.current.key=='#inserter','partial stock cannot bypass first delivery protection')
    run(71*60,bus(d,71*60))
    check(g.var.current.key=='#rail' and g.var.cooldowns['#inserter'],'first shortage finally yields with cooldown')
end
do
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    local g,run=fixture(oil)
    local d={['#express-transport-belt']=100}
    run(0,bus(d,0))
    run(120,bus(d,120))
    local o=run(62*60,bus(d,62*60))
    check(g.var.current and o['red/#fast-transport-belt']==1 and o['green/@signal-A']==1,
        'single oil job stays enabled after stall')
    o=run(121*60,bus(d,121*60))
    check(not next(g.var.cooldowns) and o['red/#iron-gear-wheel']==10,'oil group keeps one whole kit')
    d['#express-transport-belt']=99
    o=run(122*60,bus(d,122*60))
    check(o['green/@signal-A']==1 and o['red/#fast-transport-belt']>1,'oil progress restores normal buffer')
    d['#iron-gear-wheel']=-9
    d['#rail']=100
    run(123*60,bus(d,123*60))
    run(138*60,bus(d,138*60))
    check(g.var.current.key=='#rail','oil group yields on a subsequent gear shortage')
end
do
    local g,run=fixture(group_source)
    local d={['#slow-item']=20}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#rail']=10
    d['#iron-plate']=0
    run(180,bus(d,180))
    local o=run(98*60,bus(d,98*60))
    check(o['green/@signal-A']==1 and g.var.current.key=='#slow-item','allow a full 96 second slow cycle')
    run(99*60,bus(d,99*60))
    check(g.var.current.key=='#slow-item','first delivery also protects slow observation window')
    run(320*60,bus(d,320*60))
    check(g.var.current.key=='#rail','slow protection expires on a sustained outage')
end

-- 等待很久后才出现的新需求应在可执行的第一轮接替，无需重新等待宽限。
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    local o=run(3600*60,bus(d,3600*60))
    check(g.var.current.started==120 and o['red/#electronic-circuit']==1 and o['green/@signal-A']==1,
        'one hour wait retains the existing order')
    d['#rail']=40
    d['#locked-item']=5
    o=run(3601*60,bus(d,3601*60),{['#rail']=1})
    check(g.var.current.key=='#inserter' and not next(g.var.cooldowns),'blacklisted and locked items cannot displace waiter')
    d['#stone']=0
    run(3602*60,bus(d,3602*60),{})
    check(g.var.current.key=='#inserter','alternative must be stocked')
    d['#stone']=-50
    o=run(3603*60,bus(d,3603*60))
    check(g.var.current.key=='#rail' and not o['red/#iron-plate'] and o['green/@signal-A']==0,
        'newly feasible order wins immediately')
    o=run(3605*60,bus(d,3605*60))
    check(o['green/~rail']==1 and o['red/#stone']==20,'replacement starts after drain with own buffer')
end
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    run(300*60,bus(d,300*60))
    local o=run(301*60,bus({},301*60))
    check(not g.var.current and not o['red/#electronic-circuit'] and o['green/@signal-A']==0,
        'waiting ends immediately when demand is removed')
end

-- 每个箱子的原料轮数决定优先级，缺口和实际请求量独立计算。
do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 10',1)
    local d={['#inserter']=1000,['#rail']=1,['#electronic-circuit']=-29,['#stone']=-30}
    local g,run=fixture(source)
    run(0,bus(d,0))
    check(g.var.current.key=='#rail','three rounds outrank two even for a small remaining order')
    local o=run(120,bus(d,120))
    check(o['red/#stone']==1 and o['green/@signal-A']==1,'abundant tail does not trigger low-stock priming')
    d['#electronic-circuit']=-99
    d['#stone']=-100
    g,run=fixture(source:gsub('SELECTION_MODE = "round_robin"','SELECTION_MODE = "largest_deficit"',1))
    run(0,bus(d,0))
    check(g.var.current.key=='#rail','ten rounds outrank nine in largest deficit mode')
    d['#electronic-circuit']=-100
    g,run=fixture(source:gsub('SELECTION_MODE = "round_robin"','SELECTION_MODE = "largest_deficit"',1))
    run(0,bus(d,0))
    check(g.var.current.key=='#inserter','same supply tier respects largest deficit')
    d['#electronic-circuit']=-10
    g,run=fixture(source:gsub('MAX_NEW_LOOKUPS_PER_POLL = 4','MAX_NEW_LOOKUPS_PER_POLL = 1',1))
    o=run(0,bus(d,0))
    check(not g.var.current and not o['red/#iron-plate'],'defer thin stock until next lookup')
    run(60,bus(d,60))
    check(g.var.current.key=='#rail','later abundant target discovered under lookup budget')
    g,run=fixture(source)
    for i=1,3 do
        local t=i*6000
        run(t,bus(d,t),{})
        check(g.var.current.key=='#rail','abundant task wins before skip limit')
        run(t+120,bus(d,t+120))
        run(t+180,bus(d,t+180),{['@signal-S']=1})
    end
    run(24000,bus(d,24000),{})
    check(g.var.current.key=='#inserter','three real bypasses raise priority across cache refreshes')
end

-- 模拟分散配送。三种料分别优先送到不同箱，每秒每种送一件。
-- 进料臂开启时立即取走，关闭时该箱保留货物，后续配送会找其他空箱。
local function split_delivery(prime_seconds)
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
        :gsub('PRIME_SECONDS = 5','PRIME_SECONDS = '..prime_seconds,1)
    local g,run=fixture(source)
    local stock={['#iron-plate']=4,['#electronic-circuit']=4,['#iron-gear-wheel']=4}
    local boxes,machines={},{}
    for i=1,4 do boxes[i]={};machines[i]={} end
    for second=0,7 do
        local d={['#inserter']=40}
        for k,v in pairs(stock) do d[k]=-v end
        local o=run(second*60,bus(d,second*60))
        for start,key in ipairs({'#iron-plate','#electronic-circuit','#iron-gear-wheel'}) do
            for offset=0,3 do
                local box=boxes[1+(start-1+offset)%4]
                if stock[key]>0 and (box[key] or 0)<(o['red/'..key] or 0) then
                    box[key]=(box[key] or 0)+1
                    stock[key]=stock[key]-1
                    break
                end
            end
        end
        if o['green/@signal-A']==1 then
            for i,box in ipairs(boxes) do
                for key,count in pairs(box) do
                    machines[i][key]=(machines[i][key] or 0)+count
                    box[key]=0
                end
            end
        end
    end
    local complete=0
    for _,m in ipairs(machines) do
        if m['#iron-plate'] and m['#electronic-circuit'] and m['#iron-gear-wheel'] then
            complete=complete+1
        end
    end
    return complete
end
check(split_delivery(0)==0,'adversarial delivery fragments the four kits without priming')
check(split_delivery(5)==4,'staged requests keep four complete kits in this delivery model')

do
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    local source=oil:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 10',1)
    local g,run=fixture(source)
    local d={['#express-transport-belt']=80,['#iron-gear-wheel']=-100,['#fast-transport-belt']=-10}
    run(0,bus(d,0))
    local o=run(120,bus(d,120))
    check(o['red/#iron-gear-wheel']==10 and o['red/#fast-transport-belt']==1 and
        not o['red/=lubricant'] and o['green/@signal-A']==0,'oil group primes one correctly scaled kit')
    d['#iron-gear-wheel']=0
    d['#fast-transport-belt']=0
    local saved=copy_saved(g.var)
    g,run=fixture(source)
    g.var=saved
    o=run(360,bus(d,360))
    check(o['red/#iron-gear-wheel']==10 and o['green/@signal-A']==0,'reload retains priming when bots collect stock')
    o=run(420,bus(d,420))
    check(o['green/@signal-A']==1 and g.var.current.started==420 and o['red/#iron-gear-wheel']==10,
        'start after staging with in-flight material')
    o=run(60000,bus(d,60000))
    check(o['green/@signal-A']==1 and o['red/#iron-gear-wheel']==10,'no alternative keeps waiting')
    d['#rail']=40
    run(60060,bus(d,60060))
    check(g.var.current.key=='#rail','waiting oil group can yield to a later order')
end
do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
    local d={['#rail']=20,['#steel-plate']=-5}
    for _,flag in ipairs({'@signal-S','@signal-R','#rail'}) do
        local g,run=fixture(source)
        run(0,bus(d,0))
        run(120,bus(d,120))
        local o=run(180,bus(d,180),{[flag]=1})
        check(not g.var.current and not o['red/#stone'] and o['green/@signal-A']==0,
            'interrupt priming with '..flag)
    end
end

-- 送货闭环：取货后可用量归零。红线请求过早撤销时模拟回收原料，再次下单重新计时。
-- 每种配方独占一项短缺原料。只有保持请求直至送达、配方匹配且 A=1 才计为产出。
local function delivery_case(source,product,ingredient,travel,dual)
    local group,step=system(source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1))
    local goals={['@signal-E']=1,['#rail']=20,[product]=20}
    if dual then goals['#iron-stick']=4 end
    local stock={['@signal-H']=1,['#iron-stick']=4,['#iron-plate']=100,['#stone']=10,
        ['#steel-plate']=10,['#iron-gear-wheel']=40,['#fast-transport-belt']=4,['#electronic-circuit']=4}
    local flight,arrival
    local returns=0
    for sec=0,360 do
        local o=step(sec,stock,goals)
        if flight and not o['red/'..flight] then
            stock[flight]=stock[flight]+4
            flight=nil
            returns=returns+1
        end
        if not flight then
            for _,key in ipairs({'#iron-stick',ingredient}) do
                if o['red/'..key] and stock[key]>=4 then
                    stock[key]=stock[key]-4
                    flight=key
                    arrival=sec+travel
                    break
                end
            end
        end
        if flight and sec>=arrival and o['green/@signal-A']==1 then
            local item=flight=='#iron-stick' and '#rail' or product
            assert(o['green/~'..item:sub(2)]==1,'delivery to wrong recipe')
            local previous=group.var.last_switch
            stock[item]=1
            step(sec+1,stock,goals)
            return sec,returns,group.var,previous
        end
    end
    error('no completed delivery within 360 seconds')
end

do
    local second,returns,state,previous=delivery_case(group_source,'#inserter','#electronic-circuit',35)
    check(second==37 and returns==0 and not previous,'35 s delivery survives initial shortage')
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    second,returns,state,previous=delivery_case(oil,'#express-transport-belt','#fast-transport-belt',35)
    check(second==37 and returns==0 and not previous,'oil group waits for first red belts')
    second,returns,state,previous=delivery_case(group_source,'#rail','#iron-stick',35,true)
    check(second==37 and returns==0 and state.current.key=='#iron-stick',
        'dual target can finish the first delivery before upstream takes priority')
    second,returns,state,previous=delivery_case(group_source,'#inserter','#electronic-circuit',85)
    check(second==221 and returns==2 and not state.retry['#inserter'],'extended retry allows late delivery')
    check(previous.reason=='首批超时' and previous.seconds==60
        and previous.to=='#inserter','switch diagnostics record cause and time since enabling')
end
do
    -- 验证保护窗口不能压过用户指令、主控联锁或任务撤销。
    local d={['#inserter']=100}
    for _,flag in ipairs({'@signal-S','@signal-R','#inserter','lost','cancel'}) do
        local g,run=fixture(group_source)
        run(0,bus(d,0))
        run(120,bus(d,120))
        local waiting=bus(d,180)
        waiting['#electronic-circuit']=0
        run(180,waiting)
        local frame=bus(d,1200)
        frame['#electronic-circuit']=0
        if flag=='lost' then frame=waiting end
        if flag=='cancel' then frame=bus({},1200) end
        local o=run(1200,frame,{[flag]=1})
        check(not g.var.current and not o['red/#iron-plate'] and o['green/@signal-A']==0,
            'first delivery interrupted by '..flag)
    end
end

-- 同一主控、30 组共享广播。只模拟信号，库存序列独立注入，不假设机器人已经送达。
for _,boxes in ipairs({1,10}) do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = '..boxes,1)
    local master,send=fixture(master_source)
    local groups={}
    for i=1,30 do
        local group,run=fixture(source)
        group.uid=i
        groups[i]={state=group,run=run}
    end
    local stock={['@signal-H']=1,['#iron-plate']=100,['#iron-gear-wheel']=100,
        ['#electronic-circuit']=30,['#stone']=30,['#iron-stick']=10,['#steel-plate']=20}
    local targets={['@signal-E']=1,['#rail']=50,['#inserter']=100,['#slow-item']=5}
    local first={}
    local priming=0
    local changes=0
    local enabled=0
    local frame
    for second=0,3599 do
        local tick=second*60
        local phase=second%300
        -- 交替缺料，撤销并恢复目标，加入持续消耗、负库存和库存信号丢失。
        stock['#electronic-circuit']=phase<50 and 2*boxes or 0
        stock['#stone']=phase<150 and 30 or -1
        stock['#iron-plate']=phase<200 and 100 or 0
        stock['#rail']=(second%40)*2
        stock['#inserter']=math.floor(second/40)%3
        stock['@signal-H']=phase==245 and 0 or 1
        targets['#slow-item']=phase<(boxes==1 and 250 or 30) and 5 or 0
        targets['@signal-E']=phase==258 and 0 or 1
        targets['@signal-R']=phase==273 and 1 or 0
        if phase<110 or phase>130 then frame=to_wire(send(tick,stock,targets),'red') end
        for i,group in ipairs(groups) do
            local state=group.state
            local old=state.var.output_recipe
            local flags={['#rail']=(second+i)%55==0 and -1 or 0,
                ['@signal-S']=(second+i)%167==0 and 1 or 0}
            local output=group.run(tick,frame,flags)
            if second==0 then first[state.var.current.key]=true end
            local job=state.var.current
            local preloading=job and job.phase=='prime'
            if preloading then
                assert(output['green/@signal-A']==0 and state.var.request_crafts==1,'incorrect priming output')
                assert(output['green/~'..job.data.name]==1 and frame[job.key]>0,'stale priming recipe')
                priming=priming+1
            end
            local recipe_count=0
            for signal,value in pairs(output) do
                if signal:sub(1,7)=='green/~' then recipe_count=recipe_count+1 end
                if signal:sub(1,5)=='red/#' then
                    assert((preloading or output['green/@signal-A']==1) and value>0 and value%1==0,
                        'orphan or partial request')
                    local ingredient=signal:sub(5)
                    assert(value==state.var.current.data.solids[ingredient]*state.var.request_crafts,
                        'ingredient mismatch')
                end
            end
            assert(recipe_count<=1,'overlapping recipes')
            if phase>=120 and phase<=130 or phase==245 or phase==258 or phase==273 or flags['@signal-S']==1 then
                assert(output['green/@signal-A']==0 and state.var.request_crafts==0,'interlock failure')
            end
            if output['green/@signal-A']==1 then
                assert(recipe_count==1 and output['green/~'..job.data.name]==1,'missing recipe')
                assert((flags[job.key] or 0)==0 and frame[job.key]>0,'invalid order')
                assert(state.var.request_crafts<=math.ceil(frame[job.key]/job.data.yield/boxes),'tail overflow')
                if old~=state.var.output_recipe then changes=changes+1 end
                enabled=enabled+1
            end
        end
    end
    if boxes==1 then
        check(first['#rail'] and first['#inserter'] and first['#slow-item'],'uid distributes initial orders')
    else
        check(first['#slow-item'] and not first['#rail'] and not first['#inserter'],'rank full stock first')
        check(priming>0,'multi-box groups reached priming under load')
    end
    check(changes>30 and enabled>10000,'groups recover during repeated fault cycles')
    check(master.counts.recipe_scans==0,'master never traverses recipe catalogue')
    print('Shared bus: 30 groups x '..boxes..' boxes x 3600 polls, '..priming..' priming polls, '..enabled..' enabled polls')
end
print('PASS: '..n..' V3 offline Lua integration assertions')
