#pragma once

#include <IbusTrx.h>

namespace PowerManagement {

void begin();
void noteIbusActivity();
void handleMessage(IbusMessage& msg);
void update(IbusTrx& ibusTrx);
bool sleeping();

}  // namespace PowerManagement
