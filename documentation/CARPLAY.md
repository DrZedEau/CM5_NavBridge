# CARPLAY WITH A CARLINKIT DONGLE

An iPhone only starts CarPlay with a head unit that holds an Apple MFi authentication chip. The CM5 NavBridge has none, but a Carlinkit dongle does. This guide turns such a dongle into an authentication accessory for the NavBridge app:

1. **LIVI Link**, the dongle firmware from the [LIVI project](https://github.com/f-io/LIVI/blob/main/LIVI-LINK.md), makes the chip available over the dongle's USB network.
2. **install-virtual-i2c.sh** creates a virtual I2C bus on the Raspberry Pi. The chip answers there as if it were on the board, so the app needs no change.

```text
Apple chip --I2C--> dongle with LIVI Link --USB network--> /dev/i2c-90 --> NavBridge app
```

The dongle signs every authentication itself. It has to stay plugged in, and CarPlay cannot connect without it.

Tested with a Carlinkit CPC200-CCPA (model A15W, IW416 Wi-Fi), LIVI Link 11.1.0, the NavBridge app v0.5.0-beta and an iPhone over wireless CarPlay. LIVI Link supports other dongles, see [its list](https://github.com/f-io/LIVI/blob/main/LIVI-LINK.md#firmware).

## Before you start

- The NavBridge app is installed: see [Install the NavBridge app](FLASH.md#install-the-navbridge-app).
- The Raspberry Pi has internet access and you are connected over SSH. Leave wireless mode off in NavBridge until step 4: it uses the Wi-Fi for its hotspot, which ends an SSH connection over Wi-Fi.
- **The board is powered through its car connector, with the ignition on.** The USB-A port only carries data while the board runs on 12 V. Powered by USB-C alone, the Raspberry Pi does not see the dongle.

> **Flashing replaces the dongle's original firmware, at your own risk.** Do not switch off the ignition or unplug anything while the dongle is being written, except when the tool asks for it. The tool saves a backup first. Keep it, and do not publish it: it can contain your dongle's serial number.

## 1. Flash the dongle with LIVI Link

Plug the dongle into the USB-A port and run these commands on the Raspberry Pi. You can also flash the dongle on a Linux PC, or on a Mac with the matching tool from the [LIVI firmware page](https://livi.f-io.dev/firmware/).

Allow your user to open the dongle, until the next restart:

```bash
sudo mkdir -p /run/udev/rules.d
echo 'SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="1314", ATTR{idProduct}=="152[01]", MODE="0660", GROUP="plugdev"' | sudo tee /run/udev/rules.d/70-carlinkit-temporary.rules
sudo udevadm control --reload
```

Download the tool and check it. The last command must print `OK`:

```bash
mkdir -p ~/livi-link && cd ~/livi-link
curl -fLO https://livi.f-io.dev/firmware/v11.1.0/provision/livi-link-provision-linux-arm64
echo "849fefa6841d15eb1a5ac8d9dc974a07d642027410b81f91f2b9e918c63700bc  livi-link-provision-linux-arm64" | sha256sum -c
```

Unplug the dongle and plug it back in, then start the tool:

```bash
chmod +x livi-link-provision-linux-arm64
./livi-link-provision-linux-arm64
```

1. It shows `Detected: i.MX6UL dongle in stock firmware, on USB`. Type `1` for `bootstrap + install LIVI Link (over USB)`.
2. When it asks for it, unplug the dongle, plug it back in and press Enter.
3. **From here on, do not touch anything.** The tool saves the original firmware, writes LIVI Link and checks every write. The dongle restarts by itself in between.
4. Wait for `done, the dongle runs LIVI Link 11.1.0 and is safe to unplug`. It takes a few minutes.

The backup is in `~/.local/share/LIVI/dongle-backup/`. Copy that folder to your PC.

## 2. Check the dongle

```bash
curl http://10.10.10.1/api/status
```

An answer means that the dongle runs LIVI Link and that the Raspberry Pi reaches it.

LIVI Link has a Wi-Fi access point of its own, which NavBridge does not use. Its default password, `livilink`, is public. Check on the dongle's page, `http://10.10.10.1`, that the access point is off.

## 3. Install the virtual I2C bus

```bash
cd ~
curl -fLO https://raw.githubusercontent.com/DrZedEau/CM5_NavBridge/dev/software/scripts/install-virtual-i2c.sh
sudo bash install-virtual-i2c.sh
```

The script:
- installs a service that creates `/dev/i2c-90`, now and at every boot
- sets `mfi_bus = "/dev/i2c-90"` in `/opt/navbridge/config/core.toml` and restarts NavBridge
- reads the certificate and checks 5 signatures

It ends with `WORKING` and `done`. You can run it again at any time.

| Command | Purpose |
|---|---|
| `sudo bash install-virtual-i2c.sh` | Install or update, then test |
| `sudo bash install-virtual-i2c.sh check` | Test only |
| `sudo bash install-virtual-i2c.sh uninstall` | Remove it and restore NavBridge's previous setting |

## 4. Connect the iPhone

Turn on wireless mode in NavBridge's settings, then pair the iPhone with NavBridge over Bluetooth. CarPlay starts by itself.

## If it does not work

| What you see | What to do |
|---|---|
| The tool does not find the dongle | Check that the board runs on 12 V with the ignition on, then replug the dongle. |
| `check` prints `NOT WORKING` | Replug the dongle, wait 10 seconds and test again. |
| `check` prints `WORKING`, but CarPlay does not start | The chip is fine. Look at the app's log: `journalctl -u navbridge-core -b \| grep CarPlay` |
| CarPlay stopped working after `reset_config.sh` | Run `sudo bash install-virtual-i2c.sh` again: the reset put the old bus back. |

## Back to the original firmware

On the computer that flashed the dongle, start `livi-link-provision-linux-arm64` again and choose `back to the vendor firmware (from backup)`. It needs the backup from step 1.
