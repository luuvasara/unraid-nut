# Network UPS Tools (NUT) for Unraid

Monitors your UPS with [Network UPS Tools](https://github.com/networkupstools/nut) and shuts the server down cleanly on
a power failure. It can also share the UPS with other machines on the network.

This is a fork. It continues [Network UPS Tools (NUT) for UNRAID by desertwitch](https://github.com/desertwitch/NUT-unRAID),
which is no longer maintained and built on the work of Derek Macias, macester, gfjardim and SimonF, and the fork by
[davidcoulson](https://github.com/davidcoulson/NUT-unRAID). The default NUT backend on Unraid 7.3.4 and newer is the
build of the [NUT v3 plugin by andrebrait](https://github.com/andrebrait/NUT-unRAID). The plugin name (`nut-dw`) and
settings folder (`/boot/config/plugins/nut-dw`) are the same as the original's, so an installed copy updates in place
and keeps its settings.

## What this fork changes

- **USB reconnect fix.** On Unraid 7.3.4 and newer the default backend is NUT built from upstream master commit
  `1c4ab78c6` (after 2.8.5). It contains the fix for USB drivers such as `usbhid-ups` that hang instead of reconnecting
  after a short USB dropout ([networkupstools/nut#3448](https://github.com/networkupstools/nut/pull/3448)), and the
  fixes for CVE-2026-54161 and CVE-2026-85068. The 2.8.5 release stays available as "former default".
- **No published passwords on the network.** The plugin used to ship fixed passwords (`adminpass`, `monpass`,
  `slavepass`) with upsd listening on all addresses. While any NUT account still uses one of them, upsd listens on the
  server only: the server keeps monitoring its UPS, and nobody on the network can log in with a published password and
  shut it down. A notification and a notice on NUT Settings name the accounts. Setting new passwords lifts it.
- **Random passwords** for the monitor and slave accounts on a fresh install and on Reset Config.
- **Docker containers can read the UPS** (opt-in, "Allow Docker Containers to Read the UPS"): upsd also listens on the
  Docker bridge address, kept off the LAN by a firewall rule, with a read-only account. A statistics app such as Nutify
  then runs as a NUT network client, without USB access or a privileged container, while this server's NUT keeps the
  UPS and the shutdown.
- The settings page no longer downloads a message from the original repository.
- An About tab with the version and the latest changes; an install or update shows what changed.

davidcoulson's fork added, among others: safer shutdown with several UPSes, alerts on by default for low battery and
lost communication, scheduled battery self-tests, editable UPS settings and a random admin password on new installs.
This fork's changes are in [CHANGELOG.md](CHANGELOG.md); earlier ones in the `<CHANGES>` block of
[plugin/nut-dw.plg](plugin/nut-dw.plg).

## Install

Plugins, Install Plugin, and paste:

```
https://raw.githubusercontent.com/luuvasara/unraid-nut/main/plugin/nut-dw.plg
```

Then Settings, NUT Settings: choose your UPS driver, set Start Network UPS Tools Service to Yes and press Apply.

![NUT settings](docs/screenshots/settings.png)

## Updating from desertwitch's or davidcoulson's plugin

Install the plugin URL above over the old one. The settings and the backend choice are kept.
If the notice about published passwords appears, open Settings, NUT Settings, set new NUT Monitor and NUT Slave
passwords and press Apply. Other machines that use this server as their NUT server then need the new slave password.
The `admin` account (used for NUT commands) is changed in `upsd.users` in the NUT Configuration Editor.

Example: after the update, a server in netserver mode with the published passwords keeps monitoring its own UPS, but
another server that follows it over the network cannot connect until the passwords are changed and that server uses
the new slave password.

## Backends

Settings, NUT Settings, Network UPS Tools Backend Switch; a change applies after a reinstall or reboot.

| Choice | Unraid 7.3.4 and newer | Unraid before 7.3.4 |
| --- | --- | --- |
| default | NUT master 1c4ab78c6 (USB reconnect fix) | 2.8.5 |
| former default | 2.8.5 | - |
| previous, release, legacy | 2.8.4, 2.8.3, 2.7.4 | 2.8.4, 2.8.3, 2.7.4 |

With the new backend, `NOTIFYCMD` and `CMDSCRIPT` run directly, not through a shell. The plugin's own settings already
fit; a manual configuration must use a single program path there.

## Support

Questions, bugs and ideas: [GitHub issues](https://github.com/luuvasara/unraid-nut/issues).

## Licence

GPL-2.0 and/or GPL-3.0, see [LICENSE-GPL2](LICENSE-GPL2) and [LICENSE-GPL3](LICENSE-GPL3), as the original. The NUT
backend is built from https://github.com/networkupstools/nut; the build recipe is in
[build/nut-backend](build/nut-backend).
