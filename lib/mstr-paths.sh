#!/bin/bash
# shellcheck disable=SC2034  # every name here is read by the scripts that source it
#
# mstr-paths.sh -- the paths every MSTR script uses, in one place.
#
# Sourced by install.sh, uninstall.sh, bin/mstr, disable-screentime.sh and
# disable-screentime-login.sh so the state files and the installed files cannot
# disagree. It sets variables only and runs nothing.
# MSTR_PREFS moves the preference files; tests use a temp dir.
#
# Installed to /Library/Scripts/mstr-paths.sh by install.sh.

PREFS="${MSTR_PREFS:-/Library/Preferences}"
STATE_FILE="$PREFS/com.disable-screentime.state"
ORIG_FILE="$PREFS/com.disable-screentime.orig"
MODE_FILE="$PREFS/com.disable-screentime.mode"
UID_FILE="$PREFS/com.disable-screentime.uid"

SCRIPTS_DIR="/Library/Scripts"
LAUNCH_DAEMONS_DIR="/Library/LaunchDaemons"
LAUNCH_AGENTS_DIR="/Library/LaunchAgents"
SCRIPT_DEST="$SCRIPTS_DIR/disable-screentime.sh"
PATHS_DEST="$SCRIPTS_DIR/mstr-paths.sh"
LOGIN_SCRIPT_DEST="$SCRIPTS_DIR/disable-screentime-login.sh"
IOS_DEST="$SCRIPTS_DIR/mstr-ios.sh"
PATCHES_DEST="$SCRIPTS_DIR/patches"
DAEMON_LABEL="com.disable-screentime"
DAEMON_DEST="$LAUNCH_DAEMONS_DIR/com.disable-screentime.plist"
USER_AGENT_LABEL="com.disable-screentime.user"
USER_AGENT_DEST="$LAUNCH_AGENTS_DIR/com.disable-screentime.user.plist"
MSTR_BIN="/usr/local/bin/mstr"

# Files left by older versions: terminal app, pause helper, saved scope files.
LEGACY_TUI_DEST="$SCRIPTS_DIR/mstr-tui.sh"
LEGACY_RESUME_LABEL="com.disable-screentime.resume"
LEGACY_RESUME_PLIST="$LAUNCH_DAEMONS_DIR/$LEGACY_RESUME_LABEL.plist"
LEGACY_SCOPE_FILE="$PREFS/com.disable-screentime.scope"
LEGACY_JOBS_FILE="$PREFS/com.disable-screentime.jobs"
LEGACY_PAUSE_FILE="$PREFS/com.disable-screentime.pause"
