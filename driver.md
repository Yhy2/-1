# 下位小车驱动与串口命令说明

本文档依据当前工程 `Core` 目录源码整理，覆盖 STM32 下位小车的驱动职责、GPIO 映射、串口协议、安全状态机、运动命令和调试流程。上位机、Atlas200I DK A2 服务或手机 App 与下位机通信时，应以本文档为准。

## 1. 工程整体结构

当前 `Core` 目录主要文件职责如下：

| 文件 | 职责 |
| --- | --- |
| `Core/Src/main.c` | HAL 初始化、系统时钟、GPIO、USART1 初始化；调用 `Drive_Init()`；主循环持续调用 `Drive_Task()` |
| `Core/Src/drive.c` | 四轮驱动核心、串口命令解析、运动状态机、failsafe 超时保护、STEP 脉冲输出 |
| `Core/Inc/drive.h` | 驱动对外接口和主要参数宏 |
| `Core/Src/stm32f1xx_hal_msp.c` | USART1 的 PA9/PA10 复用和输入配置；禁用 JTAG，保留 SWD |
| `Core/Src/stm32f1xx_it.c` | SysTick 递增 HAL tick；当前未配置 USART 中断接收 |

主流程：

```text
HAL_Init()
SystemClock_Config()
MX_GPIO_Init()
MX_USART1_UART_Init()
Drive_Init()

while (1) {
    Drive_Task()
}
```

`Drive_Task()` 每轮执行：

```text
轮询 USART1 RXNE 接收字节
检查 RC 模式命令超时
根据目标速度控制 ST 使能脚
按微秒时间翻转四路 STEP GPIO
```

当前实现没有 RTOS、DMA、USART 中断接收或定时器 PWM；串口接收和 STEP 翻转都依赖主循环足够频繁地调用 `Drive_Task()`。

## 2. 系统时钟与串口

系统时钟配置：

| 项目 | 当前配置 |
| --- | --- |
| 外部晶振 | HSE ON |
| PLL | HSE x9 |
| SYSCLK | PLLCLK |
| AHB | SYSCLK / 1 |
| APB1 | HCLK / 2 |
| APB2 | HCLK / 1 |

串口配置：

| 项目 | 当前配置 |
| --- | --- |
| 串口 | USART1 |
| TX | PA9，复用推挽输出，高速 |
| RX | PA10，输入上拉 |
| 波特率 | 115200 |
| 数据位 | 8 bit |
| 停止位 | 1 bit |
| 校验 | None |
| 硬件流控 | None |
| 接收方式 | `Drive_Task()` 轮询 `UART_FLAG_RXNE` |
| 命令格式 | ASCII 文本 |
| 行结束 | `\r`、`\n` 或 `\r\n` |
| 大小写 | 命令字不区分大小写 |

串口接收缓冲区为 64 字节。单行命令超过缓冲区会丢弃本行并返回：

```text
ERR UART LINE TOO LONG
```

## 3. LV8731V GPIO 映射

驱动板连接说明来自 `drive.c` 顶部注释：

```text
DATA_ABC: ST, ADC, STEPA, STEPB, STEPC, FRC, FRB, FRA, GND, 5V
DATA_D:   NC, NC, NC, NC, NC, STEPD, FRD, ST, GND, 5V
```

当前工程实际使用的 GPIO：

| 功能 | STM32 引脚 | LV8731V 信号 | 说明 |
| --- | --- | --- | --- |
| 驱动使能/待机释放 | PE5 | ST | 有任意轮目标速度非 0 时置高；停车时置低 |
| 前左轮方向 | PE7 | FRA | FR 方向脚 |
| 前左轮脉冲 | PE8 | STEPA | STEP 脉冲脚 |
| 前右轮方向 | PE9 | FRB | FR 方向脚 |
| 前右轮脉冲 | PE10 | STEPB | STEP 脉冲脚 |
| 后左轮方向 | PE11 | FRC | FR 方向脚 |
| 后左轮脉冲 | PE12 | STEPC | STEP 脉冲脚 |
| 后右轮方向 | PE13 | FRD | FR 方向脚 |
| 后右轮脉冲 | PE14 | STEPD | STEP 脉冲脚 |

`MX_GPIO_Init()` 还把 `PE15`、`PB10`、`PB11` 配成普通推挽输出并默认拉低，但当前 `drive.c` 驱动逻辑未使用这三个引脚。

底层驱动逻辑：

```text
FR 电平决定方向
STEP GPIO 按 half_period_us 高低电平翻转
STEP 翻转频率决定轮速
ST 为驱动使能请求
```

## 4. 驱动参数

| 参数 | 当前值 | 宏 |
| --- | --- | --- |
| 协议版本 | `1` | `DRIVE_PROTOCOL_VERSION` |
| 最大逻辑速度 | `1000` | `DRIVE_MAX_SPEED` |
| 默认速度 | `500` | `DRIVE_DEFAULT_SPEED` |
| STEP 速度上限 | `1000` | `DRIVE_STEP_LIMIT` |
| 最大 STEP 频率 | `4000 Hz` | `DRIVE_MAX_STEP_FREQ_HZ` |
| 最小 STEP 半周期 | `125 us` | `DRIVE_STEP_MIN_HALF_US` |
| 最大转向角参数 | `90` | `DRIVE_MAX_TURN_ANGLE_DEG` |
| RC 命令超时 | `500 ms` | `DRIVE_CMD_TIMEOUT_MS` |
| UART RX 缓冲 | `64 bytes` | `DRIVE_UART_RX_BUF_SIZE` |
| UART TX 缓冲 | `220 bytes` | `DRIVE_UART_TX_BUF_SIZE` |

速度到 STEP 频率的换算：

```text
step_rate = min(abs(speed), DRIVE_STEP_LIMIT)
step_freq = step_rate * 4000 / 1000
half_period_us = 1000000 / (step_freq * 2)
half_period_us 最小限制为 125 us
```

参考值：

| 逻辑速度 | STEP 频率 | STEP 半周期 |
| --- | --- | --- |
| 250 | 1000 Hz | 500 us |
| 500 | 2000 Hz | 250 us |
| 750 | 3000 Hz | 166 us |
| 1000 | 4000 Hz | 125 us |

## 5. 轮向和麦克纳姆分配

当前每个轮子的方向修正符号：

| 轮子 | 方向修正宏 | 当前值 |
| --- | --- | --- |
| 前左 | `WHEEL_FL_DIR_SIGN` | `-1` |
| 前右 | `WHEEL_FR_DIR_SIGN` | `1` |
| 后左 | `WHEEL_RL_DIR_SIGN` | `-1` |
| 后右 | `WHEEL_RR_DIR_SIGN` | `1` |

单轮输出时：

```text
corrected_speed = logical_speed * wheel_dir_sign
corrected_speed > 0: FR = DRIVE_DIR_FORWARD_LEVEL，当前为 GPIO_PIN_SET
corrected_speed < 0: FR = DRIVE_DIR_REVERSE_LEVEL，当前为 GPIO_PIN_RESET
corrected_speed = 0: STEP 停止并保持 idle 电平
```

向量控制 `Drive_SetVector(vx, vy, wz)` 的四轮分配：

```text
front_left  = vx + vy + wz
front_right = vx - vy - wz
rear_left   = vx - vy + wz
rear_right  = vx + vy - wz
```

若任意轮绝对值超过 `1000`，四个轮速会按比例整体缩放到 `[-1000, 1000]`。

坐标约定：

| 参数 | 正值含义 | 负值含义 |
| --- | --- | --- |
| `vx` | 前进 | 后退 |
| `vy` | 右平移 | 左平移 |
| `wz` | 右转 | 左转 |

## 6. 安全状态机

上电初始化后：

```text
mode=SAFE
armed=0
failsafe=0
```

`Drive_Init()` 会停车、清状态，并通过串口输出：

```text
OK BOOT
OK DRIVE READY ver=1 mode=SAFE armed=0 max=1000 default=500 step_limit=1000 step_hz=4000 turn_angle=90 timeout=500
```

模式说明：

| 模式 | 说明 |
| --- | --- |
| `SAFE` | 安全模式，不允许运动命令执行 |
| `RC` | 遥控模式，必须 `ARM` 后才允许运动 |
| `TEST` | 串口测试模式，进入后自动 `armed=1`，可直接执行运动命令 |
| `AUTO` | 自动模式预留，当前不建议用于实际运动 |

运动命令允许条件：

```text
TEST 模式: mode=TEST 且 armed=1
RC 模式:   mode=RC 且 armed=1 且 failsafe=0
```

不满足条件时返回类似：

```text
ERR LOCKED cmd=F mode=SAFE armed=0 failsafe=0
```

RC 模式超时保护：

```text
MODE RC
ARM
```

进入 RC 并解锁后，如果 `500 ms` 内没有收到有效运动命令或 `HB` 心跳，下位机会停车、清除 armed、置位 failsafe，并返回：

```text
ERR FAILSAFE timeout
```

恢复遥控需要重新执行：

```text
MODE RC
ARM
```

## 7. 推荐遥控流程

上位机或 App 建立串口连接后：

```text
PING
ST
MODE RC
ARM
HB 1
```

遥控过程中建议每 `100..200 ms` 发送一次：

```text
HB seq
```

或者持续发送实际运动命令，例如：

```text
V 300 0 0
V 300 0 80
V 0 0 0
```

用户松手、页面关闭、网络断开、服务退出或急停时，应立即发送：

```text
S
DISARM
```

手动串口调试建议使用 `TEST` 模式，避免被 RC 心跳超时打断：

```text
MODE TEST
F 300
S
DISARM
MODE SAFE
```

## 8. 通信与状态命令

| 命令 | 参数 | 功能 |
| --- | --- | --- |
| `PING` | 无 | 通信测试 |
| `HELP` | 无 | 输出命令帮助 |
| `ST` | 无 | 查询完整状态 |
| `SPD` | 无 | 查询默认速度 |
| `SPD speed` | `0..1000` | 设置默认速度，内部还受 `DRIVE_STEP_LIMIT` 限制 |

示例返回：

```text
OK PONG
OK SPD default=500
OK ST ver=1 mode=RC armed=1 failsafe=0 default=500 timeout=500 max=1000 step_limit=1000 step_hz=4000 en=1 fl=300 fr=300 rl=300 rr=300
```

`HELP` 当前输出：

```text
CMD F/B/SL/SR [speed]
CMD T speed angle, angle=-90..90
CMD V vx vy wz, W fl fr rl rr
CMD MODE RC/SAFE/TEST/AUTO, ARM, DISARM, HB [seq]
CMD S, SPD [speed], ST, PING, HELP
speed maps to LV8731 STEP frequency, FR sets direction
```

## 9. 模式与安全命令

| 命令 | 功能 | 示例返回 |
| --- | --- | --- |
| `MODE` | 查询当前模式 | `OK MODE mode=SAFE armed=0 failsafe=0` |
| `MODE SAFE` | 停车并进入安全模式 | `OK MODE mode=SAFE armed=0 failsafe=0` |
| `MODE RC` | 停车并进入遥控模式 | `OK MODE mode=RC armed=0 failsafe=0` |
| `MODE TEST` | 停车并进入测试模式 | `OK MODE mode=TEST armed=1 failsafe=0` |
| `MODE AUTO` | 停车并进入自动预留模式 | `OK MODE mode=AUTO armed=0 failsafe=0` |
| `ARM` | RC 模式下解锁 | `OK ARM mode=RC timeout=500` |
| `DISARM` | 停车并上锁 | `OK DISARM mode=RC` |
| `HB [seq]` | 心跳保活 | `OK HB seq=1 mode=RC armed=1 failsafe=0` |
| `S` | 停车 | `OK S mode=RC armed=1 failsafe=0` |

注意：

- `ARM` 只有在 `MODE RC` 后才会成功；其他模式返回 `ERR ARM MODE mode=...`。
- `MODE TEST` 会先停车，再设置 `armed=1`。
- `MODE SAFE/RC/AUTO` 会先停车，再清除 `armed`。
- `HB` 只刷新 RC 超时时间，不改变当前轮速目标。
- `S` 会停车；若当前是已解锁 RC 且未 failsafe，也会刷新超时时间。

## 10. 基础运动命令

以下命令在 `RC` 模式下要求 `mode=RC armed=1 failsafe=0`；在 `TEST` 模式下可直接执行。

| 命令 | 参数 | 功能 |
| --- | --- | --- |
| `F [speed]` | 可选，默认 `SPD` | 前进 |
| `B [speed]` | 可选，默认 `SPD` | 后退 |
| `SL [speed]` | 可选，默认 `SPD` | 左平移 |
| `SR [speed]` | 可选，默认 `SPD` | 右平移 |
| `T speed angle` | 必填 | 行进中转向 |
| `S` | 无 | 停止 |

`speed` 参数范围：

```text
F/B/SL/SR: 0..1000，负数会按 0 处理
T speed:  -1000..1000
T angle:  -90..90，负数左转，正数右转
```

`T speed angle` 内部换算：

```text
safe_speed = clamp(speed, -1000, 1000)
safe_angle = clamp(angle, -90, 90)
wz = abs(safe_speed) * safe_angle / 90
Drive_SetVector(safe_speed, 0, wz)
```

示例：

```text
F 500
B 300
SL 300
SR 300
T 500 -20
T 500 20
S
```

## 11. 向量运动命令

`V` 命令适合 App 摇杆和 Atlas 上位机连续控制：

```text
V vx vy wz
```

| 参数 | 范围 | 含义 |
| --- | --- | --- |
| `vx` | `-1000..1000` | 前后速度，正数前进，负数后退 |
| `vy` | `-1000..1000` | 横移速度，正数右移，负数左移 |
| `wz` | `-1000..1000` | 旋转速度，正数右转，负数左转 |

示例：

```text
V 500 0 0       # 前进
V -500 0 0      # 后退
V 0 -400 0      # 左平移
V 0 400 0       # 右平移
V 400 0 -150    # 前进并左转
V 400 0 150     # 前进并右转
V 0 0 0         # 四轮目标速度为 0
```

`V` 内部调用 `Drive_SetVector(vx, vy, wz)`，不会改变底层 FR/STEP 驱动方式。

## 12. 四轮原始调试命令

```text
W fl fr rl rr
```

| 参数 | 含义 |
| --- | --- |
| `fl` | 前左轮逻辑速度 |
| `fr` | 前右轮逻辑速度 |
| `rl` | 后左轮逻辑速度 |
| `rr` | 后右轮逻辑速度 |

示例：

```text
W 300 300 300 300
W 300 -300 300 -300
```

`W` 只建议用于轮位、接线和方向调试。正常遥控优先使用 `V vx vy wz`。

## 13. 返回信息格式

运动成功返回：

```text
OK V mode=RC armed=1 failsafe=0 en=1 fl=300 fr=300 rl=300 rr=300
OK F mode=RC armed=1 failsafe=0 en=1 fl=500 fr=500 rl=500 rr=500
OK S mode=RC armed=1 failsafe=0
```

常见错误：

```text
ERR ARM MODE mode=SAFE
ERR LOCKED cmd=F mode=SAFE armed=0 failsafe=0
ERR FAILSAFE timeout
ERR USAGE: T speed angle
ERR USAGE: V vx vy wz
ERR USAGE: W fl fr rl rr
ERR UART LINE TOO LONG
ERR UNKNOWN MODE: xxx
ERR UNKNOWN CMD: xxx
```

## 14. 调试流程

### 14.1 通信测试

```text
PING
ST
```

期望包含：

```text
OK PONG
mode=SAFE armed=0 failsafe=0
```

### 14.2 进入测试模式

建议第一次调车使用 `TEST`，并把车轮架空：

```text
MODE TEST
F 300
S
B 300
S
SL 300
S
SR 300
S
T 300 -20
S
T 300 20
S
DISARM
MODE SAFE
```

### 14.3 解锁遥控模式

```text
MODE RC
ARM
ST
```

期望包含：

```text
mode=RC armed=1 failsafe=0
```

随后持续发送 `HB` 或运动命令。

### 14.4 向量控制测试

```text
MODE TEST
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

### 14.5 超时停车测试

执行：

```text
MODE RC
ARM
F 300
```

然后停止发送任何命令。约 `500 ms` 后应返回：

```text
ERR FAILSAFE timeout
```

再查询：

```text
ST
```

期望包含：

```text
armed=0 failsafe=1
```

## 15. 方向调试

如果某个轮子的实际转向与预期相反，优先修改 `Core/Src/drive.c` 顶部对应宏：

```c
WHEEL_FL_DIR_SIGN
WHEEL_FR_DIR_SIGN
WHEEL_RL_DIR_SIGN
WHEEL_RR_DIR_SIGN
```

如果整块驱动板的 FR 电平定义与当前工程相反，再修改：

```c
DRIVE_DIR_FORWARD_LEVEL
DRIVE_DIR_REVERSE_LEVEL
```

如果 STEP 有效电平需要调整，再修改：

```c
DRIVE_STEP_ACTIVE_LEVEL
DRIVE_STEP_IDLE_LEVEL
```

## 16. 上位机控制建议

- App 摇杆和 Atlas 连续控制优先发送 `V vx vy wz`。
- 按钮式遥控可使用 `F/B/SL/SR/T/S`。
- 按下运动按钮时发送运动命令，松手立即发送 `S`。
- App 或 Atlas 在 RC 模式解锁后，每 `100..200 ms` 发送一次 `HB`。
- 断线、页面退出、服务退出、串口异常或急停时发送 `S` 和 `DISARM`。
- 上位机应解析 `ERR FAILSAFE timeout`，并要求用户重新 `MODE RC`、`ARM` 后再恢复运动。
- 当前固件的 STEP 输出依赖主循环轮询；后续如果增加耗时任务，应避免阻塞 `Drive_Task()`。
