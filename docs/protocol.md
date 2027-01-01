# AeroEFB v1

首次连接在可信私网通过 HTTPS POST /api/v1/connect 自动获取凭证，携带 X-AeroEFB: connect，不带 Origin。后续连接使用保存的证书指纹。其余接口只读。默认端口 8380，服务类型 `_aeroefb._tcp.local.`。局域网 REST 请求使用 HTTPS，WebSocket 使用 WSS。原生客户端核对凭证中记录的证书指纹前缀，并在请求头携带 `Authorization: Bearer <令牌>`。发现信息不包含凭证。不要把凭证放进 URL。

| 路径 | 行为 |
|---|---|
| GET /api/v1/status | 返回 mode、connected、valid、state、planRevision、planError |
| GET /api/v1/aircraft | 当前 title、callsign，无有效帧时 503 |
| GET /api/v1/telemetry | 最新遥测，无有效帧时 503 |
| GET /api/v1/traffic | 附近飞机完整快照，无有效遥测时 503，尚无数据、过期或演示模式时 204 |
| GET /api/v1/avionics | 机型航电，未适配或航电过期时 204，无有效遥测时 503 |
| GET /api/v1/avionics/route | 仅返回最近的航电应答（未经导航库展开），无应答或已过期时 204，无有效遥测时 503 |
| GET /api/v1/flightplan | 当前航路，没有可用航路时 204 |
| GET /api/v1/airports/{ICAO} | 与 layout 相同，包含中心、来源、频率、GeoJSON 设施 |
| GET /api/v1/airports/{ICAO}/layout | 仅接受四位字母数字，格式错误 400，未连接 503，未知机场或超时 404 |
| WS /api/v1/stream | 每条消息为一个 UTF-8 JSON 对象，version 为 1 |

连接后依次推送 status、flightplan 和可用的 telemetry。状态变化时立即推送，平时每秒发送一次心跳。航路变更按 revision 发送，plan 为 null 时清空。遥测按约 10 Hz 抽取最新帧，不累计回放旧帧。sequence 在进程内单调增加，重启可归零。3 秒无新采样则 valid 为 false，仪表清空。iPad 连续 4 秒收不到消息时重连，重试间隔从 1 秒递增至 8 秒。

- telemetry 包含 UTC timestamp、position、speed、attitude、environment、onGround、paused、aircraft 和可空的 navigation。
- 本机 aircraft.callsign 由 MSFS 的 ATC AIRLINE 和 ATC FLIGHT NUMBER 拼接。未填写航班号时为空。
- traffic 独立于本机遥测推送，约 2 Hz。每次用 targets 全量替换旧列表。timestamp 为 UTC，targets 为空数组表示当前没有目标。超过 3 秒没有完整扫描或本机失效时推送不带 timestamp 的空列表，断线也应立即清空。旧版 Bridge 不发送此消息。
- traffic.ownIcon 和 targets[].icon 可选。model 为模拟器模型代号或通用分类，engines 为图标使用的发动机数。outline 是机头朝上的右半轮廓，依次为 x、y 整数对，单位为 0.1 显示点，原点在中心，向右、向下为正。按逆序镜像 x 并闭合后按真航向旋转。缺失时使用通用标记。
- 图标的 spanM、lengthM 为标称翼展和机长，单位为米。estimated 为 true 表示使用通用模型估计。机场图将未旋转轮廓的宽高映射到这两个尺寸，再根据比例尺和可读性下限统一缩放。旧版缺少尺寸时保留原显示尺寸。
- 每个目标的 id 是当前模拟器会话中的对象编号，callsign 来自 ATC ID。lat、lon 和 headingTrue 为度，altitudeFt 为海拔英尺，gsKt 为地速节数，onGround 为布尔值。查询本机周围 100 公里内的飞机，排除本机、空呼号和无效坐标。来源为模拟器，可能同时包含 vPilot 与其他交通源。
- position 使用 lat、lon 十进制度及 altitudeFt、indicatedFt、aglFt 英尺。speed 使用 iasKt、tasKt、gsKt 节，mach 和 verticalFpm 英尺每分。
- attitude 中 headingTrue、headingMagnetic、trackTrue、pitch、bank 为度。environment 使用 windDirection、windSpeedKt、temperatureC。
- navigation.index 是目标航点在 waypoints 中的零基下标。method 为 GPS、EST、DEMO、FMGS EST、DIR EST 或 TRACK EST。带 EST 的结果均为推算。DIR EST 表示从飞机位置画虚线到目标，保留原计划并跳过该点以前的连线。TRACK EST 根据空中位置和真航迹顺序过点。distanceNm 为海里，etaUtc 在暂停或地速过低时为空。
- avionics.guidance 可空，source 为 SimConnect AP，localizer 和 glideslope 各取 armed、captured 或 unknown。无有效频率匹配、无本场航向道模式或两秒未更新时整个对象为空，客户端应显示未知。[标准 AP 状态](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simvars/aircraft-simvars/aircraft-autopilot-and-assistant-variables/) 与 [NAV1 信号](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simvars/aircraft-simvars/aircraft-radio-navigation-variables/) 独立于机型 FMA。
- avionics.checkProcedures 表示机载跑道航向或进近类型偏离本次基线至少两秒。plan.procedureChanges 是同机场对最近一次更新的差异文本数组，可空。sidTransition、starTransition、approachTransition 和 approachSuffix 均为可选字段。
- avionics 的 departureIcao、arrivalIcao、alternateIcao 取自 A330 机型变量。temporaryPlan、holdActive、topOfDescentIndex 和 decelerationIndex 取自 FMGS。索引属于机内计划。
- avionics.routeState 可为 waiting、connected、requested、resolving、received、partial、temporary、expired、noPlugin、notReady、noReply、unsupported、invalid、mismatch、empty 或 unresolved。noPlugin 表示没有收到插件的确认，noReply 表示已取得航电请求编号但飞机未及时应答。正常查询间隔 7 秒，6 秒未获应答后清除航电计划并等待 15 秒重试。暂停期间不发送请求。已确认应答最长保留 18 秒。
- /avionics/route 返回 receivedUtc、source、origin、destination、departureRunway、arrivalRunway、cruise、procedures、legs 和 trailingDiscontinuity。每个航路段含 ident、kind、region、via、breakBefore 和可空的 location。此接口只接受按编号匹配的 MSFS AVIONICS 应答，独立于机场坐标查询。地图计划的 reportedLegs 按原顺序保留航点标识，waypoints 优先使用应答坐标，并由模拟器设施和程序补全。缺失定位的航段留缺口。此格式没有内部活动航段号或完整约束，不能当作机内 F-PLN 的完整副本。
- 未设目的地时，航电应答和地图计划的 destination 都是空字符串。此时至少要有一个航路点或 SID 才接受应答。客户端应保留最后一个航点的原有类型，隐藏到达机场入口。
- 航电标记 DISCONTI 或 DISCONTINUITY 不计入 legs、reportedLegs 或 waypoints。中断后还有航点时，下一点的 breakBefore 为真。应答中间航点列表以中断结尾时，/avionics/route 的 trailingDiscontinuity 为真。若地图随后展开了进场程序或目的地，断点移至后续首点的 breakBefore，否则地图计划保留 trailingDiscontinuity，客户端应在末尾显示航路中断。旧版缺少此字段时按 false 处理。
- telemetry.avionics 与航电接口内容一致，允许为空。iniBuilds A330 的 from、to、restrictionIndex 和 rnavFirst/rnavLast 属于机载内部序号，不能直接索引 waypoints。hasFullPlan 为 false。planDistanceNm 为机载计划距离，restrictionDistanceNm 和 restrictionAltitudeFt 为机载高度限制数据。机载状态随遥测更新，单独直飞不会改变 EFB 的 planRevision。
- selector 为 HDG 或 TRK。managed 和 dashed 反映 FCU 的管理指示和虚线，虚线时 selectedDegrees 为空。rollMode、rollActive、rollArmed、approachType、mcduPage、previousPage 和 Raw 后缀字段均为机型原值，不能单独据此判断直飞或模式截获。ilsMhz 与 autoTune 表示调谐，localizerDots 和 glideslopeDots 为机型偏差值，零值不保证信号有效。
- sid、star、approach、unresolved 和航点的 segment 为可选字段。程序名称和航段来自所标明的计划来源与模拟器导航库。仅改动机载程序时，这些字段可能仍是旧计划。
- flightplan.plan 包含 source、origin、destination、waypoints 和可选 cruise、alternate、airac、departureRunway、arrivalRunway。航点含 ident、lat、lon、breakBefore。breakBefore 为真时跳过上一点至该点的连线。endpointsOnly 为真表示活动计划仅有可定位的起降机场，显示机场和已知跑道，不画直飞线。此时 navigation 为空。
- connected 表示模拟器连接状态，valid 表示是否有未过期的有效遥测。MSFS 2024 在世界地图上也可能报告 Sim=1。Bridge 结合相机状态和位置有效性过滤菜单、场景加载期间的无效帧，此时允许查询设施，遥测接口返回 503。
- 地面图为 GeoJSON FeatureCollection，额外包含 icao、name、source、center、frequencies。几何坐标按经度、纬度排列。属性 kind 为 runway、taxi、stand，宽度以米计。frequency.mhz 为 MHz。

示例和契约测试位于 [Bridge 自动化检查](../tests/Program.cs)、[WebSocket 冒烟测试](../tests/smoke.mjs) 和 [MSFS 只读联调检查](../tests/live.mjs)。
