#include "KeyboardBindings.h"

#include <Keyboard.h>

#include "Hardware.h"
#include "IbusMessages.h"

namespace KeyboardBindings {
namespace {

void sendKey(uint8_t key, uint8_t times = 1) {
  // Only send USB HID input while the CM5/RPi RGB source is on screen.
  if (!Hardware::rpiAnalogRgbEnabled()) {
    return;
  }

  for (uint8_t i = 0; i < times; ++i) {
    Keyboard.write(key);
  }
}

}  // namespace

void begin() {
  Keyboard.begin();
  delay(500);
}

void handleMessage(IbusMessage& msg) {
  // Telephone button toggles between OEM NAV RGB and the CM5/RPi RGB source.
  if (ibusIsTelephonePressed(msg)) {
    Hardware::toggleRgbInput();
  }

  // These radio/menu buttons always return the display to the OEM NAV source.
  if (ibusIsAmPressed(msg) || ibusIsFmPressed(msg) ||
      ibusIsTonePressed(msg) || ibusIsMenuPressed(msg) ||
      ibusIsModePressed(msg) || ibusIsInfoPressed(msg) ||
      ibusIsRadioBmPressed(msg)) {
    Hardware::selectNavRgb();
  }

  // Preset buttons.
  if (ibusIsPreset1Pressed(msg)) {
    sendKey('h');
  } else if (ibusIsPreset2Pressed(msg)) {
    sendKey(KEY_BACKSPACE);
  } else if (ibusIsPreset3Pressed(msg)) {
    sendKey('p');
  } else if (ibusIsPreset4Pressed(msg)) {
    sendKey('s');
  } else if (ibusIsPreset5Pressed(msg)) {
    sendKey(KEY_UP_ARROW);
  } else if (ibusIsPreset6Pressed(msg)) {
    sendKey(KEY_DOWN_ARROW);
  } else if (ibusIsMflSendEndPressed(msg)) {
    sendKey('v');
  } else if (ibusIsMflModeTogglePressed(msg)) {
    sendKey('a');
  }

  // Search/nav controls.
  if (ibusIsSearchUpPressed(msg)) {
    sendKey('n');
  } else if (ibusIsSearchDownPressed(msg)) {
    sendKey('b');
  } else if (ibusIsSearchLeftPressed(msg)) {
    sendKey('b');
  } else if (ibusIsSearchRightPressed(msg)) {
    sendKey('n');
  } else if (ibusIsSelectPressed(msg)) {
    sendKey(KEY_TAB);
  } else if (ibusIsBmKnobPressed(msg)) {
    sendKey(KEY_RETURN);
  } else if (ibusIsBmKnobRight(msg, 1)) {
    sendKey(KEY_RIGHT_ARROW, 1);
  } else if (ibusIsBmKnobRight(msg, 2)) {
    sendKey(KEY_RIGHT_ARROW, 2);
  } else if (ibusIsBmKnobRight(msg, 3)) {
    sendKey(KEY_RIGHT_ARROW, 3);
  } else if (ibusIsBmKnobRight(msg, 4)) {
    sendKey(KEY_RIGHT_ARROW, 4);
  } else if (ibusIsBmKnobLeft(msg, 1)) {
    sendKey(KEY_LEFT_ARROW, 1);
  } else if (ibusIsBmKnobLeft(msg, 2)) {
    sendKey(KEY_LEFT_ARROW, 2);
  } else if (ibusIsBmKnobLeft(msg, 3)) {
    sendKey(KEY_LEFT_ARROW, 3);
  } else if (ibusIsBmKnobLeft(msg, 4)) {
    sendKey(KEY_LEFT_ARROW, 4);
  }
}

}  // namespace KeyboardBindings
