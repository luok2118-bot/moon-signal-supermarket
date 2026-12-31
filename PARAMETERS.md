# V3参数调整说明

所有用户可调参数集中在主控、普通组、润滑油组代码开头的 `local C = {...}`。改参数后点击Save；涉及配方兼容的修改，再给该组输入绿R=1后撤销。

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
| STATE_VERSION | 300 | 状态结构版本，普通调参无需改 |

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
| STARTUP_GRACE_SECONDS | 30 | 搬料宽限；无首次产出时总等待至少宽限+无进展窗口 |
| SHORTAGE_GRACE_SECONDS | 15 | 运行中固体不足整组一轮时，连续等多久允许切到齐料任务。至少保护一轮理论制作时间 |
| SHORTAGE_LIMIT_SECONDS | 60 | 连续缺料的等待上限，至少等同上述宽限。普通无进展超时可提前终止 |
| STALL_SECONDS | 30 | 连续多久缺口不下降判为无进展 |
| SLOW_RECIPE_FACTOR | 3 | 无进展窗口至少单次理论制作时间的3倍 |
| COOLDOWN_SECONDS | 60 | 固体足够却无进展时的冷却时长。实际缺料则在补齐后重新参选 |
| MAX_RUN_SECONDS | 180 | 有其他齐料任务才轮换，至少等完慢配方保护时间。0 关闭时间片 |
| MAX_RETRY_FACTOR | 4 | 首件超时让位后搬料宽限倍数的上限，也限制实测到货间隔对观察时间的延长 |
| SPREAD_GROUPS | true | 首次从 uid 对应的位置开始轮询，减少多组同步抢料。false 从排序首项开始 |
| SELECTION_MODE | round_robin | 轮流挑；largest_deficit优先最大件数缺口，并非按价值或比例 |

只有刷新本次任务的最低缺口才算进展。外部消耗引起的高位抖动不会反复延长观察。断料计时独立于公共库存进展。无替代任务也会在超时后停料。正在补库的物品暂时不能供给其他配方。

## 子组：请求缓存

| 参数 | 默认 | 用途 |
|---|---|---|
| REQUEST_BOXES | 1 | 同一组请求红线上的实际箱数。按箱平分。需求向上取整，原料向下取整，每箱都够一套才接新单 |
| REQUEST_MODE | seconds | 按秒备料；crafts按固定次数备料 |
| BUFFER_SECONDS | 10 | 约覆盖多少秒理论产能 |
| FIXED_CRAFTS | 20 | crafts模式的固定备料轮数 |
| SPEED_MULTIPLIER | 1.0 | 实际速度除以该品质基础速度；插件/塔加速请估计填写 |
| MIN_REQUEST_CRAFTS | 5 | 产能缓存下限；余量、库存或单项限额不足时可降到一轮 |
| MAX_REQUEST_CRAFTS | 200 | 缓存最多几轮，可自行调大 |
| MAX_REQUEST_PER_ITEM | 2000 | 每种原料请求上限，但至少满足一轮配方；总物品仍需放得进箱子 |

想简单固定备50轮：REQUEST_MODE="crafts"，FIXED_CRAFTS=50。想按15秒产能备料：保持seconds，BUFFER_SECONDS=15。

同一组各箱收到相同数量。建议一机一箱，按实际箱数填写，不要手动放大缓存。对于需要大量原料的配方，注意物品堆叠大小与箱子容量。

## 子组：配方兼容与缓存

| 参数 | 默认 | 用途 |
|---|---|---|
| FLUID_INPUTS | 普通组 {}，润滑油组 {["lubricant"]=true} | 真正接好的输入流体名称->true |
| FLUID_OUTPUTS | {} | 真正接好的输出流体名称->true |
| FLUID_RECIPE_ALLOWLIST | {} | 空表按流体名称筛选；非空时额外限制流体配方 |
| RECIPE_OVERRIDES | {} | 目标物品内部名->指定配方内部名，只影响该目标 |
| RECIPE_BLOCKLIST | {} | 不允许使用的配方内部名->true |
| ALLOW_ALTERNATE_SEARCH | false | 默认不扫描全配方；开启后同名配方不适用时查替代配方并缓存 |
| ALLOW_MULTI_PRODUCT | false | 是否允许多产物配方；开启后自行处理副产物 |
| CACHE_SECONDS | 60 | 配方缓存秒数，至少覆盖扫描一轮的时间；R立即清缓存 |
| MAX_CHECKED_TARGETS | 200 | 子组接受目标品种数上限 |
| MAX_NEW_LOOKUPS_PER_POLL | 4 | 每轮最多新查几种配方；品种多时分轮处理 |
| STATE_VERSION | 302 | 更新后重建任务，加入断料计时和缺料诊断 |

`RECIPE_OVERRIDES`例如 `{["某物品内部名"]="某配方内部名"}`，不写#或~。黑名单是物品级；配方黑名单是工艺级，不要混淆。

## 推荐先用的配置

先填 REQUEST_BOXES、机器、表面和流体。默认每秒检查、快配方断料 15 秒可让位、持续缺料 60 秒停料、齐料首次 30+30 秒无进展停机、60 秒冷却、180 秒时间片、10 秒缓存。若运距较长，按实测首趟配送时间调整 SHORTAGE_GRACE_SECONDS、SHORTAGE_LIMIT_SECONDS 和 STARTUP_GRACE_SECONDS。若希望少一个就补，把主 START_RATIO 改成 1.0。
