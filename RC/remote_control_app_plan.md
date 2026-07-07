# 手机 App 遥控小车开发方案

## 1. 目标与总体架构

目标：手机 App 通过 Wi-Fi 控制小车运动，上位机使用华为 Atlas 200I DK A2，Atlas 负责接收手机控制指令、转换为 STM32 下位机串口命令，并维护心跳、急停、状态查询和异常保护。

推荐架构：

```text
手机 App
  |
  | Wi-Fi / LAN
  | WebSocket 控制流 + HTTP 状态/配置接口
  v
Atlas 200I DK A2 上位机遥控服务
  |
  | UART / USB-TTL, 115200 8N1, ASCII command
  v
STM32 下位机驱动固件
  |
  | FR + STEP
  v
LV8731V 步进电机驱动板 + 四轮底盘
```

分层职责：

| 层级 | 主要职责 |
| --- | --- |
| 手机 App | 摇杆 UI、急停、连接状态显示、速度档位、发送控制帧 |
| Atlas 上位机 | 网络服务、鉴权/连接管理、摇杆到串口命令转换、串口收发、心跳保活、异常急停 |
| STM32 下位机 | 按 `driver.md` 协议执行运动命令、底层电机驱动、500 ms 超时停车 |

本项目现有下位机协议来自：

```text
C:\Users\lenovo\Desktop\Led_Test\智能系统设计\driver.md
C:\Users\lenovo\Desktop\Led_Test\Core
```

已确认的关键下位机能力：

- 串口：`USART1`, `PA9 TX`, `PA10 RX`, `115200 8N1`, 无校验、无硬件流控。
- 命令：ASCII 文本，以 `\r\n` 或 `\n` 结束。
- 遥控模式：`MODE RC` 后 `ARM`，才允许运动。
- 心跳：`HB [seq]`，建议 `100..200 ms` 一次。
- 超时保护：`DRIVE_CMD_TIMEOUT_MS = 500 ms`，超时自动停车并上锁。
- 推荐运动命令：`V vx vy wz`，范围均为 `-1000..1000`。
- 急停/松手：发送 `S`，必要时再发送 `DISARM`。

## 2. 通信协议设计

### 2.1 App 与 Atlas

推荐使用 WebSocket 作为实时控制通道，HTTP 作为状态查询和配置通道。

原因：

- 摇杆控制需要低延迟连续发送，WebSocket 比轮询 HTTP 更合适。
- App 断开连接时，Atlas 可以立即检测并下发 `S`、`DISARM`。
- HTTP 适合做启动状态、设备信息、日志和配置。

Atlas 服务监听示例：

```text
HTTP:      http://<atlas_ip>:8080
WebSocket: ws://<atlas_ip>:8080/ws/control
```

HTTP 接口建议：

| 方法 | 路径 | 功能 |
| --- | --- | --- |
| `GET` | `/api/health` | Atlas 服务存活检查 |
| `GET` | `/api/car/status` | 查询当前串口、模式、armed、failsafe、轮速 |
| `POST` | `/api/car/start` | 初始化遥控：`PING`、`ST`、`MODE RC`、`ARM` |
| `POST` | `/api/car/stop` | 停车：`S` |
| `POST` | `/api/car/estop` | 急停：`S`、`DISARM`、`MODE SAFE` |
| `POST` | `/api/car/speed` | 设置 App 速度倍率或下位机默认速度 |

WebSocket 控制帧建议统一使用 JSON：

```json
{
  "type": "control",
  "seq": 1024,
  "vx": 300,
  "vy": 0,
  "wz": -80,
  "speedScale": 0.6,
  "ts": 1720000000000
}
```

字段含义：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `type` | string | `control`、`stop`、`estop`、`heartbeat` |
| `seq` | number | App 递增序号，用于丢包和延迟观察 |
| `vx` | number | 前后速度，正数前进，负数后退 |
| `vy` | number | 横移速度，正数右移，负数左移 |
| `wz` | number | 旋转速度，正数右转，负数左转 |
| `speedScale` | number | App 侧速度倍率，建议 `0.2..1.0` |
| `ts` | number | App 发送时间戳，毫秒 |

App 发送频率：

- 摇杆按下并移动时：`20 Hz`，即每 `50 ms` 发送一次 `control`。
- 摇杆保持不变时：仍建议 `10..20 Hz` 发送，避免 Atlas 误判 App 静默。
- 摇杆松手：立即发送 `{"type":"stop"}`，Atlas 立刻转发 `S`。
- 急停按钮：立即发送 `{"type":"estop"}`，Atlas 转发 `S`、`DISARM`、`MODE SAFE`。

Atlas 返回给 App 的状态帧：

```json
{
  "type": "status",
  "connected": true,
  "serialOk": true,
  "mode": "RC",
  "armed": true,
  "failsafe": false,
  "lastCommand": "V 300 0 -80",
  "lastAck": "OK V mode=RC armed=1 failsafe=0 en=1 fl=220 fr=380 rl=220 rr=380",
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

### 2.2 Atlas 与 STM32

Atlas 必须严格按下位机协议发送串口文本命令。

串口参数：

```text
baudrate = 115200
bytesize = 8
parity   = none
stopbits = 1
timeout  = 0.05 s
newline  = "\r\n"
```

启动流程：

```text
PING
ST
MODE RC
ARM
HB 1
```

正常遥控：

```text
V vx vy wz
```

示例：

```text
V 500 0 0       # 前进
V -500 0 0      # 后退
V 0 -400 0      # 左平移
V 0 400 0       # 右平移
V 300 0 -100    # 前进并左转
V 300 0 100     # 前进并右转
V 0 0 0         # 停止轮速，仍保持 RC armed
```

心跳策略：

- Atlas 到 STM32：每 `100 ms` 发送 `HB seq`。
- 如果最近 `100 ms` 内已经发送过有效 `V` 命令，可以跳过一次 `HB`，但实现上更简单可靠的方式是独立心跳线程持续发送 `HB`。
- App 到 Atlas：WebSocket 控制帧超时阈值建议 `300 ms`。超过阈值没有收到 App 控制帧，Atlas 立即发送 `S`，继续保持 `HB` 或进入 `DISARM`，视当前安全策略决定。

安全建议：

| 场景 | Atlas 动作 | STM32 结果 |
| --- | --- | --- |
| App 摇杆松手 | `S` | 停车，仍可继续遥控 |
| App WebSocket 断开 | `S`、`DISARM` | 停车并上锁 |
| Atlas 服务退出 | 退出钩子发送 `S`、`DISARM` | 停车并上锁 |
| 串口异常 | 停止接收 App 控制，提示错误 | STM32 最多 500 ms 超时停车 |
| 急停按钮 | `S`、`DISARM`、`MODE SAFE` | 停车、安全模式 |
| 下位机返回 `ERR FAILSAFE timeout` | 停止转发运动命令，App 显示需重新解锁 | 下位机已停车并上锁 |

## 3. Atlas 上位机需要做什么

### 3.1 硬件连接

推荐两种方式：

1. USB-TTL 转串口连接 Atlas 和 STM32。
2. 使用 Atlas 可用 UART 引脚连接 STM32 `USART1`。

接线要求：

| Atlas / USB-TTL | STM32 |
| --- | --- |
| TX | PA10 / USART1_RX |
| RX | PA9 / USART1_TX |
| GND | GND |

注意：

- 电平必须匹配，通常使用 `3.3 V TTL`，不要把 `5 V` 串口直接接入不耐受的引脚。
- Atlas 与 STM32 必须共地。
- 如果使用 USB-TTL，Atlas 上常见设备名可能是 `/dev/ttyUSB0` 或 `/dev/ttyACM0`。
- 上位机服务启动前先确认当前用户有串口权限，Linux 下可能需要加入 `dialout` 组或使用 udev 规则。

### 3.2 软件服务职责

Atlas 上位机建议使用 Python 实现第一版，框架选择：

- `FastAPI`：提供 HTTP 和 WebSocket。
- `pyserial`：串口通信。
- `uvicorn`：运行服务。
- `asyncio`：管理 WebSocket 控制流、串口发送队列、心跳任务、状态广播。

推荐目录结构：

```text
RC/
  atlas_server/
    main.py              # FastAPI 入口
    serial_bridge.py     # STM32 串口收发
    car_controller.py    # RC 状态机、命令限幅、心跳、急停
    protocol.py          # App JSON 协议与 STM32 文本命令转换
    config.yaml          # 串口、端口、速度限制配置
    requirements.txt
  mobile_app/
    ...                  # Flutter 或 Android 工程
  docs/
    test_checklist.md
```

配置文件建议：

```yaml
server:
  host: "0.0.0.0"
  port: 8080

serial:
  port: "/dev/ttyUSB0"
  baudrate: 115200
  timeout_s: 0.05

control:
  max_speed: 1000
  default_speed_scale: 0.5
  app_timeout_ms: 300
  stm32_heartbeat_ms: 100
  send_interval_ms: 50
```

### 3.3 Atlas 内部模块设计

`SerialBridge`：

- 打开串口。
- 提供 `send_line(cmd: str)`，自动追加 `\r\n`。
- 后台读取 STM32 返回行。
- 将 `OK ...` 和 `ERR ...` 推送给 `CarController`。
- 串口断开时标记 `serialOk=false`，停止接受运动控制。

`CarController`：

- 保存当前状态：`mode`、`armed`、`failsafe`、最近 App 控制时间、最近 STM32 应答。
- 启动时执行 `PING`、`ST`。
- App 点击连接或开始遥控时执行 `MODE RC`、`ARM`。
- 将 App 的 `vx/vy/wz` 限幅到 `-1000..1000`。
- 对速度做倍率缩放和死区处理。
- 按固定周期向 STM32 发送最新的 `V vx vy wz`。
- 独立发送 `HB seq`，保证不触发 500 ms 下位机超时。
- 检测 App 超时并发送 `S`。
- 处理 `stop`、`estop`、WebSocket 断开。

`WebSocketManager`：

- 限制同一时间只有一个主控 App 可以控制小车。
- 后来的客户端只能查看状态，除非当前主控释放控制权。
- 定期向 App 广播状态。

### 3.4 Atlas 控制状态机

推荐状态：

```text
BOOT
  -> SERIAL_READY
  -> RC_READY
  -> ARMED
  -> RUNNING
  -> STOPPED
  -> ESTOP
  -> ERROR
```

状态转换：

| 当前状态 | 事件 | 动作 | 下一状态 |
| --- | --- | --- | --- |
| `BOOT` | 服务启动 | 打开串口，发送 `PING` | `SERIAL_READY` |
| `SERIAL_READY` | App 请求开始 | `MODE RC`, `ARM` | `ARMED` |
| `ARMED` | 收到控制帧 | `V vx vy wz` | `RUNNING` |
| `RUNNING` | 摇杆松手 | `S` | `STOPPED` |
| `RUNNING` | App 超时/断开 | `S`, `DISARM` | `STOPPED` |
| 任意 | 急停 | `S`, `DISARM`, `MODE SAFE` | `ESTOP` |
| 任意 | 串口错误 | 停止转发命令 | `ERROR` |

### 3.5 Atlas 伪代码

```python
async def start_rc():
    await serial.send_line("PING")
    await serial.send_line("ST")
    await serial.send_line("MODE RC")
    await serial.send_line("ARM")
    await serial.send_line("HB 1")

async def control_loop():
    while True:
        if app_timed_out():
            await serial.send_line("S")
            current_v = (0, 0, 0)
        elif armed and latest_control:
            vx, vy, wz = apply_deadzone_and_scale(latest_control)
            await serial.send_line(f"V {vx} {vy} {wz}")
        await asyncio.sleep(0.05)

async def heartbeat_loop():
    seq = 1
    while True:
        if armed:
            await serial.send_line(f"HB {seq}")
            seq += 1
        await asyncio.sleep(0.1)

async def on_websocket_disconnect():
    await serial.send_line("S")
    await serial.send_line("DISARM")
```

### 3.6 Atlas 开发步骤

1. 建立 Python 虚拟环境。

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install fastapi uvicorn pyserial pyyaml
```

2. 先写串口自测脚本，验证 Atlas 到 STM32。

测试命令：

```text
PING
ST
MODE TEST
F 300
S
DISARM
MODE SAFE
```

3. 实现 `SerialBridge`，确保能稳定收发 `OK`、`ERR` 文本行。

4. 实现 `CarController`，只提供命令行或 HTTP 测试接口。

5. 增加 WebSocket `/ws/control`，接收 JSON 控制帧。

6. 增加状态广播，让 App 能显示连接、armed、failsafe、最近错误。

7. 做异常处理：

- WebSocket 断开：`S`、`DISARM`。
- App 控制帧超过 `300 ms` 未到：`S`。
- 串口写失败：停止接收运动控制，显示错误。
- 下位机返回 `ERR FAILSAFE timeout`：标记 failsafe，需要重新 `MODE RC`、`ARM`。

8. 设置开机自启。

建议使用 `systemd`：

```ini
[Unit]
Description=Car Remote Control Service
After=network-online.target

[Service]
WorkingDirectory=/home/HwHiAiUser/rc/atlas_server
ExecStart=/home/HwHiAiUser/rc/atlas_server/.venv/bin/uvicorn main:app --host 0.0.0.0 --port 8080
Restart=always
RestartSec=2
User=HwHiAiUser

[Install]
WantedBy=multi-user.target
```

## 4. STM32 下位机需要做什么

当前 `Core` 驱动已经具备遥控所需基础能力，原则上不需要大改底层电机逻辑。下位机需要完成和确认以下事项。

### 4.1 保持已有驱动职责

下位机继续负责：

- 解析 `USART1` ASCII 命令。
- 执行 `MODE RC`、`ARM`、`HB`、`S`、`V vx vy wz`。
- 在 `RC` 模式下检查 `armed` 和 `failsafe`。
- 500 ms 未收到运动命令或心跳时自动停车。
- 使用 `Drive_SetVector(vx, vy, wz)` 做麦克纳姆轮速度换算。
- 使用 FR 和 STEP 驱动 LV8731V。

### 4.2 下位机需要核查的代码点

已有宏参数：

```c
#define DRIVE_MAX_SPEED              1000
#define DRIVE_DEFAULT_SPEED          500
#define DRIVE_STEP_LIMIT             1000
#define DRIVE_MAX_STEP_FREQ_HZ       4000U
#define DRIVE_STEP_MIN_HALF_US       125U
#define DRIVE_MAX_TURN_ANGLE_DEG     90
#define DRIVE_PROTOCOL_VERSION       1
#define DRIVE_CMD_TIMEOUT_MS         500U
```

主循环需持续调用：

```c
while (1)
{
    Drive_Task();
}
```

串口初始化需保持：

```text
USART1
115200
8N1
TX PA9
RX PA10
```

### 4.3 建议补充或确认的下位机事项

1. 确认串口接收可靠性。

当前驱动使用 `Drive_Task()` 轮询处理串口和步进脉冲，需要确认在最高 STEP 频率时仍能及时处理串口输入。如果后续发现高速度下串口丢字符，再考虑改为中断或 DMA 接收。

2. 确认 `Drive_UART_ErrorCallback`。

当前错误回调为空，建议后续补充错误清除和接收恢复逻辑。第一阶段如果轮询读 RXNE 已稳定，可以先不改。

3. 确认 `S` 的安全性。

`S` 应始终停车，即使当前未 armed 或处于 failsafe，也应能停车。当前协议满足这个思路。

4. 确认 `MODE SAFE` 行为。

急停后 Atlas 会发送 `MODE SAFE`，下位机应停车、清 armed、清运动目标。当前 `Drive_SetMode()` 会先 `Drive_Stop()`。

5. 做轮向校准。

如果某个轮子方向反了，优先改：

```c
WHEEL_FL_DIR_SIGN
WHEEL_FR_DIR_SIGN
WHEEL_RL_DIR_SIGN
WHEEL_RR_DIR_SIGN
```

如果整块驱动板方向电平反了，再改：

```c
DRIVE_DIR_FORWARD_LEVEL
DRIVE_DIR_REVERSE_LEVEL
```

### 4.4 下位机验收测试

串口基础测试：

```text
PING
ST
```

期望：

```text
OK PONG
OK ST ver=1 mode=SAFE armed=0 failsafe=0 ...
```

遥控解锁：

```text
MODE RC
ARM
ST
```

期望：

```text
mode=RC armed=1 failsafe=0
```

轮子架空低速测试：

```text
V 300 0 0
S
V -300 0 0
S
V 0 -300 0
S
V 0 300 0
S
V 300 0 -100
S
V 300 0 100
S
```

超时停车测试：

```text
MODE RC
ARM
V 300 0 0
```

然后停止发送所有命令，约 `500 ms` 后应返回：

```text
ERR FAILSAFE timeout
```

## 5. 手机 App 需要做什么

### 5.1 技术选型

推荐使用 Flutter 开发 Android App。

理由：

- 开发速度快，UI 摇杆、按钮、状态栏容易实现。
- 后续如需 iOS 或平板端，迁移成本低。
- WebSocket、HTTP、状态管理生态成熟。

如果只面向 Android 且团队熟悉原生，也可以使用 Kotlin + Jetpack Compose。本文以下步骤按 Flutter 描述。

### 5.2 App 功能清单

首版必须功能：

| 功能 | 说明 |
| --- | --- |
| Atlas IP 配置 | 输入或扫描上位机 IP，例如 `192.168.1.50:8080` |
| 连接/断开 | 建立 WebSocket，显示连接状态 |
| 解锁/上锁 | 调用 `/api/car/start` 和 `/api/car/estop` 或 `/api/car/stop` |
| 虚拟摇杆 | 输出 `vx`、`vy`，控制前后和横移 |
| 旋转控制 | 右侧摇杆或左右旋转按钮输出 `wz` |
| 速度档位 | 低/中/高，例如 `30%`、`60%`、`100%` |
| 急停 | 大按钮，任何页面状态下立即发送 `estop` |
| 状态显示 | connected、serialOk、mode、armed、failsafe、lastAck |
| 松手停车 | 摇杆释放立即发送 `stop` |

建议 UI 布局：

```text
顶部状态栏：Atlas IP、连接状态、串口状态、mode/armed/failsafe

中部：
  左侧虚拟摇杆：前后 vx + 横移 vy
  右侧旋转控制：wz，可用小摇杆或左右转按钮

底部：
  速度档位：低 / 中 / 高
  停止按钮：S
  急停按钮：ESTOP
```

### 5.3 摇杆到速度映射

左摇杆坐标：

```text
x: -1.0..1.0, 左负右正
y: -1.0..1.0, 上正下负
```

映射为：

```text
vx = y * 1000 * speedScale
vy = x * 1000 * speedScale
```

右旋转控制：

```text
wz = rotateX * 1000 * speedScale
```

死区：

```text
if abs(axis) < 0.08:
    axis = 0
```

限幅：

```text
vx, vy, wz 均限制在 -1000..1000
```

低速建议：

| 档位 | `speedScale` |
| --- | --- |
| 低速 | `0.3` |
| 中速 | `0.6` |
| 高速 | `1.0` |

首次实车测试建议只开放低速和中速，高速待方向、刹停、网络稳定性验证后再开放。

### 5.4 App 网络流程

启动：

1. 读取本地保存的 Atlas 地址。
2. 调用 `GET /api/health`。
3. 用户点击连接后建立 WebSocket。
4. 调用 `POST /api/car/start`。
5. 收到 `mode=RC`、`armed=true` 后允许摇杆输出。

控制：

1. 摇杆移动时每 `50 ms` 发送一次 `control`。
2. 摇杆松手立即发送 `stop`。
3. App 退到后台、锁屏、页面销毁时发送 `stop`，然后断开 WebSocket。
4. 点击急停时发送 `estop`，并禁用摇杆，直到用户重新连接并解锁。

断线重连：

1. WebSocket 断开后 UI 显示未连接。
2. App 不在本地缓存未发送运动命令，不做离线重放。
3. 重连后必须重新调用 `/api/car/start`。

### 5.5 Flutter 开发步骤

1. 创建工程。

```bash
flutter create mobile_app
cd mobile_app
```

2. 添加依赖。

建议依赖：

```yaml
dependencies:
  flutter:
    sdk: flutter
  web_socket_channel: ^3.0.0
  http: ^1.2.0
  shared_preferences: ^2.2.0
```

如果使用现成摇杆组件，可增加：

```yaml
  flutter_joystick: ^0.2.1
```

也可以自绘摇杆，避免组件样式和触控行为不可控。

3. 建立数据模型。

```dart
class ControlFrame {
  final int seq;
  final int vx;
  final int vy;
  final int wz;
  final double speedScale;
}
```

4. 实现 `RemoteApi`。

职责：

- `health()`
- `startCar()`
- `stopCar()`
- `estop()`
- `connectWebSocket()`
- `sendControl(vx, vy, wz)`
- `dispose()`

5. 实现摇杆页面。

状态：

- `connected`
- `serialOk`
- `armed`
- `failsafe`
- `speedScale`
- `lastAck`
- `lastError`

交互：

- 连接按钮：连接 WebSocket + `POST /api/car/start`。
- 停止按钮：`stop`。
- 急停按钮：`estop`。
- 摇杆移动：更新本地速度目标，由定时器每 `50 ms` 发出。
- 摇杆松手：速度目标归零并立即 `stop`。

6. 实现生命周期保护。

Flutter 中监听 App 生命周期：

- `paused`
- `inactive`
- `detached`

进入这些状态时发送 `stop`。如果用户明确退出控制页，也发送 `stop` 或 `estop`。

7. 真机调试。

手机和 Atlas 接入同一局域网，确认：

```text
手机可访问 http://<atlas_ip>:8080/api/health
```

再测试 WebSocket 控制。

### 5.6 App 控制发送伪代码

```dart
Timer.periodic(const Duration(milliseconds: 50), (_) {
  if (!connected || !armed || estopped) return;

  final vx = applyScaleAndDeadzone(leftJoystickY);
  final vy = applyScaleAndDeadzone(leftJoystickX);
  final wz = applyScaleAndDeadzone(rightJoystickX);

  ws.send(jsonEncode({
    "type": "control",
    "seq": seq++,
    "vx": vx,
    "vy": vy,
    "wz": wz,
    "speedScale": speedScale,
    "ts": DateTime.now().millisecondsSinceEpoch
  }));
});

void onJoystickRelease() {
  ws.send(jsonEncode({"type": "stop", "seq": seq++}));
}

void onEmergencyStop() {
  ws.send(jsonEncode({"type": "estop", "seq": seq++}));
}
```

## 6. 安全策略

安全保护要分三层，不能只依赖 App。

### 6.1 App 层

- 摇杆松手立即发送 `stop`。
- 进入后台立即发送 `stop`。
- UI 上急停按钮常驻。
- 未连接、未 armed、failsafe 时禁用摇杆。
- 不做离线命令缓存。

### 6.2 Atlas 层

- App 超过 `300 ms` 无控制帧，发送 `S`。
- WebSocket 断开，发送 `S`、`DISARM`。
- 急停，发送 `S`、`DISARM`、`MODE SAFE`。
- 串口异常，停止接受运动控制。
- 限制同一时间只能有一个主控客户端。
- 所有速度命令限幅到 `-1000..1000`。

### 6.3 STM32 层

- 只有 `MODE RC` + `ARM` 后执行运动。
- `500 ms` 未收到运动命令或 `HB` 自动停车。
- `S` 始终停车。
- `MODE SAFE` 停车并清除 armed。

## 7. 联调顺序

### 阶段 1：下位机串口确认

使用串口助手或 Atlas 串口脚本：

```text
PING
ST
MODE TEST
V 300 0 0
S
DISARM
MODE SAFE
```

通过标准：

- 能收到 `OK PONG`。
- `V` 命令轮子动作正确。
- `S` 能立即停车。

### 阶段 2：Atlas 串口桥接

在 Atlas 上运行串口测试程序。

通过标准：

- `PING`、`ST` 返回正常。
- `MODE RC`、`ARM` 后连续发送 `V 300 0 0` 小车持续前进。
- 停止发送后 500 ms 左右下位机返回 `ERR FAILSAFE timeout`。

### 阶段 3：Atlas HTTP/WebSocket

用电脑或手机浏览器/Postman 测：

```text
GET  /api/health
POST /api/car/start
WS   /ws/control
POST /api/car/estop
```

通过标准：

- App 模拟控制帧能转成 `V vx vy wz`。
- WebSocket 断开后小车停车并上锁。
- 急停后必须重新 `start` 才能继续控制。

### 阶段 4：App 架空测试

将车轮架空。

测试：

- 前进、后退。
- 左平移、右平移。
- 左转、右转。
- 松手停车。
- 急停。
- App 后台停车。
- 手机关 Wi-Fi 停车。

### 阶段 5：低速落地测试

只启用低速档 `speedScale=0.3`。

测试：

- 直线前进 1 米。
- 低速后退。
- 小幅转向。
- 急停距离。
- Wi-Fi 弱信号时是否停车。

### 阶段 6：中高速测试

完成低速测试后再开放 `0.6` 和 `1.0` 档位。

通过标准：

- 方向正确。
- 松手停车响应稳定。
- WebSocket 断开、App 退出、Atlas 服务重启均不会导致小车继续运动。

## 8. 第一版实现建议

第一版不要加入复杂功能，先把遥控链路做稳。

优先级 P0：

- Atlas 串口桥接。
- Atlas WebSocket 控制。
- App 虚拟摇杆。
- 心跳和超时停车。
- 急停。
- 状态显示。

优先级 P1：

- 速度档位。
- 单客户端控制锁。
- 日志页面。
- 自动扫描 Atlas IP。
- 下位机错误信息转中文提示。

优先级 P2：

- 控制录像/回放。
- 摄像头画面叠加。
- 自动模式与遥控模式切换。
- 用户登录或 token 鉴权。

## 9. 关键参数建议

| 参数 | 建议值 | 说明 |
| --- | --- | --- |
| App 控制发送周期 | `50 ms` | 20 Hz，足够平滑 |
| Atlas 到 STM32 心跳 | `100 ms` | 小于 500 ms 超时阈值 |
| App 超时停车阈值 | `300 ms` | 早于 STM32 500 ms failsafe |
| 首次测试速度倍率 | `0.3` | 降低调试风险 |
| WebSocket 状态广播 | `100..200 ms` | UI 足够实时 |
| 串口写入换行 | `\r\n` | 兼容当前下位机 |
| 串口读取超时 | `50 ms` | 不阻塞控制循环 |

## 10. 验收标准

功能验收：

- 手机 App 能连接 Atlas。
- App 点击开始后，STM32 进入 `mode=RC armed=1 failsafe=0`。
- 摇杆能控制 `vx`、`vy`、`wz` 三个方向。
- 松手后小车立即停车。
- 急停后小车停车并进入安全状态。
- App 断网、退后台、关闭页面后小车不会继续运动。

安全验收：

- Atlas 停止发送命令后，STM32 在约 `500 ms` 后 failsafe 停车。
- Atlas 主动检测 App 超时后，在 `300 ms` 左右发送 `S`。
- 串口断开时 App UI 显示错误，摇杆不可继续控制。
- 高速档必须经过低速和中速测试后再开放。

工程验收：

- Atlas 服务可开机自启。
- App 可配置 Atlas IP。
- 日志能记录最近 `OK/ERR`。
- 代码中所有速度输出均有限幅。
- 文档中记录最终串口设备名、Atlas IP、测试结果。

## 11. 推荐下一步

建议按下面顺序开始实际开发：

1. 在 `RC/atlas_server` 先实现串口桥接脚本，跑通 `PING`、`ST`、`MODE RC`、`ARM`、`V`、`S`。
2. 在 Atlas 上实现 FastAPI + WebSocket，把电脑端 JSON 控制帧转为串口 `V vx vy wz`。
3. 用浏览器或 Postman 模拟 App，完成断线、超时、急停测试。
4. 创建 Flutter App，实现连接页、状态栏、摇杆、速度档、急停。
5. 先架空车轮联调，再低速落地测试。

