# Fresh install

This procedure installs MainsailOS on a new microSD card for the printer host `pi-3d`. Then it applies the host settings and the printer configuration from this repository.

The printer host is on a different Wi-Fi network from the workstation, and the workstation cannot connect to the printer host directly. Thus the printer host joins Tailscale on the first boot, and all the steps after the first boot use Tailscale.

## What you need

- A microSD card of 16 GB or more. The procedure erases the card.
- A card reader on the workstation.
- These files in `local/`. The `local/` folder is not in Git, because the files contain secrets. If they are not on this computer, restore them from your secret store with `scripts/local-files.sh restore`. See [Back up and restore the local files](../README.md#back-up-and-restore-the-local-files).

  | File | Contents |
  | --- | --- |
  | `local/network-config` | The cloud-init network configuration with the Wi-Fi network name and password |
  | `local/pi-password-hash` | The password hash for user `pi` (output of `mkpasswd`) |
  | `local/config.env` | The private values for the placeholders in `config/`. See [Private values](../README.md#private-values). |

- Access to the Tailscale admin console.
- For the firmware step: the microSD card that came with the printer (8 GB, FAT32). The board did not read a 64 GB card with a Raspberry Pi partition layout.

## 1. Download the image

1. Find the current MainsailOS release on the [MainsailOS releases page](https://github.com/mainsail-crew/MainsailOS/releases). Use the `raspberry_pi-arm64` image.
2. Download the image and its checksum file:

   ```sh
   mkdir -p backups/images
   gh release download 3.0.2 -R mainsail-crew/MainsailOS \
     -p '*-MainsailOS-raspberry_pi-arm64-trixie-3.0.2.img.xz*' -D backups/images
   ```

3. Make sure that the checksum is correct:

   ```sh
   cd backups/images && sha256sum -c *.img.xz.sha256
   ```

## 2. Write the image to the card

1. Put the card in the card reader.
2. Find the device name of the card:

   ```sh
   lsblk -o NAME,SIZE,MODEL,TRAN,PTUUID,LABEL
   ```

   WARNING: Make sure that you have the correct device. The next step erases all data on it. Do not use the device of the old card that you keep as a fallback.

3. Write the image. Replace `/dev/sdX` with the device name of the card:

   ```sh
   sudo rpi-imager --cli backups/images/<image>.img.xz /dev/sdX
   ```

   The command writes the image, reads it again to verify it, and then ejects the card.

4. Remove the card from the card reader and put it in again.

## 3. Write the first-boot settings

1. In the Tailscale admin console, go to **Settings > Keys** and select **Generate auth key**. Use these settings:
   - Reusable: off
   - Expiration: 1 day
   - Ephemeral: off
   - Pre-approved: on (if the option is shown)
2. Save the key in `local/tailscale-authkey`. Run this command, paste the key, push Enter, then push Ctrl-D:

   ```sh
   (umask 077; cat > local/tailscale-authkey)
   ```

3. If the Tailscale admin console shows an old `pi-3d` machine, delete it. If you do not delete it, the new printer host gets the name `pi-3d-1`.
4. Mount the boot partition of the card and write the settings:

   ```sh
   udisksctl mount -b /dev/sdX1
   scripts/prepare-card.sh /run/media/$USER/bootfs
   udisksctl unmount -b /dev/sdX1
   udisksctl power-off -b /dev/sdX
   ```

`scripts/prepare-card.sh` writes these settings:

- Host name `pi-3d` and the time zone.
- User `pi` with the password hash, your SSH key (`~/.ssh/id_ed25519.pub`) and sudo without a password.
- SSH login with a password stays available, as a recovery option.
- The Wi-Fi settings from `local/network-config`.
- `usbcore.autosuspend=-1` in `cmdline.txt`.
- If `local/tailscale-authkey` exists: a first-boot command that installs Tailscale, signs in with the key and then deletes the key from the card.

## 4. Do the first boot

1. Put the card in the Pi and turn on the power.
2. Wait 5 to 10 minutes. The first boot extends the root partition, applies the settings, installs Tailscale and signs in.
3. Make sure that the printer host is on Tailscale:

   ```sh
   tailscale status | grep pi-3d
   ssh pi@pi-3d hostname
   ```

4. In the Tailscale admin console, open the `pi-3d` machine menu and select **Disable key expiry**.
5. Delete the used auth key:

   ```sh
   rm local/tailscale-authkey
   ```

If the printer host does not come on Tailscale after 15 minutes, see [If the first boot fails](#if-the-first-boot-fails).

## 5. Apply the host settings and the configuration

1. Apply the host settings:

   ```sh
   scripts/bootstrap.sh pi-3d
   ```

   If the script tells you to reboot, run `ssh pi@pi-3d sudo reboot`.

2. Compare the configuration on the printer host with `config/`. This step changes nothing:

   ```sh
   scripts/deploy-config.sh pi-3d
   ```

3. Examine the differences. Then copy `config/` to the printer host:

   ```sh
   scripts/deploy-config.sh --apply pi-3d
   ```

## 6. Upgrade the software

1. Open Mainsail at `http://pi-3d`.
2. Go to **Machine > Update Manager** and select **Refresh**.
3. Upgrade Moonraker, then the system packages, then all other components.
4. If the system upgrade includes a new kernel, reboot the printer host.

## 7. Flash the control board firmware

1. Build the firmware on the printer host:

   ```sh
   scripts/build-firmware.sh pi-3d
   ```

   The script copies the firmware to `backups/firmware/klipper-<version>.bin`. If the script changes `firmware/ender3-s1-pro-stm32f401.config`, commit the change.

2. Copy the firmware file to the microSD card that came with the printer, as `STM32F4_UPDATE/firmware.bin`. Move all other `.bin` files out of `STM32F4_UPDATE`.
3. Turn off the printer. Put the card in the printer: it goes in easily and clicks. If it stops before it clicks, turn it over.
4. Turn on the printer. Wait two minutes. Then select **FIRMWARE RESTART** in Mainsail.
5. Make sure that the firmware version and the Klipper version are the same:

   ```sh
   curl -s 'http://pi-3d:7125/printer/objects/query?mcu' | jq -r .result.status.mcu.mcu_version
   curl -s http://pi-3d:7125/printer/info | jq -r .result.software_version
   ```

6. Remove the card from the printer. The board does not change the file name after the flash.

If the version does not change, the board did not read the file. Make sure that the card is fully in, that you use the card that came with the printer, and that the path is `STM32F4_UPDATE/firmware.bin`.

## 8. Do a check of the printer

1. Run the health check:

   ```sh
   scripts/health-check.sh --ssh pi-3d
   ```

2. Make sure that the health check shows no FAIL items.
3. In Mainsail, home all axes.
4. Heat the nozzle and the bed. Make sure that the temperatures become stable.

## If the first boot fails

1. Turn off the Pi and put the card in the card reader.
2. Mount the root partition as read-only and read the cloud-init log:

   ```sh
   udisksctl mount -b /dev/sdX2 -o ro
   less /run/media/$USER/rootfs/var/log/cloud-init-output.log
   ```

3. Repair the cause. For example, correct `local/network-config`, or make a new Tailscale auth key.
4. Run `scripts/prepare-card.sh` on the boot partition again. The script writes a new cloud-init instance ID, so cloud-init applies the settings again on the next boot.

NOTE: The Pi has no real-time clock. On the first boot, apt can show "Not live until" signature errors until the time is synchronized. The first-boot Tailscale command waits for the time synchronization.
