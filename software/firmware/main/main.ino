#include <Arduino.h>
#include <IbusTrx.h>
#include "UsbIbusBridge.h"
#include "CdcEmulator.h"
#include "Hardware.h"
#include "KeyboardBindings.h"
#include "PowerManagement.h"

IbusTrx ibusTrx;

void setup() {
  Hardware::begin();

  // I-Bus is 9600 baud, 8 data bits, even parity, 1 stop bit.
  // IbusTrx::begin() configures the supplied HardwareSerial accordingly.
  ibusTrx.begin(Serial1);

  PowerManagement::begin();
  UsbIbusBridge::begin();
  KeyboardBindings::begin();
  CdcEmulator::begin(ibusTrx);

}

void loop()
{
    if (ibusTrx.available()) {
        IbusMessage msg = ibusTrx.readMessage();

        PowerManagement::noteIbusActivity();

        PowerManagement::handleMessage(msg);
        CdcEmulator::handleMessage(msg);
        KeyboardBindings::handleMessage(msg);

        // Give CDC an opportunity to queue/send its response.
        CdcEmulator::update();

        // Lowest-priority task.
        UsbIbusBridge::forwardRx(msg);
    }

    CdcEmulator::update();
    PowerManagement::update(ibusTrx);
}
