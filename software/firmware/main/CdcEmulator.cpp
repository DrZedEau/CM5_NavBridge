#include "CdcEmulator.h"

#include <Arduino.h>
#include <string.h>

#include "Hardware.h"

namespace CdcEmulator {
namespace {

constexpr uint8_t CDC_ADDR = 0x18;
constexpr uint8_t RADIO_ADDR = 0x68;
constexpr uint8_t GLOBAL_ADDR = 0xFF;

constexpr uint8_t MSG_DEVICE_STATUS_REQUEST = 0x01;
constexpr uint8_t MSG_DEVICE_STATUS = 0x02;
constexpr uint8_t MSG_CDC_REQUEST = 0x38;
constexpr uint8_t MSG_CDC_STATUS = 0x39;

constexpr uint8_t CDC_DISC_1_PRESENT = 0x01;

// IbusTrx has a 16-byte internal TX buffer. The largest frame here is 11 bytes
// before the checksum, so 16 bytes leaves comfortable headroom.
constexpr uint8_t TX_FRAME_MAX_BYTES = 16;
constexpr uint8_t TX_QUEUE_DEPTH = 6;

// Give IbusTrx time to consume the local UART loopback bytes from a completed
// transmission before placing the next frame in its single TX buffer.
constexpr unsigned long TX_LOOPBACK_DRAIN_MS = 20UL;

enum class PlaybackState : uint8_t {
  Stopped,
  Paused,
  Playing,
};

struct TxFrame {
  uint8_t bytes[TX_FRAME_MAX_BYTES];
  uint8_t byteCount;
};

IbusTrx* bus = nullptr;
bool isEnabled = false;
PlaybackState playbackState = PlaybackState::Stopped;


TxFrame txQueue[TX_QUEUE_DEPTH];
uint8_t txHead = 0;
uint8_t txTail = 0;
uint8_t txCount = 0;

bool ownTxQueued = false;
unsigned long nextTxQueueMs = 0;

uint8_t toBcd(uint8_t value) {
  value %= 100;
  return static_cast<uint8_t>(((value / 10) << 4) | (value % 10));
}

void clearTxQueue() {
  txHead = 0;
  txTail = 0;
  txCount = 0;
  ownTxQueued = false;
  nextTxQueueMs = 0;
}

bool queueFrame(const uint8_t* frame) {
  if (frame == nullptr || txCount >= TX_QUEUE_DEPTH) {
    return false;
  }

  // IbusTrx::write() expects source..last-data, without the checksum.
  // The number of bytes supplied is length + 1.
  const uint8_t byteCount = static_cast<uint8_t>(frame[1] + 1);
  if (byteCount > TX_FRAME_MAX_BYTES) {
    return false;
  }

  TxFrame& slot = txQueue[txTail];
  memcpy(slot.bytes, frame, byteCount);
  slot.byteCount = byteCount;

  txTail = static_cast<uint8_t>((txTail + 1) % TX_QUEUE_DEPTH);
  ++txCount;
  return true;
}

void queueAnnounce() {
  // 18 04 FF 02 01 <checksum>
  const uint8_t frame[] = {
      CDC_ADDR, 0x04, GLOBAL_ADDR, MSG_DEVICE_STATUS, 0x01};
  queueFrame(frame);
}

void queueReady() {
  // 18 04 FF 02 00 <checksum>
  const uint8_t frame[] = {
      CDC_ADDR, 0x04, GLOBAL_ADDR, MSG_DEVICE_STATUS, 0x00};
  queueFrame(frame);
}

void queueStatus(uint8_t status, uint8_t audioState) {
  // Classic CDC status:
  // 18 0A 68 39 ss aa 00 3F 00 dd tt <checksum>
  // ss = CDC state, aa = audio/request state, dd/tt = BCD disc/track.
  const uint8_t frame[] = {
      CDC_ADDR,
      0x0A,
      RADIO_ADDR,
      MSG_CDC_STATUS,
      status,
      audioState,
      0x00,                  // no error
      CDC_DISC_1_PRESENT,    // only CD 1 exists
      0x00,
      0x01,                  // always CD 1
      0x01,                  // always Track 1
  };
  queueFrame(frame);
}

void queueCurrentStatus() {
  switch (playbackState) {
    case PlaybackState::Playing:
      // Playing + audio active. This is the important response for making the
      // radio treat the CDC analog input as an active source.
      queueStatus(0x02, 0x09);
      break;

    case PlaybackState::Paused:
      queueStatus(0x01, 0x02);
      break;

    case PlaybackState::Stopped:
    default:
      queueStatus(0x00, 0x02);
      break;
  }
}

void setEnabled(bool enable) {
  if (enable == isEnabled) {
    return;
  }

  isEnabled = enable;
  clearTxQueue();
  playbackState = PlaybackState::Stopped;


  if (isEnabled) {
    // Tell the car a CDC has appeared. The radio will normally follow with a
    // 0x01 device-status request, which is answered in handleMessage().
    queueAnnounce();
  }
}

void handleCdcRequest(uint8_t command, uint8_t argument) {
  switch (command) {
    case 0x00:  // Request status
      queueCurrentStatus();
      break;

    case 0x01:  // Stop
      playbackState = PlaybackState::Stopped;
      queueCurrentStatus();
      break;

    case 0x02:  // Pause
      playbackState = PlaybackState::Paused;
      queueCurrentStatus();
      break;

    case 0x03:  // Play
      playbackState = PlaybackState::Playing;
      queueCurrentStatus();
      break;

    case 0x04:  // Seek backward/forward
      // The CM5 owns media playback, so acknowledge the command while keeping
      // the CDC logically playing. argument 0 = back, 1 = forward.
      if (playbackState == PlaybackState::Playing) {
        queueStatus(argument == 0x00 ? 0x04 : 0x03, 0x09);
      } else {
        queueCurrentStatus();
      }
      break;

    case 0x05:  // Alternate track change
        queueCurrentStatus();
        break;

    case 0x06:  // Select disc
        // Only CD 1 exists. Ignore selection changes.
        playbackState = PlaybackState::Playing;
        queueCurrentStatus();
        break;

    case 0x0A:  // Next / previous track
        // Only Track 1 exists.
        playbackState = PlaybackState::Playing;
        queueCurrentStatus();
        break;

        case 0x0C:  // ID3 on/off
          // This emulator intentionally behaves as a classic non-MP3 changer.
          queueCurrentStatus();
          break;

        default:
          // Unknown CDC command: return a valid status rather than going silent.
          queueCurrentStatus();
          break;
      }
    }

void serviceTxQueue() {
  if (!isEnabled || bus == nullptr) {
    return;
  }

  const bool txWaiting = bus->transmitWaiting();

  // Detect the moment IbusTrx has finished sending a frame we queued. Wait a
  // little before calling write() again so its own UART loopback is discarded.
  if (ownTxQueued && !txWaiting) {
    ownTxQueued = false;
    nextTxQueueMs = millis() + TX_LOOPBACK_DRAIN_MS;
  }

  if (txCount == 0 || txWaiting || ownTxQueued) {
    return;
  }

  if (static_cast<long>(millis() - nextTxQueueMs) < 0) {
    return;
  }

  TxFrame& frame = txQueue[txHead];
  bus->write(frame.bytes);
  ownTxQueued = true;

  txHead = static_cast<uint8_t>((txHead + 1) % TX_QUEUE_DEPTH);
  --txCount;
}

}  // namespace

void begin(IbusTrx& ibusTrx) {
  bus = &ibusTrx;
  isEnabled = false;
  playbackState = PlaybackState::Stopped;

  clearTxQueue();

  setEnabled(Hardware::cdcEmulationRequested());
}

void handleMessage(IbusMessage& msg) {
  if (!isEnabled || msg.destination() != CDC_ADDR) {
    return;
  }

  // 68 03 18 01 <checksum> : radio asks whether CDC exists.
  if (msg.length() >= 3 && msg.b(0) == MSG_DEVICE_STATUS_REQUEST) {
    queueReady();
    queueCurrentStatus();
    return;
  }

  // 68 05 18 38 cc aa <checksum> : CDC control request.
  if (msg.length() >= 5 && msg.b(0) == MSG_CDC_REQUEST) {
    handleCdcRequest(msg.b(1), msg.b(2));
  }
}

void update() {
  // The enable strap is deliberately sampled continuously. With the internal
  // pull-up, an open pin disables the emulator and grounding A2/PF5 enables it.
  setEnabled(Hardware::cdcEmulationRequested());
  serviceTxQueue();
}

bool enabled() {
  return isEnabled;
}

}  // namespace CdcEmulator
