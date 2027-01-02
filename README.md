# AeroEFB

面向 MSFS 2024 的电子飞行包原型，仅供模拟飞行。Windows Bridge 读取模拟器数据并提供本地仪表及机场布局，iPad 应用通过局域网同步航路并在地图上显示，也支持查看 ChartFox 机场航图。

## Windows 桌面客户端

在桌面版发布目录双击 **AeroEFB.exe**，窗口会直接显示地图和仪表。默认连接 MSFS 2024，进入驾驶舱后即可查看实时数据。想先体验时，在窗口底部选择「演示航班」，点击「应用并连接」。关闭窗口会停止内置 Bridge。

桌面版启动时自动监听所有可用私网 IPv4，在 iPad 点选电脑即可连接。能访问服务的局域网设备均可自动获取飞行数据。若已有 Bridge 占用 8380，可在底部改用 8381，iPad 端口也要对应修改。

桌面版需要 Windows x64、Microsoft Edge WebView2 运行时，以及 .NET 10 SDK 或同时安装 .NET 10 桌面运行时和 ASP.NET Core 10 运行时。从仓库根目录运行 `dotnet publish windows-client -c Release -o dist/Windows-Desktop` 可生成桌面版。复制时请保留整个发布目录。

## 控制台与浏览器

**已有模拟器和 SDK 时**，在发布目录双击 `Start-MSFS.cmd`。若已启动 Bridge，直接打开[本机仪表](http://127.0.0.1:8380/)。进入驾驶舱后，点击起降机场右侧的「机场图」可查看地面布局，用「全航路」返回。按 Ctrl+C 停止控制台中的 Bridge。

## 先跑一趟演示航班

Windows x64 需要 .NET 10 SDK 或 ASP.NET Core Runtime 10。使用源码构建需要 SDK。已解压的发布包可以直接双击 `Start-Demo.cmd`，或运行 `.\AeroEFB.Bridge.exe --demo --open`。关闭控制台或按 Ctrl+C 停止服务。

从仓库根目录启动开发版：

```powershell
dotnet run --project windows-bridge -- --demo --open
```

预览页在 [本机 8380 端口](http://127.0.0.1:8380/)。只在本机调试时无需配对。网页可查看实时仪表、航迹和航点，支持拖动、滚轮缩放、跟随及全航路。点击右侧航点可定位。演示模式下可直接打开[香港机场](http://127.0.0.1:8380/?airport=VHHH)或[成田机场](http://127.0.0.1:8380/?airport=RJAA)。

- 演示每 6 分钟循环一次，沿 VHHH → RJAA 飞行。机型、呼号、航点、机场几何和运动参数均为演示数据。速度仪表和 ETA 按示例地速计算，与加速播放时间不同。
- 不传 `--demo` 时只尝试真实模拟器。找不到 SDK 时显示 `sdkMissing`，不会填充虚构飞机或机场。
- `--open` 仅在 Windows 启动成功后打开本机仪表。端口占用时可传 `--port 8381`，iPad 也需使用该端口。

## 连接 iPad

1. 打开 Windows 桌面客户端。使用控制台版时，通过下方示例的 `--lan` 指定电脑私网 IPv4。程序不修改防火墙。
2. 在 Mac 保留仓库目录结构，iPad 工程会从同级的 `windows-bridge/wwwroot` 打包 `map` 目录和 `land.json`，并从 `data/ourairports` 打包机场资料。用 Xcode 打开 `ipad-client/AeroEFB.xcodeproj`，选择 AeroEFB 目标、自己的签名团队、可用的 Bundle Identifier 和 iPadOS 17 或更新版本的 iPad。运行工程并允许访问本地网络。
3. 未配对时会自动进入「设置」页面。也可点击右上角连接状态或左下角齿轮进入。在 Windows Bridge 区域选择发现的电脑或手动输入 IP 和端口。连接成功后从左侧栏切换到地图、机场或航图。重新打开应用时会从钥匙串取回配对信息。若网络隔离或 Bonjour 不可用，尝试手动输入 IP。若 IP 改变，重新指定新地址并重启 Bridge。
4. 在「设置」中可切换底图、地图朝向、实际航迹和附近飞机，也可隐藏仪表栏。这些偏好会自动保存，与地图快捷菜单同步。外观默认跟随系统，也可以固定为浅色或深色。通过左侧栏（紧凑窗口下为底部导航）在地图、机场、航图与设置之间切换时，会保留地图视角、航图浏览位置以及设置页的滚动位置和未提交的输入。
5. 使用已信任的专用局域网。Windows 防火墙只需允许本地子网访问专用网络上的 Bridge TCP 端口。不要做公网端口转发。Bonjour 发现依赖组播和 Windows DNS 服务。

```powershell
# 源码版
dotnet run --project windows-bridge -- --demo --lan 192.168.1.100 --open
# 发布包，使用上面命令或下面命令中的一个
.\AeroEFB.Bridge.exe --demo --lan 192.168.1.100 --open
```

局域网使用 HTTPS/WSS，限定私网 IPv4。本机 HTTP 监听在 127.0.0.1，供同机程序和浏览器读取。首次连接时，iPad 自动接收并保存凭证，其中包含证书 SHA-256 指纹的前 16 个十六进制字符和 24 个十六进制字符的随机访问令牌。Windows 在用户配置目录 `%LOCALAPPDATA%\AeroEFB` 下保存 `bridge.pfx` 和 `pairing.txt`，依赖当前用户目录权限。请勿分享这两个文件或凭证。当前版本所有 iPad 共用同一密钥，尚不支持按设备撤销。需要重置时先停止 Bridge，将这两个文件移出目录妥善保管，重启并在 iPad 重新配对。

## 连接 MSFS 2024

安装[微软官方 SDK Core](https://sdk.flightsimulator.com/msfs2024/files/sdk.json)，使用原生 x64 `SimConnect.dll`。本项目已在 Steam 版 MSFS 2024 1.9.37.0 和 SDK Core 1.8.3 上联调。Bridge 依次查找程序输出目录、`MSFS2024_SDK` 环境变量指向的 SDK 根目录下的 `SimConnect SDK\lib`，未配置环境变量时用 `C:\MSFS 2024 SDK` 作为根目录。也可以用 `--dll` 指定可信的完整 DLL 路径。发布包不包含微软 SDK。

```powershell
.\AeroEFB.Bridge.exe --open --lan 192.168.1.100 --dll "C:\MSFS 2024 SDK\SimConnect SDK\lib\SimConnect.dll"
```

在源码根目录下将 `.\AeroEFB.Bridge.exe` 替换为 `dotnet run --project windows-bridge --` 即可。Bridge 每 3 秒重试连接。进入驾驶舱后应开始推送数据。初始化时若找不到 DLL，安装后重新启动 Bridge。仅连接本机时省略 `--lan` 及其地址。无需修改模拟器的远程 SimConnect 配置。

### 地图与机场

网页和 iPad 在缩放级别 11 以下显示 [OurAirports](https://ourairports.com/data/) 机场点。密集区域优先标注大型机场，灰色点表示已关闭的机场。继续放大后切换到原有机场地面图层，航图校准地图不显示机场点。

在 iPad 轻点机场点或打开「机场」页面，可按 ICAO、IATA、本地代码、机场名或城市查询。点选当前航班的出发、到达或备降机场也可查看资料。详情包括标高、坐标、跑道两端编号、长宽、道面、灯光和通信频率。点「在地图查看」可定位到该机场。资料不依赖 Bridge、联网或 ChartFox，缺失字段留空或显示「—」。地面图的在线瓦片仍需网络。

原始文件保存在 `data/ourairports`。更新时从 [OurAirports 下载页](https://ourairports.com/data/) 一起替换 `airports.csv`、`runways.csv` 和 `airport-frequencies.csv`，在仓库根目录运行 `python3 tools/build-airports.py` 检查关联并重新生成 `windows-bridge/wwwroot/map/airports.js`。这些数据属于公共领域，可能与模拟器地景或实际情况不同，仅供模拟飞行。

网页和 iPad 默认使用 [OpenFreeMap Positron](https://openfreemap.org/quick_start/)。拖动或放大到任意机场即可看到 OpenStreetMap 的地面要素。深蓝灰色为跑道，浅蓝灰色为滑行道，黄色细线为滑行道中心线。继续放大可查看停机坪、航站楼等建筑轮廓，以及有数据的滑行道和停机位编号。

停机位图层随网页和 iPad 应用提供，覆盖全球已收录的约 5.3 万条 [OpenStreetMap 停机位](https://wiki.openstreetmap.org/wiki/Tag:aeroway%3Dparking_position)（2026-12-31 数据）。它只使用带 `ref` 的 `aeroway=parking_position` 记录，缺少编号或仅有占位符的机位留空。无网络或未连接 Bridge 时仍可显示已收录编号。重庆江北（ZUCK）T3A 的 301–362 主机位由 APC 2 航图和 OpenStreetMap 停机位引导线补充。

网页的「机场图」按 ICAO 定位到 Bridge 提供的机场。真实模式显示模拟器的跑道端标识、选定跑道高亮、滑行道中心线和机位位置。机位编号由随应用提供的机位图层绘制。引导线按滑行道连接关系确定停机端。与航站楼匹配的标签沿楼边显示，远机位标签留在停机位置。OSM 数据与模拟器地景可能存在偏差，线宽为显示样式。演示模式联网时隐藏虚构的地面布局，避免与实际建筑和跑道重叠。

两端直接向 `tiles.openfreemap.org` 请求样式、字体和当前视野的瓦片。请求会反映浏览区域，凭证和遥测不发送给地图服务。首次加载失败、离线或 WebGL 不可用时，回退到随应用保存的低分辨率海岸线，仍可查看本地航路和飞机，网页也可显示 Bridge 机场图。仅供模拟飞行。

iPad 的「切换底图」菜单可选「标准地图」或「卫星地图」。卫星模式向 [Mapbox Static Tiles API](https://docs.mapbox.com/api/maps/static-tiles/) 请求当前视野的影像，并叠加相同的标注和飞行数据。切换保留当前视野，瓦片不可用时会显示状态并使用可用的标准底图或离线底图。

### 附近飞机与 VATSIM

vPilot 已将附近的飞机加载到游戏后，Bridge 通过 [SimConnect](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simconnect/api-reference/events-and-data/simconnect_requestdataonsimobjecttype/) 读取它们的位置，无需额外登录。已在 MSFS 2024 的 EGLL 地面航班与 vPilot 观察者模式下验证。每约半秒查询本机周围 100 公里内有呼号的飞机，范围还受 vPilot 的注入距离和数量限制。若启用了其他交通源，图层也可能包含 AI 飞机。没有加载到游戏里的 VATSIM 玩家不会显示。

- 网页和 iPad 地图默认开启「附近飞机」。青色代表本机，黄色代表其他飞机。点飞机可查看呼号、地面状态或海拔、地速和真航向。计数包含视野外的目标。密集处放大查看。
- 飞机轮廓按游戏实际加载的模型绘制，区分机身长短、翼形和发动机布局。点飞机可查看模型代号。vPilot 替代模型可能与玩家实际机型不同。未识别的机型按模拟器报告的翼展、发动机数量及类型近似显示，图标大小不能用于判断机翼间距。
- 机场图按机型标称翼展和机长随地图缩放，机身按外径比例绘制。缩小时较长的一边通常保留 14 个显示点，相邻机位密集时其他飞机的下限可降至 8 点。极小比例尺或模拟器内位置重合时仍可能重叠。
- 网页点「近场」放大并跟随本机。即使没有航路，也可输入四位机场代码后点「机场图」，例如[直接打开 EGLL](http://127.0.0.1:8380/?airport=EGLL)。点「附近飞机」切换图层。
- iPad 用左上角「附近飞机」进入近场，罗盘菜单可关闭图层。旧版 Bridge 和演示模式不提供附近飞机。

### 航路来源

| 来源 | 行为 |
|---|---|
| MSFS AVIONICS | 按请求编号匹配的航电应答，优先于游戏 EFB 和导入计划。已在 iniBuilds A330-300 RR 上验证未设目的地的航路 |
| MSFS EFB · LIVE | 读取 Community 模块收到的游戏 EFB 航路变更 |
| MSFS EFB · PLN | 读取当前活动计划之后导出的 AeroEFB.PLN，要求起降机场与活动计划相同 |
| MSFS PLN | 通过 SimConnect 获取活动计划文件路径，读取可访问的本地 XML PLN |
| FILE PLN | 使用 `--pln "C:\Plans\flight.pln"` 指定本地文件，启动时读取 |
| SIMBRIEF | 使用 `--simbrief 你的数字PilotID`，启动时和每 5 分钟向 SimBrief 请求最新 OFP 航路，失败时显示提醒并保留上次成功结果 |
| DEMO | 仅显式演示模式下的默认示例，使用自定义计划时演示飞机仍沿原演示路线飞行 |

[MSFS 2024 EFB PLN](https://docs.flightsimulator.com/msfs2024/retail/content-configuration/mission-xml-files/efb-flight-plan-xml-pln-file-properties/) 可省略坐标。Bridge 向模拟器查询机场、定位点、VOR 和 NDB，并按跑道和过渡点展开 SID、STAR 与进近。未解析的航点会标示并断开连线。仅有起降点时不推算下一航点或 ETA，优先显示起降机场匹配的导入计划。离线 `--pln` 需提供至少两个带坐标的点。

在 Steam 版中，游戏 EFB 的“保存到电脑”可导出到 `%APPDATA%\Microsoft Flight Simulator 2024\AeroEFB.PLN`。每次重新保存后 Bridge 会检查文件。活动计划和两个 EFB 来源按修改时间选取。导出前请核对当前航班，同一对机场可能有多条不同航路。

可选的实时模块使用[微软 Planned Route API](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/wasm/planned-route-api/fsplannedroutegetefbroute/)。用 PowerShell 7 运行 `./simulator-module/build.ps1`，再执行 `node tests/module.mjs`。将 `dist/aeroefb-route` 文件夹放到模拟器实际使用的 Community 目录，下一次重启 MSFS 后加载。模块仅把游戏 EFB 航路写到自己的 WASM work 目录。修改游戏 EFB 后请核对来源是否变为 LIVE，模块尚未加载时可继续导出 PLN。

`--pln` 和 `--simbrief` 只能选一个。模拟器计划被清除或模拟器断开后可回到导入的计划。无已知坐标的中间点会中断连线。下一航点按唯一匹配的模拟器 GPS 标识（GPS）或最近已知航段（EST）估算。ETA 用当前地速和直线距离估算。缺少有效线段或偏离过大时省略导航信息。

### iniBuilds A330 机载数据

Windows 通过 SimConnect 读取 INI 和 FMGS 变量。起降和备降机场代码分别由机型的两组十进制字符编码解出。TMPY、HOLD 和下降顶点、减速点的内部序号独立于游戏计划。航电可能仅提供部分变量。进入等待、编辑临时计划或机载机场与地图机场不一致时，暂停自动过点推算。

**机载航路请求**使用单独的 Community 插件 `aeroefb-avionics`。游戏 EFB 的 JS 环境负责运行插件，不要求 MCDU 出现在画面里。插件安装时注册通信监听器，收到 Bridge 请求后调用微软 [FlightPlanRouteManager.requestAvionicsRoute](https://microsoft.github.io/msfs-avionics-mirror/2024/docs/api/%40microsoft/msfs-sdk/classes/FlightPlanRouteManager/)，仅转发同一请求编号的应答。通过 [CommBus](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/javascript/communication-api/) 返回 SimConnect。没有发送、保存或修改航路的操作。

**实测结果**　在 VHHH 地面航班中，游戏 EFB 只有出发机场和跑道，没有中间点。MCDU 中单独加入 HH852、PORPA，目的地留空，未执行同步。航电应答按顺序返回了这两个点及其坐标，末尾的 `DISCONTI` 表示航路中断。地图保留这两个航点，并显示“未设目的地”。只有出发机场、没有航点或离场程序的应答仍按空计划处理。

**如何验证**　使用发布包内的 `aeroefb-avionics` 或用下面前三条命令构建插件。在启动模拟器前，把整个 `aeroefb-avionics` 文件夹放入 Community 目录。使用 0.1.2 或更新版本，旧版脚本在本次测试的 Coherent GT 中无法解析。进入 A330 后，在 MCDU 插入游戏 EFB 中没有的航点，无需同步。启动真实模式的 Bridge，打开[航电应答](http://127.0.0.1:8380/api/v1/avionics/route)核对 `legs`。最后两条命令按实际计划任选一条，目的地留空时用 `-`，后面按顺序列出要检查的航点。

```powershell
npm --prefix avionics-module ci --ignore-scripts
npm --prefix avionics-module run build
npm --prefix avionics-module test
node tests/live.mjs 8380 VHHH - HH852 PORPA
node tests/live.mjs 8380 VHHH RJAA TEGUB
```

只有 `MSFS AVIONICS` 表示收到航电返回的航路。在网页仪表展开“航电原始航路点（不含程序）”可对照机载应答和本地导航库展开后的地图。航电只给出 SID 或 STAR 名称、缺少跑道时，Bridge 仅在该程序只有一个跑道分支时补入跑道。未返回进近时，可从一致的跑道入口坐标补入到达跑道点。原始应答保持不变。微软接口向所有航电监听器发出请求，不标明应答厂商，也不保证包含全部 F-PLN 航段、直飞、限制、临时计划和活动航点。已知机载机场与应答不符时 Bridge 拒绝该应答。若插件未连接、机型无应答或响应过期，地图可继续显示标明其他来源的计划，独立航电接口不会返回这些计划。

机载区通过 [SimConnect](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simconnect/api-reference/events-and-data/simconnect_addtodatadefinition/) 读取 A330 的航段序号、机载计划距离、FCU 窗口、管理指示和 ILS 调谐。ILS 频率不能证明已截获航向道或下滑道。Bridge 只读，不向飞机发送按键。

已在 A330-300 RR 地面航班上核对管理航向和选择航向，以及从跑道起始航段直飞离场中的航点。对具备起降跑道、SID、ILS 末段且已完整解析的 EFB 计划，Bridge 用末段序号变化推算跳过的点数，再用机载下一高度限制距离与沿程距离进行交叉校验。显示直飞还要求机载页面提供 DIR 操作迹象。推算成功时显示 `DIR EST` 和虚线，原始航路保留。切换页面、航段不连续、缺少限制或序号不一致都可能令推算不可用。选择航向时隐藏推算目标。

首次识别直飞后，在内部航段序号、末段索引、高度限制序号和距离仍吻合时，切换 MCDU 页面可保留直飞提示。管理模式下若无法确认 FMGS 目标，空中地速达到 40 kt 后可用航迹推算。初次定位需要航向与唯一航段相符，横向距离不超过 0.75 NM。飞机接近目标后飞离，且朝下一点靠近，才顺序前移。暂停时冻结航迹过点。航迹推算无法表达等待、RF 弧和复飞。

同一对机场的模拟器计划更新时，两端显示跑道、SID、STAR、进近和过渡点的变化。机载跑道航向或进近类型持续变化时，提示核对并暂停航点推算。只改 MCDU 程序且这些特征不变时，若飞机没有返回新程序名，仍可能漏报。

LOC 和 G/S 独立显示模拟器 AP 的预位、截获或未知。Bridge 校验 NAV1 与机载调谐频率，并在确认截获时检查信号和台站能力。标准 AP 变量可能与机型自定义 FMA 不同步。尚未在 A330 空中对照过点和截获，不能用这些提示代替驾驶舱仪表。

### iPad 操作

- 地图支持拖动、双指缩放、北向上、航迹向上和机头向上。罗盘菜单控制朝向和航迹开关。顶部仪表栏随窗口宽度调整，高度固定显示指示高度（ALT）。遥测留在本地。
- 地图页默认展示同步的全航路，可切换跟随飞机。
- 打开「航图」并登录授权 ChartFox。输入机场 ICAO，或点出发、到达、备降或最近查看的机场。进入 SID、STAR 或 APP 后，选择跑道查看对应的程序航图。跑道列表来自该机场航图目录的跑道标签，缺少标签的程序可在「未标注跑道」中查看。支持按图名、编号或跑道搜索。分类和覆盖范围取决于 [ChartFox](https://chartfox.org) 收录的数据，仅供模拟飞行。航图独占主内容区，PDF 和图片均可缩放。在应用内切换栏目后返回，会继续显示原先的浏览页面或已打开的航图。需要额外登录或无法直接打开的航图可跳转到 ChartFox。
- 连接 Bridge 后，航图上的蓝色飞机随模拟器位置和真航向更新。阅读器自动识别带单个 WGS84（EPSG 4326）地理视口且参考点拟合通过的 PDF。断连、位置无效或飞机超出定位范围时隐藏图标。
- 点「三点校准」，左侧为 AeroEFB 内置标准地图，右侧为航图。左图根据 Bridge 提供的机场布局缩放，进近、进场和离场图从同一机场显示更广的范围。缺少机场布局时，左图可从航路中的同名机场、飞机附近或全图开始。左右可分别缩放。
- 先点左图，再点右图同一位置，重复三次。建议选相距较远、分布成三角形的滑行道交叉口或建筑拐角。橙色为待配对点，蓝色编号为已配对点。可撤销上一次点击或全部重选。
- 三组点共同拟合旋转、比例和平移。各点拟合偏差仅反映对应点的一致性，无法排除底图偏移和场景版本差异。确认后点「保存」，取消不会覆盖已有校准。校准按文件内容和页码保存在本机，兼容旧记录，可点「清除校准」恢复自动识别。
- 定位按局部等比例平面近似计算，手动校准以整页为边界，无法识别图框、插图和剖面。请用未参与校准的已知点核对偏差，勿用于非等比例程序图，仅供模拟飞行。
- 选择机场和航图时，iPad 直接向 ChartFox 查询目录和航图详情，并按需访问文件图源。机场目录在内存中缓存 15 分钟，可手动刷新。最近 8 个机场保存在本机。通过账户菜单退出登录可清除本机令牌和最近机场。
- 当前是控制台 Bridge 和本机网页。WPF 托盘、二维码配对、独立机型 FMS 适配、精确滑行引导、地理配准、全球 VATSIM 网络视图、天气预报和飞行记录属于后续开发范围。

ChartFox 使用 [OAuth 公开客户端](https://chartfox.org/developers/docs/auth) 和 PKCE，回调为 `com.aeroefb.ipad://chartfox/callback`，令牌保存在本机钥匙串。应用仅请求 `charts:index`、`charts:view`、`charts:files` 和 `charts:view_source_url`。独立发布衍生应用需使用自己的客户端 ID 和回调，同步更新 `ChartFox.swift`、`Info.plist` 和开发者后台。请遵循 [ChartFox API 条款](https://chartfox.org/legal/api-terms) 和 [隐私政策](https://chartfox.org/legal/privacy)。当前授权限非商业用途。

更新内置机位数据时，从允许提取数据的 Overpass 实例取得以下查询的完整 JSON。运行 `node tools/build-airport-stands.mjs stands.json context-*.json` 生成图层。分区提取时可一次传入多个文件。OpenStreetMap 数据遵循 [ODbL 1.0](https://www.openstreetmap.org/copyright)。

```overpass
[out:json][timeout:45];
nwr["aeroway"="parking_position"]["ref"];
out geom;
```

各分区的机位连接和航站楼轮廓用同一查询提取。把 `{bbox}` 替换为该分区的 `南,西,北,东`。

```overpass
[out:json][timeout:45];
way["aeroway"="parking_position"]["ref"]({bbox})->.stands;
node(w.stands)->.standNodes;
way(bn.standNodes)["aeroway"~"^(taxiway|taxilane|runway)$"]->.taxiways;
node(w.taxiways).standNodes;
out ids;
(wr["aeroway"="terminal"]({bbox});wr["building"="terminal"]({bbox}););
out geom;
```

## 构建和验证

```powershell
dotnet build windows-bridge
dotnet run --project tests
node tests/smoke.mjs
node tests/map-scale.mjs
dotnet publish windows-bridge -c Release --self-contained false -o dist/Windows
```

模拟器进入飞行、Bridge 运行后，在源码根目录使用 Node.js 24 执行 `node tests/live.mjs 8380 VHHH RJAA`。脚本只读取本机服务，拒绝演示模式。它检查 HTTP 和 3 秒 WebSocket 数据、航班状态、航路一致性及指定机场的设施。机场代码可以替换或省略。与最近跑道中心线的距离仅用于模拟器数据对照。

自动化检查涵盖遥测解码、暂停与菜单切换、过期判定、航路、地理计算、机场二进制样例、证书与配对，以及本机 TLS WebSocket。冒烟测试使用 Node.js 24 和 Debug 构建，临时占用本机 18380、18381 端口。Mac 可先执行以下未签名模拟器构建。

```sh
xcodebuild -project ipad-client/AeroEFB.xcodeproj -scheme AeroEFB -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
swiftc ipad-client/AeroEFB/ChartFox.swift tests/ChartFoxTests.swift -o /tmp/AeroEFB-ChartFoxTests
/tmp/AeroEFB-ChartFoxTests
swiftc ipad-client/AeroEFB/Models.swift tests/DiscoveryTests.swift -o /tmp/AeroEFB-DiscoveryTests
/tmp/AeroEFB-DiscoveryTests
```

### 从 Mac 联调 iPad 与 Windows Bridge

在 MSFS 中载入有航路的航班，保持飞行计划不变。把示例 IP 和端口换成 iPad 设置中连接的电脑地址。测试程序复用 iPad 的配对、证书校验和数据模型，凭证只在本次进程中使用。

```sh
swiftc ipad-client/AeroEFB/Models.swift ipad-client/AeroEFB/Pairing.swift tests/iPadLive.swift -o /tmp/AeroEFB-iPadLive
/tmp/AeroEFB-iPadLive 192.168.1.100 8380
```

脚本要求真实 MSFS 模式，比较 HTTPS 和 WSS 返回的航路，并在 5 秒内检查状态心跳、遥测序号和交通扫描。航路来源为 `MSFS AVIONICS` 时，还会核对原始应答的起降机场与航点顺序。终端中的呼号、位置、高度和航向可与 iPad 对照。

在 iPad 上点「附近飞机」进入近场，切换「机头向上」，拖动地图退出跟随，再点「全航路」检查边缘航点。测试跑道位置时，可从 ZLXY 23R 开始飞行，停在跑道上，对照 Windows 网页的「机场图」和 iPad 近场图。当前 iPad 使用 OpenStreetMap 机场要素，未叠加模拟器机场布局。实测在该机场，即使模拟器内飞机位于跑道中心线上，iPad 也可能显示在跑道外。

构建 iPad 卫星地图时，在本机 `ipad-client/Mapbox.local.xcconfig` 中填写 `MAPBOX_PUBLIC_TOKEN = pk.…`。Xcode 会将公开令牌写入应用。该配置文件由 Git 忽略。

联调时先使用演示模式检查配对、重连和航图，再切换真实模式。检查退出模拟器后仪表清空、接收恢复后数据更新、VHHH/RJAA 机场几何与地景对应、A330 修改航路前后 PLN 与驾驶舱差异。仅凭样例测试无法验证 SDK 二进制兼容性、Bonjour 实际发现或 iPad 手写体验。

## 接口与数据出处

[协议及失效处理](docs/protocol.md) · [微软 SimConnect 数据订阅](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simconnect/api-reference/events-and-data/simconnect_requestdataonsimobject/) · [活动航路路径](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simconnect/api-reference/general/simconnect_requestsystemstate/) · [机场设施定义](https://docs.flightsimulator.com/msfs2024/retail/programming-apis/simconnect/api-reference/facilities/simconnect_addtofacilitydefinition/) · [SimBrief OFP](https://developers.navigraph.com/docs/simbrief/fetching-ofp-data) · [Apple 本地网络](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

在线地图由 [OpenFreeMap](https://openfreemap.org/) 提供，使用 [© OpenMapTiles](https://openmaptiles.org/docs/schema/) 的 `aeroway` 和 `building` 图层，数据来自 [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright)。网页和 iPad 共用 `windows-bridge/wwwroot/map`，其中 `vendor` 目录包含 npm 包 `maplibre-gl@5.24.2` 的 `dist/maplibre-gl.js` 和[许可证](windows-bridge/wwwroot/map/vendor/LICENSE.txt)。

iPad 的卫星影像来自 Mapbox Satellite，地图内显示 Mapbox 标志与数据署名。标志取自 Mapbox GL JS 官方样式。 [Mapbox 署名指南](https://docs.mapbox.com/help/dive-deeper/attribution/)

离线底图 `land.json` 来自 [Natural Earth 1:110m Land](https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_110m_land.geojson)，按多边形环提取并保留四位小数，遵循其[公共领域条款](https://www.naturalearthdata.com/about/terms-of-use/)。

## Mac 与 Windows 自动同步

在各自的仓库根目录执行一次安装命令。先确认本机能用 `git fetch origin` 访问 GitHub。

- macOS 运行 `sh tools/sync/install-mac.sh`。
- Windows 安装 Git for Windows 后，在 PowerShell 运行 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\sync\install-windows.ps1`。

登录期间每分钟检查一次。仅在 main 分支干净且能快进时更新。遇到本地修改、未跟踪文件、分支分叉或正在进行的合并等情况会跳过，下次自动重试。后台不提交、不推送。Codex 按 AGENTS.md 完成提交和推送，手动编辑时需自行提交并推送。安装程序复制同步脚本，脚本更新后需重新安装。

用 `git rev-parse --git-path aero-sync.log` 查看最近一次运行的日志路径。停用时在 Mac 运行 `launchctl bootout "gui/$(id -u)/com.aeroefb.sync" && rm ~/Library/LaunchAgents/com.aeroefb.sync.plist`，在 Windows 运行 `Unregister-ScheduledTask AeroEFB-Sync`。
