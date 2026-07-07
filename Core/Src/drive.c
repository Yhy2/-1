#include "drive.h"
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

extern UART_HandleTypeDef huart1;

#ifndef DRIVE_UART_HANDLE
#define DRIVE_UART_HANDLE huart1
#endif

/*
 * LV8731V board connector, from the schematic:
 *   DATA_ABC: ST, ADC, STEPA, STEPB, STEPC, FRC, FRB, FRA, GND, 5V
 *   DATA_D:   NC, NC, NC, NC, NC, STEPD, FRD, ST, GND, 5V
 *
 * The defaults keep the current project pin pairs but use the same STEP
 * pulse method as re.md:
 *   PE5  -> ST
 *   PE7  -> FRA    PE8  -> STEPA
 *   PE9  -> FRB    PE10 -> STEPB
 *   PE11 -> FRC    PE12 -> STEPC
 *   PE13 -> FRD    PE14 -> STEPD
 */
#ifndef DRIVE_ENABLE_GPIO_Port
#define DRIVE_ENABLE_GPIO_Port GPIOE
#endif
#ifndef DRIVE_ENABLE_Pin
#define DRIVE_ENABLE_Pin GPIO_PIN_5
#endif

#ifndef DRIVE_USE_ENABLE_PIN
#define DRIVE_USE_ENABLE_PIN 1
#endif

#ifndef WHEEL_FL_FR_GPIO_Port
#define WHEEL_FL_FR_GPIO_Port GPIOE
#endif
#ifndef WHEEL_FL_FR_Pin
#define WHEEL_FL_FR_Pin GPIO_PIN_7
#endif
#ifndef WHEEL_FL_STEP_GPIO_Port
#define WHEEL_FL_STEP_GPIO_Port GPIOE
#endif
#ifndef WHEEL_FL_STEP_Pin
#define WHEEL_FL_STEP_Pin GPIO_PIN_8
#endif

#ifndef WHEEL_FR_FR_GPIO_Port
#define WHEEL_FR_FR_GPIO_Port GPIOE
#endif
#ifndef WHEEL_FR_FR_Pin
#define WHEEL_FR_FR_Pin GPIO_PIN_9
#endif
#ifndef WHEEL_FR_STEP_GPIO_Port
#define WHEEL_FR_STEP_GPIO_Port GPIOE
#endif
#ifndef WHEEL_FR_STEP_Pin
#define WHEEL_FR_STEP_Pin GPIO_PIN_10
#endif

#ifndef WHEEL_RL_FR_GPIO_Port
#define WHEEL_RL_FR_GPIO_Port GPIOE
#endif
#ifndef WHEEL_RL_FR_Pin
#define WHEEL_RL_FR_Pin GPIO_PIN_11
#endif
#ifndef WHEEL_RL_STEP_GPIO_Port
#define WHEEL_RL_STEP_GPIO_Port GPIOE
#endif
#ifndef WHEEL_RL_STEP_Pin
#define WHEEL_RL_STEP_Pin GPIO_PIN_12
#endif

#ifndef WHEEL_RR_FR_GPIO_Port
#define WHEEL_RR_FR_GPIO_Port GPIOE
#endif
#ifndef WHEEL_RR_FR_Pin
#define WHEEL_RR_FR_Pin GPIO_PIN_13
#endif
#ifndef WHEEL_RR_STEP_GPIO_Port
#define WHEEL_RR_STEP_GPIO_Port GPIOE
#endif
#ifndef WHEEL_RR_STEP_Pin
#define WHEEL_RR_STEP_Pin GPIO_PIN_14
#endif

#ifndef DRIVE_DIR_FORWARD_LEVEL
#define DRIVE_DIR_FORWARD_LEVEL GPIO_PIN_SET
#endif

#ifndef DRIVE_DIR_REVERSE_LEVEL
#define DRIVE_DIR_REVERSE_LEVEL GPIO_PIN_RESET
#endif

#ifndef DRIVE_STEP_ACTIVE_LEVEL
#define DRIVE_STEP_ACTIVE_LEVEL GPIO_PIN_SET
#endif

#ifndef DRIVE_STEP_IDLE_LEVEL
#define DRIVE_STEP_IDLE_LEVEL GPIO_PIN_RESET
#endif

#ifndef WHEEL_FL_DIR_SIGN
#define WHEEL_FL_DIR_SIGN -1
#endif
#ifndef WHEEL_FR_DIR_SIGN
#define WHEEL_FR_DIR_SIGN  1
#endif
#ifndef WHEEL_RL_DIR_SIGN
#define WHEEL_RL_DIR_SIGN -1
#endif
#ifndef WHEEL_RR_DIR_SIGN
#define WHEEL_RR_DIR_SIGN  1
#endif

#define DRIVE_UART_RX_BUF_SIZE   64
#define DRIVE_UART_TX_BUF_SIZE   220
#define DRIVE_UART_TX_TIMEOUT    50
#define DRIVE_UART_TX_WAIT_LOOPS 720000U
typedef enum
{
    WHEEL_FRONT_LEFT = 0,
    WHEEL_FRONT_RIGHT,
    WHEEL_REAR_LEFT,
    WHEEL_REAR_RIGHT,
    WHEEL_COUNT
} WheelId;

typedef enum
{
    DRIVE_MODE_SAFE = 0,
    DRIVE_MODE_RC,
    DRIVE_MODE_TEST,
    DRIVE_MODE_AUTO
} DriveMode;

typedef struct
{
    GPIO_TypeDef *fr_port;
    uint16_t fr_pin;
    GPIO_TypeDef *step_port;
    uint16_t step_pin;
    int8_t dir_sign;
    uint16_t step_rate;
    uint32_t half_period_us;
    uint32_t next_toggle_us;
    GPIO_PinState step_level;
} DriveWheel;

static DriveWheel s_wheels[WHEEL_COUNT] =
{
    { WHEEL_FL_FR_GPIO_Port, WHEEL_FL_FR_Pin, WHEEL_FL_STEP_GPIO_Port, WHEEL_FL_STEP_Pin, WHEEL_FL_DIR_SIGN, 0, 0, 0, GPIO_PIN_RESET },
    { WHEEL_FR_FR_GPIO_Port, WHEEL_FR_FR_Pin, WHEEL_FR_STEP_GPIO_Port, WHEEL_FR_STEP_Pin, WHEEL_FR_DIR_SIGN, 0, 0, 0, GPIO_PIN_RESET },
    { WHEEL_RL_FR_GPIO_Port, WHEEL_RL_FR_Pin, WHEEL_RL_STEP_GPIO_Port, WHEEL_RL_STEP_Pin, WHEEL_RL_DIR_SIGN, 0, 0, 0, GPIO_PIN_RESET },
    { WHEEL_RR_FR_GPIO_Port, WHEEL_RR_FR_Pin, WHEEL_RR_STEP_GPIO_Port, WHEEL_RR_STEP_Pin, WHEEL_RR_DIR_SIGN, 0, 0, 0, GPIO_PIN_RESET }
};

static uint16_t s_default_speed = DRIVE_DEFAULT_SPEED;
static int16_t s_last_front_left = 0;
static int16_t s_last_front_right = 0;
static int16_t s_last_rear_left = 0;
static int16_t s_last_rear_right = 0;
static uint8_t s_enable_requested = 0;
static DriveMode s_mode = DRIVE_MODE_SAFE;
static uint8_t s_armed = 0;
static uint8_t s_failsafe_active = 0;
static uint32_t s_last_command_tick = 0;

static uint16_t s_uart_rx_len = 0;
static char s_uart_line[DRIVE_UART_RX_BUF_SIZE];

static int32_t Drive_Abs32(int32_t value);
static int16_t Drive_ClampSigned(int32_t value);
static uint16_t Drive_ClampSpeed(int32_t value);
static uint16_t Drive_ClampStepRate(int32_t value);
static int16_t Drive_ClampTurnAngle(int32_t value);
static uint32_t Drive_GetStepTimeUs(void);
static void Drive_SetWheelOutput(DriveWheel *wheel, int16_t speed);
static void Drive_UpdateWheelTiming(DriveWheel *wheel);
static void Drive_UpdateSteps(void);
static uint8_t Drive_TimeReachedUs(uint32_t now, uint32_t target);
static void Drive_SetEnable(GPIO_PinState state);
static void Drive_RequestEnableBySpeed(void);
static void Drive_ApplyEnable(void);
static void Drive_PollUart(void);
static void Drive_InputByte(uint8_t byte);
static void Drive_ParseCommand(char *line);
static const char *Drive_ModeName(DriveMode mode);
static void Drive_SetMode(DriveMode mode);
static void Drive_Arm(void);
static void Drive_Disarm(void);
static void Drive_RecordCommandActivity(void);
static void Drive_CheckCommandTimeout(void);
static uint8_t Drive_MotionAllowed(const char *command_name);
static void Drive_ToUpper(char *text);
static void Drive_UART_Send(const char *text);
static void Drive_UART_Sendf(const char *format, ...);
static uint8_t Drive_UART_WaitFlag(uint32_t flag);
static void Drive_UART_ClearErrors(void);
static void Drive_SendWheelAck(const char *command_name);
static uint16_t Drive_ReadSpeedArg(int argc, int value);

HAL_StatusTypeDef Drive_Init(void)
{
    s_mode = DRIVE_MODE_SAFE;
    s_armed = 0;
    s_failsafe_active = 0;
    s_last_command_tick = HAL_GetTick();
    Drive_Stop();

    s_uart_rx_len = 0;
    Drive_UART_Send("OK BOOT\r\n");
    Drive_UART_Sendf("OK DRIVE READY ver=%d mode=%s armed=%d max=%d default=%d step_limit=%d step_hz=%lu turn_angle=%d timeout=%lu\r\n",
                     DRIVE_PROTOCOL_VERSION,
                     Drive_ModeName(s_mode),
                     s_armed,
                     DRIVE_MAX_SPEED,
                     s_default_speed,
                     DRIVE_STEP_LIMIT,
                     (unsigned long)DRIVE_MAX_STEP_FREQ_HZ,
                     DRIVE_MAX_TURN_ANGLE_DEG,
                     (unsigned long)DRIVE_CMD_TIMEOUT_MS);

    return HAL_OK;
}

void Drive_Task(void)
{
    Drive_PollUart();
    Drive_CheckCommandTimeout();
    Drive_ApplyEnable();
    Drive_UpdateSteps();
}

void Drive_Stop(void)
{
    uint8_t i;

    for (i = 0; i < WHEEL_COUNT; i++)
    {
        Drive_SetWheelOutput(&s_wheels[i], 0);
        HAL_GPIO_WritePin(s_wheels[i].step_port, s_wheels[i].step_pin, DRIVE_STEP_IDLE_LEVEL);
    }

    s_last_front_left = 0;
    s_last_front_right = 0;
    s_last_rear_left = 0;
    s_last_rear_right = 0;

    s_enable_requested = 0;
    Drive_SetEnable(GPIO_PIN_RESET);
}

void Drive_Brake(void)
{
    Drive_Stop();
}

void Drive_Forward(uint16_t speed)
{
    Drive_SetVector((int16_t)Drive_ClampSpeed(speed), 0, 0);
}

void Drive_Backward(uint16_t speed)
{
    Drive_SetVector(-(int16_t)Drive_ClampSpeed(speed), 0, 0);
}

void Drive_StrafeLeft(uint16_t speed)
{
    Drive_SetVector(0, -(int16_t)Drive_ClampSpeed(speed), 0);
}

void Drive_StrafeRight(uint16_t speed)
{
    Drive_SetVector(0, (int16_t)Drive_ClampSpeed(speed), 0);
}

void Drive_Turn(int16_t speed, int16_t angle_deg)
{
    int16_t safe_speed = Drive_ClampSigned(speed);
    int16_t safe_angle = Drive_ClampTurnAngle(angle_deg);
    int32_t speed_abs = Drive_Abs32(safe_speed);
    int16_t wz = (int16_t)((speed_abs * safe_angle) / DRIVE_MAX_TURN_ANGLE_DEG);

    Drive_SetVector(safe_speed, 0, wz);
}

void Drive_SetVector(int16_t vx, int16_t vy, int16_t wz)
{
    int32_t front_left;
    int32_t front_right;
    int32_t rear_left;
    int32_t rear_right;
    int32_t max_abs;

    vx = Drive_ClampSigned(vx);
    vy = Drive_ClampSigned(vy);
    wz = Drive_ClampSigned(wz);

    front_left = (int32_t)vx + vy + wz;
    front_right = (int32_t)vx - vy - wz;
    rear_left = (int32_t)vx - vy + wz;
    rear_right = (int32_t)vx + vy - wz;

    max_abs = Drive_Abs32(front_left);
    if (Drive_Abs32(front_right) > max_abs) max_abs = Drive_Abs32(front_right);
    if (Drive_Abs32(rear_left) > max_abs) max_abs = Drive_Abs32(rear_left);
    if (Drive_Abs32(rear_right) > max_abs) max_abs = Drive_Abs32(rear_right);

    if (max_abs > DRIVE_MAX_SPEED)
    {
        front_left = front_left * DRIVE_MAX_SPEED / max_abs;
        front_right = front_right * DRIVE_MAX_SPEED / max_abs;
        rear_left = rear_left * DRIVE_MAX_SPEED / max_abs;
        rear_right = rear_right * DRIVE_MAX_SPEED / max_abs;
    }

    Drive_SetWheelRaw((int16_t)front_left,
                      (int16_t)front_right,
                      (int16_t)rear_left,
                      (int16_t)rear_right);
}

void Drive_SetWheelRaw(int16_t front_left,
                       int16_t front_right,
                       int16_t rear_left,
                       int16_t rear_right)
{
    front_left = Drive_ClampSigned(front_left);
    front_right = Drive_ClampSigned(front_right);
    rear_left = Drive_ClampSigned(rear_left);
    rear_right = Drive_ClampSigned(rear_right);

    s_last_front_left = front_left;
    s_last_front_right = front_right;
    s_last_rear_left = rear_left;
    s_last_rear_right = rear_right;

    Drive_SetWheelOutput(&s_wheels[WHEEL_FRONT_LEFT], front_left);
    Drive_SetWheelOutput(&s_wheels[WHEEL_FRONT_RIGHT], front_right);
    Drive_SetWheelOutput(&s_wheels[WHEEL_REAR_LEFT], rear_left);
    Drive_SetWheelOutput(&s_wheels[WHEEL_REAR_RIGHT], rear_right);
    Drive_RequestEnableBySpeed();
}

void Drive_UART_RxCpltCallback(UART_HandleTypeDef *huart)
{
    (void)huart;
}

void Drive_UART_ErrorCallback(UART_HandleTypeDef *huart)
{
    (void)huart;
}

static void Drive_SetWheelOutput(DriveWheel *wheel, int16_t speed)
{
    int32_t corrected_speed;
    uint16_t step_rate;
    uint32_t now_us;

    speed = Drive_ClampSigned(speed);
    corrected_speed = (int32_t)speed * wheel->dir_sign;
    now_us = Drive_GetStepTimeUs();

    if (corrected_speed > 0)
    {
        HAL_GPIO_WritePin(wheel->fr_port, wheel->fr_pin, DRIVE_DIR_FORWARD_LEVEL);
        step_rate = Drive_ClampStepRate(corrected_speed);
    }
    else if (corrected_speed < 0)
    {
        HAL_GPIO_WritePin(wheel->fr_port, wheel->fr_pin, DRIVE_DIR_REVERSE_LEVEL);
        step_rate = Drive_ClampStepRate(-corrected_speed);
    }
    else
    {
        step_rate = 0;
    }

    wheel->step_rate = step_rate;

    if (step_rate == 0U)
    {
        wheel->half_period_us = 0;
        wheel->step_level = DRIVE_STEP_IDLE_LEVEL;
        HAL_GPIO_WritePin(wheel->step_port, wheel->step_pin, DRIVE_STEP_IDLE_LEVEL);
        return;
    }

    Drive_UpdateWheelTiming(wheel);
    wheel->step_level = DRIVE_STEP_IDLE_LEVEL;
    wheel->next_toggle_us = now_us + wheel->half_period_us;
    HAL_GPIO_WritePin(wheel->step_port, wheel->step_pin, DRIVE_STEP_IDLE_LEVEL);
}

static void Drive_UpdateWheelTiming(DriveWheel *wheel)
{
    uint32_t step_freq_hz;
    uint32_t half_period_us;

    if (wheel->step_rate == 0U)
    {
        wheel->half_period_us = 0;
        return;
    }

    step_freq_hz = ((uint32_t)wheel->step_rate * DRIVE_MAX_STEP_FREQ_HZ) / DRIVE_MAX_SPEED;
    if (step_freq_hz == 0U)
    {
        step_freq_hz = 1;
    }

    half_period_us = 1000000U / (step_freq_hz * 2U);
    if (half_period_us < DRIVE_STEP_MIN_HALF_US)
    {
        half_period_us = DRIVE_STEP_MIN_HALF_US;
    }

    wheel->half_period_us = half_period_us;
}

static void Drive_UpdateSteps(void)
{
    uint32_t now_us = Drive_GetStepTimeUs();
    uint8_t i;

    for (i = 0; i < WHEEL_COUNT; i++)
    {
        DriveWheel *wheel = &s_wheels[i];

        if (wheel->half_period_us == 0U)
        {
            if (wheel->step_level != DRIVE_STEP_IDLE_LEVEL)
            {
                HAL_GPIO_WritePin(wheel->step_port, wheel->step_pin, DRIVE_STEP_IDLE_LEVEL);
                wheel->step_level = DRIVE_STEP_IDLE_LEVEL;
            }
            continue;
        }

        if (Drive_TimeReachedUs(now_us, wheel->next_toggle_us) != 0U)
        {
            wheel->step_level = (wheel->step_level == DRIVE_STEP_IDLE_LEVEL) ?
                                DRIVE_STEP_ACTIVE_LEVEL :
                                DRIVE_STEP_IDLE_LEVEL;
            HAL_GPIO_WritePin(wheel->step_port, wheel->step_pin, wheel->step_level);
            wheel->next_toggle_us = now_us + wheel->half_period_us;
        }
    }
}

static uint8_t Drive_TimeReachedUs(uint32_t now, uint32_t target)
{
    return ((int32_t)(now - target) >= 0) ? 1U : 0U;
}

static uint32_t Drive_GetStepTimeUs(void)
{
    uint32_t tick;
    uint32_t systick_value;
    uint32_t systick_reload = SysTick->LOAD + 1U;
    uint32_t cycles_per_us = HAL_RCC_GetHCLKFreq() / 1000000U;

    if ((systick_reload == 0U) || (cycles_per_us == 0U))
    {
        return HAL_GetTick() * 1000U;
    }

    do
    {
        tick = HAL_GetTick();
        systick_value = SysTick->VAL;
    } while (tick != HAL_GetTick());

    return (tick * 1000U) + ((systick_reload - systick_value) / cycles_per_us);
}

static void Drive_SetEnable(GPIO_PinState state)
{
#if (DRIVE_USE_ENABLE_PIN != 0)
    HAL_GPIO_WritePin(DRIVE_ENABLE_GPIO_Port, DRIVE_ENABLE_Pin, state);
#else
    (void)state;
#endif
}

static void Drive_RequestEnableBySpeed(void)
{
    if ((s_last_front_left != 0) ||
        (s_last_front_right != 0) ||
        (s_last_rear_left != 0) ||
        (s_last_rear_right != 0))
    {
        s_enable_requested = 1;
    }
    else
    {
        s_enable_requested = 0;
    }
}

static void Drive_ApplyEnable(void)
{
    Drive_SetEnable((s_enable_requested != 0U) ? GPIO_PIN_SET : GPIO_PIN_RESET);
}

static void Drive_PollUart(void)
{
    uint8_t byte;
    uint8_t count = 0;

    Drive_UART_ClearErrors();

    while ((count < DRIVE_UART_RX_BUF_SIZE) &&
           (__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, UART_FLAG_RXNE) != RESET))
    {
        byte = (uint8_t)(DRIVE_UART_HANDLE.Instance->DR & 0x00FFU);
        Drive_InputByte(byte);
        count++;
    }

    if (__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, UART_FLAG_ORE) != RESET)
    {
        Drive_UART_ClearErrors();
    }
}

static void Drive_InputByte(uint8_t byte)
{
    if ((byte == '\r') || (byte == '\n'))
    {
        if (s_uart_rx_len > 0U)
        {
            s_uart_line[s_uart_rx_len] = '\0';
            Drive_ParseCommand(s_uart_line);
            s_uart_rx_len = 0;
        }
    }
    else if (s_uart_rx_len < (DRIVE_UART_RX_BUF_SIZE - 1U))
    {
        s_uart_line[s_uart_rx_len] = (char)byte;
        s_uart_rx_len++;
    }
    else
    {
        s_uart_rx_len = 0;
        Drive_UART_Send("ERR UART LINE TOO LONG\r\n");
    }
}

static const char *Drive_ModeName(DriveMode mode)
{
    switch (mode)
    {
        case DRIVE_MODE_RC:
            return "RC";

        case DRIVE_MODE_TEST:
            return "TEST";

        case DRIVE_MODE_AUTO:
            return "AUTO";

        case DRIVE_MODE_SAFE:
        default:
            return "SAFE";
    }
}

static void Drive_SetMode(DriveMode mode)
{
    Drive_Stop();
    s_mode = mode;
    s_armed = (mode == DRIVE_MODE_TEST) ? 1U : 0U;
    s_failsafe_active = 0;
    s_last_command_tick = HAL_GetTick();
    Drive_UART_Sendf("OK MODE mode=%s armed=%d failsafe=%d\r\n",
                     Drive_ModeName(s_mode),
                     s_armed,
                     s_failsafe_active);
}

static void Drive_Arm(void)
{
    if (s_mode != DRIVE_MODE_RC)
    {
        Drive_UART_Sendf("ERR ARM MODE mode=%s\r\n", Drive_ModeName(s_mode));
        return;
    }

    s_armed = 1;
    s_failsafe_active = 0;
    Drive_RecordCommandActivity();
    Drive_UART_Sendf("OK ARM mode=%s timeout=%lu\r\n",
                     Drive_ModeName(s_mode),
                     (unsigned long)DRIVE_CMD_TIMEOUT_MS);
}

static void Drive_Disarm(void)
{
    Drive_Stop();
    s_armed = 0;
    s_failsafe_active = 0;
    s_last_command_tick = HAL_GetTick();
    Drive_UART_Sendf("OK DISARM mode=%s\r\n", Drive_ModeName(s_mode));
}

static void Drive_RecordCommandActivity(void)
{
    s_last_command_tick = HAL_GetTick();
}

static void Drive_CheckCommandTimeout(void)
{
    uint32_t now;

    if ((s_armed == 0U) || (s_mode != DRIVE_MODE_RC))
    {
        return;
    }

    now = HAL_GetTick();
    if ((uint32_t)(now - s_last_command_tick) >= DRIVE_CMD_TIMEOUT_MS)
    {
        Drive_Stop();
        s_armed = 0;
        s_failsafe_active = 1;
        s_last_command_tick = now;
        Drive_UART_Send("ERR FAILSAFE timeout\r\n");
    }
}

static uint8_t Drive_MotionAllowed(const char *command_name)
{
    if ((s_mode == DRIVE_MODE_TEST) && (s_armed != 0U))
    {
        return 1U;
    }

    if ((s_mode == DRIVE_MODE_RC) &&
        (s_armed != 0U) &&
        (s_failsafe_active == 0U))
    {
        Drive_RecordCommandActivity();
        return 1U;
    }

    Drive_UART_Sendf("ERR LOCKED cmd=%s mode=%s armed=%d failsafe=%d\r\n",
                     command_name,
                     Drive_ModeName(s_mode),
                     s_armed,
                     s_failsafe_active);
    return 0U;
}

static void Drive_ParseCommand(char *line)
{
    char command[12] = {0};
    char mode_arg[8] = {0};
    int p1 = 0;
    int p2 = 0;
    int p3 = 0;
    int argc;
    uint16_t speed;

    argc = sscanf(line, "%11s %d %d %d", command, &p1, &p2, &p3);
    if (argc <= 0)
    {
        return;
    }

    Drive_ToUpper(command);

    if (strcmp(command, "F") == 0)
    {
        if (Drive_MotionAllowed("F") != 0U)
        {
            speed = Drive_ReadSpeedArg(argc, p1);
            Drive_Forward(speed);
            Drive_SendWheelAck("F");
        }
    }
    else if (strcmp(command, "B") == 0)
    {
        if (Drive_MotionAllowed("B") != 0U)
        {
            speed = Drive_ReadSpeedArg(argc, p1);
            Drive_Backward(speed);
            Drive_SendWheelAck("B");
        }
    }
    else if (strcmp(command, "SL") == 0)
    {
        if (Drive_MotionAllowed("SL") != 0U)
        {
            speed = Drive_ReadSpeedArg(argc, p1);
            Drive_StrafeLeft(speed);
            Drive_SendWheelAck("SL");
        }
    }
    else if (strcmp(command, "SR") == 0)
    {
        if (Drive_MotionAllowed("SR") != 0U)
        {
            speed = Drive_ReadSpeedArg(argc, p1);
            Drive_StrafeRight(speed);
            Drive_SendWheelAck("SR");
        }
    }
    else if (strcmp(command, "T") == 0)
    {
        if (argc < 3)
        {
            Drive_UART_Send("ERR USAGE: T speed angle\r\n");
        }
        else if (Drive_MotionAllowed("T") != 0U)
        {
            Drive_Turn((int16_t)p1, (int16_t)p2);
            Drive_SendWheelAck("T");
        }
    }
    else if (strcmp(command, "V") == 0)
    {
        if (argc < 4)
        {
            Drive_UART_Send("ERR USAGE: V vx vy wz\r\n");
        }
        else if (Drive_MotionAllowed("V") != 0U)
        {
            Drive_SetVector((int16_t)p1, (int16_t)p2, (int16_t)p3);
            Drive_SendWheelAck("V");
        }
    }
    else if (strcmp(command, "W") == 0)
    {
        int p4 = 0;
        int argc4 = sscanf(line, "%11s %d %d %d %d", command, &p1, &p2, &p3, &p4);

        if (argc4 < 5)
        {
            Drive_UART_Send("ERR USAGE: W fl fr rl rr\r\n");
        }
        else if (Drive_MotionAllowed("W") != 0U)
        {
            Drive_SetWheelRaw((int16_t)p1, (int16_t)p2, (int16_t)p3, (int16_t)p4);
            Drive_SendWheelAck("W");
        }
    }
    else if (strcmp(command, "S") == 0)
    {
        if ((s_armed != 0U) && (s_mode == DRIVE_MODE_RC) && (s_failsafe_active == 0U))
        {
            Drive_RecordCommandActivity();
        }

        Drive_Stop();
        Drive_UART_Sendf("OK S mode=%s armed=%d failsafe=%d\r\n",
                         Drive_ModeName(s_mode),
                         s_armed,
                         s_failsafe_active);
    }
    else if (strcmp(command, "ARM") == 0)
    {
        Drive_Arm();
    }
    else if (strcmp(command, "DISARM") == 0)
    {
        Drive_Disarm();
    }
    else if (strcmp(command, "HB") == 0)
    {
        if ((s_armed != 0U) && (s_mode == DRIVE_MODE_RC) && (s_failsafe_active == 0U))
        {
            Drive_RecordCommandActivity();
        }

        if (argc >= 2)
        {
            Drive_UART_Sendf("OK HB seq=%d mode=%s armed=%d failsafe=%d\r\n",
                             p1,
                             Drive_ModeName(s_mode),
                             s_armed,
                             s_failsafe_active);
        }
        else
        {
            Drive_UART_Sendf("OK HB mode=%s armed=%d failsafe=%d\r\n",
                             Drive_ModeName(s_mode),
                             s_armed,
                             s_failsafe_active);
        }
    }
    else if (strcmp(command, "MODE") == 0)
    {
        int mode_argc = sscanf(line, "%11s %7s", command, mode_arg);

        if (mode_argc < 2)
        {
            Drive_UART_Sendf("OK MODE mode=%s armed=%d failsafe=%d\r\n",
                             Drive_ModeName(s_mode),
                             s_armed,
                             s_failsafe_active);
        }
        else
        {
            Drive_ToUpper(mode_arg);
            if (strcmp(mode_arg, "RC") == 0)
            {
                Drive_SetMode(DRIVE_MODE_RC);
            }
            else if (strcmp(mode_arg, "AUTO") == 0)
            {
                Drive_SetMode(DRIVE_MODE_AUTO);
            }
            else if (strcmp(mode_arg, "TEST") == 0)
            {
                Drive_SetMode(DRIVE_MODE_TEST);
            }
            else if (strcmp(mode_arg, "SAFE") == 0)
            {
                Drive_SetMode(DRIVE_MODE_SAFE);
            }
            else
            {
                Drive_UART_Sendf("ERR UNKNOWN MODE: %s\r\n", mode_arg);
            }
        }
    }
    else if (strcmp(command, "SPD") == 0)
    {
        if (argc < 2)
        {
            Drive_UART_Sendf("OK SPD default=%d\r\n", s_default_speed);
        }
        else
        {
            s_default_speed = Drive_ClampSpeed(p1);
            if (s_default_speed > DRIVE_STEP_LIMIT)
            {
                s_default_speed = DRIVE_STEP_LIMIT;
            }
            Drive_UART_Sendf("OK SPD default=%d\r\n", s_default_speed);
        }
    }
    else if (strcmp(command, "ST") == 0)
    {
        Drive_UART_Sendf("OK ST ver=%d mode=%s armed=%d failsafe=%d default=%d timeout=%lu max=%d step_limit=%d step_hz=%lu en=%d fl=%d fr=%d rl=%d rr=%d\r\n",
                         DRIVE_PROTOCOL_VERSION,
                         Drive_ModeName(s_mode),
                         s_armed,
                         s_failsafe_active,
                         s_default_speed,
                         (unsigned long)DRIVE_CMD_TIMEOUT_MS,
                         DRIVE_MAX_SPEED,
                         DRIVE_STEP_LIMIT,
                         (unsigned long)DRIVE_MAX_STEP_FREQ_HZ,
                         s_enable_requested,
                         s_last_front_left,
                         s_last_front_right,
                         s_last_rear_left,
                         s_last_rear_right);
    }
    else if (strcmp(command, "PING") == 0)
    {
        Drive_UART_Send("OK PONG\r\n");
    }
    else if (strcmp(command, "HELP") == 0)
    {
        Drive_UART_Send("CMD F/B/SL/SR [speed]\r\n");
        Drive_UART_Send("CMD T speed angle, angle=-90..90\r\n");
        Drive_UART_Send("CMD V vx vy wz, W fl fr rl rr\r\n");
        Drive_UART_Send("CMD MODE RC/SAFE/TEST/AUTO, ARM, DISARM, HB [seq]\r\n");
        Drive_UART_Send("CMD S, SPD [speed], ST, PING, HELP\r\n");
        Drive_UART_Send("speed maps to LV8731 STEP frequency, FR sets direction\r\n");
    }
    else
    {
        Drive_UART_Sendf("ERR UNKNOWN CMD: %s\r\n", command);
    }
}

static int32_t Drive_Abs32(int32_t value)
{
    return (value >= 0) ? value : -value;
}

static int16_t Drive_ClampSigned(int32_t value)
{
    if (value > DRIVE_MAX_SPEED)
    {
        return DRIVE_MAX_SPEED;
    }

    if (value < -DRIVE_MAX_SPEED)
    {
        return -DRIVE_MAX_SPEED;
    }

    return (int16_t)value;
}

static uint16_t Drive_ClampSpeed(int32_t value)
{
    if (value < 0)
    {
        return 0;
    }

    if (value > DRIVE_MAX_SPEED)
    {
        return DRIVE_MAX_SPEED;
    }

    return (uint16_t)value;
}

static uint16_t Drive_ClampStepRate(int32_t value)
{
    uint16_t speed = Drive_ClampSpeed(value);

    if (speed > DRIVE_STEP_LIMIT)
    {
        speed = DRIVE_STEP_LIMIT;
    }

    return speed;
}

static int16_t Drive_ClampTurnAngle(int32_t value)
{
    if (value > DRIVE_MAX_TURN_ANGLE_DEG)
    {
        return DRIVE_MAX_TURN_ANGLE_DEG;
    }

    if (value < -DRIVE_MAX_TURN_ANGLE_DEG)
    {
        return -DRIVE_MAX_TURN_ANGLE_DEG;
    }

    return (int16_t)value;
}

static void Drive_ToUpper(char *text)
{
    while (*text != '\0')
    {
        if ((*text >= 'a') && (*text <= 'z'))
        {
            *text = (char)(*text - ('a' - 'A'));
        }

        text++;
    }
}

static void Drive_UART_Send(const char *text)
{
    USART_TypeDef *uart = DRIVE_UART_HANDLE.Instance;

    if ((text == NULL) || (uart == NULL))
    {
        return;
    }

    while (*text != '\0')
    {
        if (Drive_UART_WaitFlag(UART_FLAG_TXE) == 0U)
        {
            return;
        }

        uart->DR = (uint8_t)(*text & 0xFFU);
        text++;
    }

    (void)Drive_UART_WaitFlag(UART_FLAG_TC);
}

static void Drive_UART_Sendf(const char *format, ...)
{
    char tx_buf[DRIVE_UART_TX_BUF_SIZE];
    va_list args;
    int len;

    va_start(args, format);
    len = vsnprintf(tx_buf, sizeof(tx_buf), format, args);
    va_end(args);

    if (len < 0)
    {
        return;
    }

    if (len >= (int)sizeof(tx_buf))
    {
        len = (int)sizeof(tx_buf) - 1;
        tx_buf[len] = '\0';
    }

    Drive_UART_Send(tx_buf);
}

static uint8_t Drive_UART_WaitFlag(uint32_t flag)
{
    uint32_t wait = DRIVE_UART_TX_WAIT_LOOPS;

    while ((__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, flag) == RESET) && (wait > 0U))
    {
        wait--;
    }

    return (wait > 0U) ? 1U : 0U;
}

static void Drive_UART_ClearErrors(void)
{
    volatile uint32_t tmp;

    if ((__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, UART_FLAG_PE) != RESET) ||
        (__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, UART_FLAG_FE) != RESET) ||
        (__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, UART_FLAG_NE) != RESET) ||
        (__HAL_UART_GET_FLAG(&DRIVE_UART_HANDLE, UART_FLAG_ORE) != RESET))
    {
        tmp = DRIVE_UART_HANDLE.Instance->SR;
        tmp = DRIVE_UART_HANDLE.Instance->DR;
        (void)tmp;
    }
}

static void Drive_SendWheelAck(const char *command_name)
{
    Drive_UART_Sendf("OK %s mode=%s armed=%d failsafe=%d en=%d fl=%d fr=%d rl=%d rr=%d\r\n",
                     command_name,
                     Drive_ModeName(s_mode),
                     s_armed,
                     s_failsafe_active,
                     s_enable_requested,
                     s_last_front_left,
                     s_last_front_right,
                     s_last_rear_left,
                     s_last_rear_right);
}

static uint16_t Drive_ReadSpeedArg(int argc, int value)
{
    if (argc >= 2)
    {
        return Drive_ClampStepRate(value);
    }

    return s_default_speed;
}
