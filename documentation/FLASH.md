# Flash the RPI CM5

Locate the nRPIBOOT switch and press it down while connecting the USB-C cable to a PC:

<p align="center">
  <img src="../images/rpi_flash/PXL_20260627_122023374.jpg" width="800">
</p>

<p align="center">
  <img src="../images/rpi_flash/PXL_20260627_121246598.jpg" width="800">
</p>

Once the CM5 has booted you can run the rpiboot tool on your PC so you can flash the CM5 with the Raspberry Pi imager tool.
Raspberry documentation on how to flash the Compute Module: https://www.raspberrypi.com/documentation/computers/compute-module.html#flash-compute-module-emmc

On the Raspberry Pi imager tool, select the CM5 board and your OS to install:

<p align="center">
  <img src="../images/rpi_flash/rpi_image_os.png" width="600">
</p>

<p align="center">
  <img src="../images/rpi_flash/rpi_image_os_lite.png" width="600">
</p>

Select your storage:

<p align="center">
  <img src="../images/rpi_flash/rpi_image_sto.png" width="600">
</p>

Ensure SSH is enabled for post flash configuration:

<p align="center">
  <img src="../images/rpi_flash/rpi_image_ssh.png" width="600">
</p>

Once the flash has completed, unplug the board and connect it to a USB-C charger that can deliver at least 5V/3A.

<p align="center">
  <img src="../images/rpi_flash/rpi_image_os.png" width="600">
</p>

## Install the NavBridge app

The [NavBridge CM5 archive](../software/release/NavBridge-CM5-Trixie-dd99023370-v0.5.0-beta-r3.tar.gz) prepares the OS, installs the requirements, flashes the MCU and installs the [NavBridge app](https://github.com/DrZedEau/NavBridge_App). It is for the rev 0.3 board with a fresh Raspberry Pi OS Lite Trixie, 64-bit.

Keep the board on USB-C power. Connect over SSH with your normal user, not root, and run:

```bash
cd ~
curl -fLO https://raw.githubusercontent.com/DrZedEau/CM5_NavBridge/dev/software/release/NavBridge-CM5-Trixie-dd99023370-v0.5.0-beta-r3.tar.gz
echo "313b059c7cd649f2fe9556eebbc20f8434c9ea51b56c0f69210e252c09eba7bd  NavBridge-CM5-Trixie-dd99023370-v0.5.0-beta-r3.tar.gz" | sha256sum -c
tar -xzf NavBridge-CM5-Trixie-dd99023370-v0.5.0-beta-r3.tar.gz
cd NavBridge-CM5
./setup.sh
```

When the installer asks for it, press and release the MCU RESET switch (SW4) and type `FLASH`. Do not disconnect the power meanwhile. Once it has finished, restart and check the installation:

```bash
sudo reboot
```

```bash
cd ~/NavBridge-CM5 && python3 install.py --verify
```

The other options are in the `README.md` inside the archive.

**For CarPlay, continue with [CarPlay with a Carlinkit dongle](CARPLAY.md).**

## Alternative: LIVI instead of the NavBridge app

The two sections below set up the board by hand and install LIVI. Skip them if you installed the NavBridge app.

## Configure OS and install requirements

The RPI CM5 should boot (first boot takes some time) and be accessible via SSH. Once connected, run the following command to configure the OS:

```bash
curl -fsSL https://raw.githubusercontent.com/DrZedEau/CM5_NavBridge/dev/software/scripts/setup.sh | sudo bash
```

This script:
- removes packages and unused services to improve the boot time
- update OS and install required packages
- setup the csync script with the integrated RP1 chip
- setup the video output for the ADV7125 DAC chip with the 400*240p resolution (matched with OEM display)
- ensure volume is set to 100% on boot (below is to low for the car)
- installs a splash screen
- flashes the MCU when in bootloader mode (RESET switch on the board sets the MCU into bootloader mode and can be flashed from the OS)

Reboot the RPI with the following command:

```bash
sudo reboot
```


## Install LIVI 

To get Android Auto and Carplay on the RPI, I'm using this project https://github.com/f-io/LIVI <br>

Install the RPI-Lite OS version:

```bash
curl -fL -o install.sh https://raw.githubusercontent.com/f-io/LIVI/main/scripts/install/headless/install.sh
chmod +x install.sh
./install.sh
```

Then reboot 

```bash
sudo reboot
```

And reconnect to change the resolution for AA and Carplay (This resolution is twice what the OEM display is capable of but renders fine)

```bash
sed -i -E 's/"projectionWidth": *[0-9]+/"projectionWidth": 800/; s/"projectionHeight": *[0-9]+/"projectionHeight": 480/' ~/.config/LIVI/config.json
```

Finally you can shutdown the RPI:

```bash
sudo shutdown -h now
```

The board is now ready and can be installed inside the car
