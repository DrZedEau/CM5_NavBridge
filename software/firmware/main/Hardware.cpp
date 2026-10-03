#include "Hardware.h"

#include <avr/power.h>

namespace Hardware {

void begin() {
  clock_prescale_set(clock_div_1);

  // PF4-PF7 are shared with JTAG on the ATmega32U4. Disable JTAG so A2/PF5
  // (CDC enable) and A3/PF4 (BUCK enable) can be used as normal GPIO.
  // JTD must be written twice within four CPU cycles.
  MCUCR |= (1 << JTD);
  MCUCR |= (1 << JTD);

  pinMode(MCU_STAT_LED, OUTPUT);
  digitalWrite(MCU_STAT_LED, HIGH);

  // Release the CM5 power button. Pulling this pin LOW presses the button.
  pinMode(RPI_PWR_BUTTON, INPUT);

  pinMode(BUCK_EN, OUTPUT);
  digitalWrite(BUCK_EN, LOW);

  // Default to the OEM NAV RGB source.
  pinMode(SWITCHER_IN, OUTPUT);
  digitalWrite(SWITCHER_IN, HIGH);

  pinMode(ADV_DAC_EN, OUTPUT);
  digitalWrite(ADV_DAC_EN, LOW);

  // Keep the LIN/I-Bus transceiver awake at startup.
  pinMode(LIN_EN, OUTPUT);
  digitalWrite(LIN_EN, HIGH);

  // Open circuit = CDC disabled. Ground = CDC enabled.
  pinMode(CDC_ENABLE, INPUT_PULLUP);
}

void setStatusLed(bool on) {
  digitalWrite(MCU_STAT_LED, on ? HIGH : LOW);
}

void setBuckEnabled(bool enabled) {
  digitalWrite(BUCK_EN, enabled ? HIGH : LOW);
}

void setVideoDacEnabled(bool enabled) {
  digitalWrite(ADV_DAC_EN, enabled ? HIGH : LOW);
}

void setLinEnabled(bool enabled) {
  digitalWrite(LIN_EN, enabled ? HIGH : LOW);
}

void selectNavRgb() {
  digitalWrite(SWITCHER_IN, HIGH);
}

void selectRpiRgb() {
  digitalWrite(SWITCHER_IN, LOW);
}

void toggleRgbInput() {
  digitalWrite(SWITCHER_IN, digitalRead(SWITCHER_IN) == HIGH ? LOW : HIGH);
}

bool rpiAnalogRgbEnabled() {
  return digitalRead(SWITCHER_IN) == LOW;
}

bool cdcEmulationRequested() {
  return digitalRead(CDC_ENABLE) == LOW;
}

}  // namespace Hardware
