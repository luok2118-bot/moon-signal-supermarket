-- Offline tests. Do not paste into Moon.
local master_source=assert(io.open('moon_factory_v2/master.lua')):read('*a')
local group_source=assert(io.open('moon_factory_v2/group.lua')):read('*a')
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
    local fn=assert(load(source,'moon-v2','t',env))
    local function run(tick,red,green)
        env.game.tick=tick
        if red then env.red=signals(red)end
        if green then env.green=signals(green)end
        fn();return env.out
    end
    return env,run
end
local function bus(targets,tick)
    local b={['@signal-E']=1,['@signal-V']=2,['@signal-T']=tick+1}
    for k,v in pairs(targets)do b[k]=v end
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
    check(o['red/#rail']==100 and o['red/@signal-V']==2,'normal-quality typed signal and V2 header')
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
    local o=run(1860,bus(d,1860))
    check(e.var.current.key=='#inserter','startup+stall window not yet expired')
    o=run(1920,bus(d,1920))
    check(e.var.cooldowns['#inserter'] and e.var.current.key=='#rail','starved job cools and switches to other final product')
    o=run(2040,bus(d,2040))
    check(o['green/~rail']==1 and o['green/@signal-A']==1,'replacement job actually runs')
    run(2100,bus({['#inserter']=100},2100))
    check(e.var.current==nil,'cooled task not immediately retried when others disappear')
    run(5520,bus({['#inserter']=100},5520))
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
    for t=180,1980,60 do
        i=i+1
        local d=(i%2==1) and 99 or 100
        run(t,bus({['#rail']=d},t))
    end
    check(e.var.current==nil and e.var.cooldowns['#rail']~=nil,
        'consumption oscillation no longer counts as endless progress')
    run(5520,bus({['#rail']=100},5520))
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
    r2(0,bus({['#rail']=100},0));local o=r2(120,bus({['#rail']=100},120))
    check(o['red/#iron-stick']==100,'fixed buffer can exceed old limit20')
    check(e2.var.current.key=='#rail','request buffer is not a production task quota')
end
do
    local em,rm=fixture(master_source)
    local eg,rg=fixture(group_source)
    local stock={['@signal-H']=1,['#rail']=0}
    local targets={['@signal-E']=1,['#rail']=10}
    local o=rm(0,stock,targets);rg(0,to_wire(o,'red'),{})
    o=rm(120,stock,targets);rg(120,to_wire(o,'red'),{})
    check(eg.out['green/~rail']==1 and eg.out['red/#iron-stick'],'master-to-group real protocol integration')
    stock['#rail']=10
    o=rm(180,stock,targets);rg(180,to_wire(o,'red'),{})
    check(eg.out['green/@signal-A']==0,'master completion propagates stop to group')
end
print('PASS: '..n..' V2 offline Lua integration assertions')
