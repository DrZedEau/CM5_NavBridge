#pragma once

#include <Arduino.h>

namespace Hardware {

// ATmega32U4 / board pin assignments.
constexpr uint8_t MCU_STAT_LED = 13;
constexpr uint8_t RPI_PWR_BUTTON = 7;
constexpr uint8_t BUCK_EN = A3;       // PF4 on ATmega32U4
constexpr uint8_t CDC_ENABLE = A2;    // PF5 on ATmega32U4
constexpr uint8_t SWITCHER_IN = A4;
constexpr uint8_t ADV_DAC_EN = A5;
constexpr uint8_t LIN_EN = 11;

// UART1 TX pin on the ATmega32U4 Arduino pin mapping.
constexpr uint8_t IBUS_TX_PIN = 1;

void begin();

void setStatusLed(bool on);

void setBuckEnabled(bool enabled);
void setVideoDacEnabled(bool enabled);
void setLinEnabled(bool enabled);

void selectNavRgb();
void selectRpiRgb();
void toggleRgbInput();
bool rpiAnalogRgbEnabled();

bool cdcEmulationRequested();

}  // namespace Hardware
