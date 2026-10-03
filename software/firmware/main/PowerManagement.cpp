#include "PowerManagement.h"

#include <Arduino.h>

#include "Hardware.h"
#include "IbusMessages.h"

namespace PowerManagement {
namespace {

constexpr unsigned long IBUS_INACTIVITY_TIMEOUT_MS = 30000UL;

unsigned long lastIbusActivityMs = 0;
bool isSleeping = false;

void rpiPwrButtonPress(unsigned long ms = 200) {
  pinMode(Hardware::RPI_PWR_BUTTON, OUTPUT);
  digitalWrite(Hardware::RPI_PWR_BUTTON, LOW);
  delay(ms);
  pinMode(Hardware::RPI_PWR_BUTTON, INPUT);
}

void sleepIbusTransceiver(IbusTrx& ibusTrx) {
  // Stop UART1 and clear the IbusTrx RX state.
  ibusTrx.end();

  // Force TXD low before putting the LIN transceiver to sleep.
  pinMode(Hardware::IBUS_TX_PIN, OUTPUT);
  digitalWrite(Hardware::IBUS_TX_PIN, LOW);
  delay(50);

  Hardware::setLinEnabled(false);
  delay(50);
}

}  // namespace

void begin() {
  lastIbusActivityMs = millis();
  isSleeping = false;
}

void noteIbusActivity() {
  lastIbusActivityMs = millis();
}

void handleMessage(IbusMessage& msg) {
  if (ibusIsIgnPos2(msg)) {
    Hardware::setBuckEnabled(true);
    Hardware::setVideoDacEnabled(true);
  }

  if (ibusIsIgnOff(msg)) {
    Hardware::setVideoDacEnabled(false);
    rpiPwrButtonPress();

    // Preserve the existing behavior: give the CM5 a short period to shut down,
    // then remove power from the buck converter.
    delay(3000);
    Hardware::setBuckEnabled(false);
  }
}

void update(IbusTrx& ibusTrx) {
  if (!isSleeping &&
      (millis() - lastIbusActivityMs > IBUS_INACTIVITY_TIMEOUT_MS)) {
    sleepIbusTransceiver(ibusTrx);
    isSleeping = true;
  }
}

bool sleeping() {
  return isSleeping;
}

}  // namespace PowerManagement
