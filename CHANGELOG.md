# Changelog

Copied by the build from the <CHANGES> block of plugin/nut-dw.plg; edit the .plg, not this file.

## 2026.12.23b
- Stopping, restarting, updating or removing NUT ends only this server's own NUT processes. Before, it also ended upsmon and upsd inside Docker containers (ex. Nutify's own monitor), because the server sees container processes under the same names; such an app then missed UPS events until it was restarted.
- Starting NUT no longer takes an upsmon or upsd in a container for this server's own. Before, NUT could report "upsmon is running" and leave this server without its monitor, so it would not shut down on low battery. The NUT Commands page, the statistics and the debug package check the same way.
- An outdated pid file (left after a crash) is removed at start and stop. Before, with the NUT 2.7.4 backend an unrelated process that had been given the same number was ended, and with the current one a stop reported that NUT was still running.

## 2026.12.23a
- The Plugins page shows the same picture as Community Applications. It showed the plain acorn of the original plugin, so the fork could not be told apart from it.
- About tab: https addresses in the change list are links; before, they had to be copied by hand.

## 2026.12.13b
- New setting "Allow Docker Containers to Read the UPS" (Settings, NUT Settings, default No). With Yes, an app in a Docker container on the Bridge network (ex. Nutify as a NUT network client) can read this UPS while this server's NUT keeps the UPS and the shutdown, so the app needs no USB access and no privileged container.
- With Yes, upsd also listens on the Docker bridge address (docker0, ex. 172.17.0.1), and the setting adds no LAN address: a firewall rule drops port 3493 on the bridge address for anything that does not come from the Docker bridge. Docker starts after NUT, so upsd starts listening there when Docker has started with the array (upsd restarts once); after starting Docker by hand, press "Restart Nut". If the bridge address is gone when upsd starts, upsd starts without it, so this server stays protected.
- With Yes, a read-only account "container" is added to upsd.users (no commands, no settings, no shutdown) with a password made on the server; the settings page shows the server address, port, UPS name, user and password to enter in the app. No removes the account, the address and the firewall rule.

## 2026.12.12a
- NUT Mode "Standalone" now keeps NUT on this server only: upsd listens on 127.0.0.1 (and ::1 where the server has IPv6), so other machines on the network can no longer read the UPS status. Before, the shipped upsd.conf had LISTEN 0.0.0.0 and upsd answered status reads from the whole network in Standalone mode too. This also applies to existing installations: on this update, on every start and when the settings are applied. Your own LISTEN lines stay in upsd.conf as comments marked #NUT-DW-STANDALONE# and apply again in "Netserver" mode. An upsd that is still listening on the network from an earlier configuration is restarted when NUT starts or reloads, which this update does (NUT reads LISTEN lines only when upsd starts). One exception keeps the network lines: an upsmon.conf of this server that monitors its own UPS through a network address (the SYSLOG says so; use 127.0.0.1 there).
- If another machine reads this server's UPS (ex. Home Assistant, a second server in "Slave" mode), set NUT Mode to "Netserver" in Settings, NUT Settings. "Netserver" and "Slave" work as before.

## 2026.12.11b
- Shutdown on battery: with the plugin's network guard active and a LAN address in "IP address of the NUT master", the shutdown criteria from the settings (timer, battery level, runtime) were not applied, because the UPS was taken for a different one. They apply again. A timer written with a leading zero (ex. 08) no longer stops the countdown with an error.
- Debug package: user names and passwords are now removed whatever characters they contain (a password with / . * or [ could stay in the package). Passwords in a hand-written upsmon.conf, SNMPv3 and login settings in ups.conf, the certificate password and the UPS serial number in the settings copy are removed too. A file that cannot be anonymized is left out and named in redaction-failed.txt.
- Reset Config: the default configuration is now prepared and checked first. If the flash drive is full or read-only, the reset stops with an error and the current configuration stays (before, it could be deleted and the reset still reported success).
- NUT Scanner: when the SNMP scan is not available, the scanner's help text was written to ups.conf as if it were a UPS. Only a found device is written now, and the USB scan still runs.
- UPS Commands: after switching between UPS devices, the outlet buttons and "Set" act on the UPS whose rows are shown; an answer that arrives late for another UPS is ignored.
- UPS Commands: range variables show their current value (before: the allowed range). A command or a new value that the UPS does not answer ends after 30 seconds with a message that the UPS may or may not have acted, instead of leaving the page waiting.
- UPS Commands: when the request for a command fails, the page says so and the buttons no longer stay on "Please wait...".
- Configuration Editor: Save is available only once a file has loaded, and saves that file. A file that failed to load, or is still loading, can no longer be overwritten with the text of the previous one. Two saves of one file at the same time can no longer leave the flash drive and /etc/nut with different contents.
- NUT Statistics: chart titles with an apostrophe, a backslash or an ampersand are shown as typed (a backslash stopped all charts). Two collection runs at the same time no longer lose a chart's data.
- Connection Test: an IPv6 address without square brackets is answered with how to write it (ex. [2001:db8::5]); the help of the address field says so too.
- Dashboard and footer: returning to a browser tab that was hidden starts one status request, not two.
- NUT Settings: the page no longer changes the numbering of the tabs after it (the tab panels of NUT Details, the editor and the others had ids that matched no tab, which screen readers rely on).

## 2026.12.11a
- Power draw that the UPS does not measure is marked as an estimate. Many UPS models report only the load in % and a nominal rating, not ups.realpower; the plugin then calculates load x nominal power. The status table, the dashboard and the footer now show it as "~232 W (est.)" (in the page: an "almost equal" sign), with the reason in the tooltip, instead of presenting it as "Real Power". A UPS that reports its power still shows the measured value.
- The status table's two "UPS Load" columns are now "Power Draw" (W/VA) and "UPS Load" (%).
- NUT Statistics: a chart of a value this UPS never reports (ex. output.voltage on many line-interactive models) says "This UPS does not report output.voltage" instead of "Waiting for Data..." for ever. A value the UPS reports, and every chart while the UPS cannot be reached, still waits for data.

## 2026.12.07a
- This version continues Network UPS Tools (NUT) for UNRAID by desertwitch and its fork by davidcoulson. The plugin name and settings folder (/boot/config/plugins/nut-dw) stay the same, so an installed copy updates in place and keeps its settings.
- On Unraid 7.3.4 and newer the default NUT backend is now the build of the NUT v3 plugin by andrebrait: upstream master commit 1c4ab78c6 (after 2.8.5), with OpenSSL. It contains the fix for USB drivers such as usbhid-ups that hang instead of reconnecting after a short USB dropout (networkupstools/nut#3448), and the fixes for CVE-2026-54161 (upsmon NOTIFYCMD) and CVE-2026-85068 (blazer_usb).
- With that backend, NOTIFYCMD and CMDSCRIPT run directly, not through a shell: in a manual configuration they must be a single program path. The plugin's own settings already are.
- The 2.8.5 release used before stays available as "former default" in the backend switch. Unraid before 7.3.4 keeps 2.8.5 as default.
- Security: while any NUT account still has a password published with this plugin (adminpass, monpass, slavepass), upsd listens on this server only, so nobody on the network can log in with it and shut the server down. This server keeps monitoring its UPS. A notification and a notice on NUT Settings say which accounts; new passwords there (and for admin in upsd.users) lift it.
- Security: fresh installs and Reset Config get random monitor and slave passwords instead of the published ones.
- The settings page no longer downloads a message from the original repository.
- The plugin package is built with directories of mode 755. The 2026.10.27 package of the davidcoulson fork listed etc/ and usr/ as group-writable, which a Slackware package applies to the system folders.
- New About tab with the version and the latest changes. An install or update shows what changed in a box.
- Updates and support now come from github.com/luuvasara/unraid-nut.
- Plugin packages of earlier versions are removed from the flash drive on install.

Earlier versions, by the original authors: the <CHANGES> block of plugin/nut-dw.plg.
