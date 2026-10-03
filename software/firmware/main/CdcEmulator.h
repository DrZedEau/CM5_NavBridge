#pragma once

#include <IbusTrx.h>

namespace CdcEmulator {

// CDC emulation is active only while A2/PF5 is tied to GND.
void begin(IbusTrx& ibusTrx);
void handleMessage(IbusMessage& msg);
void update();
bool enabled();

}  // namespace CdcEmulator
