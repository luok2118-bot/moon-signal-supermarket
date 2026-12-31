# V2参数调整说明

所有用户可调参数集中在两份Lua代码开头的 `local C = {...}`。改参数后点击Save；涉及配方兼容的修改，再给该组输入绿R=1后撤销。

## 主Moon

| 参数 | 默认 | 用途 |
|---|---|---|
| POLL_TICKS | 60 | 每秒检查；可改120降低频率，响应更慢 |
| START_RATIO | 0.50 | 低于目标此比例启动；1=任何缺口就补，0=不启动新补货 |
| REQUIRE_ENABLE | true | 要求目标绿E>0 |
| REQUIRE_STOCK_VALID | true | 要求库存红H>0；不想接H可改false |
| ENABLE_SIGNAL | @signal-E | 启用输入信号 |
| RESET_SIGNAL | @signal-R | 复位输入信号 |
| STOCK_VALID_SIGNAL | @signal-H | 库存线路标记 |
| MAX_TARGET_ITEMS | 200 | 超过允许品种数就停机 |
| MAX_TARGET_COUNT | 10000000 | 单物品目标上限 |
| STATE_VERSION | 200 | 状态结构版本，普通调参无需改 |

## 子组：设备与输入

| 参数 | 默认 | 用途 |
|---|---|---|
| GROUP_NAME | 普通组1 | 状态显示名；改名会清本组状态 |
| FORCE_NAME | player | 阵营内部名 |
| SURFACE_NAME | nauvis | 表面内部名 |
| MACHINE_NAME | assembling-machine-3 | 机器型号，用于配方兼容 |
| MACHINE_QUALITY | normal | 估算基础速度用，不改变产物品质 |
| POLL_TICKS | 60 | 每秒执行 |
| BLACKLIST_NONZERO | true | 正负非零都拉黑；false仅正数拉黑 |
| LOCAL_STOP_SIGNAL | @signal-S | 组输入绿线暂停信号 |
| LOCAL_RESET_SIGNAL | @signal-R | 组输入绿线复位信号 |
| MASTER_TIMEOUT_SECONDS | 10 | 主心跳停更多久后停机；应大于主检查间隔加传播余量 |

## 子组：切换与跳过

| 参数 | 默认 | 用途 |
|---|---|---|
| DRAIN_SECONDS | 2 | 新配方前清请求、停料等待 |
| MIN_RUN_SECONDS | 10 | 仅对时间片轮换设下限，不阻止补够/拉黑/暂停后的立即停止 |
| STARTUP_GRACE_SECONDS | 15 | 搬料宽限；无首次产出时总等待至少宽限+无进展窗口 |
| STALL_SECONDS | 15 | 连续多久缺口不下降判为无进展 |
| SLOW_RECIPE_FACTOR | 3 | 无进展窗口至少单次理论制作时间的3倍 |
| COOLDOWN_SECONDS | 60 | 跳过后多久可重新尝试 |
| MAX_RUN_SECONDS | 0 | 0关闭强制轮换；例如120表示两分钟后轮到其他任务，即使当前仍在进展 |
| SELECTION_MODE | round_robin | 轮流挑；largest_deficit优先最大件数缺口，并非按价值或比例 |

注意：已生产任务只有刷新本次任务的最低缺口才算进展，不会每30秒无条件换配方；外部消耗导致缺口高位反复抖动不会被当成进展。若希望即使持续有进展也定期轮换，填 `MAX_RUN_SECONDS`。被消耗的中间品不要和最终成品同时当目标。

## 子组：请求缓存（与生产批量无关）

| 参数 | 默认 | 用途 |
|---|---|---|
| REQUEST_MODE | seconds | 按秒备料；crafts按固定次数备料 |
| BUFFER_SECONDS | 10 | 约覆盖多少秒理论产能 |
| FIXED_CRAFTS | 20 | crafts模式的固定备料轮数 |
| SPEED_MULTIPLIER | 1.0 | 实际速度除以该品质基础速度；插件/塔加速请估计填写 |
| MIN_REQUEST_CRAFTS | 5 | 缓存至少几轮；实际会限制在MAX之内 |
| MAX_REQUEST_CRAFTS | 200 | 缓存最多几轮，可自行调大 |
| MAX_REQUEST_PER_ITEM | 2000 | 每种原料请求上限，但至少满足一轮配方；总物品仍需放得进箱子 |

想简单固定备50轮：REQUEST_MODE="crafts"，FIXED_CRAFTS=50。想按15秒产能备料：保持seconds，BUFFER_SECONDS=15。

每个请求箱都会请求相同数量，不要乘组内机器数。对于需要大量原料的配方，注意物品堆叠大小与箱子容量。

## 子组：配方兼容与缓存

| 参数 | 默认 | 用途 |
|---|---|---|
| FLUID_INPUTS | {} | 真正接好的输入流体名称->true |
| FLUID_OUTPUTS | {} | 真正接好的输出流体名称->true |
| FLUID_RECIPE_ALLOWLIST | {} | 空表按流体名称筛选；非空时额外限制流体配方 |
| RECIPE_OVERRIDES | {} | 目标物品内部名->指定配方内部名，只影响该目标 |
| RECIPE_BLOCKLIST | {} | 不允许使用的配方内部名->true |
| ALLOW_ALTERNATE_SEARCH | false | 默认不扫描全配方；开启后同名配方不适用时查替代配方并缓存 |
| ALLOW_MULTI_PRODUCT | false | 是否允许多产物配方；开启后自行处理副产物 |
| CACHE_SECONDS | 60 | 配方查询结果复用时间；R立即清缓存 |
| MAX_CHECKED_TARGETS | 200 | 子组接受目标品种数上限 |
| MAX_NEW_LOOKUPS_PER_POLL | 4 | 每轮最多新查几种配方；品种多时分轮处理 |
| STATE_VERSION | 201 | 状态结构版本（201：任务增加最低缺口记录） |

`RECIPE_OVERRIDES`例如 `{["某物品内部名"]="某配方内部名"}`，不写#或~。黑名单是物品级；配方黑名单是工艺级，不要混淆。

## 推荐先用的配置

先不改调度时间，默认值开始：每秒轮询、15+15秒无进展跳过、60秒冷却、无强制时间片、10秒产能缓存。

若物流距离很长，先加BUFFER_SECONDS和STARTUP_GRACE_SECONDS。若成品极慢，SLOW_RECIPE_FACTOR会延长等待，也可调整。若希望少一个就补，把主START_RATIO改1.0。若其他目标长期等不到，可设置MAX_RUN_SECONDS=120。
