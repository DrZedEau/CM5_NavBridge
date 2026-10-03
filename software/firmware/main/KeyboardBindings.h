#pragma once

#include <IbusTrx.h>

namespace KeyboardBindings {

void begin();
void handleMessage(IbusMessage& msg);

}  // namespace KeyboardBindings
