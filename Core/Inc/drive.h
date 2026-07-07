#ifndef __DRIVE_H
#define __DRIVE_H

#include "main.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DRIVE_MAX_SPEED              1000
#define DRIVE_DEFAULT_SPEED          500
#define DRIVE_STEP_LIMIT             1000
#define DRIVE_MAX_STEP_FREQ_HZ       4000U
#define DRIVE_STEP_MIN_HALF_US       125U
#define DRIVE_MAX_TURN_ANGLE_DEG     90
#define DRIVE_PROTOCOL_VERSION       1
#define DRIVE_CMD_TIMEOUT_MS         500U

HAL_StatusTypeDef Drive_Init(void);
void Drive_Task(void);

void Drive_Stop(void);
void Drive_Brake(void);

void Drive_Forward(uint16_t speed);
void Drive_Backward(uint16_t speed);
void Drive_StrafeLeft(uint16_t speed);
void Drive_StrafeRight(uint16_t speed);
void Drive_Turn(int16_t speed, int16_t angle_deg);

void Drive_SetVector(int16_t vx, int16_t vy, int16_t wz);
void Drive_SetWheelRaw(int16_t front_left,
                       int16_t front_right,
                       int16_t rear_left,
                       int16_t rear_right);

void Drive_UART_RxCpltCallback(UART_HandleTypeDef *huart);
void Drive_UART_ErrorCallback(UART_HandleTypeDef *huart);

#ifdef __cplusplus
}
#endif

#endif
