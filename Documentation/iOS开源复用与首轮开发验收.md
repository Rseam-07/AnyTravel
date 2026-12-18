# AnyTravel iOS 开源复用与首轮开发验收

2026 年 12 月 15 日 · 仅 iOS · 分支 `codex/ios-foundation` · [审查基线 9f7520e](https://github.com/Rseam-07/AnyTravel/tree/9f7520ec1b440de870061e90242a258de248a9bc)

**建议保留现有 SwiftUI 和 MapKit 界面，先把“说一句话改行程、核对价格、导出同一份行程”做可靠。** 本轮直接引入一个 Excel 写入库，移植一段路线优化算法，修复了构建、对象释放时的崩溃和几类可能误改行程的错误。没有更换界面框架，没有改动服务端或部署线上服务。

目前最影响上线的是**价格能否对应同一日期、人数和商品，以及来源是否允许展示和分享**。已单独验证一条铁路线路能拿到票价；12 月 18 日新增的 TourMind 与 RouteAnyDay 航班直连各取得一组去程报价，详见[价格渠道](#价格渠道)。现阶段可以试用编辑与导出，尚不能把预算当作可成交总价。

## 在 iPhone 上怎么验收

1. 试着输入“从上海出发，两个人去苏州玩 4 天，优先高铁，酒店每晚不超过 600 元，帮我规划”。检查目的地、天数、人数和每晚限价。补上出行日期后再看报价。无明确日期也能先导出计划。
2. 在一个至少三天的北京行程里，放置第一天的故宫博物院、第二天的颐和园和另一站，第三天留一个可调整的上午。输入“把第二天下午的颐和园挪到第三天上午，故宫时间不动，酒店每晚不超过500元。”检查故宫时间、天数、人均预算、酒店选择均保持不变。住宿筛选上限应变为 500 元。撤回应一起还原站点和筛选。
3. 如果景点已锁定、存在重名、移走会留下空日、目标上午排不下或后半句含未支持的约束，检查原行程是否保留。“删除北海公园”也走单站删除检查。
4. 在“导出与分享”里选“导出 Excel 行程和预算表”。打开“旅行预算”修改蓝色金额，检查合计、人均、已确认支出和余额。“每日行程”可核对各日的时间、安排和地点。完整 PDF 用于阅读，日历文件需要出行日期。

第 2 步使用构造好的行程做过自动化回归。自然语言生成的真实候选点与日期会变化，未宣称从第 1 步到第 4 步已在真机上连贯跑通。

## 本轮代码

| 工作 | 本轮改动 | 验收边界 |
| --- | --- | --- |
| 构建与稳定性 | [行程条件](../AnyTravel/Features/Planner/TripConditionsView.swift)和[规划面板](../AnyTravel/Features/Planner/PlannerPanel.swift)改用显式读写绑定，避开本机 Swift 编译器生成代码时的崩溃。[行程存储](../AnyTravel/Persistence/TripStore.swift)与[助手配置](../AnyTravel/Services/AssistantSettingsStore.swift)显式指定非隔离析构，解决测试退出时的崩溃。托管服务地址可在测试里隔离 | 最低系统仍为 iOS 17，在 iOS 26.3.1 模拟器验收 |
| 自然语言与编辑可靠性 | [本地解析器](../AnyTravel/Services/PlannerIntentParser.swift)、[助手动作校验](../AnyTravel/Services/TravelAssistantClient.swift)和[行程编辑](../AnyTravel/Features/Planner/PlannerViewModel.swift)分开判断第几天与总天数、房价上限与人均预算。跨天/同日时段移动与景点替换先校验[日程](../AnyTravel/Services/CompletePlanBuilder.swift)再整组应用，复用锁定和一次撤回；异步助手等待期间若用户已改行程，旧回复自动丢弃并把原话退回输入框 | 支持第 1 至 7 天，目标上午、下午、指定时刻（如“下午2点半”“10:15”）或未指定时段，以及单站替换与多候选澄清。多站联动与任意多轮指代还需扩展 |
| 线路 | [RoutePlanner](../AnyTravel/Services/RoutePlanner.swift) 在自动排好的 3 至 20 站中尝试翻转一段顺序。保留首站，不跨越餐饮、夜游及已知开放约束，仅在几何距离缩短超过 1 米时接受 | 这一步只减少明显折返。道路、换乘与拥堵要由实际路线耗时验证，不能承诺全局最优 |
| 门票 | [报价客户端](../AnyTravel/Services/PricingBackendClient.swift)按出发日加各日序号查询，同时最多两个日期。校验景点 ID、返回的适用日期与商品类型，兼容带毫秒时间。改期、跨天重排、重载旧存档会清掉不再可靠的票价 | 非零价格必须明确为入园票，旧格式仅兼容零元。官方政策记参考价，套餐不充当门票。当前仅接收能精确表示为整数人民币的门票金额，小数票价、多币种仍待支持 |
| 导出 | [TripWorkbook](../AnyTravel/Services/TripWorkbook.swift) 复用[同一行程快照](../AnyTravel/Services/PlanExportService.swift)，后台写入 XLSX，成功后替换文件，用户和渠道文本按字符串写入。保留原 PDF、ICS 和系统分享 | 金额为全员口径。改人数只会影响人均分摊和预算上限，不会重新向渠道询价。已确认支出按导出时的费用来源统计 |
| 交互与流畅度 | 保留原地图和面板，路线与查价可并行。切日或修改路线后，过期请求成功和失败都不能覆盖新结果。选择酒店时门票可独立返回。缓存路线直接显示 | 首次收到线路时立即显示首批，最多 6 批、间隔 90 毫秒。取消首段放大再回到全图的镜头往返。已手动移图或开启减弱动态效果时一次显示。450 毫秒是最大计划等待之和，不含网络、渲染与系统调度 |

## 12 月 16–18 日补强

- **目的地解析在线优先**　`MapSearchService.resolveDestination` 先用 MapKit 地址检索，并用独立定位（内置知识坐标或后端地理编码）交叉验证；内置知识只用于消歧，不再把内置地点直接当作搜索结果。解析结果携带 `timeZone`，地点携带 `retrievedAt`。高德/OSM 回退会校验返回坐标系与来源并标注（OSM 结果显示 `© OpenStreetMap contributors`）。
- **路线与接驳**　新增 [MapRoutingService](../AnyTravel/Services/MapRoutingService.swift)：MapKit 路线按出发/到达日期请求；公交只有预计用时、没有几何时返回 `mapETA` 且不画线；步行/驾车在 MapKit 失败时回退 Valhalla 公开实例（`openStreetMap`），用 Polyline 5.1.0 解码并校验形状端点与起终点距离。车站—住处接驳复用同一路由服务。
- **国内行程可行性**　[TourismPlanningPolicy](../AnyTravel/Services/TourismPlanningPolicy.swift) 内置 31 条沪苏杭京场馆常规营业时段（含繁体变体）、周一闭馆与实名预约标记，另为 21 个亚洲代表场馆补充常规开放时段、预约提示与首尔宫殿的周中闭馆（景福宫周二、昌德宫周一）；按目的地时区计算计划日期；亲子/长辈/无障碍同行会加长停留并增加换乘缓冲；地图实测分段耗时进入时间线；返程加入跨站提醒与进站截止边界；冲突时给出具体站点与调整建议，评估卡与时间线同时高亮。
- **航班直连**　新增 [LiveFlightSearch](../AnyTravel/Services/LiveFlightSearch.swift)：只读调用 TourMind 技能接口与 RouteAnyDay 公共 REST 接口，校验机场三字码、日期、人数、币种、直飞与时长，RouteAnyDay 仅接受 `routeanyday.com/go/` 跳转链接；两家来源与后端、12306、飞猪、去哪儿一起并入交通报价合并。对应许可证已随 App 打包。
- **自然语言解析**　`PlannerIntentParser` 支持房间数、明确指定的景点名（`requestedPlaces`）、更稳健的出发地/目的地/删除与日期解析，不再依赖城市词表；助手等待期间的过期响应或本地回退不会覆盖用户已做的修改。
- **酒店选中项复查**　`RollingGoDirectClient.hotelDetail` 调用 RollingGo 的 `getHotelDetail`，按所选入住/离店日期、成人数与房间数取回房型、含税总价、库存与退改摘要；响应日期或酒店编号不一致直接拒绝，非 CNY、无价格或售罄房型不展示。`AccommodationOption` 保留 `providerHotelIDs`，选中住处后可点“核对所选住处的房型与总价”，切换住处或改日期会清空旧结果。当前构建没有 RollingGo 密钥，**只用固定响应做了单元测试，没有联网验收真实房型价格**。
- **预算对比动作**　费用页在已选住处或交通存在更便宜的可比选项时，列出“换更省的住处/去程/返程交通”建议与预计节省金额，可一键改选并纳入整次可撤回；锁定或已确认预订的选择不会出现在建议里。金额沿用当前口径（渠道总价、每人价×人数、每晚价×晚数×房间数）。
- **天气风险**　新增 [TripWeatherService](../AnyTravel/Services/TripWeatherService.swift)，按目的地坐标和行程日期请求 Open-Meteo（仅未来 16 天，超出不编造）；行程页在当天日程上方显示天气、温度与降水概率，降水或降雨类天气会提示优先室内并留出调整余地，但不会自动改动行程。接口形状已用一次真实请求核对（2026-12-18，苏州）。
- **分享内容说明与费用开关**　导出菜单新增“导出包含费用与预算”开关（默认开启）与“分享内容说明”页：关闭后 PDF 省略费用页、Excel 只保留“每日行程”表，日历文件本来就不含费用；说明页同时写明预订备注、订单尾号与 API Key 不会写入导出文件。
- **数据与隐私页**　设置里新增“数据与隐私”页，说明本机保存的内容（行程、历史版本、最近删除、预订备注与实付金额、钥匙串中的自定义模型密钥）、会离开设备的数据（报价查询条件、助手上下文与最近 3 轮对话、天气坐标、地图检索），以及删除与导出行为；并提供二次确认的“清除本机旅册与最近删除”（`TripStore.clearAll`）。
- **自动草稿验证边界**　自动草稿只做了单元测试（恢复、保存清草稿、丢弃）；它新增的首页恢复卡片尚未加入界面自动化，且本轮界面套件因宿主 `kAXErrorAPIDisabled` 未跑成。
- **地点备注**　`TravelPlace.note` 支持为站点写/改/清空备注（最多 300 字，可随行程编辑撤销）；备注会出现在时间轴以及 PDF、Excel、日历的详情中，但不进入报价查询或助手上下文。
- **自动草稿**　新增 [PlannerAutosaveStore](../AnyTravel/Persistence/PlannerAutosaveStore.swift)：规划进入 ready 后，行程或选择发生变化约 0.9 秒后把当前方案写到本机单独的 autosave 文件（含行程、住处/交通选择、预订与锁定）；保存进旅册、重置或载入其他行程会清掉草稿。下次启动若发现草稿，首页会提示“上次还有一份未保存的行程”，可继续（不视为已保存行程）或丢弃。单元测试环境与 `--ui-test-ready` 不自动写入。
- **界面回归补强**　新增 4 项界面测试覆盖出发检查单、最近删除恢复、数据与隐私页和分享内容说明；其中删除恢复用例发现了“旅册只剩最近删除时被空状态遮住”的问题并已修复。
- **最近删除**　删除已保存的行程不再立即清除，而是进入本机“最近删除”（保留 30 天，超期加载时隐藏），旅册里可恢复或彻底删除；旧旅册文件没有 `deletedAt` 字段时仍按原样读取。
- **出发检查单**　行程页顶部汇总待办数量，可打开检查单查看日期、去程/返程交通、住处、门票与预约、费用口径。交通与住处只有用户主动标记“已确认预订”才显示为已备，查到报价不等于已预订；交通、住处和门票可标记“暂不需要”（存于 `TripLogistics.checklistSkips`，只影响清单，不删除行程内容）。
- **节奏调整保护锁定行程**　`PlanPacingService.makeRelaxedItinerary` 支持最大天数限制；存在锁定或已确认的交通与预订时，`relaxCurrentPlan` 不再为了松弛而延长天数或清空返程选择，只在当前天数内重排，并说明仍拥挤的部分可在路线编辑器取舍。
- **多轮对话上下文**　iOS 把最近 3 轮用户/助手消息作为 `context.history` 随请求发送（重置、切换行程时清空）；后端 `validateAssistantRequest` 只接受 user/assistant 角色、每条截断 500 字、最多 6 条，并把历史作为独立消息交给 Workers AI 或 OpenAI 兼容模型，当前请求里不再重复携带历史。本地规则回退不使用历史。后端改动尚未部署到线上，且当前没有可用模型密钥，**真实多轮指代的解析质量尚未验收**。
- **版本历史**　`TripStore.save` 在同一行程内容变化时把原内容存为 `SavedTripVersion`（最多 5 个；重复保存相同内容不新增）；旅册行右滑“历史版本”可查看并恢复，恢复前的内容也会保留为可回退版本。
- **界面**　时间线显示冲突原因与调整建议，路段待查时可重查，点击路段打开地图导航；地点卡显示来源与检索时间；OSM 数据出现时显示署名。

**验证（2026-12-18）**　在 iPhone 17 模拟器（iOS 26.3.1）执行单元测试 143 项（加入酒店房型核价、亚洲场馆时段、版本历史、节奏保护、对话历史、出发检查单、天气、预算建议、最近删除、隐私页与导出费用开关后），其中 6 项联网用例按默认配置跳过，0 失败；Backend 77 项测试通过；界面测试 23 项，其中 2 项联网用例跳过，0 失败（新增出发检查单、最近删除恢复、数据与隐私页、分享内容说明 4 项）。另行开启 3 项新联网用例：RouteAnyDay 宁波→天津直飞取得 3 条报价（2 人总价 ¥840）通过；TourMind 上海→广州去程取得 12 条报价（1 人 ¥608.23 起）通过，返程无直飞报价；在线城市与街道路线用例中潮州通过（7 处 Apple Maps 地点，一段 3,444 米/58 分钟路线）；名古屋与釜山在补入内置亚洲目的地后能正确解析坐标与时区，但当前网络下 MapKit 对海外城市的在线地点搜索结果不足，已改为在在线结果不足时回退到标注“AnyTravel 目的地资料（非实时）”的内置候选。补入第二批东南亚城市后，曼谷与新加坡同样通过（各 28 处候选、1,553 米/19 分钟与 2,035 米/25 分钟的 OpenStreetMap 道路路线）。联网结果随日期与渠道变化，只代表当次查询。

## 直接采用的开源代码

| 上游固定版本 | 采用方式 | 选择依据 |
| --- | --- | --- |
| [jmcnamara/libxlsxwriter](https://github.com/jmcnamara/libxlsxwriter/blob/282500e0b792d2f8d26d21e75c077ee9a102db60/Package.swift) · v1.2.5 · [FreeBSD 两条款及附带声明](https://github.com/jmcnamara/libxlsxwriter/blob/282500e0b792d2f8d26d21e75c077ee9a102db60/License.txt) | Swift Package Manager 精确锁版，[工程定义](../project.yml)与[解析锁文件](../AnyTravel.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)一致。Swift 直接调用其 C API | 已实现工作表、样式、冻结窗格、公式与离线预览值。无需自行维护 Excel 的 XML 和 ZIP 格式 |
| [AaronShawn/trip-optimizer](https://github.com/AaronShawn/trip-optimizer/blob/53f81521126968d27494b85c29c418f07ea72f32/scripts/trip_opt.py#L253) · `53f8152` · [MIT](https://github.com/AaronShawn/trip-optimizer/blob/53f81521126968d27494b85c29c418f07ea72f32/LICENSE) | 把 `_two_opt` 的区间翻转搜索移植为 Swift，在现有排序后执行 | 适合小规模单日顺序调整，距离矩阵只算一次。没有带入 Python 运行时、整套求解器或外部数据 |

[libxlsxwriter 声明](../AnyTravel/Resources/libxlsxwriter-LICENSE.txt)与[路线算法声明](../AnyTravel/Resources/trip-optimizer-LICENSE.txt)均已进入构建出的 App，并与上述版本的原件按字节比对。AnyTravel 自身沿用 [MIT](../LICENSE)。开源代码许可和渠道数据使用权需要分开核对。

## 其他 GitHub 候选

本轮对 23 个仓库做了本地源码或清单核查，含上面两个实际采用的项目。以下链接固定到审查时的提交。检查深度按用途区分，未逐个部署。另查了两个旅行渠道工具，见后面的机票和景区说明。

| 项目与许可 | 可参考的具体部分 | 本轮决定 |
| --- | --- | --- |
| [drfccv/lvji-travel](https://github.com/drfccv/lvji-travel/blob/c6330958a5d38e59fe66908cdd20b5f9320aa319/app/api/trips/%5Bid%5D/operations/apply/route.ts) · Apache-2.0 | 变更请求附带基础版本和幂等键，冲突返回 409 | 已在 `PlannerViewModel` 接入编辑基线版本检查（`AssistantEditBaseline`），用户等待期间已改动行程时丢弃旧回复并回填原句 |
| [xiaojiune/TravelPal](https://github.com/xiaojiune/TravelPal/blob/16c201e61102681c934f02c87e4f7a30c4e15ff5/backend/agent/tools/plan/remove.py) · MIT | 删除单站时区分局部调整和整程重排 | 复用 AnyTravel 已有的单站操作。后续支持用户明确提出的整程重排 |
| [Lagom-TA/JourneyPilot](https://github.com/Lagom-TA/JourneyPilot/blob/dfb91296a096bcb7d4af2d9c975a2639d5fddeed/backend/travel_agent/integrations/flights/duffel.py) · MIT | 从航班报价解析总额、行程分段与时长 | 借鉴字段和失败处理，不引入其服务端运行环境 |
| [google/or-tools](https://github.com/google/or-tools/blob/618e6c82319df4c841833828dcc9d1d0a5aa9b02/ortools/routing/samples/vrp_time_windows.py) · Apache-2.0 | 有开放时间约束的车辆路径示例 | 多城、多预约时再与当前算法对比可行率和耗时 |
| [scenee/FloatingPanel](https://github.com/scenee/FloatingPanel/blob/de51f81e938d0a04a073582c69f13eaae10dc7cb/Examples/Maps-SwiftUI/Maps/FloatingPanelContentView.swift) · MIT | 地图浮层与滚动列表交接手势 | 保留现有面板。真机复现拖动冲突后可用此例做对照 |
| [groue/GRDB.swift](https://github.com/groue/GRDB.swift/blob/ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d/GRDB/Migration/DatabaseMigrator.swift) · MIT | 数据库迁移和版本管理 | 现有本地行程存储先修稳，等需要检索大量历史版本再迁移 |
| [OneBusAway/otpkit](https://github.com/OneBusAway/otpkit/blob/0046000b3337d93f013838e4607d237340aab340/Package.swift) · Apache-2.0 | OpenTripPlanner 客户端 | 此版本要求 iOS 18，还需可用的交通路网服务 |
| [RollingGo-AI/rollinggo-hotel-mcp](https://github.com/RollingGo-AI/rollinggo-hotel-mcp/blob/75c65f0df7440d1ef1ed4b31bd4222d9f85bd5ea/rollinggo_hotel_mcp/tools/hotel_detail.py) · MIT | 酒店 ID、入住日期、房数、儿童年龄与详情查询 | 已有酒店搜索，下一步补选中房型的总价、税费、退改和二次核价 |
| [Joooook/12306-mcp](https://github.com/Joooook/12306-mcp/blob/1e53038d0668c53e0aa3769b7bde35f960e91e6e/src/index.ts#L688) · MIT | `extractPrices` 区分席别、价格与折扣，另有中转查询 | 对照现有铁路客户端设计测试。开源工具本身不提供官方分销授权 |
| [duffelhq/duffel-api-javascript](https://github.com/duffelhq/duffel-api-javascript/blob/ca39030cfd5ea92588e021bce0df4a55ed3fa9a1/src/booking/OfferRequests/OfferRequests.ts) · MIT | 官方航班询价 SDK | 接入前先确定业务模式和数据授权 |
| [amadeus4dev/amadeus-node](https://github.com/amadeus4dev/amadeus-node/blob/c4f00ea7929571dd6dabfb66bbf7fc140d821ce4/src/amadeus/namespaces/shopping/flight_offers_search.js) · MIT | 航班报价请求结构 | 仅作字段参考，未验证可申请的生产权限与境内覆盖 |
| [xiaonie7/FlightTicketMCP](https://github.com/xiaonie7/FlightTicketMCP/blob/fa54a86d3cb320dcacf04342a3fc2fccdabe5d80/flight_ticket_mcp_server/tools/flight_search_tools.py) · MIT | 携程网页航班列表解析依赖页面元素 | 页面变化会影响结果，不再叠加同类采集依赖 |
| [huanchong-99/Go-Home](https://github.com/huanchong-99/Go-Home/blob/c08702ae7d1b6818ce932ab0ac649f548f40dfc4/route_calculator.py) · 根目录未见许可 | 航班与列车直达、换乘组合枚举 | 只参考场景，不复制代码 |
| [damuellen/xlsxwriter.swift](https://github.com/damuellen/xlsxwriter.swift/blob/5f581ad5194e7e7cd1c6f04e98c99f42c4a347e3/Package.swift) · 见[许可](https://github.com/damuellen/xlsxwriter.swift/blob/5f581ad5194e7e7cd1c6f04e98c99f42c4a347e3/License.txt) | 封装同一个底层库，清单引用上游 main | 直连固定版本更容易复现 |
| [3973770/SwiftXLSX](https://github.com/3973770/SwiftXLSX/blob/6414cb5f3827a99bfcde2a26f2ecb2c0a35b4982/Package.swift) · 根目录未见许可 | 依赖 ZipArchive | 未引入 |
| [miolabs/SwiftXLSXWriter](https://github.com/miolabs/SwiftXLSXWriter/blob/965448d2e187f721451d5e8c71168d04366b7116/Package.swift) · 根目录未见许可 | 清单以 macOS 与 Homebrew 系统库为基础 | 未引入 |
| [cristianmarcu/tripmate-ios](https://github.com/cristianmarcu/tripmate-ios/blob/843449f7dbb37af156e7c91a03b21279712974b0/TripMate/Features/Inspiration/AITravelIdeaService.swift) · 根目录未见许可 | 灵感模板 | 无法替代结构化编辑流程 |
| [liketrek/TREK](https://github.com/liketrek/TREK/blob/b97d3b49042e5c031209817565166ecee6ff2e6d/client/src/components/Assistant/cards/budget/ExpensesCard.tsx) · AGPL-3.0 与 [1sdv/TripStar](https://github.com/1sdv/TripStar/blob/99a39153447f5b63d71a4a089e7c3be49c6ac612/backend/app/agents/trip_planner_agent.py) · GPL-2.0 | 费用卡片与规划代理 | 只看工作流，本轮不复制或链接其代码 |
| [apple/swift-algorithms](https://github.com/apple/swift-algorithms/blob/c7ad20f895b0b5548a79cb80013dfb669de8a40f/Package.swift) 与 [apple/swift-collections](https://github.com/apple/swift-collections/blob/c33ed4ebffe1a598ab71ea1fe0be6d397d1180d0/Package.swift) · Apache-2.0，含 Swift 例外 | 序列操作和集合 | 当前规模仅需标准库，不新增依赖 |

## 价格渠道

**2026 年 12 月 14 日服务抽样**使用仓库[默认服务配置](../Config/ServiceDefaults.json)，样本为上海到北京，12 月 18 日至 20 日、两位成人、一间房。以下是当次查询记录，未下单，也没有用成交订单复核。服务端返回的数量不能外推到其他日期和目的地。

| 类别 | 实际观察 | 下一步与展示规则 |
| --- | --- | --- |
| 酒店 | 传入查询大小 10，服务合并返回 40 个候选，其中 30 个由来源标为实时 | 先沿用 [RollingGo 直连客户端](../AnyTravel/Services/RollingGoDirectClient.swift)与既有服务。列表起价与指定入住条件的房型含税总价分栏；已接入 `getHotelDetail` 对选中住处做房型/总价二次核价，但尚无可用密钥做真实联网验收。亚洲酒店补充渠道可评估 [Booking Demand API 的合作方前提](https://developers.booking.com/demand/docs/getting-started/prerequisites) |
| 火车票 | 16 个带价格的铁路候选 | 用 [12306 客户端](../AnyTravel/Services/Railway12306DirectClient.swift)复核日期、车次、车站、席别、余票和单人价。票价与可售库存分开。周边国家铁路需要另验，国内查询结果不能代替境外数据 |
| 机票 | 12 月 14 日服务查询没有得到可采信的航班价；12 月 18 日新增的 [TourMind 与 RouteAnyDay 直连](../AnyTravel/Services/LiveFlightSearch.swift)分别取得上海→广州 12 条（1 人 ¥608.23 起）与宁波→天津 3 条（2 人总价 ¥840）直飞报价 | **机票实时价仍只按单次样本记录，未做跨日期/跨航线验收**。保留已有[飞猪](../AnyTravel/Services/FliggyFlightDirectClient.swift)和[去哪儿](../AnyTravel/Services/QunarFlightDirectClient.swift)路径。航段、税费、行李额、票种和报价时效缺失时不标可成交。直连测试条件见下文 |
| 景区 | 12 月 19 日故宫返回成人票政策信息，颐和园返回关联商品，天坛公园缺结果 | 故宫只记政策参考。颐和园的关联商品不计入单门票，天坛公园保留待查。儿童、老人、联票、场次及预约状态分别核对 |

**可继续试接的来源**

- 航班参考价可看 [travelpayouts-mcp 的查询实现](https://github.com/theYahia/travelpayouts-mcp/blob/9cc3a5614480515e7d981605f56c44619e4bf4aa/src/tools/flights.ts#L5-L30)和 [MIT 许可](https://github.com/theYahia/travelpayouts-mcp/blob/9cc3a5614480515e7d981605f56c44619e4bf4aa/LICENSE)。[Aviasales 数据说明](https://support.travelpayouts.com/hc/en-us/articles/41495676976146-How-fresh-is-Aviasales-Data-API-data-and-how-long-can-I-cache-it)说明 `prices_for_dates` 取最近 48 小时发现的价格。候选用途是显示注明采集时间、原币和换算依据的预算参考。境内航线命中率尚未测试。
- [Duffel 协议第 2.5(d) 条](https://duffel.com/services-agreement)限制聚合搜索，多源应用例外涉及结构化数据与预订功能。当前以规划、比价和跳转为主，暂缓接入。因[沙盒价格不代表真实票价](https://help.duffel.com/hc/en-gb/articles/4410085835282-Are-the-flight-prices-in-test-mode-sandbox-real)，不能用其验收价格。
- 国内景区应按来源核对展示、存储和导出范围。[携程门票活动分销平台公告](https://piaovip.ctrip.com/ttddist/home)对商品信息的缓存、离线和第三方展示有明确限制。引入此类来源前要在导出层按协议剔除受限内容，只保留允许分享的信息。当前未新增该分销数据源。
- 亚洲体验产品可参考 [Viator MCP 的排期代码](https://github.com/chrischall/viator-mcp/blob/e97371f9fdf6054a40cb92b8124b33e8196d319d/src/tools/availability.ts)。仓库声明 MIT，本次未核到独立许可文件，未复制。根据[合作分级](https://partnerresources.viator.com/travel-commerce/levels-of-access/)和[接口权限表](https://docs.viator.com/partner-api/technical/)，Basic 的排期查询与 Full 的实时可售核验有别，体验产品也可能含导游或接送。

生产前逐条登记供应商、适用地域、查询条件、报价时间、可缓存期限、是否允许离线导出与转发。长期供应商密钥留在受控服务。用户填入的实际支出单独保存，查询失败不覆盖已确认金额。当前导出使用现有费用来源和待核项，尚未实现逐供应商的导出许可过滤。

## 中国大陆与周边亚洲的开发顺序

[本地知识文件](../AnyTravel/Resources/DomesticGuideKnowledge.json)含 181 个城市条目，其中 143 个标为“中国”，共 1,354 处地点。12 月 18 日补入 19 个周边亚洲目的地（香港、澳门、东京、大阪、京都、奈良、名古屋、首尔、釜山，以及曼谷、清迈、普吉岛、新加坡、吉隆坡、槟城、巴厘岛、河内、岘港、胡志明市），并把 iOS/Android 的副本与 Web 快照同步（此前 iOS/Android 副本落后于 Web 的苏州地点更新）。逐条统计仍没有结构化的每周开放时间，亚洲场馆的开放与预约还需逐城核对。这个统计只描述随包数据，MapKit 在线搜到地点仍需验证开放时间和价格。

| 顺序 | 开发内容 | 完成标准 |
| --- | --- | --- |
| 1 · 编辑可靠性（本轮已落地核心闭环） | 异步助手请求对比用户编辑基线，变动后不覆盖新行程；支持目标上午/下午/指定时刻移动、单站替换与多候选澄清，先用日程构建器预演无冲突再整组应用 | 连续对话与拖动交错时旧回复不覆盖新行程，锁定站不被替换，一次撤回可恢复；后续继续扩展多站联动与跨轮代词指代 |
| 2 · 国内行程可行性（本轮已落地核心闭环） | 已为目的地绑定时区（`DestinationResolution.timeZone`），内置上海/苏州/杭州/北京代表性场馆的常规营业时间、周一闭馆与实名预约标记，把地图实测分段耗时、亲子/长辈/无障碍慢行缓冲与跨站换乘提醒纳入时间线和返程截止边界 | 已通过周一闭馆、越过闭馆时刻、返程错过进站截止及亲子慢行回归样例；冲突时在评估卡与时间线精确指出具体冲突站点并给出可选调整建议 |
| 3 · 实时报价（进行中） | 新增选中住处的 RollingGo 房型二次核价（`getHotelDetail`，含日期/编号校验），以及 TourMind/RouteAnyDay 航班直连；统一字段沿用现有 `ProviderQuote`。下一步是拿到可用密钥后的真实核价验证，以及酒店多间房/儿童分摊口径 | 同条件与供应商核对金额、币种、单位、日期、税费和时效。无报价显示待核，参考价不进入已确认支出 |
| 4 · 预算与分享 | 补齐原币与人民币折算、来源与时间、缺价列表、导出权限和隐私开关，统一 PDF、Excel、日历的锁定时间 | 同一快照的预算合计一致。离线打开后仍分清确认、参考、暂缺，受限制内容不外发 |
| 5 · 周边亚洲与真机 | 建议先覆盖东京、大阪与京都、首尔、新加坡、曼谷。逐城核对机场、铁路、景区、时区、汇率和本地网络 | 每城至少跑通一次按日期规划、跨天修改、核价、保存重开和导出。若某类供应商缺位，界面明确提示 |

**Rust 决策**　现阶段保留 Swift。已找到的编译崩溃、主线程任务交错、重复镜头动画和网络等待都有直接修正路径。用 Instruments 在 60 Hz 与高刷新率设备分别测冷启动、连续切日、拖动面板、长行程导出，记录卡顿、主线程耗时与峰值内存。只有可独立抽出的路线计算持续占主要 CPU 时，再以相同输入对比 Swift 和 Rust，计入跨语言拷贝与维护成本。

## 验证记录与复现

环境为 Xcode 26.3、Swift 6.2.4、iPhone 17 模拟器，测试报告记录系统为 iOS 26.3.1。没有使用用户真机，没有改动全局 Xcode 路径。针对通用 iOS 设备的 arm64 Release 构建通过，使用 `CODE_SIGNING_ALLOWED=NO`。构建结果不含签名，未安装到真机。

- **完整测试**　12 月 15 日整套 128 项，123 项通过、5 项按默认配置跳过、0 项失败。109 项单元测试中通过 106 项，19 项 UI 测试中通过 17 项。跳过的是 3 项实时渠道测试和 2 项实时价格卡片测试。
- **最后一轮调整**　完整测试后调整了路线动画和带空格的“第 2 天”解析，并接力补齐了第 1 阶段编辑可靠性（异步助手过期回复基线拦截、目标下午与指定时刻移动、单站替换及多候选澄清）与第 2 阶段国内行程可行性（目的地时区、沪苏杭京场馆营业时段与预约提示、实测分段耗时、亲子/慢行缓冲、跨枢纽提醒及具体站点冲突诊断）。12 月 18 日执行 146 项单元测试（6 项联网用例按默认配置跳过，0 失败）、23 项界面测试（2 项联网用例跳过，0 失败）；Backend 77 项测试通过。自动草稿与地点备注改动后单元测试 147 项通过；随后界面套件运行时宿主机关闭了辅助功能 API（`kAXErrorAPIDisabled`，欢迎页用例同样报错），该轮界面回归未取得结果，需在辅助功能可用的会话里重跑与 19 项界面测试（2 项联网用例跳过，0 失败）；界面套件覆盖 Excel 分享、行程编辑、跨天复制、调整条件、日期调整、偏好计数、地图全局操作、面板收放和设置直达。
- **真实渠道复查**　12 月 15 日另行开启[联网测试](../AnyTravelTests/LivePricingSmokeTests.swift)，查询 12 月 20 日出发的去程，两轮结果一致。**上海到苏州的 12306 票价测试通过，宁波到天津的飞猪机票测试失败**。客户端记录飞猪未返回报价，带价格的航班为 0。不能据此判定该航线没有航班。此次无去哪儿授权会话，未验证其备选路径。构建未配置 RollingGo 直连密钥，酒店只计上面的服务端抽样。两项实时价格卡片测试未启用。
- **预算表复算**　从 XCTest 附件提取实际生成的 XLSX，解压并检查工作表 XML、公式和缓存值。苏州样例 2 人，人均预算 3,000 元。9 项合计 3,614 元，人均 1,807 元，已确认支出 0 元，余额 2,386 元。每日行程有 18 条。样例为固定测试数据，未在独立 Excel 客户端执行重算。
- **系统分享**　已在模拟器验证 Excel、PDF 能调起系统分享面板。PDF 测试读取多页文档，日历测试检查事件内容和无日期保护。未实际发给他人，也未导入个人日历。
- **已知限制**　Xcode 在测试结束收集额外诊断时提示找不到 `simctl`，测试结果和附件均能读取。编辑与跨天复制测试报告还记录了 UIKit 的 `_UIReparentingView` 视图层级警告，两项操作均通过，需在真机复查弹层与拖动。未覆盖最低系统 iOS 17、真机帧率、中国大陆不同运营商、境外实际可售库存或生产渠道资质。测试用例通过不等同于这些条件已经满足。

### 复现方法

直接打开 [AnyTravel.xcodeproj](../AnyTravel.xcodeproj)，首次解析需要访问 GitHub。若重新生成工程，请以 [project.yml](../project.yml) 为准。本轮使用 XcodeGen 2.49.1。命令行示例在仓库根目录执行，如机器上模拟器型号不同则替换目标。

```sh
export DEVELOPER_DIR=/Applications/Xcode-26.3.app/Contents/Developer
xcodebuild -project AnyTravel.xcodeproj -scheme AnyTravel \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO -enableCodeCoverage NO test
```

可在测试进程的环境变量中设 `ANYTRAVEL_RUN_LIVE_TESTS=1`，单独运行 `LivePricingSmokeTests/testPublicRailwaySearchReturnsCurrentTimetableAndFare` 和 `LivePricingSmokeTests/testPublicFlightSearchReturnsCurrentFare`。测试取运行当日往后第 5 天，结果会随日期和渠道而变化。

日常回归默认不启用上述联网测试。针对性核查可从[中文解析](../AnyTravelTests/PlannerIntentParserTests.swift)、[助手响应](../AnyTravelTests/TravelAssistantClientTests.swift)、[操作与撤回](../AnyTravelTests/ItineraryEditingTests.swift)、[分日票价](../AnyTravelTests/PricingBackendClientTests.swift)、[路线优化](../AnyTravelTests/TourismPlanningTests.swift)、[导出测试](../AnyTravelTests/PlanExportTests.swift)和[界面测试](../AnyTravelUITests/AnyTravelUITests.swift)开始。预算表可用 `testWorkbookExportsBeforeDatesAreKnownAndCanBeReplaced` 生成，从测试报告附件中另存。
