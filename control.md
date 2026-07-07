# Atlas200I DK A2 上位机遥控实现计划

## 1. 项目定位

当前仓库是 STM32 下位机整体工程。下位机已经能够通过 `USART1` 接收 ASCII 串口命令，并驱动 LV8731V 多路步进电机模块控制麦克纳姆轮底盘。

新的遥控方案不建议让手机 App 直接控制 STM32，而是采用：

```text
手机 App / 浏览器遥控界面
        |
        | Wi-Fi / 局域网 / PC 共享网络
        v
Atlas200I DK A2 上位机遥控服务
        |
        | USB-TTL 串口，115200 8N1
        v
STM32F103 下位机固件
        |
        | STEP / FR / ST GPIO
        v
LV8731V 电机驱动模块 -> 麦克纳姆轮底盘
```

分工原则：

- STM32 负责实时电机控制、STEP 脉冲、安全停车、底盘状态返回。
- Atlas200I DK A2 负责网络通信、App 接入、命令限幅、模式管理、日志记录，后续也可以负责视觉循迹和红绿灯识别。
- App 只负责人机交互，不直接处理底盘实时控制细节。

## 2. 现有下位机基础

当前下位机已有能力：

- 串口：`USART1`，`PA9` 为 TX，`PA10` 为 RX，`115200 8N1`。
- 速度范围：`0..1000`。
- 最大 STEP 频率：`4000 Hz`。
- 已有命令：
  - `F [speed]`：前进。
  - `B [speed]`：后退。
  - `SL [speed]`：左平移。
  - `SR [speed]`：右平移。
  - `T speed angle`：行进中转向。
  - `S`：停止。
  - `SPD [speed]`：查询或设置默认速度。
  - `ST`：状态查询。
  - `PING`：通信测试。
  - `HELP`：帮助。
  - `W fl fr rl rr`：四轮原始速度调试。

第一版遥控可以复用这些命令，但为了安全和体验，正式遥控前应对下位机做一轮协议和安全改进。

## 3. 推荐硬件连接

### 3.1 Atlas 与 STM32 串口连接

推荐使用 USB-TTL 串口模块连接 Atlas200I DK A2 和 STM32，而不是直接把两块板的未知电平接口相连。

```text
Atlas USB 口
  -> USB-TTL 模块
      TXD -> STM32 PA10 / USART1_RX
      RXD -> STM32 PA9  / USART1_TX
      GND -> STM32 GND
```

注意事项：

- USB-TTL 模块必须使用 `3.3V TTL` 电平。
- Atlas、STM32、电机驱动电源必须共地。
- 不要把 USB-TTL 的 `5V` 输出直接接到 STM32 信号脚。
- 电机电源和控制电源尽量分开供电，避免电机启动导致 Atlas 或 STM32 掉电。

### 3.2 Atlas 网络连接

根据 `Atlas200I DK A2环境搭建指南.docx`，Atlas 可通过 Type-C USB 虚拟网卡远程访问：

- 默认 USB 地址：`192.168.0.2`。
- Windows 侧需要安装或选择 `USB RNDIS6` 适配器。
- 也可以通过 PC 共享网络，把 Atlas 配置到 `192.168.137.x` 网段。

开发阶段推荐：

```text
PC 浏览器 / 手机 App
        |
同一局域网或 PC 热点
        |
Atlas200I DK A2
        |
USB-TTL 串口
        |
STM32
```

如果手机无法直接访问 Atlas，可以先用 PC 浏览器访问 Atlas 服务完成联调，再配置 PC 热点或路由器让手机与 Atlas 处于同一网段。

## 4. 下位机需要改进的内容

### 4.1 增加遥控安全超时

目的：App 断开、Atlas 服务崩溃、串口线松动、网络卡死时，小车必须自动停止。

建议新增参数：

```c
#define DRIVE_CMD_TIMEOUT_MS 500
```

建议新增状态：

```c
static uint32_t s_last_command_tick;
static uint8_t s_armed;
static uint8_t s_failsafe_active;
```

处理逻辑：

- 每次收到有效运动命令时更新 `s_last_command_tick`。
- `Drive_Task()` 中周期检查当前时间。
- 如果已解锁且超过 `DRIVE_CMD_TIMEOUT_MS` 没有收到控制命令，立即执行 `Drive_Stop()`。
- 超时后状态返回 `failsafe=1`。
- 超时后需要重新 `ARM` 才能继续运动；`HB` 只做保活，不单独解除 `failsafe`。

建议新增命令：

```text
HB [seq]      心跳，不改变运动状态，返回 OK HB [seq]
ARM           解锁遥控，允许运动
DISARM        上锁并停车
```

### 4.2 增加遥控模式

后续项目可能同时有遥控、循迹、红绿灯自动驾驶，因此下位机应有模式概念。

建议新增命令：

```text
MODE RC       进入遥控模式
MODE TEST     进入串口测试模式，不需要 ARM/HB，便于手动调试
MODE AUTO     进入自动模式预留
MODE SAFE     安全模式，停车并锁定运动命令
```

建议规则：

- 上电默认 `SAFE`。
- `MODE RC` 后仍需 `ARM`，之后才执行遥控运动命令。
- `MODE TEST` 仅用于串口助手手动调试，进入后可直接执行运动命令，不触发 RC 心跳超时。
- `MODE AUTO` 暂时只预留，不立即实现自动驾驶。

### 4.3 增加向量控制命令

当前 `F/B/SL/SR/T` 适合按钮控制，但虚拟摇杆更适合直接发送底盘速度向量。

建议新增命令：

```text
V vx vy wz
```

参数定义：

- `vx`：前后速度，范围 `-1000..1000`，正数前进，负数后退。
- `vy`：横移速度，范围 `-1000..1000`，正数右移，负数左移。
- `wz`：旋转速度，范围 `-1000..1000`，正数右转，负数左转。

下位机实现：

```c
Drive_SetVector((int16_t)vx, (int16_t)vy, (int16_t)wz);
```

这样 App 可以同时实现前进加转向、横移加旋转等组合动作。

### 4.4 优化状态返回

当前 `ST` 已能返回默认速度、STEP 限制和四轮目标值。建议扩展为更适合上位机解析的稳定格式：

```text
OK ST ver=1 mode=RC armed=1 failsafe=0 default=500 timeout=500 max=1000 step_hz=4000 en=1 fl=0 fr=0 rl=0 rr=0
```

字段建议：

- `ver`：协议版本。
- `mode`：当前模式。
- `armed`：是否解锁。
- `failsafe`：是否进入安全停车。
- `timeout`：命令超时时间。
- `en`：驱动使能状态。
- `fl/fr/rl/rr`：四轮目标速度。

### 4.5 减少串口发送阻塞对 STEP 脉冲的影响

当前 `Drive_UART_Send()` 使用 `HAL_UART_Transmit()` 阻塞发送。普通短 ACK 问题不大，但长时间发送日志或 `HELP` 时，会影响主循环里的 STEP 脉冲更新。

建议分阶段处理：

- 第一阶段：运动状态下只发送短 ACK，避免频繁发送长文本。
- 第二阶段：实现 UART TX 环形缓冲，改为中断发送。
- 第三阶段：把 STEP 脉冲从主循环轮询改为定时器中断或定时器输出，进一步提高运动稳定性。

### 4.6 增加速度斜坡

当前速度变化是立即生效，遥控时容易出现突然启动、突然停止。

建议增加简单加减速斜坡：

```text
目标速度 target
当前速度 current
每 10 ms 让 current 向 target 靠近一个固定步长
```

初始建议：

- 每 `10 ms` 最大变化 `50`。
- 急停 `S` 和超时停车不走慢斜坡，直接停车。

### 4.7 保留兼容命令

新增协议不应删除当前命令。原因：

- 现有串口调试文档仍然可用。
- Atlas 上位机可以先用旧命令联调。
- 后续 App 可以从按钮控制逐步升级到摇杆控制。

建议协议分层：

- 调试命令：`PING`、`HELP`、`ST`、`SPD`。
- 基础运动命令：`F/B/SL/SR/T/S`。
- 遥控增强命令：`ARM`、`DISARM`、`HB`、`MODE`、`V`。

## 5. Atlas200I DK A2 上位机实现计划

### 5.1 上位机软件职责

Atlas 上位机不直接产生电机脉冲，只做高层控制：

- 管理手机 App 连接。
- 接收按钮、摇杆、速度滑条、急停等操作。
- 将 App 指令限幅、节流、转成 STM32 串口命令。
- 读取 STM32 返回的 ACK 和状态。
- 维护遥控状态机。
- 在网络断开、串口异常、App 超时情况下主动发送 `S` 或 `DISARM`。
- 后续接入摄像头、YOLO、循迹、红绿灯识别。

### 5.2 推荐技术栈

推荐第一版使用 Python 实现，上手最快，适合 Atlas Linux 环境：

```text
Python 3
FastAPI / WebSocket
pyserial
uvicorn
systemd 自启动
HTML + CSS + JavaScript PWA 遥控界面
```

第一版 App 推荐做成 Web App / PWA：

- 手机浏览器访问 Atlas 的服务地址即可使用。
- 可以添加到手机桌面，使用体验接近 App。
- 不需要先处理 Android/iOS 打包问题。

后续如果必须交付原生 App，再用 Flutter 或 Android Kotlin 复用同一套 WebSocket 协议。

### 5.3 上位机目录建议

建议在仓库中新建 `UpperComputer/` 或 `atlas_control/` 目录：

```text
atlas_control/
  README.md
  requirements.txt
  config.yaml
  app.py
  serial_bridge.py
  control_core.py
  protocol.py
  static/
    index.html
    app.js
    style.css
  systemd/
    atlas-control.service
  tests/
    test_protocol.py
```

模块职责：

- `app.py`：HTTP 和 WebSocket 服务入口。
- `serial_bridge.py`：打开串口、发送命令、读取返回、断线重连。
- `control_core.py`：遥控状态机、限幅、心跳、急停。
- `protocol.py`：App JSON 协议与 STM32 ASCII 协议之间的转换。
- `static/`：手机遥控页面。
- `config.yaml`：串口号、波特率、速度限制、认证 token、监听地址。

### 5.4 Atlas 服务配置

`config.yaml` 示例：

```yaml
server:
  host: "0.0.0.0"
  port: 8080
  token: "change-this-token"

serial:
  port: "/dev/ttyUSB0"
  baudrate: 115200
  timeout: 0.05

control:
  send_rate_hz: 20
  heartbeat_ms: 200
  app_timeout_ms: 600
  stm32_timeout_ms: 500
  max_speed: 800
  default_speed: 500
  turn_limit: 600
```

串口号确认方法：

```bash
ls /dev/ttyUSB*
dmesg | grep tty
```

通信测试：

```bash
python -m serial.tools.miniterm /dev/ttyUSB0 115200
```

手动发送：

```text
PING
ST
S
```

### 5.5 App 到 Atlas 的 WebSocket 协议

App 不直接发送 STM32 文本命令，优先发送结构化 JSON。

连接：

```json
{"type":"hello","token":"change-this-token","client":"phone"}
```

心跳：

```json
{"type":"heartbeat","seq":1}
```

按钮控制：

```json
{"type":"drive","motion":"forward","speed":500,"seq":2}
{"type":"drive","motion":"backward","speed":500,"seq":3}
{"type":"drive","motion":"strafe_left","speed":400,"seq":4}
{"type":"drive","motion":"strafe_right","speed":400,"seq":5}
{"type":"drive","motion":"turn_left","speed":400,"seq":6}
{"type":"drive","motion":"turn_right","speed":400,"seq":7}
{"type":"stop","seq":8}
```

摇杆控制：

```json
{"type":"vector","vx":500,"vy":0,"wz":0,"seq":9}
{"type":"vector","vx":400,"vy":0,"wz":-150,"seq":10}
```

速度设置：

```json
{"type":"speed","value":500}
```

模式控制：

```json
{"type":"mode","value":"RC"}
{"type":"arm"}
{"type":"disarm"}
```

Atlas 返回给 App：

```json
{
  "type": "status",
  "connected": true,
  "serial": true,
  "mode": "RC",
  "armed": true,
  "failsafe": false,
  "speed": 500,
  "last_ack": "OK ST ver=1 mode=RC armed=1 ..."
}
```

### 5.6 Atlas 到 STM32 的命令转换

第一版兼容当前下位机时：

| App 操作 | STM32 命令 |
| --- | --- |
| 前进 | `F speed` |
| 后退 | `B speed` |
| 左移 | `SL speed` |
| 右移 | `SR speed` |
| 左转 | `T speed -30` |
| 右转 | `T speed 30` |
| 松手 | `S` |
| 急停 | `S` |
| 查询状态 | `ST` |
| 通信测试 | `PING` |

下位机完成增强协议后：

| App 操作 | STM32 命令 |
| --- | --- |
| 进入遥控 | `MODE RC` |
| 解锁 | `ARM` |
| 心跳 | `HB seq` |
| 摇杆 | `V vx vy wz` |
| 停止 | `S` |
| 上锁 | `DISARM` |
| 查询状态 | `ST` |

## 6. 手机 App / Web App 设计

### 6.1 第一版界面

第一版界面只做遥控必需功能：

- 连接状态：Atlas 在线、串口在线、STM32 在线。
- 模式：`SAFE` / `RC` / `TEST` / `AUTO`；App 正常遥控只使用 `RC`，`TEST` 仅用于本地串口调试。
- 解锁按钮：`ARM`。
- 上锁按钮：`DISARM`。
- 急停按钮：固定显眼位置。
- 方向控制区：
  - 前进。
  - 后退。
  - 左移。
  - 右移。
  - 左转。
  - 右转。
- 速度滑条：`0..1000`，默认 `500`，实际默认限到 `800` 以下。
- 状态日志：最近 20 条发送命令和返回 ACK。

### 6.2 触控逻辑

按钮控制：

- `touchstart`：开始按键，立即发送运动命令。
- 按住期间：按 `10..20 Hz` 重复发送运动命令或心跳。
- `touchend` / `touchcancel`：立即发送 `S`。
- 页面隐藏或关闭：发送 `S`，然后断开连接。

摇杆控制：

- 摇杆每 `50 ms` 发送一次 `vector`。
- 死区建议 `10%`。
- `vx`、`vy`、`wz` 在 App 侧先限幅，再由 Atlas 二次限幅。
- 摇杆回中立即发送 `S` 或 `V 0 0 0`。

### 6.3 安全交互

App 必须有以下保护：

- 未连接 Atlas 时，所有运动按钮禁用。
- 未 `ARM` 时，所有运动按钮禁用。
- 急停按钮永远可用。
- WebSocket 断开时，界面显示离线，并要求重新解锁。
- App 超过 `600 ms` 没有向 Atlas 发送有效控制，Atlas 主动发 `S`。

## 7. 控制状态机

### 7.1 Atlas 状态机

```text
BOOT
  -> SERIAL_CONNECTING
  -> STM32_PING
  -> SAFE
  -> RC_READY
  -> RC_ARMED
  -> RC_ACTIVE
  -> FAILSAFE
```

状态说明：

- `BOOT`：服务启动。
- `SERIAL_CONNECTING`：查找并打开串口。
- `STM32_PING`：发送 `PING`，等待 `OK PONG`。
- `SAFE`：已连通，但不允许运动。
- `RC_READY`：App 已连接，等待解锁。
- `RC_ARMED`：已解锁，可以运动。
- `RC_ACTIVE`：正在接收遥控输入并转发命令。
- `FAILSAFE`：网络、App、串口或下位机异常，立即停车。

### 7.2 下位机状态机

```text
POWER_ON
  -> SAFE_LOCKED
  -> RC_ARMED
  -> MOVING
  -> STOPPED
  -> FAILSAFE_STOP
```

关键规则：

- 上电默认锁定。
- 没有 `ARM` 不执行运动。
- 任意状态收到 `S` 都停车。
- 任意状态收到 `DISARM` 都停车并锁定。
- 超时进入 `FAILSAFE_STOP`。

## 8. 开发步骤

### 第 1 阶段：串口链路打通

目标：Atlas 能通过 USB-TTL 控制当前 STM32 固件。

任务：

- 接好 USB-TTL 与 STM32 `PA9/PA10/GND`。
- 在 Atlas 上确认串口设备 `/dev/ttyUSB0`。
- 手动发送 `PING`，确认收到 `OK PONG`。
- 手动发送 `ST`，确认状态返回。
- 小车架空，低速测试 `F 300`、`S`、`B 300`、`SL 300`、`SR 300`。

验收：

- Atlas 能稳定收发 STM32 串口数据。
- 当前固件不改动时，基础遥控链路可用。

### 第 2 阶段：下位机安全协议升级

目标：下位机具备遥控需要的基础安全能力。

任务：

- 增加 `ARM`、`DISARM`、`HB`、`MODE`、`V` 命令。
- 增加 `DRIVE_CMD_TIMEOUT_MS` 超时停车。
- 扩展 `ST` 状态返回。
- 减少运动期间长 ACK。
- 构建并下载到 STM32。

验收：

- 上电后未解锁不能运动。
- `RC` 模式下 App 或串口停止发送运动命令/`HB` 后，约 `500 ms` 自动停车；`TEST` 模式不触发该心跳超时。
- `S`、`DISARM`、超时停车均可靠。

### 第 3 阶段：Atlas 遥控服务

目标：Atlas 提供 WebSocket/HTTP 服务，把 App 指令转为 STM32 命令。

任务：

- 创建 `atlas_control/` 项目。
- 实现串口桥接模块。
- 实现 WebSocket 控制接口。
- 实现状态查询接口。
- 实现日志和异常处理。
- 加入配置文件。
- 配置 `systemd` 自启动。

验收：

- PC 浏览器可以打开 Atlas 控制页面。
- WebSocket 连接成功。
- 点击按钮可以驱动 STM32。
- 断开页面后小车自动停车。

### 第 4 阶段：手机 App / PWA

目标：手机可以完成遥控操作。

任务：

- 完成移动端页面布局。
- 实现按钮控制。
- 实现速度滑条。
- 实现急停、解锁、上锁。
- 实现日志显示。
- 实现触摸松手停车。
- 实现横屏/竖屏适配。

验收：

- 手机可连接 Atlas 服务。
- 手机按钮控制延迟体感小于 `200 ms`。
- 松手停车可靠。
- 急停可靠。

### 第 5 阶段：联调与安全测试

目标：验证真实小车场景。

测试项目：

- 车轮悬空测试。
- 低速地面测试。
- 中速地面测试。
- 横移测试。
- 转向测试。
- App 断网测试。
- WebSocket 断开测试。
- Atlas 服务重启测试。
- USB-TTL 拔出测试。
- STM32 复位测试。
- 电机电源瞬断测试。

验收：

- 任意异常下，小车不会持续失控运动。
- `S`、`DISARM`、超时停车均可用。
- 状态日志能帮助定位问题。

## 9. 推荐验收标准

最终完成时应满足：

- Atlas 能稳定登录和运行遥控服务。
- App 能连接 Atlas，并显示 STM32 在线状态。
- 支持前进、后退、左移、右移、左转、右转、停止。
- 支持速度调节。
- 支持急停。
- 支持解锁和上锁。
- `RC` 模式支持约 `500 ms` 失联自动停车。
- 下位机重启后默认锁定，不会自动运动。
- Atlas 服务重启后默认安全状态。
- App 退出、锁屏、断网时，小车自动停车。
- 下位机 Keil 构建无错误、无警告。
- Git 仓库包含下位机固件、Atlas 上位机服务、App 页面、接线说明、协议说明和测试记录。

## 10. 交付物清单

下位机：

- `Core/Src/drive.c` 升级后的遥控安全协议。
- `Core/Inc/drive.h` 新增协议常量和接口。
- Keil 工程文件。
- 下位机串口协议文档。

上位机：

- `atlas_control/` Python 服务。
- `requirements.txt`。
- `config.yaml`。
- `systemd` 自启动文件。
- WebSocket/HTTP API 说明。

App：

- `static/index.html`。
- `static/app.js`。
- `static/style.css`。
- PWA 配置文件。

文档：

- 接线说明。
- Atlas 启动和登录说明。
- 遥控使用说明。
- 联调流程。
- 安全测试记录。

## 11. 优先级建议

建议先按以下顺序推进：

1. 不改 STM32，先让 Atlas 通过当前串口命令控制小车。
2. 给 STM32 增加超时停车、解锁、心跳和 `V vx vy wz`。
3. 做 Atlas Python WebSocket 服务。
4. 做手机 Web App / PWA。
5. 最后再做原生 Android 或 Flutter App。

这样风险最低：先证明通信链路可用，再增加安全机制，再做 App 体验。
