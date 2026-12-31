# V3参数调整说明

所有用户可调参数集中在主控、普通组、润滑油组代码开头的 `local C = {...}`。V3.1.1 升级到 V3.2.0 时仅替换对应子组代码并保存。新版本自动重建状态，不需要操作任何信号。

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
| MIN_RUN_SECONDS | 10 | 给首批观察和时间片设下限，不阻止补够/拉黑/暂停后的立即停止 |
| STARTUP_GRACE_SECONDS | 30 | 搬料宽限；无首次产出时总等待至少宽限+无进展窗口 |
| SHORTAGE_GRACE_SECONDS | 15 | 运行中固体不足整组一轮时，连续等多久允许切到齐料任务。至少保护一轮理论制作时间 |
| STALL_SECONDS | 30 | 连续多久没有本组制作进展才考虑让位。无机器反馈时参考缺口新低 |
| SLOW_RECIPE_FACTOR | 3 | 无进展窗口至少单次理论制作时间的3倍 |
| COOLDOWN_SECONDS | 60 | 首批无进展或齐料停滞让位后的冷却时长。若排空时恢复旧单，撤销这次惩罚 |
| MAX_RUN_SECONDS | 180 | 有其他齐料任务才轮换，至少等完慢配方保护时间。0 关闭时间片 |
| MAX_RETRY_FACTOR | 4 | 首件超时让位后搬料宽限倍数的上限，也限制实测到货间隔对观察时间的延长 |
| PICKUP_SECONDS | 120 | 读不到完整配送信息时，若库存下降符合首批请求，延长等待到运行第几秒 |
| DELIVERY_SECONDS | 300 | 排队、首次有效派送的各自等待窗口，也是连续两单无进展后新单的最低观察时长 |
| ACTIVE_SAMPLE_SECONDS | 5 | 正常完工后隔几秒再读设备。临近轮换、缺料、未出首件等情况仍按轮询周期读取 |
| WIRE_LIMIT | 128 | 每种颜色检查的连接点上限，含 Moon 自身及内部连接。超限只忽略该线设备反馈 |
| SPREAD_GROUPS | true | 首次从 uid 对应的位置开始轮询，减少多组同步抢料。false 从排序首项开始 |
| SELECTION_MODE | round_robin | 轮流挑；largest_deficit优先最大件数缺口，并非按价值或比例 |

本组机器计数增加才确认完工，制作进度只认同一件的新高。取不到机器数据时使用本单最低缺口估计进展，首批窗口仍有效。没有可执行替代任务时继续等料，停滞后每箱保留一套。达到窗口上限只表示允许重新选单。

## 子组：请求缓存

| 参数 | 默认 | 用途 |
|---|---|---|
| REQUEST_BOXES | 1 | 优先自动计数。读不到现有请求箱时使用这个备用值。需求向上取整，原料向下取整，每箱都够一套才接新单 |
| NORMAL_ROUNDS | 3 | 多箱组每箱少于这个轮数时降低选单优先级，并先预备一套 |
| PLENTY_ROUNDS | 10 | 每箱达到此轮数时优先选单 |
| MAX_SUPPLY_SKIPS | 3 | 可做订单实际被跳过的次数上限，达到时提高优先级 |
| PRIME_SECONDS | 5 | 预备时 A 为零。若仍无一箱齐料且有可用配送，最多再等 STARTUP_GRACE_SECONDS。设 0 取消预备 |
| REQUEST_MODE | seconds | 按秒备料；crafts按固定次数备料 |
| BUFFER_SECONDS | 10 | 约覆盖多少秒理论产能 |
| FIXED_CRAFTS | 20 | crafts模式的固定备料轮数 |
| SPEED_MULTIPLIER | 1.0 | 实际速度除以该品质基础速度；插件/塔加速请估计填写 |
| MIN_REQUEST_CRAFTS | 5 | 产能缓存下限；余量、库存或单项限额不足时可降到一轮 |
| MAX_REQUEST_CRAFTS | 200 | 缓存最多几轮，可自行调大 |
| MAX_REQUEST_PER_ITEM | 2000 | 每种原料请求上限，但至少满足一轮配方；总物品仍需放得进箱子 |

想简单固定备50轮：REQUEST_MODE="crafts"，FIXED_CRAFTS=50。想按15秒产能备料：保持seconds，BUFFER_SECONDS=15。

同一组各箱收到相同数量。脚本会按从红线上识别到的请求箱数分摊，不会主动改箱子或接线。对于需要大量原料的配方，注意物品堆叠大小与箱子容量。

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
| STATE_VERSION | 320 | 升级时自动重建任务、设备快照与计时，避免沿用旧逻辑状态 |

`RECIPE_OVERRIDES`例如 `{["某物品内部名"]="某配方内部名"}`，不写#或~。黑名单是物品级；配方黑名单是工艺级，不要混淆。

## 默认行为

正常首单按约 10 秒产能请求。低储备多箱或派单前确认运力耗尽时先领一套。先前已发出的订单不会仅因机器人变忙而缩小。首次观察默认至少 60 秒，实际出货后持续缺料可缩短至 15 秒，慢配方、有效配送、到货交接或真实制作进度仍有保护。默认轮换时间片为 180 秒。所有计时按游戏 tick 计算。
