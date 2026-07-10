# Led_Test

STM32F103VCT6 下位机工程，用于通过 USART1 接收 ASCII 串口命令，并用 GPIO 输出 `ST`、`FR`、`STEP` 信号驱动 LV8731V 步进电机驱动板，实现四轮麦克纳姆底盘的前进、后退、横移、转向、向量控制和安全停机。

## 1. 工程概览

主控与外设：

| 项目 | 配置 |
| --- | --- |
| MCU | STM32F103VCT6，LQFP100 |
| 工程来源 | STM32CubeMX + Keil MDK-ARM |
| 工具链 | MDK-ARM V5，ARMCLANG |
| HAL 包 | STM32Cube FW_F1 V1.8.6 |
| 系统时钟 | HSE + PLL x9，SYSCLK 72 MHz |
| 串口 | USART1，PA9 TX，PA10 RX，115200 8N1 |
| 调试下载 | SWD，JTAG 已关闭，保留 SWD |
| 驱动方式 | GPIO 翻转输出 STEP 脉冲，FR 控方向，ST 控使能 |

主程序流程：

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

`Drive_Task()` 在主循环中轮询串口、检查 RC 超时、刷新驱动使能并按微秒时间翻转四路 STEP。当前工程没有使用 RTOS、DMA、USART 中断接收或定时器 PWM。

## 2. 文件作用

### 2.1 根目录文件

| 文件 | 作用 |
| --- | --- |
| `.gitignore` | Git 忽略规则。 |
| `.mxproject` | STM32CubeMX 生成的工程元数据。 |
| `Led_Test.ioc` | CubeMX 配置文件，记录 MCU、时钟、GPIO、USART1、SYS/SWD 和 Keil 工程设置。 |
| `README.md` | 当前说明文档，包含工程文件说明和下位机使用说明。 |
| `driver.md` | 下位机驱动和串口协议的详细历史说明文档。 |
| `control.md` | Atlas200I DK A2 上位机遥控实现计划文档。 |
| `上位机循迹红绿灯串口控制参考.md` | 上位机视觉循迹、红绿灯识别和串口控制策略参考。 |

### 2.2 Core 目录

`Core` 是当前下位机固件源码目录。

| 文件 | 作用 |
| --- | --- |
| `Core/Inc/main.h` | `main.c` 公共头文件，包含 HAL 头文件和 `Error_Handler()` 声明。 |
| `Core/Inc/drive.h` | 下位机驱动对外接口和关键参数宏，例如最大速度、默认速度、STEP 频率、协议版本和 RC 超时时间。 |
| `Core/Inc/stm32f1xx_hal_conf.h` | HAL 模块开关、HSE 值、断言和各 HAL 头文件包含配置。 |
| `Core/Inc/stm32f1xx_it.h` | Cortex-M 异常和中断处理函数声明。 |
| `Core/Src/main.c` | 工程入口；初始化 HAL、时钟、GPIO、USART1；调用 `Drive_Init()`；主循环持续调用 `Drive_Task()`。 |
| `Core/Src/drive.c` | 四轮驱动核心；实现 LV8731V 引脚映射、串口命令解析、安全状态机、failsafe、向量控制和 STEP 脉冲输出。 |
| `Core/Src/stm32f1xx_hal_msp.c` | HAL MSP 初始化；配置 USART1 的 PA9/PA10，开启外设时钟，关闭 JTAG 并保留 SWD。 |
| `Core/Src/stm32f1xx_it.c` | Cortex-M 异常处理和 SysTick 中断；当前没有 USART1 中断接收。 |
| `Core/Src/system_stm32f1xx.c` | CMSIS 系统时钟底层文件，提供 `SystemInit()` 和系统时钟变量。 |

### 2.3 Core copy 目录

`Core copy` 是 `Core` 的备份副本，文件名和职责与 `Core` 对应文件相同。正常开发、构建和烧录以 `Core` 为准；只有需要对比历史源码时才查看 `Core copy`。

### 2.4 Drivers 目录

`Drivers` 是 STM32 标准库和 CMSIS 依赖。

| 路径 | 作用 |
| --- | --- |
| `Drivers/CMSIS/Device/ST/STM32F1xx/Include/*.h` | STM32F1 系列 CMSIS 设备头文件，包含寄存器定义、芯片型号定义和系统接口。当前工程编译目标使用 `stm32f103xe.h`。 |
| `Drivers/CMSIS/Device/ST/STM32F1xx/Source/Templates/system_stm32f1xx.c` | ST 提供的系统初始化模板。 |
| `Drivers/CMSIS/Device/ST/STM32F1xx/Source/Templates/*/startup_*.s` | ARM、GCC、IAR 启动文件模板，供不同芯片和工具链使用。当前 Keil 工程实际使用 `MDK-ARM/startup_stm32f103xe.s`。 |
| `Drivers/CMSIS/Device/ST/STM32F1xx/Source/Templates/iar/linker/*.icf` | IAR 链接脚本模板。 |
| `Drivers/CMSIS/Device/ST/STM32F1xx/LICENSE.txt` | ST CMSIS 设备包许可说明。 |
| `Drivers/STM32F1xx_HAL_Driver/Inc/*.h` | STM32F1 HAL/LL 外设驱动头文件。文件名中的外设名表示对应模块，例如 `stm32f1xx_hal_uart.h` 是 UART HAL 接口。 |
| `Drivers/STM32F1xx_HAL_Driver/Inc/Legacy/*.h` | HAL 兼容旧接口的头文件。 |
| `Drivers/STM32F1xx_HAL_Driver/Src/*.c` | STM32F1 HAL/LL 外设驱动源码。当前工程主要编译 GPIO、RCC、PWR、FLASH、CORTEX、DMA、TIM、UART、EXTI 等基础模块。 |
| `Drivers/STM32F1xx_HAL_Driver/LICENSE.txt` | HAL 驱动许可说明。 |

### 2.5 MDK-ARM 目录

| 文件或路径 | 作用 |
| --- | --- |
| `MDK-ARM/Led_Test.uvprojx` | Keil uVision 主工程文件，定义目标芯片、编译器、包含路径、源文件、HAL 文件和输出配置。 |
| `MDK-ARM/Led_Test.uvoptx` | Keil 工程用户选项，例如调试、下载、窗口和目标选项。 |
| `MDK-ARM/Led_Test.uvguix.*` | Keil GUI 用户布局文件，不影响固件逻辑。 |
| `MDK-ARM/startup_stm32f103xe.s` | 当前工程使用的 STM32F103xE 启动文件，包含中断向量表和复位入口。 |
| `MDK-ARM/JLinkSettings.ini` | J-Link 调试下载配置。 |
| `MDK-ARM/JLinkLog.txt` | J-Link 调试下载日志。 |
| `MDK-ARM/DebugConfig/Led_Test_STM32F103VC_1.0.0.dbgconf` | Keil 调试配置文件。 |
| `MDK-ARM/RTE/_Led_Test/RTE_Components.h` | Keil RTE 组件配置头文件。 |
| `MDK-ARM/Led_Test/Led_Test.hex` | Keil 构建输出的 Intel HEX 固件，可用于下载烧录。 |
| `MDK-ARM/Led_Test/Led_Test.axf` | Keil 构建输出的 ELF/AXF 调试文件。 |
| `MDK-ARM/Led_Test/Led_Test.map` | 链接映射文件，用于查看符号、段和内存占用。 |
| `MDK-ARM/Led_Test/Led_Test.build_log.htm` | Keil 构建日志。 |
| `MDK-ARM/Led_Test/*.o` | 编译生成的目标文件。 |
| `MDK-ARM/Led_Test/*.d` | 编译依赖文件。 |
| `MDK-ARM/Led_Test/*.htm` | Keil 生成的构建或分析报告。 |
| `MDK-ARM/Led_Test/*.lnp` | Keil 链接参数文件。 |
| `MDK-ARM/Led_Test/*.sct` | Keil scatter/linker 脚本输出。 |
| `MDK-ARM/Led_Test/*_Led_Test.dep` | Keil 工程依赖记录。 |

### 2.6 其他目录

| 目录 | 作用 |
| --- | --- |
| `RC/` | 遥控 App 和遥控方案相关内容。本次按要求不提交该目录内容。 |
| `智能系统设计/` | 智能系统设计相关文档。本次按要求不提交该目录内容。 |

## 3. 下位机硬件连接

### 3.1 USART1 连接

使用 3.3V TTL 串口模块连接上位机和 STM32：

| USB-TTL 模块 | STM32 |
| --- | --- |
| TXD | PA10 / USART1_RX |
| RXD | PA9 / USART1_TX |
| GND | GND |

注意：

- USB-TTL 必须使用 3.3V 电平。
- 上位机、STM32、驱动板、电机电源必须共地。
- 不要把 USB-TTL 的 5V 输出直接接到 STM32 信号脚。
- 电机电源和控制电源建议分开供电，减少电机启动造成的掉电或复位。

串口参数：

| 参数 | 值 |
| --- | --- |
| 波特率 | 115200 |
| 数据位 | 8 |
| 停止位 | 1 |
| 校验 | None |
| 流控 | None |
| 命令格式 | ASCII 文本 |
| 行结束 | `\r`、`\n` 或 `\r\n` |
| 大小写 | 命令字不区分大小写 |

### 3.2 LV8731V 驱动板连接

`drive.c` 中的默认引脚映射如下：

| 功能 | STM32 引脚 | LV8731V 信号 | 说明 |
| --- | --- | --- | --- |
| 驱动使能 | PE5 | ST | 有任意轮目标速度非 0 时置高，停止时置低。 |
| 前左轮方向 | PE7 | FRA | FR 方向信号。 |
| 前左轮脉冲 | PE8 | STEPA | STEP 脉冲信号。 |
| 前右轮方向 | PE9 | FRB | FR 方向信号。 |
| 前右轮脉冲 | PE10 | STEPB | STEP 脉冲信号。 |
| 后左轮方向 | PE11 | FRC | FR 方向信号。 |
| 后左轮脉冲 | PE12 | STEPC | STEP 脉冲信号。 |
| 后右轮方向 | PE13 | FRD | FR 方向信号。 |
| 后右轮脉冲 | PE14 | STEPD | STEP 脉冲信号。 |

`PE15`、`PB10`、`PB11` 当前也在 CubeMX 中配置为普通推挽输出并默认拉低，但现有 `drive.c` 没有使用它们。

## 4. 下位机关键配置

### 4.1 时钟配置

| 项目 | 值 |
| --- | --- |
| HSE | ON |
| PLL 源 | HSE |
| PLL 倍频 | x9 |
| SYSCLK | 72 MHz |
| AHB | 72 MHz |
| APB1 | 36 MHz |
| APB2 | 72 MHz |
| SysTick | 1 ms HAL tick |

### 4.2 驱动参数

这些参数定义在 `Core/Inc/drive.h`：

| 参数 | 当前值 | 作用 |
| --- | --- | --- |
| `DRIVE_PROTOCOL_VERSION` | `1` | 串口协议版本。 |
| `DRIVE_MAX_SPEED` | `1000` | 逻辑速度绝对值上限。 |
| `DRIVE_DEFAULT_SPEED` | `500` | 未带 speed 参数时的默认速度。 |
| `DRIVE_STEP_LIMIT` | `1000` | STEP 速度比例上限。 |
| `DRIVE_MAX_STEP_FREQ_HZ` | `4000U` | speed=1000 时的 STEP 频率。 |
| `DRIVE_STEP_MIN_HALF_US` | `125U` | STEP 最小半周期，对应最高 4000 Hz。 |
| `DRIVE_MAX_TURN_ANGLE_DEG` | `90` | `T speed angle` 的角度限幅。 |
| `DRIVE_CMD_TIMEOUT_MS` | `500U` | RC 模式命令超时时间。 |

速度到 STEP 频率的换算：

```text
step_rate = min(abs(speed), DRIVE_STEP_LIMIT)
step_freq = step_rate * 4000 / 1000
half_period_us = 1000000 / (step_freq * 2)
```

参考值：

| speed | STEP 频率 | 半周期 |
| --- | --- | --- |
| 250 | 1000 Hz | 500 us |
| 500 | 2000 Hz | 250 us |
| 750 | 3000 Hz | 166 us |
| 1000 | 4000 Hz | 125 us |

### 4.3 轮向配置

四轮方向修正宏位于 `Core/Src/drive.c` 顶部：

| 轮子 | 宏 | 当前值 |
| --- | --- | --- |
| 前左 | `WHEEL_FL_DIR_SIGN` | `-1` |
| 前右 | `WHEEL_FR_DIR_SIGN` | `1` |
| 后左 | `WHEEL_RL_DIR_SIGN` | `-1` |
| 后右 | `WHEEL_RR_DIR_SIGN` | `1` |

如果单个轮子实际转向相反，优先修改对应 `WHEEL_*_DIR_SIGN`。如果整块驱动板的方向电平定义相反，再修改：

```c
DRIVE_DIR_FORWARD_LEVEL
DRIVE_DIR_REVERSE_LEVEL
```

STEP 有效电平需要调整时修改：

```c
DRIVE_STEP_ACTIVE_LEVEL
DRIVE_STEP_IDLE_LEVEL
```

## 5. 串口协议

下位机上电初始化后默认：

```text
mode=SAFE
armed=0
failsafe=0
```

启动时会输出：

```text
OK BOOT
OK DRIVE READY ver=1 mode=SAFE armed=0 max=1000 default=500 step_limit=1000 step_hz=4000 turn_angle=90 timeout=500
```

### 5.1 模式与安全

| 命令 | 功能 |
| --- | --- |
| `MODE` | 查询当前模式。 |
| `MODE SAFE` | 停车并进入安全锁定模式。 |
| `MODE RC` | 停车并进入遥控模式，仍需 `ARM` 后才能运动。 |
| `MODE TEST` | 停车并进入串口测试模式，自动 `armed=1`，便于手动调车。 |
| `MODE AUTO` | 停车并进入自动模式预留状态；当前不建议直接用于运动控制。 |
| `ARM` | 在 RC 模式下解锁运动控制。 |
| `DISARM` | 停车并上锁。 |
| `HB [seq]` | RC 心跳保活，不改变当前目标速度。 |
| `S` | 停车。 |

运动命令允许条件：

```text
TEST 模式: mode=TEST 且 armed=1
RC 模式:   mode=RC 且 armed=1 且 failsafe=0
```

RC 模式解锁后，500 ms 内没有收到有效运动命令或 `HB`，下位机会自动停车、清除 `armed`、置位 `failsafe`，并返回：

```text
ERR FAILSAFE timeout
```

恢复遥控需要重新执行：

```text
MODE RC
ARM
```

### 5.2 运动命令

| 命令 | 参数 | 功能 |
| --- | --- | --- |
| `F [speed]` | 可选，默认 `SPD` | 前进。 |
| `B [speed]` | 可选，默认 `SPD` | 后退。 |
| `SL [speed]` | 可选，默认 `SPD` | 左横移。 |
| `SR [speed]` | 可选，默认 `SPD` | 右横移。 |
| `T speed angle` | 必填 | 行进中转向，`angle=-90..90`，负数左转，正数右转。 |
| `V vx vy wz` | 必填 | 麦克纳姆底盘向量控制。 |
| `W fl fr rl rr` | 必填 | 四轮原始速度调试。 |

`V vx vy wz` 参数含义：

| 参数 | 范围 | 正值 | 负值 |
| --- | --- | --- | --- |
| `vx` | `-1000..1000` | 前进 | 后退 |
| `vy` | `-1000..1000` | 右横移 | 左横移 |
| `wz` | `-1000..1000` | 右转 | 左转 |

向量到四轮速度的换算：

```text
front_left  = vx + vy + wz
front_right = vx - vy - wz
rear_left   = vx - vy + wz
rear_right  = vx + vy - wz
```

任意轮绝对值超过 1000 时，四轮会按比例整体缩放到 `[-1000, 1000]`。

### 5.3 状态和调试命令

| 命令 | 功能 |
| --- | --- |
| `PING` | 通信测试，返回 `OK PONG`。 |
| `HELP` | 输出命令帮助。 |
| `ST` | 查询完整状态。 |
| `SPD` | 查询默认速度。 |
| `SPD speed` | 设置默认速度，范围 `0..1000`。 |

典型返回：

```text
OK PONG
OK SPD default=500
OK ST ver=1 mode=RC armed=1 failsafe=0 default=500 timeout=500 max=1000 step_limit=1000 step_hz=4000 en=1 fl=300 fr=300 rl=300 rr=300
OK V mode=RC armed=1 failsafe=0 en=1 fl=300 fr=300 rl=300 rr=300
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

## 6. 下位机使用流程

### 6.1 构建和烧录

1. 打开 `MDK-ARM/Led_Test.uvprojx`。
2. 确认目标为 `Led_Test`，芯片为 STM32F103VC，宏定义包含 `USE_HAL_DRIVER,STM32F103xE`。
3. 编译工程，确认生成 `MDK-ARM/Led_Test/Led_Test.hex`。
4. 使用 J-Link/ST-Link 通过 SWD 下载到 STM32。
5. 复位下位机，打开串口工具监听 USART1，参数为 `115200 8N1`。
6. 看到 `OK BOOT` 和 `OK DRIVE READY ...` 后开始调试。

### 6.2 首次通电检查

建议车轮悬空，电机电源可控，先只接串口和控制电源：

```text
PING
ST
HELP
```

预期至少能看到：

```text
OK PONG
mode=SAFE armed=0 failsafe=0
```

### 6.3 手动串口调车

第一次调车建议使用 `TEST` 模式，避免 RC 心跳超时影响手动输入：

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

如果某个轮子方向不对，先用 `W` 单独检查轮位和方向：

```text
MODE TEST
W 300 0 0 0
S
W 0 300 0 0
S
W 0 0 300 0
S
W 0 0 0 300
S
```

### 6.4 遥控模式流程

上位机、手机 App 或 Atlas 服务建议按以下顺序接管：

```text
PING
ST
MODE RC
ARM
HB 1
```

遥控过程中每 `100..200 ms` 发送一次 `HB seq`，或持续发送运动命令：

```text
V 300 0 0
V 300 0 80
V 0 0 0
```

松手、页面关闭、网络断开、服务退出或急停时立即发送：

```text
S
DISARM
```

### 6.5 自动循迹/视觉上位机建议

上位机视觉程序优先使用 `V vx vy wz` 或 `T speed angle`。常用控制频率建议 `10..20 Hz`，串口发送间隔不小于 `50 ms`。

示例：

```text
MODE RC
ARM
V 450 0 -80
HB 2
V 500 0 0
S
DISARM
```

红灯、识别丢线、程序异常或置信度过低时优先发送 `S`。不要在没有滤波和防抖的情况下用单帧识别结果直接控制起停。

## 7. 调试检查表

| 检查项 | 期望结果 |
| --- | --- |
| 上电串口输出 | 有 `OK BOOT` 和 `OK DRIVE READY`。 |
| `PING` | 返回 `OK PONG`。 |
| `ST` | 返回协议版本、模式、解锁状态、failsafe、默认速度和四轮目标速度。 |
| `MODE TEST` 后 `F 300` | 四轮按前进方向低速转动。 |
| `S` | 四轮 STEP 停止，ST 使能释放。 |
| `MODE RC` 未 `ARM` 直接运动 | 返回 `ERR LOCKED`，车辆不动。 |
| `MODE RC` + `ARM` 后停止发命令 | 约 500 ms 后返回 `ERR FAILSAFE timeout` 并停车。 |
| `DISARM` | 停车并上锁。 |

## 8. 开发注意事项

- `Drive_Task()` 必须被主循环高频调用；不要在主循环加入长时间阻塞逻辑。
- `HELP` 会输出多行文本，运动中不建议频繁调用。
- 当前 UART 接收采用 RXNE 轮询，不是中断或 DMA；上位机应控制命令长度和频率。
- 串口单行缓冲区为 64 字节，命令过长会返回 `ERR UART LINE TOO LONG`。
- 正常遥控优先使用 `V vx vy wz`，按钮式调试可使用 `F/B/SL/SR/T/S`。
- `W fl fr rl rr` 只建议用于轮位、接线和方向调试。
- 修改 CubeMX 后要检查 `Core/Src/main.c`、`Core/Src/stm32f1xx_hal_msp.c` 和 `MDK-ARM/Led_Test.uvprojx`，避免覆盖用户代码区外的手写逻辑。

