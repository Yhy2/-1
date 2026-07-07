# Atlas 200I DK A2 上位机开发需求

## 1. 开发目标

在华为 Atlas 200I DK A2 上开发一个遥控网关服务，使手机 App 可以通过 Wi-Fi 或蓝牙控制小车。上位机负责接收 App 的控制指令，转换为 STM32 下位机已经支持的串口文本命令，并完成心跳、状态同步、异常停车、急停和日志记录。

本需求的核心原则：

- 尽量不修改 STM32 下位机实现。
- 上位机必须适配当前 `driver.md` 中已有串口协议。
- 手机 App 不直接连接 STM32，不直接操作串口。
- Wi-Fi 和蓝牙都只作为手机到 Atlas 的传输通道，不能绕过 Atlas 直接控制下位机。
- 所有运动控制最终都由 Atlas 转换为下位机已有命令。
- 安全保护优先，上位机必须主动处理 App 断开、Wi-Fi 异常、蓝牙异常、串口异常和服务退出。

下位机协议来源：

```text
C:\Users\lenovo\Desktop\Led_Test\智能系统设计\driver.md
C:\Users\lenovo\Desktop\Led_Test\Core
```

当前下位机已支持的关键命令：

```text
PING
ST
MODE RC
ARM
HB [seq]
V vx vy wz
S
DISARM
MODE SAFE
```

上位机不得要求下位机新增二进制协议、CRC、复杂鉴权字段或新的运动命令。第一版只使用现有 ASCII 串口命令。

## 2. 总体架构

```text
手机 App
  |
  | Wi-Fi / LAN: HTTP + WebSocket
  | Bluetooth: BLE GATT
  v
Atlas 200I DK A2 上位机服务
  |
  | UART / USB-TTL
  | 115200 8N1 ASCII
  v
STM32 下位机
```

Atlas 上位机需要实现：

- HTTP 服务：健康检查、开始遥控、停车、急停、状态查询、配置查询。
- WebSocket 服务：接收 App 实时控制帧，推送小车状态。
- BLE 蓝牙服务：接收 App 实时控制帧，推送小车状态，作为无局域网时的备用控制链路。
- 串口桥接：与 STM32 通过 `115200 8N1` 通信。
- 控制状态机：管理 `SAFE`、`RC`、`ARMED`、`RUNNING`、`STOPPED`、`ESTOP`、`ERROR`。
- 心跳保活：定时向 STM32 发送 `HB seq`。
- App 超时保护：Wi-Fi 或蓝牙控制帧超时后立即发送 `S`。
- 断线保护：WebSocket 或 BLE 断开后发送 `S` 和 `DISARM`。
- 日志记录：保存 App 指令、串口命令、STM32 返回、错误原因。

## 3. 技术选型

推荐第一版使用 Python 开发。

| 模块 | 推荐技术 |
| --- | --- |
| Web 框架 | FastAPI |
| WebSocket | FastAPI WebSocket |
| 蓝牙 BLE | BlueZ D-Bus GATT Server |
| 串口通信 | pyserial |
| 异步任务 | asyncio |
| 服务运行 | uvicorn |
| 配置文件 | YAML |
| 日志 | Python logging |
| 开机自启 | systemd |

依赖建议：

```text
fastapi
uvicorn
pyserial
pyyaml
pydantic
dbus-next
```

说明：

- Atlas 200I DK A2 如果没有板载蓝牙，需要使用 Linux 可识别的 USB 蓝牙适配器。
- 第一版蓝牙推荐 BLE GATT，不推荐只做经典蓝牙 SPP，因为 SPP 主要适合 Android，iOS 兼容性差。
- 如果项目只要求 Android 手机，也可以把经典蓝牙 SPP 作为调试备选，但正式需求以 BLE 为准。

## 4. 目录结构要求

建议在 `RC` 目录下建立：

```text
RC/
  atlas_server/
    main.py
    config.py
    config.yaml
    serial_bridge.py
    car_controller.py
    app_protocol.py
    ble_server.py
    transport_manager.py
    models.py
    logger.py
    requirements.txt
    README.md
```

文件职责：

| 文件 | 职责 |
| --- | --- |
| `main.py` | FastAPI 入口，注册 HTTP 和 WebSocket 路由 |
| `config.py` | 加载和校验配置 |
| `config.yaml` | 串口、服务端口、安全阈值配置 |
| `serial_bridge.py` | STM32 串口打开、发送、接收、异常处理 |
| `car_controller.py` | 小车控制状态机、心跳、超时、急停 |
| `app_protocol.py` | App JSON 控制帧解析和校验 |
| `ble_server.py` | BLE GATT 服务、特征值读写、通知状态 |
| `transport_manager.py` | Wi-Fi/WebSocket 与 BLE 控制权统一管理 |
| `models.py` | 状态对象、控制帧、错误码等数据结构 |
| `logger.py` | 日志初始化 |
| `requirements.txt` | Python 依赖 |
| `README.md` | 部署和运行说明 |

## 5. 配置文件需求

`config.yaml` 至少包含：

```yaml
server:
  host: "0.0.0.0"
  port: 8080

bluetooth:
  enabled: true
  adapter: "hci0"
  device_name: "AtlasCar-RC"
  service_uuid: "6e400001-b5a3-f393-e0a9-e50e24dcca9e"
  rx_characteristic_uuid: "6e400002-b5a3-f393-e0a9-e50e24dcca9e"
  tx_characteristic_uuid: "6e400003-b5a3-f393-e0a9-e50e24dcca9e"
  app_timeout_ms: 300
  require_pairing: false

serial:
  port: "/dev/ttyUSB0"
  baudrate: 115200
  timeout_s: 0.05
  write_timeout_s: 0.05

control:
  max_speed: 1000
  app_timeout_ms: 300
  stm32_heartbeat_ms: 100
  control_send_interval_ms: 50
  default_speed_scale: 0.3
  deadzone: 0.08

safety:
  disarm_on_ws_disconnect: true
  disarm_on_ble_disconnect: true
  safe_mode_on_estop: true
  single_controller: true

log:
  level: "INFO"
  file: "logs/atlas_server.log"
```

要求：

- 串口设备名必须可配置。
- 服务端口必须可配置。
- 蓝牙功能必须可开关，避免没有蓝牙硬件时影响 Wi-Fi 控制。
- App 超时时间必须小于下位机 `500 ms` failsafe 时间，建议 `300 ms`。
- 心跳周期必须小于下位机 `500 ms` failsafe 时间，建议 `100 ms`。
- 默认速度倍率第一版建议 `0.3`。

## 6. 串口通信需求

### 6.1 串口参数

必须使用当前下位机配置：

```text
波特率: 115200
数据位: 8
停止位: 1
校验: None
硬件流控: None
换行: \r\n
```

### 6.2 串口发送

上位机发送给 STM32 的命令必须是 ASCII 文本，并追加 `\r\n`。

示例：

```text
V 300 0 -100\r\n
HB 12\r\n
S\r\n
```

### 6.3 串口接收

上位机需要持续读取 STM32 返回行。

常见返回：

```text
OK PONG
OK ST ver=1 mode=RC armed=1 failsafe=0 ...
OK V mode=RC armed=1 failsafe=0 ...
OK S mode=RC armed=1 failsafe=0
ERR LOCKED cmd=V mode=SAFE armed=0 failsafe=0
ERR FAILSAFE timeout
```

接收要求：

- 按行解析。
- 保存最近一条 `OK` 和最近一条 `ERR`。
- 对 `OK ST` 解析出 `mode`、`armed`、`failsafe`、`fl`、`fr`、`rl`、`rr`。
- 遇到 `ERR FAILSAFE timeout` 时，将上位机状态切到 `ERROR` 或 `STOPPED`，并通知 App 需要重新解锁。
- 遇到 `ERR LOCKED` 时停止转发运动命令，提示 App 当前未解锁。

### 6.4 串口异常处理

以下情况必须处理：

- 串口设备不存在。
- 串口打开失败。
- 串口写入超时。
- 串口读取异常。
- USB-TTL 被拔出。

处理要求：

- 标记 `serialOk=false`。
- 停止接受 App 运动控制。
- 向 App 推送错误状态。
- 不要因为串口异常导致服务进程崩溃。
- 支持手动或自动重连串口。

## 7. 下位机初始化流程

服务启动后先打开串口，然后执行基础探测：

```text
PING
ST
```

App 请求开始遥控时执行：

```text
MODE RC
ARM
HB 1
ST
```

期望状态：

```text
mode=RC armed=1 failsafe=0
```

如果 `ARM` 返回：

```text
ERR ARM MODE mode=SAFE
```

则说明没有先成功进入 `MODE RC`，上位机需要重新发送：

```text
MODE RC
ARM
```

不要修改下位机 `ARM` 逻辑。

## 8. HTTP 接口需求

### 8.1 `GET /api/health`

功能：检查 Atlas 服务是否运行。

返回示例：

```json
{
  "ok": true,
  "service": "atlas-rc-server",
  "version": "1.0.0"
}
```

### 8.2 `GET /api/car/status`

功能：查询当前小车状态。

返回示例：

```json
{
  "connected": true,
  "serialOk": true,
  "mode": "RC",
  "armed": true,
  "failsafe": false,
  "controllerConnected": true,
  "state": "ARMED",
  "lastCommand": "V 300 0 -80",
  "lastAck": "OK V mode=RC armed=1 failsafe=0 en=1 fl=220 fr=380 rl=220 rr=380",
  "lastError": "",
  "fl": 220,
  "fr": 380,
  "rl": 220,
  "rr": 380
}
```

### 8.3 `POST /api/car/start`

功能：进入遥控模式并解锁。

上位机动作：

```text
PING
ST
MODE RC
ARM
HB seq
ST
```

成功条件：

```text
mode=RC
armed=1
failsafe=0
```

失败时返回错误原因，不允许 App 进入可控状态。

### 8.4 `POST /api/car/stop`

功能：普通停车。

上位机动作：

```text
S
```

说明：

- 普通停车不一定 `DISARM`。
- 用于摇杆松手、停止按钮。
- 停车后可以继续遥控。

### 8.5 `POST /api/car/disarm`

功能：停车并上锁。

上位机动作：

```text
S
DISARM
```

说明：

- 用于用户结束遥控。
- 之后要继续运动必须重新 `/api/car/start`。

### 8.6 `POST /api/car/estop`

功能：急停。

上位机动作：

```text
S
DISARM
MODE SAFE
```

说明：

- 急停优先级最高。
- 急停后禁用运动控制。
- App 必须重新开始遥控才能恢复。

### 8.7 `POST /api/car/speed-scale`

功能：设置上位机速度倍率。

请求：

```json
{
  "speedScale": 0.3
}
```

要求：

- 范围建议 `0.1..1.0`。
- 默认 `0.3`。
- 最终串口速度仍必须限幅到 `-1000..1000`。

## 9. WebSocket 接口需求

路径：

```text
/ws/control
```

### 9.1 App 到 Atlas 控制帧

摇杆控制：

```json
{
  "type": "control",
  "seq": 100,
  "vx": 300,
  "vy": 0,
  "wz": -80,
  "speedScale": 0.3,
  "ts": 1720000000000
}
```

普通停止：

```json
{
  "type": "stop",
  "seq": 101
}
```

急停：

```json
{
  "type": "estop",
  "seq": 102
}
```

App 心跳：

```json
{
  "type": "heartbeat",
  "seq": 103,
  "ts": 1720000000100
}
```

### 9.2 控制帧校验

上位机必须校验：

- `type` 是否合法。
- `vx`、`vy`、`wz` 是否为数字。
- `vx`、`vy`、`wz` 是否在 `-1000..1000`。
- `speedScale` 是否在允许范围。
- 未解锁时不允许发送 `V` 给 STM32。

非法帧处理：

- 不转发给 STM32。
- 返回错误帧给 App。
- 记录日志。

### 9.3 Atlas 到 App 状态帧

状态帧：

```json
{
  "type": "status",
  "state": "RUNNING",
  "serialOk": true,
  "mode": "RC",
  "armed": true,
  "failsafe": false,
  "lastCommand": "V 300 0 -80",
  "lastAck": "OK V mode=RC armed=1 failsafe=0 en=1 fl=220 fr=380 rl=220 rr=380",
  "lastError": "",
  "latencyMs": 12
}
```

错误帧：

```json
{
  "type": "error",
  "code": "SERIAL_LOCKED",
  "message": "ERR LOCKED cmd=V mode=SAFE armed=0 failsafe=0"
}
```

### 9.4 WebSocket 连接管理

要求：

- 第一版建议只允许一个 App 拥有控制权。
- 第二个客户端可以连接但只能查看状态，不能发送运动控制。
- 主控 App 断开后，上位机必须发送 `S` 和 `DISARM`。
- 主控 App 断开后，控制权释放。
- App 超过 `300 ms` 没有发送 `control` 或 `heartbeat`，上位机必须发送 `S`。

## 10. BLE 蓝牙接口需求

蓝牙作为手机到 Atlas 的备用控制通道，适合没有局域网、Wi-Fi 不稳定或近距离调试场景。蓝牙接入后仍由 Atlas 统一转换为 STM32 串口命令，不允许手机蓝牙直接连接 STM32。

### 10.1 BLE 服务定义

推荐使用 Nordic UART Service 风格的自定义 BLE GATT 服务，便于手机端实现和调试。

| 项目 | UUID | 属性 |
| --- | --- | --- |
| Service | `6e400001-b5a3-f393-e0a9-e50e24dcca9e` | Primary Service |
| RX Characteristic | `6e400002-b5a3-f393-e0a9-e50e24dcca9e` | Write / Write Without Response |
| TX Characteristic | `6e400003-b5a3-f393-e0a9-e50e24dcca9e` | Notify |

设备广播名称：

```text
AtlasCar-RC
```

### 10.2 BLE 数据帧格式

BLE 通道使用与 WebSocket 一致的 JSON 控制帧，按 UTF-8 编码，通过 RX Characteristic 写入。

控制帧：

```json
{"type":"control","seq":100,"vx":300,"vy":0,"wz":-80,"speedScale":0.3,"ts":1720000000000}
```

开始遥控帧：

```json
{"type":"start","seq":99,"ts":1720000000000}
```

停止帧：

```json
{"type":"stop","seq":101}
```

上锁帧：

```json
{"type":"disarm","seq":102}
```

急停帧：

```json
{"type":"estop","seq":103}
```

心跳帧：

```json
{"type":"heartbeat","seq":104,"ts":1720000000100}
```

状态帧通过 TX Characteristic Notify 推送：

```json
{"type":"status","state":"RUNNING","serialOk":true,"mode":"RC","armed":true,"failsafe":false,"lastCommand":"V 300 0 -80","lastAck":"OK V mode=RC armed=1 failsafe=0","lastError":"","transport":"ble"}
```

错误帧：

```json
{"type":"error","code":"BLE_BAD_FRAME","message":"invalid json frame"}
```

### 10.3 BLE 分包要求

BLE 单次传输长度受 MTU 限制，上位机必须考虑分包。

第一版要求：

- App 发送的 JSON 帧长度尽量控制在 `180 bytes` 以内。
- 上位机 BLE RX 侧按换行符 `\n` 或完整 JSON 对象边界组帧。
- 推荐 App 每个 JSON 帧末尾追加 `\n`，上位机收到一行后解析。
- TX Notify 推送状态时，也以 `\n` 结尾。

### 10.4 BLE 连接管理

要求：

- BLE 客户端连接后，不自动获得控制权。
- App 仍必须发送 `start` 或调用等价的开始遥控动作。
- BLE 断开后，如果该 BLE 客户端是当前主控，必须发送 `S` 和 `DISARM`。
- BLE 超过 `300 ms` 没有收到 `control` 或 `heartbeat`，必须发送 `S`。
- BLE 与 Wi-Fi 共用同一套控制状态机、速度限幅、急停逻辑。

### 10.5 BLE 硬件和系统要求

Atlas 上位机需要确认：

```bash
hciconfig
bluetoothctl show
systemctl status bluetooth
```

如果系统没有蓝牙适配器，需要增加 USB BLE 适配器。

部署前需要确认：

- `bluetooth.service` 已启动。
- 当前服务用户有访问 BlueZ D-Bus 的权限。
- BLE 广播名称可被手机扫描到。
- App 可以订阅 TX Characteristic Notify。

## 11. 多传输控制权管理需求

上位机需要统一管理 Wi-Fi/WebSocket 和 BLE 两种控制入口，避免两个手机或两个通道同时控制小车。

### 11.1 控制权原则

- 同一时间只允许一个主控客户端。
- 主控客户端可以来自 `wifi` 或 `ble`。
- 非主控客户端只允许查询状态，不允许发送运动控制。
- 急停不受控制权限制，任何已连接客户端都可以触发急停。
- 当前主控断开、上锁或超时后，控制权释放。

### 11.2 控制权字段

状态中需要增加：

```json
{
  "activeTransport": "wifi",
  "activeController": "192.168.1.23",
  "controllerConnected": true
}
```

取值：

| 字段 | 说明 |
| --- | --- |
| `activeTransport` | `none`、`wifi`、`ble` |
| `activeController` | IP 地址或 BLE 设备地址 |
| `controllerConnected` | 当前主控是否在线 |

### 11.3 控制权冲突处理

当 Wi-Fi 已经是主控，BLE 再发送 `control`：

```json
{"type":"error","code":"CONTROL_BUSY","message":"controller is already active over wifi"}
```

当 BLE 已经是主控，Wi-Fi 再发送 `control`：

```json
{"type":"error","code":"CONTROL_BUSY","message":"controller is already active over ble"}
```

## 12. 控制命令转换需求

Wi-Fi 和 BLE 的 App 控制帧最终都转换为同一套 STM32 命令：

```text
start               -> PING + ST + MODE RC + ARM + HB seq + ST
control(vx, vy, wz) -> V vx vy wz
stop                -> S
disarm              -> S + DISARM
estop               -> S + DISARM + MODE SAFE
```

速度处理流程：

```text
App 原始 vx/vy/wz
  -> 类型检查
  -> 死区处理
  -> speedScale 倍率
  -> 限幅 -1000..1000
  -> 转成整数
  -> 串口发送 V vx vy wz
```

死区建议：

```text
abs(value) < 80 时认为 0
```

如果 App 已经做了死区，上位机仍要再做一次防护。

## 13. 上位机控制循环需求

建议至少四个后台任务：

1. 串口读取任务。
2. STM32 心跳任务。
3. 控制发送任务。
4. Wi-Fi/BLE 连接和超时管理任务。

### 13.1 串口读取任务

职责：

- 持续读取 STM32 返回行。
- 解析 `OK`、`ERR`。
- 更新状态。
- 推送状态到 WebSocket 和 BLE Notify。

### 13.2 心跳任务

职责：

- 在 `mode=RC` 且 `armed=true` 时，每 `100 ms` 发送：

```text
HB seq
```

- `seq` 自增。
- 急停或上锁后停止发送心跳。

### 13.3 控制发送任务

职责：

- 保存当前主控客户端的最新控制目标。
- 每 `50 ms` 判断是否需要发送 `V vx vy wz`。
- 如果 App 超时，发送 `S`。
- 如果当前没有 armed，不发送 `V`。

### 13.4 连接和超时管理任务

职责：

- 记录 WebSocket 主控最后一帧时间。
- 记录 BLE 主控最后一帧时间。
- 当前主控超过 `300 ms` 未发送 `control` 或 `heartbeat` 时发送 `S`。
- 当前主控断开时发送 `S`、`DISARM`，并释放控制权。

## 14. 状态机需求

建议状态：

| 状态 | 含义 |
| --- | --- |
| `BOOT` | 服务刚启动 |
| `SERIAL_READY` | 串口可用，但未进入遥控 |
| `RC_READY` | 已进入 `MODE RC`，未 armed |
| `ARMED` | 已 `ARM`，可接收控制 |
| `RUNNING` | 正在发送运动命令 |
| `STOPPED` | 已停车，可继续控制或上锁 |
| `ESTOP` | 急停状态 |
| `ERROR` | 串口或下位机错误 |

状态转换要求：

- `BOOT -> SERIAL_READY`：串口打开成功。
- `SERIAL_READY -> ARMED`：`MODE RC`、`ARM` 成功。
- `ARMED -> RUNNING`：收到当前主控客户端的有效 `control`。
- `RUNNING -> STOPPED`：收到 `stop` 或 App 超时。
- 任意状态 -> `ESTOP`：收到急停。
- 任意状态 -> `ERROR`：串口异常或下位机 failsafe。

## 15. 安全需求

必须实现：

- App 松手：发送 `S`。
- App 超时：发送 `S`。
- Wi-Fi App 断开：如果是当前主控，发送 `S`、`DISARM`。
- BLE App 断开：如果是当前主控，发送 `S`、`DISARM`。
- 急停：发送 `S`、`DISARM`、`MODE SAFE`。
- 串口异常：禁止继续运动控制。
- 服务退出：尽力发送 `S`、`DISARM`。
- 速度限幅：任何来源的速度都不能超过 `-1000..1000`。
- 未 armed：不发送 `V`。
- 控制权冲突：非主控客户端不能发送 `V`。

下位机已有 `500 ms` failsafe，上位机不能依赖它作为唯一保护。上位机应在 `300 ms` 内主动停车。

## 16. 日志需求

日志至少记录：

- 服务启动和退出。
- 串口打开、关闭、重连。
- Wi-Fi App 连接、断开、控制权变化。
- BLE App 连接、断开、控制权变化。
- `/api/car/start`、`stop`、`disarm`、`estop`。
- BLE `start`、`control`、`stop`、`disarm`、`estop`。
- 发送给 STM32 的关键命令。
- STM32 返回的 `ERR`。
- App 控制超时。

日志格式建议：

```text
2026-07-07 12:00:00 INFO serial open port=/dev/ttyUSB0 baud=115200
2026-07-07 12:00:05 INFO app connected ip=192.168.1.23
2026-07-07 12:00:06 INFO ble connected addr=AA:BB:CC:DD:EE:FF
2026-07-07 12:00:10 WARN app timeout, send S
2026-07-07 12:00:11 ERROR stm32 ERR FAILSAFE timeout
```

## 17. 部署需求

Atlas 上部署步骤需要在 `README.md` 中写清楚：

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn main:app --host 0.0.0.0 --port 8080
```

需要支持 systemd 开机自启。启用 BLE 时，服务需要在 `bluetooth.service` 之后启动。

服务文件示例：

```ini
[Unit]
Description=Atlas RC Server
After=network-online.target bluetooth.service
Wants=bluetooth.service

[Service]
WorkingDirectory=/home/HwHiAiUser/rc/atlas_server
ExecStart=/home/HwHiAiUser/rc/atlas_server/.venv/bin/uvicorn main:app --host 0.0.0.0 --port 8080
Restart=always
RestartSec=2
User=HwHiAiUser

[Install]
WantedBy=multi-user.target
```

## 18. 测试需求

### 18.1 串口测试

必须能从 Atlas 发送：

```text
PING
ST
MODE TEST
V 300 0 0
S
DISARM
MODE SAFE
```

### 18.2 HTTP 测试

必须通过：

```text
GET  /api/health
GET  /api/car/status
POST /api/car/start
POST /api/car/stop
POST /api/car/disarm
POST /api/car/estop
```

### 18.3 WebSocket 测试

必须能发送：

```json
{"type":"control","seq":1,"vx":300,"vy":0,"wz":0,"speedScale":0.3}
{"type":"stop","seq":2}
{"type":"disarm","seq":3}
{"type":"estop","seq":4}
```

### 18.4 BLE 测试

必须验证：

- 手机能扫描到 `AtlasCar-RC`。
- 手机能连接 BLE GATT 服务。
- App 能向 RX Characteristic 写入 `control`、`stop`、`estop`。
- App 能订阅 TX Characteristic 并收到 `status`、`error`。
- BLE 断开后，如果 BLE 是主控，小车停车并上锁。
- BLE 超过 `300 ms` 无控制帧或心跳后，小车停车。

测试帧：

```json
{"type":"control","seq":1,"vx":300,"vy":0,"wz":0,"speedScale":0.3}
{"type":"stop","seq":2}
{"type":"estop","seq":3}
```

### 18.5 多通道冲突测试

必须验证：

- Wi-Fi 已获得控制权时，BLE 不能发送运动控制。
- BLE 已获得控制权时，Wi-Fi 不能发送运动控制。
- 任意通道都可以触发急停。
- 当前主控断开后，另一通道可以重新开始遥控。

### 18.6 安全测试

必须验证：

- Wi-Fi App 断开后小车停车。
- BLE App 断开后小车停车。
- App 停止发包超过 `300 ms` 后小车停车。
- Atlas 服务退出时尽力停车。
- STM32 返回 `ERR FAILSAFE timeout` 后 App 显示错误。
- 急停后必须重新 start 才能继续控制。

## 19. 验收标准

上位机开发完成后应满足：

- 不修改 STM32 下位机代码即可遥控。
- 手机 App 能通过 WebSocket 控制 `V vx vy wz`。
- 手机 App 能通过 BLE 控制 `V vx vy wz`。
- App 松手、断线、退后台时小车停车。
- 急停能执行 `S`、`DISARM`、`MODE SAFE`。
- 下位机状态和错误能显示到 App。
- 串口异常不会导致上位机服务崩溃。
- Wi-Fi 和 BLE 不能同时获得运动控制权。
- 当前主控断开或超时后必须停车并释放控制权。
- 所有速度命令都有限幅和死区处理。
- 有部署说明和测试说明。
