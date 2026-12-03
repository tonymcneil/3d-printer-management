# Upgrade procedure

This procedure upgrades the software on the printer host `pi-3d`. Do the steps in this sequence.

WARNING: Do not upgrade the software during a print. An upgrade restarts Klipper, and Klipper then stops the print.

## 1. Get access to the Pi

1. Make sure that the Pi has power and a network connection.
2. Run the health check:

   ```sh
   scripts/health-check.sh
   ```

3. If the health check shows that the Tailscale node key expired, connect to the Pi on the local network:

   ```sh
   ssh pi@pi-3d.local
   ```

4. On the Pi, sign in to Tailscale again:

   ```sh
   sudo tailscale up --force-reauth
   ```

5. Open the URL that the command shows, and sign in.
6. In the Tailscale admin console, open the `pi-3d` machine menu and select **Disable key expiry**.

CAUTION: Do not run `tailscale up --force-reauth` over a Tailscale SSH connection. The command stops the Tailscale connection, and you cannot complete the sign-in.

If you cannot connect on the local network, use the Tailscale admin console. Select **Temporarily extend key** for `pi-3d`. This gives the Pi 30 minutes of access. In that time, connect over Tailscale and do steps 4 to 6.

## 2. Make a backup of the configuration

1. Make a backup of the Klipper and Moonraker configuration folder:

   ```sh
   mkdir -p backups
   ssh pi@pi-3d 'tar czf - -C ~ printer_data/config' > "backups/config-$(date +%F).tar.gz"
   ```

2. Make sure that the backup file is not empty:

   ```sh
   tar tzf "backups/config-$(date +%F).tar.gz" | head
   ```

The `backups/` folder is not in Git, because the configuration can contain API keys and passwords.

## 3. Upgrade Tailscale

1. On the Pi, upgrade Tailscale:

   ```sh
   sudo tailscale update
   ```

2. If the `update` command is not available, use apt:

   ```sh
   sudo apt update && sudo apt install --only-upgrade tailscale
   ```

## 4. Upgrade the OS packages

1. In Mainsail, go to **Machine > Update Manager**.
2. Select **Refresh** to get the current list of updates.
3. Upgrade the **System** packages.
4. If the upgrade includes a new kernel or firmware, reboot the Pi.

This step does not upgrade the OS to a new major version. If the health check shows that the OS is end of life, do a fresh install of a current MainsailOS image. Then restore the configuration from the backup.

## 5. Upgrade the printer software

1. In Mainsail, go to **Machine > Update Manager**.
2. Upgrade the components in this sequence:
   1. Moonraker
   2. Klipper
   3. Mainsail
   4. All other components, for example Crowsnest, KlipperScreen or Moonraker Timelapse.
3. After each upgrade, wait until Mainsail connects to Moonraker again.

## 6. Make sure that the MCU firmware agrees with Klipper

A new Klipper version can need new firmware on the printer control board (MCU).

1. In Mainsail, look at the Klipper status after the upgrade.
2. If Klipper shows a protocol error or an MCU version mismatch, you must build and flash new firmware.
3. On the Pi, build the firmware with the settings of the control board:

   ```sh
   cd ~/klipper
   make menuconfig
   make clean && make
   ```

4. Flash the firmware with the procedure for the control board. Some boards need the firmware file on an SD card.

## 7. Do a check of the printer

1. Run the health check again:

   ```sh
   scripts/health-check.sh --ssh
   ```

2. Make sure that the health check shows no FAIL items.
3. In Mainsail, home all axes.
4. Heat the nozzle and the bed to the print temperatures. Make sure that the temperatures become stable.
