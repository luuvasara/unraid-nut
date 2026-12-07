# Changelog

Copied by the build from the <CHANGES> block of plugin/nut-dw.plg; edit the .plg, not this file.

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

## 2026.10.27 (davidcoulson fork)
- fix: in full manual configuration mode the hidden GUI shutdown criteria no longer shut the server down on battery (notifications and hooks still run; upsmon.conf decides)
- fix: the UPS name field accepts dots and underscores, and the UPS address field no longer rewrites hostnames and IPv6 addresses when the page loads
- fix: the SNMP community is quoted in ups.conf, so spaces, # and quotes in it work
- fix: statistics keep at most the last 5000 points per variable instead of growing without limit

## 2026.10.26 (davidcoulson fork)
- fix: stopping NUT only ends real nut-notify workers; it used to kill any process whose command line merely contained "/usr/sbin/nut-notify" (an ssh or bash -c that mentioned it, an editor)
- fix: on ONLINE the shutdown workers are cancelled before upssched and the notifications run (up to 15 seconds), and the worker re-checks the UPS is still off line right before setting FSD
- fix: rc.nut no longer passes its lock-bypass variable on to the daemons and hooks it starts

## 2026.10.25 (davidcoulson fork)
- fix: stop and restart now stop the drivers before the configuration is rewritten, so a changed UPS name or driver no longer leaves the old driver running
- fix: stop and restart end running nut-notify workers and upssched timers, so a stale on-battery worker cannot set FSD after the services were stopped
- fix: the "no usable battery data for 120 seconds" fallback is now measured in elapsed time (it could take about 22 minutes)
- fix: the world-writable directories shipped by the legacy 2.7.4 backend packages are made 0755 on install

## 2026.10.24 (davidcoulson fork)
- fix: NUT did not start after a reboot ("Can't open /etc/nut/ups.conf"); the 2026.10.21-2026.10.23 plugin packages listed their files as "./install/doinst.sh", so installpkg never ran doinst.sh and the configuration was not restored from the flash drive into /etc/nut
- build: plugin package is now built with makepkg (build/build-plugin.sh), which refuses a package installpkg would not run doinst.sh from

## 2026.10.23 (davidcoulson fork)
- new: scheduled UPS battery self-test (weekly or monthly, quick or deep, per UPS) with a result notification
- new: option to alert for on-battery only after N seconds, and an EARLY_STAGE hook after N seconds on battery (upssched)
- new: writable UPS variables (upsrw) on the Commands page, for any UPS
- new: "All UPS devices" overview on the details page and a per-UPS line on the dashboard tile
- new: outlet on/off/cycle (with confirmation) for UPSes that report switchable outlets
- fix: the command runner only accepts commands the UPS lists

## 2026.10.22 (davidcoulson fork)
- perf: status refreshes no longer run pgrep/find on every poll (0.64s to 0.02s per request on busy hosts); footer, tile and details page share a 3s status cache and pause while the tab is hidden
- new: default alerts for LOWBATT, FSD, COMMBAD, COMMOK, NOCOMM and SHUTDOWN; recovery events are sent as normal notifications
- new: retry UPS drivers that did not start (3 times, 10s apart)
- new: NOCOMMWARNTIME, FINALDELAY, HOSTSYNC and RBWARNTIME settings
- new: Test connection button in slave mode
- ui: settings grouped into collapsible sections, inline validation, labels for screen readers, text status labels, phone layouts, theme-aware editor

## 2026.10.21 (davidcoulson fork)
- merge upstream 2026.10.16 (hung upsd fix, end-of-support notice)
- fix: write GUI settings into NUT config files without sed (passwords with , & or newlines no longer corrupt configs or run commands)
- fix: config editor only reads/writes files inside /etc/nut, and reports flash write failures
- fix: escape UPS-reported values in the details page and footer tooltips
- fix: nut-notify only cancels shutdowns for the UPS that came back online, and only the GUI-configured UPS starts the shutdown timer
- fix: nut-notify no longer waits forever when the UPS stops reporting data while on battery (shuts down after 120s without data)
- fix: serialize rc.nut start/stop/restart/reload/write_config with a lock
- fix: raise an alert (not just a warning) when the driver for the monitored UPS did not start
- fix: restart NUT if a plugin upgrade fails after services were stopped
- fix: statistics settings copy no longer world-readable, variable names validated, first collection runs in background
- fix: new installs and config resets get a random upsd admin password instead of adminpass

## 2026.10.14 (davidcoulson fork)
- fix: start upsd/upsmon even when one UPS driver fails (only abort if no driver starts)

## 2026.10.16
- (desertwitch) Plugin Advisory: end of support on 30.11.2026; forks were welcome.

## 2026.10.15
- fix: keep a hung upsd from exhausting PHP workers (thanks Joly0)

## 2026.10.06
- announce maintenance mode (no functional changes)

## 2026.06.18
- fix: UPS not turning off in newer OS versions

## 2026.04.13
- new: preview backend updated (to nut master 0e051f9)
- new: default backend updated (nut 2.8.4 to nut 2.8.5)
- new: previous backend updated (nut 2.8.3 to nut 2.8.4)
- new: release backend updated (nut 2.8.2 to nut 2.8.3)
- default backend: "default" users wishing to stay on 2.8.4 should switch to "previous" before updating,
- default backend: for this you just set the backend setting to "previous" and then update (no reinstall/reboot).
- other backends: if you want to stay on your current version, switch to respective older backend before updating,
- other backends: only exception being the "release" branch where nut 2.8.2 is now deprecated and no longer offered.

## 2025.12.21
- fix: allow negative values for some fields in GUI

## 2025.11.10
- new: preview backend updated to nut master f8ecd52

## 2025.11.01b
- new: allow a port to be added to IP address in manual and slave modes
- new: mitigation for protocol issues with UniFi UPS devices (fallback mode)
- new: always show NUT mode and IP settings regardless of mode (for GUI configuration)
- fix: raise the timeout on debug package generation to account for longer IO-caused delays
- note: UniFi NUT may need auth disabled, IP:Port and any (random) credentials on Unraid side

## 2025.09.07
- new: preview backend updated to nut master 009fbbd
- new: libmodbus updated to release v3.1.11+rtu_usb-NUTv2.8.4

## 2025.09.06
- fix: resolved malformed runtime variables breaking dashboards in GUI

## 2025.08.27
- fix: resolved timing issue with runtime-based shutdown logic
- fix: refactored and modernized shutdown logic with additional logs
- fix: added hard timeout for sending OS notifications during power events
- fix: added fallback mechanism when encountering malformed shutdown settings
- fix: added additional variable validation for frontend settings inside GUI
- new: added IP address of UPS to OS notifications sent for power events

## 2025.08.25
- fix: suppress "service not gracefully stopped" warnings in slave mode
- fix: allow up to 3 hours for shutdown timers to account for larger batteries

## 2025.08.21a
- fix: make pages and dashboards compliant with new responsive UI

## 2025.08.12
- fix: adhere to recommended practice for beta footer placement

## 2025.08.11
- fix: footer no longer appearing in latest OS beta version
- new: preview backend updated (to nut master 541c2ec)
- new: default backend updated (nut 2.8.3 to nut 2.8.4)
- new: previous backend updated (nut 2.8.2 to nut 2.8.3)
- new: release backend updated (nut 2.8.1 to nut 2.8.2)
- default backend: "default" users wishing to stay on 2.8.3 should switch to "previous" before updating,
- default backend: for this you just set the backend setting to "previous" and then update (no reinstall/reboot).
- other backends: if you want to stay on your current version, switch to respective older backend before updating,
- other backends: only exception being the "release" branch where nut 2.8.1 is now deprecated and no longer offered.
- release note: other minor visual problems in latest OS beta are known and will eventually be improved with OS stable releases.

## 2025.05.21c
- new: the default backend was re-built from the final release version from the NUT website
- new: the preview (latest build) backend was updated to the most recent master branch as of 21.05.2025

## 2025.04.29a
- new: added more advanced control over the nominal power display overrides (see helptexts)
- new: added a setting to control if a calculated load percentage should be based on W or VA
- new: added a setting to force load percentage calculation if UPS reported value is incorrect

## 2025.04.10a
- new: preview backend updated (to nut master 3c218a3)
- new: default backend updated (nut 2.8.2 to nut 2.8.3)
- new: previous backend updated (nut 2.8.1 to nut 2.8.2)
- new: release backend updated (nut 2.8.0 to nut 2.8.1)
- default backend: "default" users wishing to stay on 2.8.2 should switch to "previous" before updating,
- default backend: for this you just set the backend setting to "previous" and then update (no reinstall/reboot).
- other backends: if you want to stay on your current version, switch to respective older backend before updating,
- other backends: only exception being the "release" branch where nut 2.8.0 is now deprecated and no longer offered.

## 2025.02.26
- fix: future-proofing changes to base plugin structure

## 2025.01.30
- new: the preview (latest build) backend was updated to the most recent master branch as of 30.01.2025

## 2025.01.22
- fix: resolved issue with transition between dashboard and settings

## 2024.12.07
- new: show description of UPS variables when hovered over inside NUT Details table
- new: introduced a setting to persist redirected NUT service logs over system reboots
- new: introduced buttons to download and delete redirected NUT service logs from GUI
- fix: refactored scripting hooks into the system shutdown routines for improved resilience

## 2024.12.02
- new: added setting to redirect all NUT service output to a separate logfile
- fix: refined logic around NUT syslog filters and rotating of produced logfiles

## 2024.10.17
- fix: address page layout breaking displaying more than 2 slaves
- fix: support for floating-point UPS variables (thanks to edusteinhorst)
- fix: added further clarifications for new "NUT Connected Clients" settings
- new: show active UPS alarms also in the dashboards and on the "NUT Settings" page

## 2024.10.15
- fix: major refactor of the frontend code and frontend-backend communication
- fix: improved the error handling when communication with backend scripts fails
- new: when in NUT netserver mode, show connected clients in GUI (settings/footer)
- new: ups.alarm variables are now colored on the NUT settings page for more visibility
- new: reworked the NUT footer to display information in a more organized and improved manner
- new: reworked severity of reported UPS statuses and dropped TRIM, BOOST, OL DISCHRG down to green
- new: introduced handling of reported UPS statuses for previously unhandled ALARM, HE and ECO statuses

## 2024.10.09
- fix: no longer scroll down automatically the "NUT Settings" page

## 2024.10.08
- new: introduced a setting to disable the "NUT Commands" module
- fix: moved "NUT Commands" and "NUT Statistics" to "Utilities" area of "Settings"

## 2024.09.16
- new: the preview (latest build) backend was updated to the most recent master branch as of 16.09.2024
- new: moved "NUT Command Center" to seperate page (shown when NUT is running) for better logical separation
- new: do not show "powertop" warning in GUI as that is included in any user-generated debug packages anyway
- fix: reworked certain bash scripts to better standards with more safety for strange configurational states

## 2024.09.13
- important fix: address possible flock condition causing installation script to stall (thanks AgentXXL)

## 2024.09.12a
- fix: made optical changes regarding wording, positioning and helptexts on the NUT Settings page
- fix: refactored some minor code parts in the backend bash scripts to better standards and less verbosity
- new: use of plugin usage metric functions to aid plugin (UPS driver) development and planning (toggleable)
- new: the preview (latest build) backend was updated to the most recent master branch as of 12.09.2024

## 2024.09.07
- new: added "NUT Command Center" in GUI to execute software-based commands on supported UPS devices
- fix: removed some legacy CSS stylesheets and re-factored minor outdated code passages to better standards

## 2024.09.06
- new: the preview (latest build) backend was updated to the most recent master branch as of 06.09.2024
- new: custom scripting to execute commands when a UPS status is encountered (see GUI configuration editor)
- fix: reduced loading time of NUT Settings page by outsourcing functions from PHP to JavaScript where possible
- fix: refactored UPS status handling routines to be more efficient and resilient when encountering null values

## 2024.08.14
- new: the preview (latest build) backend was updated to the most recent master branch as of 14.08.2024
- fix: the preview backend now includes the final fix for the APC BX series issues (merged NUT GitHub PR #2565)

## 2024.08.07
- new: the preview (latest build) backend was updated to the most recent master branch as of 07.08.2024
- fix: the preview backend additionally includes a prospective fix for the APC BX series issues (NUT GitHub PR #2565)
- release note: please report back on the Unraid forums if the preview backend resolves any APC BX series issues (or not)

## 2024.07.27
- new: added GUI settings to configure SNMP version and MIB
- new: scanning mechanisms and auto configure now also detect SNMP devices
- fix: refactored some legacy code in the backend bash scripts to better standards

## 2024.06.23
- fix: renamed generic function names to avoid declaration collisions with other plugins

## 2024.05.05
- new: the preview (latest build) backend was updated to the most recent master branch as of 05.05.2024
- new: minified the GUI dependencies to reduce the package size and also the page load times within the GUI
- fix: minor fixes across shell scripts regarding process selecting and handling of generated debug packages

## 2024.04.03
- fix: important changes to plugin removal routine to also remove any active rule-based syslog filters
- fix: made optical changes regarding wording, positioning and helptext of the rule-based syslog filters
- new: added a possibility to view the NUT spam-log from the GUI when rule-based syslog filters are active

## 2024.04.02
- new: default backend updated from previous NUT 2.8.1 stable release to new NUT 2.8.2 stable release
- new: added a new "previous" backend for users wishing to remain on the previous NUT 2.8.1 stable release
- new: added a setting to filter specific repetitive UPS connection events from the SYSLOG to reduce spamming
- fix: overhauled logging of NUT start, stop and restart for better diagnosis of occuring errors through SYSLOG
- fix: added a warning symbol for any NUT passwords using special characters as this caused issues for some users
- fix: dropped some legacy code and hardened GUI code some more against Cross-Site Scripting (XSS) vulnerabilities
- fix: streamlined configuration file layouts for better readability and following of layouts advised in NUT manuals
- fix: added txt file extension to most files in NUT debug package for better readability on the go (on mobile devices)

## 2024.03.28
- new: shortened UPS statuses removing some previous lengthy explanations for better dashboard displaying
- new: present the dynamic output power factor in the dashboards instead of the static nominal power factor
- new: when NUT debug package is requested for download by user, also include standard anonymized diagnostics
- new: in case of important messages from the plugin maintainers, such will now be displayed in the NUT settings
- fix: minor modifications to debug package now also blacking out any serial numbers in UPS configuration file

## 2024.03.26
- fix: relax strict legacy UPS name standards to also allow hyphens in the UPS name (not recommended)
- fix: cleaned up legacy code surrounding the NUT configuration editor and updated related dependencies
- fix: minor code revisions and quality of life improvements surrounding configurations and some legacy code

## 2024.03.16
- fix: safeguards against unwarranted shutdowns w/ null responses from upsc (thanks: danielb7390)

## 2024.03.10
- fix: no longer overwrite configuration files with static, non-changing information over and over
- fix: improved transparency in configuration files as to which lines are reserved and overwritten
- fix: improved safeguards against failing file operations when shifting around configuration files

## 2024.03.04
- release note: it is advised to update to this version before updating your system to UNRAID 6.13+
- new: important changes in NUT configuration layouts and backends for future UNRAID versions 6.13+
- new: add the UPS status and battery charge to non-collapsed miniature dashboard for better overview
- fix: changed to more descriptive and consistent notification messages regarding all UPS power events
- fix: changed severity level of some UPS states to be more visible in GUI, particularly a UPS on battery
- fix: major overhaul and fixes of NUT notification service for reliable power event information and logs
- fix: UPS overload now colors the actual power consumed to red color instead of the nominal power of UPS

## 2024.03.01
- fix: bugfixes across the GUI and preparations for future UNRAID versions 6.13+

## 2024.02.28
- new: implement USB diagnostics and override for USB device power management
- new: implement checks for common power management related problems in debug package

## 2024.02.27
- new: implement NUT device scanner into GUI for easier selection of UPS drivers
- new: include more information about system detected USB devices in debug package
- fix: reduce any unnecessary upsmon process forking to consume less system resources
- fix: minor cosmetic changes in GUI regarding the positioning of the NUT command buttons
- fix: detect presence of "powertop" package and warn user about related complications in GUI

## 2024.02.23
- new: detect if APCUPSD is also running alongside NUT and warn user about related complications in GUI
- new: the preview (latest build) backend was updated to the most recent master branch as of 23.02.2024
- fix: minor quality of life improvement regarding the handling of legacy code causing warning messages
- fix: minor cosmetic GUI changes related to the positioning of warning messages for the user to notice

## 2023.12.11
- fix: allow setting the UPS Name in manual configuration mode so that GUI dashboards are populated
- new: the preview (latest build) backend was updated to most recent master branch as of 11.12.2023

## 2023.11.24
- new: added a warning to the "Auto Config" tool explaining its scope and intended function
- new: added a shutdown mode "None (the UPS decides)" which waits for LB event before shutdown
- new: the preview (latest build) backend was updated to most recent master branch as of 24.11.2023

## 2023.11.08
- fix: important backend and backend switch preparations for future UNRAID versions 6.13+
- new: preview (latest build) backend updated to most recent master branch as of 08.11.2023

## 2023.11.06
- new: minor optimizations, re-factorings and overall quality of life improvements

## 2023.11.01
- new: default backend pinned to NUT 2.8.1 stable release, no more frequent backend changes from here
- new: users who want all bleeding-edge changes can select "preview (latest build)" as backend instead
- new: the previous update warning is no longer in effect for the default backend (as it is pinned now)
- new: unsuccessful start of NUT services is now shown as an error message in the GUI pointing to logs
- new: NUT environment variables are now in effect to reduce spamming of some diagnostic/debug messages

## 2023.10.28
- fix: cleaned up all code files in preparation of the NUT 2.8.1 stable backend currently in the works
- fix: reworked the GUI visibility toggles so that all mode-unrelated settings are now hidden from GUI
- fix: prevent the SNMP driver from holding up the rest of the boot process under some rare circumstances

## 2023.10.24
- new: default backend updated to master branch as of 24.10.2023 (w/bugfix: no-comm shutdown as slave)

## 2023.10.22
- new: default backend updated to master branch as of 22.10.2023 (w/bugfix for APC periodic shutdown)
- new: updated libmodbus package to support new MODBUS driver for APC devices (Serial, USB or TCP)
- new: improved NUT scanner feature to improve auto detection and configuration of UPS devices
- new: introduced a configuration mode where users can use a custom ups.conf file and GUI settings
- fix: off-loaded new NUT dashboard from unrelated GUI pages to reduce load and page loading times
- fix: no longer show the NUT runtime statistics module settings on systems without support for it

## 2023.10.19
- new: introduced GUI setting for UPS reporting minutes instead of seconds for battery runtime left
- fix: major bugfixes and re-factoring of outdated code (particularly for front-page NUT dashboards)
- fix: dashboard no longer expands randomly when collapsed, now respects user visibility settings
- fix: dashboard no longer shows on front page and takes up space when NUT itself is not running
- fix: refactored the automatic refreshing functions and clarified the scope of their settings in GUI
- fix: minor bugfixes across the NUT settings and the UPS time calculation/measurement functions

## 2023.10.12a
- new: option to raise the debug level on UPS driver and NUT monitor for diagnostic purposes
- new: option to export an extensive (anonymized) NUT debug package for diagnostic purposes
- new: added some additional USB-based UPS drivers to GUI dropdown for improved accessibility
- new: also install the libmodbus libraries on 6.10+ as they are required by some UPS drivers
- fix: minor cosmetic changes in GUI and GUI documentation texts
- fix: increase maximum allowed field length for UPS port to more reasonable value

## 2023.10.06
- new: default backend updated to most recent master branch as of 06.10.2023 (upstream bugfixes)
- new: default 6.13+ backend updated to most recent master branch as of 06.10.2023 (upstream bugfixes)

## 2023.09.26
- new: stats module: hide stats module pages when deactivated (thanks to ich777)
- new: compute UPS load from power variables when not reported by UPS (where possible)

## 2023.09.23
- new: default backend updated to most recent master branch as of 23.09.2023 (upstream bugfixes)

## 2023.09.17a/b
- fix: stats module: updated override helptext with correct way to disable an unneeded chart (disable, not disabled)
- fix: stats module: minor bugfixes for better handling of user misconfigurations

## 2023.09.17
- new: default backend updated to most recent master branch as of 17.09.2023 (upstream bugfixes)
- new: stats module: off-loaded the charts to a seperate page for performance and preventing configuration dead-lock
- new: stats module: users can now set their own variables and descriptions for charts via variable override
- new: stats module: users can now disable individual unneeded charts via variable override
- new: stats module: users can now set the polling/updating frequency (how often the charts update)
- fix: reworked all bash scripts to better standards with more safety for strange configurational states

## 2023.09.15
- new: runtime statistics module introduces fancy charts for UPS variables in GUI (on 6.12.3+)
- fix: configuration mismatch in rare cases when resetting configuration via GUI
- fix: security fixes and runtime statistic charts now respecting theme settings (thanks to Peuuuur Noel)

## 2023.09.14
- new: major refactor of GUI setting ordering, descriptions and help-texts
- new: default backend updated to most recent master branch as of 14.09.2023

## 2023.09.11
- new: allow user to choose older NUT backend in case of UPS problems (on 6.10+)

## 2023.09.10
- fix: refactored old code for PHP8 to minimize PHP warnings
- fix: minor bugfixes across the GUI/frontend

## 2023.09.07
- fix: do not approximate current VA when it is reported correctly by UPS

## 2023.09.02
- new: act on user configured notification triggers
- fix: improve logging for GUI actions

## 2023.08.29
- new: user configuration now persists between reinstalls of the plugin
- new: added a button to GUI to reset all configuration files to their defaults
- new: defined safe zones for additional settings in the configuration files
- fix: clarified reload button in GUI some more for understanding what it does
- fix: minor changes in how copy operations of configuration files are handled
- fix: run UPS inverter poweroff also as root to avoid driver permission issues
- fix: nut scanner is now no longer breaking user configuration files

## 2023.08.28
- new: refactored handling of permissions and wording of log messages
- new: refactored and decluttered installation, upgrading and removal processes
- new: improved upgrading process making sure all existing NUT services are stopped first
- new: compiled backend NUT package from current GitHub master branch (as of 26.08.2023)
- new: optimized backend NUT package to use folder structure of earlier releases
- new: added official Slackware Net-SNMP package with OpenSSL 3.1.2 for future UNRAID versions 6.13+
- new: added backend NUT package compiled with OpenSSL 3.1.2 for future UNRAID versions 6.13+

## 2023.08.24
- new: compiled backend NUT package from current master branch (as of 24.08.2023)

## 2023.07.26
- fix: reduce console spam of copy operations by redirecting output to /dev/null, as requested in 2023.07.21 #3 (comment)
- fix: stop services before a plugin upgrade on the live system to remove any file locks preventing files from getting patched on the running instance. a reboot should now no longer be required for all changes
- fix: old installation remnants cause updating or transitioning to another nut package on running instance to fail
- fix: fix a permissions issue causing some drivers in 2.8.0 not to have access to their required folders
- new: add button for users to be able to save their UPS details into a dummy-ups compliant diagnostics file
- Looks like the Tooltipster js lib was broken due to duplicate "copyright" id in footer code.
- fix Removed #copyright from footer and applied CSS directly to the element.

## 2023.07.24a
- fix override realpower if realpower nominal set manually
- simplification of realpower/apparent power if value set manually
- used U+2009 to separate number and unit (W/VA)
- remove obsolete lowbatt fail-safe

## 2023.07.23a
- fix: updated code for better calculation and display (in settings/footer/dashboard) between apparent power, real/true power and data available from NUT
- add: display power factor in settings page
- add: use ups.realpower if available

## 2023.07.22
- fix: persist config files when rebooting
- add: implement lowbatt event fail-safe in settings
- add: always pull-in latest config files on reinstall/upgrade
- add: implement battery replacement notification in settings

## 2023.06.03
- Add Small footer style thanks ich777 for the PR.

## 2023.02.14

## 2022.03.20

## 2021.01.08
- fix plugin package permissions
- cybrnook -update help text to reflect minutes

## 2020.05.16
- gfjardim - Show dashboard even if footer is disabled

## 2020.05.11
- update nut package for 6.8

## 2020.03.17
- gfjardim - added footer and dashboard plus many other tweaks

## 2019.02.03
- update all icons to fa icons
- fix editor font in black theme

## 2019.01.24
- update settings icon to fa font

## 2018.11.25
- add autov to css and js
- build nut package from usblib-1.0 branch
- remove support link from readme

## 2018.05.09
- fix Autodetect
- fix null port error

## 2018.04.29
- fix rc script interfering with cupsd
- fix Run time in red only when on battery thanks @realies
- compile nut-2.7.4.20180429 libusb 1.0+0.1 branch for 6.5 added patch for wait and retry

## 2018.01.16
- tweak notification event and subject

## 2018.01.14
- fix nut power showing 0

## 2018.01.09
- update nut package to 2.7.4 2017.11.29 commit fd7189d
- revert Eaton use-case since it is included in nut package
- add ups va and watt capacity inputs for ups that do not present real power nominal

## 2018.01.06
- add Eaton use-case to improve load accuracy thanks @realies

## 2018.01.03
- fix load for ups with ups.power.nominal vs ups.realpower.nominal

## 2017.11.29
- fix permissions so nut conf are not world readable
- fix nut-scanner options, only scan usb for auto config

## 2017.11.26
- fix plugin install service starting when disabled

## 2017.11.25
- fix snmp port input box length and add ip mask

## 2017.11.03
- update killpower flag
- update permissions and security for nut configs
- change username and password variables
- add slave user and password

## 2017.10.28
- downgrade nut package to 2.7.4 due to usb resets in 6.4rc10b

## 2017.10.10
- fix ipaddr filter
- update input masks for ipaddr, name and username

## 2017.10.08a
- fix move old pids to new location
- compile nut package to latest commit 2017.09.21
- fix: new nut package uses /etc/nut and /var/run/nut

## 2017.10.05
- fix add username and password to upsd users
- add autorefresh to editor to fix line number placement
- move cdnjs to local
- update support for new themes

## 2017.09.17
- add ability to change UPS Monitor Name, User and Password
- update icons

## 2017.06.17a
- add support for 6.4 themes

## 2017.06.04
- add net-snmp package

## 2017.05.27
- add autodetection for UPS
- fix ip mask

## 2017.05.26
- add master/slave options
- fix runtime display format

## 2017.05.24
- add dropdown options for battery and timers
- add killpower flag condition to shutdown script

## 2017.05.22
- fix shutdown scripts
- move default nut conf files

## 2017.05.20
- fix manual config  settings

## 2017.05.19
- fix reload button
- add start conditions to rc script

## 2017.05.17
- add manual mode, reload and config editor to settings page
- reformat settings page, hide unused vars
- add vars, rewrite, combine and move scripts
- add snmp settings from Ambrotos fork - untested
- add UPS summary, UPS details page and dashboard page
- add dynamix plugin api
- remove depreciated code
- restructure and repackage plugin
- rename nut plugin package to difer from nut package

## 2015.09.19###
- UPS statistics now auto updates(every two seconds)

## 2015.08.24###
- added launch from plugins(saarg)

## 2015.08.23###
- added blazer_ser to drivers

## 2015.08.23###
- Public Release
- Fix, Restart on upgrades

## 2015.08.22###
- Uninstall fixes
- Fix autorestart after upgrade
- Make USB drivers selectable
- Add shutdown on battery levels
- Remove user/password and hardcode them (see plugin help)
- Moved scripts to plugin folder for 6.1 (ln -s rc.nut)

## 2015.08.21###
- Initial Release
- Test Version (plg)
