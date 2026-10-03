#include "UsbIbusBridge.h"

namespace UsbIbusBridge {

static void printHexByte(uint8_t value)
{
    static constexpr char hexDigits[] = "0123456789ABCDEF";

    Serial.write(hexDigits[value >> 4]);
    Serial.write(hexDigits[value & 0x0F]);
}

void begin()
{
    Serial.begin(115200);
}

void forwardRx(IbusMessage& msg)
{
    if (!Serial)
        return;

    // Do not let USB logging interfere with I-Bus timing.
    if (Serial.availableForWrite() < 48)
        return;

    const uint8_t source = msg.source();
    const uint8_t length = msg.length();
    const uint8_t destination = msg.destination();

    if (length < 2)
        return;

    const uint8_t payloadLength = length - 2;

    uint8_t checksum = source ^ length ^ destination;

    Serial.print(F("IBUS1 RX "));
    Serial.print(millis());
    Serial.write(' ');

    printHexByte(source);
    printHexByte(length);
    printHexByte(destination);

    for (uint8_t i = 0; i < payloadLength; ++i) {
        const uint8_t value = msg.b(i);

        printHexByte(value);
        checksum ^= value;
    }

    printHexByte(checksum);
    Serial.write('\n');
}

}