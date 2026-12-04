# Upgrade procedure

This procedure upgrades the software on the printer host `pi-3d`. Do the steps in this sequence.

WARNING: Do not upgrade the software during a print. An upgrade restarts Klipper, and Klipper then stops the print.

## 1. Get access to the Pi

1. Make sure that the Pi has power.
2. Run the health check:

   ```sh
   scripts/health-check.sh
   ```

3. If the health check shows that the Tailscale node key expired:
   1. In the Tailscale admin console, open the `pi-3d` machine menu and select **Temporarily extend key**. This gives 30 minutes of access.
   2. Make a one-time auth key and save it in `local/tailscale-authkey`, as in step 3 of the [fresh install procedure](fresh-install.md#3-write-the-first-boot-settings).
   3. Copy the key to the Pi and sign in again with it:

      ```sh
      ssh pi@pi-3d 'umask 077; cat > /tmp/tailscale-authkey' < local/tailscale-authkey
      ssh pi@pi-3d 'sudo systemd-run --unit=tailscale-reauth sh -c "tailscale up --force-reauth --auth-key=file:/tmp/tailscale-authkey; rm -f /tmp/tailscale-authkey"'
      rm local/tailscale-authkey
      ```

      The Tailscale connection stops for some seconds while the Pi signs in again. `systemd-run` lets the command continue when the SSH connection stops. Do not use `tailscale up --force-reauth` without an auth key over Tailscale: the connection stops before you can open the sign-in URL.

   4. In the Tailscale admin console, open the `pi-3d` machine menu and select **Disable key expiry**.

If you cannot connect over Tailscale, see [Recovery](../README.md#recovery). The workstation cannot connect to the printer host on the local network.

## 2. Make a backup of the configuration

1. Copy the configuration from the printer host and compare it with `config/`:

   ```sh
   scripts/deploy-config.sh
   ```

   The script copies the configuration to `backups/config-pi-3d-<time>/`.

2. If the script shows that the `SAVE_CONFIG` block is different, copy the block from the backup to `config/printer.cfg` and commit the change.

## 3. Upgrade the printer software and the OS packages

1. Open Mainsail at `http://pi-3d`.
2. Go to **Machine > Update Manager**.
3. Select **Refresh** to get the current list of updates.
4. Upgrade the components in this sequence:
   1. Moonraker
   2. System (the OS packages)
   3. Klipper
   4. Mainsail
   5. All other components, for example Crowsnest or Sonar.
5. After each upgrade, wait until Mainsail connects to Moonraker again.
6. If the system upgrade includes a new kernel or firmware, reboot the Pi.

Tailscale gets its upgrades with the system packages, from the Tailscale apt repository.

This procedure does not upgrade the OS to a new major version. For a new major version, do the [fresh install procedure](fresh-install.md).

## 4. Apply the host settings again

Run the bootstrap script. It changes only the settings that are not correct:

```sh
scripts/bootstrap.sh
```

## 5. Flash new control board firmware

If the Klipper version changed, flash new firmware to the control board. See [Control board firmware](../README.md#control-board-firmware).

## 6. Do a check of the printer

1. Run the health check again:

   ```sh
   scripts/health-check.sh --ssh
   ```

2. Make sure that the health check shows no FAIL items.
3. In Mainsail, home all axes.
4. Heat the nozzle and the bed to the print temperatures. Make sure that the temperatures become stable.
