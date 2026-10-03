#pragma once

#include <Arduino.h>
#include <IbusTrx.h>

namespace UsbIbusBridge {

void begin();

// Forward a received valid IBUS message to the Raspberry Pi.
void forwardRx(IbusMessage& msg);

}