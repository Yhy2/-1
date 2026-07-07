
# 手机 App 开发需求

## 1. 开发目标

开发一个手机 App，通过 Wi-Fi 或蓝牙连接华为 Atlas 200I DK A2 上位机，实现对小车的遥控。App 只与 Atlas 通信，不直接连接 STM32 下位机，不直接发送串口命令。

本需求的核心原则：

- App 不依赖修改 STM32 下位机。
- App 不直接接触 `driver.md` 中的串口细节。
- App 通过 HTTP/WebSocket 或 BLE GATT 与 Atlas 通信。
- Wi-Fi 和蓝牙只是手机到 Atlas 的两种传输方式，控制协议语义保持一致。
- App 负责用户交互、摇杆控制、状态显示、急停和断开保护。
- App 所有运动输出都必须经过速度倍率、死区和限幅。

通信链路：

```text
手机 App
  |
  | Wi-Fi: HTTP + WebSocket
  | Bluetooth: BLE GATT
  v
Atlas 200I DK A2 上位机
  |
  | UART
  v
STM32 下位机
```

## 2. 技术选型

推荐使用 Flutter 开发 Android App。

推荐理由：

- 摇杆和状态界面开发效率高。
- 后续可扩展到平板或 iOS。
- HTTP、WebSocket、状态管理依赖成熟。

推荐依赖：

```yaml
dependencies:
  flutter:
    sdk: flutter
  http: ^1.2.0
  web_socket_channel: ^3.0.0
  shared_preferences: ^2.2.0
  flutter_blue_plus: ^1.32.0
```

摇杆可选：

```yaml
  flutter_joystick: ^0.2.1
```

也可以自绘摇杆。第一版以稳定可控为主，不要求复杂动画。

## 3. App 主要功能

必须实现：

| 功能 | 说明 |
| --- | --- |
| Atlas 地址配置 | 输入 Atlas IP 和端口，例如 `192.168.1.50:8080` |
| 连接方式选择 | Wi-Fi / 蓝牙 |
| 连接测试 | 调用 `GET /api/health` 判断上位机是否在线 |
| Wi-Fi 连接/断开 | 建立或关闭 WebSocket |
| 蓝牙扫描/连接/断开 | 扫描 `AtlasCar-RC`，连接 BLE GATT 服务 |
| 开始遥控 | 调用 `POST /api/car/start`，成功后启用摇杆 |
| 普通停车 | 调用 `POST /api/car/stop` 或 WebSocket `stop` |
| 上锁 | 调用 `POST /api/car/disarm` |
| 急停 | 调用 `POST /api/car/estop` 或 WebSocket `estop` |
| 虚拟摇杆 | 输出 `vx`、`vy`、`wz` |
| 速度档位 | 低速、中速、高速 |
| 状态显示 | 显示连接、串口、mode、armed、failsafe |
| 错误提示 | 显示 Atlas 或 STM32 返回的错误 |
| 生命周期保护 | App 退后台、锁屏、页面退出时停车 |

不建议第一版实现：

- 自动驾驶。
- 路径规划。
- 摄像头图传。
- 多用户控制。
- 直接蓝牙连接 STM32。

## 4. 页面需求

### 4.1 启动页 / 连接页

功能：

- 选择连接方式：Wi-Fi 或蓝牙。
- 输入 Atlas 地址。
- 扫描蓝牙设备。
- 保存最近一次使用的地址。
- 保存最近一次使用的蓝牙设备名称或地址。
- 连接测试。
- 显示服务可用状态。

字段：

```text
Atlas 地址: 192.168.1.50
端口: 8080
```

Wi-Fi 按钮：

- `测试连接`
- `进入 Wi-Fi 遥控`

蓝牙按钮：

- `扫描蓝牙`
- `连接蓝牙`
- `进入蓝牙遥控`

连接测试调用：

```text
GET http://<atlas_ip>:<port>/api/health
```

成功后保存地址到本地。

蓝牙扫描目标：

```text
设备名: AtlasCar-RC
Service UUID: 6e400001-b5a3-f393-e0a9-e50e24dcca9e
```

### 4.2 遥控主页面

页面布局建议：

```text
顶部状态栏:
  Atlas 连接状态
  串口状态
  mode
  armed
  failsafe

中间控制区:
  左侧摇杆: 前后 vx + 左右平移 vy
  右侧控制: 左右旋转 wz

底部操作区:
  速度档位: 低 / 中 / 高
  停止
  上锁
  急停

底部或侧边:
  最近一条 ACK
  最近一条错误
```

状态显示内容：

| 字段 | 显示方式 |
| --- | --- |
| `connected` | 已连接 / 未连接 |
| `transport` | Wi-Fi / 蓝牙 |
| `serialOk` | 串口正常 / 串口异常 |
| `mode` | SAFE / RC / TEST / AUTO |
| `armed` | 已解锁 / 未解锁 |
| `failsafe` | 正常 / 保护触发 |
| `lastAck` | 最近 STM32 返回 |
| `lastError` | 最近错误 |

### 4.3 急停交互

急停按钮必须明显、固定、容易点击。

点击急停后：

1. 立即通过 WebSocket 发送：

```json
{"type":"estop","seq":1}
```

2. 同时可调用 HTTP：

```text
POST /api/car/estop
```

3. 禁用摇杆。
4. 页面显示急停状态。
5. 用户必须重新点击开始遥控才能恢复。

## 5. 网络接口需求

Wi-Fi 模式使用本章节接口。蓝牙模式使用第 6 节 BLE 接口。两种模式发送的控制语义相同，最终都由 Atlas 转换为下位机 `V vx vy wz`、`S`、`DISARM`、`MODE SAFE` 等已有命令。

App 与 Atlas 的 HTTP 基础地址：

```text
http://<atlas_ip>:8080
```

WebSocket 地址：

```text
ws://<atlas_ip>:8080/ws/control
```

### 5.1 HTTP 接口

#### `GET /api/health`

用途：测试 Atlas 服务是否在线。

成功示例：

```json
{
  "ok": true,
  "service": "atlas-rc-server",
  "version": "1.0.0"
}
```

#### `GET /api/car/status`

用途：查询车辆状态。

App 需要解析：

```json
{
  "connected": true,
  "serialOk": true,
  "mode": "RC",
  "armed": true,
  "failsafe": false,
  "state": "ARMED",
  "lastCommand": "V 300 0 -80",
  "lastAck": "OK V mode=RC armed=1 failsafe=0 en=1 fl=220 fr=380 rl=220 rr=380",
  "lastError": ""
}
```

#### `POST /api/car/start`

用途：进入遥控模式并解锁。

成功后：

- App 标记 `armed=true`。
- 启用摇杆。
- 开始发送 WebSocket 控制帧。

失败后：

- 禁用摇杆。
- 显示错误信息。

#### `POST /api/car/stop`

用途：普通停车。

触发场景：

- 摇杆松手。
- 用户点击停止。
- 页面短暂停止控制。

说明：

- 普通停车后不一定上锁。
- 用户可以继续控制。

#### `POST /api/car/disarm`

用途：停车并上锁。

触发场景：

- 用户结束遥控。
- 用户点击断开前。

#### `POST /api/car/estop`

用途：急停。

触发场景：

- 用户点击急停。
- App 发现严重异常时。

### 5.2 WebSocket 控制帧

摇杆控制帧：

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

普通停车帧：

```json
{
  "type": "stop",
  "seq": 101
}
```

急停帧：

```json
{
  "type": "estop",
  "seq": 102
}
```

App 心跳帧：

```json
{
  "type": "heartbeat",
  "seq": 103,
  "ts": 1720000000100
}
```

### 5.3 WebSocket 状态帧

App 需要接收并显示：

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

收到错误帧后：

- 显示错误信息。
- 如果错误是 `SERIAL_LOCKED`、`FAILSAFE`、`ESTOP`，禁用摇杆。
- 引导用户重新开始遥控。

## 6. BLE 蓝牙接口需求

蓝牙模式使用 BLE GATT。App 需要扫描并连接 Atlas 暴露的 BLE 服务。

### 6.1 BLE 服务定义

| 项目 | UUID | 用途 |
| --- | --- | --- |
| Service | `6e400001-b5a3-f393-e0a9-e50e24dcca9e` | Atlas 遥控服务 |
| RX Characteristic | `6e400002-b5a3-f393-e0a9-e50e24dcca9e` | App 写入控制帧 |
| TX Characteristic | `6e400003-b5a3-f393-e0a9-e50e24dcca9e` | Atlas Notify 状态帧 |

扫描目标：

```text
AtlasCar-RC
```

### 6.2 BLE 权限

Android 需要处理蓝牙权限。

Android 12 及以上：

```xml
<uses-permission android:name="android.permission.BLUETOOTH_SCAN" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
```

Android 11 及以下通常还需要定位权限才能扫描 BLE：

```xml
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
```

App 需要在运行时申请权限，并在权限被拒绝时给出提示。

### 6.3 BLE 数据帧

BLE 写入 RX Characteristic 的内容与 WebSocket JSON 控制帧一致，UTF-8 编码，每帧建议以 `\n` 结尾。

控制帧：

```json
{"type":"control","seq":100,"vx":300,"vy":0,"wz":-80,"speedScale":0.3,"ts":1720000000000}
```

开始遥控帧：

```json
{"type":"start","seq":99,"ts":1720000000000}
```

停车帧：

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

TX Notify 状态帧：

```json
{"type":"status","state":"RUNNING","serialOk":true,"mode":"RC","armed":true,"failsafe":false,"transport":"ble","lastCommand":"V 300 0 -80","lastAck":"OK V mode=RC armed=1 failsafe=0","lastError":""}
```

### 6.4 BLE 分包

要求：

- App 发送 JSON 帧尽量短，建议小于 `180 bytes`。
- 每个 JSON 帧末尾追加 `\n`。
- App 接收 Notify 时按 `\n` 组帧，再解析 JSON。
- BLE MTU 协商成功时可以使用更大 MTU，但不能依赖大 MTU 才能工作。

### 6.5 BLE 连接流程

1. 用户选择蓝牙模式。
2. App 申请蓝牙权限。
3. 扫描 `AtlasCar-RC`。
4. 连接设备。
5. 发现 GATT 服务和特征值。
6. 订阅 TX Characteristic Notify。
7. 用户点击开始遥控。
8. App 通过 RX Characteristic 发送 `start`。
9. 收到 `armed=true` 后启用摇杆。

### 6.6 BLE 断开保护

BLE 断开时：

- App 停止本地控制定时器。
- UI 禁用摇杆。
- 显示蓝牙已断开。
- 不做离线命令缓存。
- 重连后必须重新开始遥控。

## 7. 控制逻辑需求

Wi-Fi 和蓝牙模式共用同一套摇杆、速度档位、死区、限幅和生命周期保护逻辑。差别只在发送通道。

### 7.1 摇杆坐标定义

左摇杆：

```text
x: -1.0..1.0，左负右正
y: -1.0..1.0，上正下负
```

映射：

```text
vx = y * 1000 * speedScale
vy = x * 1000 * speedScale
```

右侧旋转控制：

```text
wz = rotateX * 1000 * speedScale
```

如果只做一个摇杆，也可以用：

- 左摇杆控制 `vx`、`vy`。
- 左右旋转按钮控制 `wz`。

### 7.2 速度档位

推荐：

| 档位 | `speedScale` | 用途 |
| --- | --- | --- |
| 低速 | `0.3` | 首次测试、室内低速 |
| 中速 | `0.6` | 正常遥控 |
| 高速 | `1.0` | 验证安全后开放 |

第一版默认低速。

### 7.3 死区处理

摇杆输入小于死区时置零：

```text
abs(axis) < 0.08 -> 0
```

速度值小于 `80` 时置零：

```text
abs(speed) < 80 -> 0
```

### 7.4 限幅处理

App 发出的 `vx`、`vy`、`wz` 必须限制：

```text
-1000 <= value <= 1000
```

最终发送前转为整数。

### 7.5 发送频率

控制帧发送频率：

```text
20 Hz
每 50 ms 一次
```

要求：

- 摇杆按下时持续发送 `control`。
- 摇杆保持不动时仍持续发送 `control` 或 `heartbeat`。
- 摇杆松手立即发送 `stop`。
- App 不要低于 `5 Hz`，否则上位机可能判定 App 超时。

## 8. App 状态机需求

建议状态：

| 状态 | 含义 |
| --- | --- |
| `DISCONNECTED` | 未连接 Atlas |
| `CONNECTED` | 已连接 WebSocket，但未开始遥控 |
| `BLE_SCANNING` | 正在扫描蓝牙设备 |
| `BLE_CONNECTED` | 已连接 BLE，但未开始遥控 |
| `STARTING` | 正在通过 Wi-Fi HTTP 或 BLE `start` 进入遥控 |
| `ARMED` | 已解锁，可操作 |
| `RUNNING` | 正在发送控制帧 |
| `STOPPED` | 已停车，仍连接 |
| `ESTOP` | 急停状态 |
| `ERROR` | 出错，需要用户处理 |

状态转换：

- `DISCONNECTED -> CONNECTED`：WebSocket 连接成功。
- `DISCONNECTED -> BLE_SCANNING`：用户开始蓝牙扫描。
- `BLE_SCANNING -> BLE_CONNECTED`：BLE 连接成功并订阅 Notify。
- `CONNECTED -> STARTING`：Wi-Fi 用户点击开始遥控。
- `BLE_CONNECTED -> STARTING`：蓝牙用户点击开始遥控。
- `STARTING -> ARMED`：Wi-Fi `/api/car/start` 成功，或 BLE `start` 后收到 `armed=true`。
- `ARMED -> RUNNING`：摇杆有输入。
- `RUNNING -> STOPPED`：摇杆松手或点击停止。
- 任意状态 -> `ESTOP`：点击急停。
- 任意状态 -> `ERROR`：收到严重错误或连接断开。

## 9. 生命周期保护需求

必须处理：

- App 退到后台。
- 手机锁屏。
- 用户切换页面。
- App 被系统暂停。
- WebSocket 断开。
- BLE 断开。
- 用户点击返回退出遥控页。

处理动作：

```text
发送 stop
必要时发送 disarm
停止本地控制定时器
禁用摇杆
```

Flutter 需要监听：

```dart
AppLifecycleState.inactive
AppLifecycleState.paused
AppLifecycleState.detached
```

进入这些状态时至少发送：

```json
{"type":"stop","seq":123}
```

用户明确退出遥控页面时建议发送：

```json
{"type":"stop","seq":123}
{"type":"heartbeat","seq":124}
```

或调用：

```text
POST /api/car/disarm
```

## 10. 错误处理需求

App 需要显示并处理以下错误：

| 错误 | 处理 |
| --- | --- |
| Atlas 不在线 | 显示连接失败，允许重新输入 IP |
| WebSocket 断开 | 禁用摇杆，显示未连接 |
| 蓝牙权限缺失 | 提示用户授权蓝牙扫描和连接权限 |
| 蓝牙设备未找到 | 提示确认 Atlas 蓝牙服务和距离 |
| BLE 断开 | 禁用摇杆，显示蓝牙已断开 |
| 串口异常 | 禁用摇杆，显示串口异常 |
| 未解锁 | 禁用摇杆，提示重新开始遥控 |
| 下位机 failsafe | 禁用摇杆，提示重新解锁 |
| 急停状态 | 禁用摇杆，必须重新开始 |
| 控制权被占用 | 只允许查看状态，不允许控制 |

错误提示要清楚，不要只显示原始英文错误。可以同时显示原始错误用于调试。

示例：

```text
小车未解锁，请点击“开始遥控”
原始错误：ERR LOCKED cmd=V mode=SAFE armed=0 failsafe=0
```

## 11. UI 交互要求

### 11.1 按钮

必须有：

- 连接 / 断开。
- Wi-Fi / 蓝牙连接方式切换。
- 蓝牙扫描。
- 开始遥控。
- 停止。
- 上锁。
- 急停。
- 低速 / 中速 / 高速。

### 11.2 摇杆

要求：

- 松手自动回中。
- 回中后立即发送 `stop`。
- 视觉上能看出当前方向和幅度。
- 未连接或未解锁时不可操作。

### 11.3 状态栏

必须持续显示：

- Atlas 是否连接。
- 当前连接方式：Wi-Fi 或蓝牙。
- STM32 串口是否正常。
- 当前 `mode`。
- 是否 `armed`。
- 是否 `failsafe`。
- 当前速度档位。

### 11.4 急停

要求：

- 不隐藏在菜单中。
- 颜色和普通按钮明显区分。
- 点击后立即生效。
- 急停后摇杆禁用。

## 12. 本地存储需求

需要保存：

- 最近一次 Atlas IP。
- 最近一次端口。
- 最近一次连接方式。
- 最近一次 BLE 设备名称或设备 ID。
- 最近一次速度档位。

不需要保存：

- 未发送的控制命令。
- 历史摇杆轨迹。
- 用户密码。

App 不能在重连后自动恢复运动，必须由用户重新点击开始遥控。

## 13. 调试页面需求

建议提供一个简单调试区域，第一版可放在遥控页底部或单独页面。

显示：

- 最近发送的控制帧。
- 最近收到的状态帧。
- 最近错误。
- 当前 seq。
- 当前 `vx/vy/wz`。
- 当前传输通道：Wi-Fi / BLE。
- BLE 扫描状态、连接状态、MTU 和 Notify 状态。

不建议第一版提供任意串口命令输入框，避免误操作下位机。

## 14. 开发步骤

1. 创建 Flutter 工程。

```bash
flutter create mobile_app
```

2. 实现连接页。

- 输入 IP 和端口。
- 调用 `/api/health`。
- 选择 Wi-Fi 或蓝牙。
- 蓝牙模式下扫描 `AtlasCar-RC`。
- 保存地址。

3. 实现 `RemoteApi`。

需要方法：

```dart
Future<bool> health();
Future<CarStatus> getStatus();
Future<void> startCar();
Future<void> stopCar();
Future<void> disarmCar();
Future<void> estopCar();
void connectWebSocket();
void scanBleDevices();
void connectBleDevice();
void disconnectBleDevice();
void sendControl(int vx, int vy, int wz);
void sendStop();
void sendEstop();
void dispose();
```

4. 实现 WebSocket 状态接收。

- 解析 `status`。
- 解析 `error`。
- 更新 UI。

5. 实现 BLE 通信。

- 申请蓝牙权限。
- 扫描 `AtlasCar-RC`。
- 连接 BLE 设备。
- 发现 GATT 服务。
- 订阅 TX Notify。
- 通过 RX 写入 `start`、`control`、`stop`、`disarm`、`estop`、`heartbeat`。
- 断开时禁用摇杆。

6. 实现统一传输层。

- Wi-Fi 和 BLE 暴露同一组 `start/control/stop/disarm/estop/heartbeat` 方法。
- 遥控页面不直接关心底层是 WebSocket 还是 BLE。

7. 实现遥控主页面。

- 状态栏。
- 左摇杆。
- 旋转控制。
- 速度档位。
- 停止、上锁、急停按钮。

8. 实现控制定时器。

- 每 `50 ms` 发送最新控制目标。
- 没有 armed 时不发送。
- 页面销毁时停止定时器。

9. 实现生命周期保护。

- 退后台发送 `stop`。
- 断开连接时禁用摇杆。
- BLE 断开时禁用摇杆。

10. 真机测试。

- 先不接电机，只看 Atlas 日志。
- 分别测试 Wi-Fi 和 BLE 控制。
- 再架空车轮测试。
- 最后低速落地测试。

## 15. App 验收标准

App 完成后应满足：

- 能配置并保存 Atlas IP。
- 能选择 Wi-Fi 或蓝牙连接方式。
- 能检测 Atlas 是否在线。
- 能连接 WebSocket。
- 能扫描并连接 `AtlasCar-RC` BLE 设备。
- 能通过 BLE 写入控制帧并接收 Notify 状态。
- 能调用开始遥控并显示 `armed` 状态。
- 摇杆能稳定发送 `control` 帧。
- 松手能立即发送 `stop`。
- 急停能立即发送 `estop`。
- App 退后台能停车。
- WebSocket 断开后 UI 禁用摇杆。
- BLE 断开后 UI 禁用摇杆。
- 能显示 STM32 返回的状态和错误。
- 默认低速档，速度值不超过 `-1000..1000`。
- 重连后不会自动继续运动，必须手动开始遥控。

## 16. 与下位机关系

App 不需要也不应该修改 STM32 下位机。

App 只发送下面这些抽象控制意图给 Atlas：

```text
start
control(vx, vy, wz)
stop
disarm
estop
heartbeat
```

由 Atlas 负责转换为下位机已有命令：

```text
MODE RC
ARM
V vx vy wz
S
DISARM
MODE SAFE
HB seq
```

这样可以保持下位机固件稳定，减少调试风险。
