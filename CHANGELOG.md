# Changelog

Copied by the build from the <CHANGES> block of plugin/nut-dw.plg; edit the .plg, not this file.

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
