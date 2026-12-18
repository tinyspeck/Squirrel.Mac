#!/bin/bash
# scenario.sh <stock|patched> <plain|ls-restart> [label]
#
# Installs the 1.0.0 test app into /Applications owned by root, so Squirrel
# submits ShipIt as a root job in the system launchd domain. Launches the app in
# the GUI session, lets it stage the 2.0.0 update, and records what ShipIt does
# while the app keeps running and again after it quits.
#
# ls-restart restarts launchservicesd once the app is up, so Launch Services no
# longer lists the running app when ShipIt asks about it.
#
# label names the pass in the results (defaults to the mode), for a plain pass
# that runs after launchservicesd has already been restarted.
#
# Appends one markdown table row to $WORK/results/rows.md. Exits non-zero only
# when the scenario could not be carried out (no update staged).
set -u
VARIANT=$1 MODE=$2 LABEL_NAME=${3:-$2}
WORK=${WORK:-/tmp/sqtest}
OUT=$WORK/results/$VARIANT-$LABEL_NAME
BID=com.slack.squirrelpidtest
APP=/Applications/SquirrelPidTest.app
EXE=$APP/Contents/MacOS/Electron
LOG=$HOME/Library/Logs/squirrel-pid-test.log
SHIPIT_DIR=$HOME/Library/Caches/$BID.ShipIt
LABEL=$BID.ShipIt
ME=$(id -un) MYUID=$(id -u)
mkdir -p "$OUT"

version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo missing; }
app_pid() { pgrep -f "$EXE" | head -1; }
shipit_log() { sudo cat "$SHIPIT_DIR/ShipIt_stderr.log" 2>/dev/null | grep -v 'Unrecognized attribute'; }
# Instances whose bundle URL equals the install path, in the first probe run of a file.
matches() { awk '/^probe /{n++} n==1 && /matches target.*YES/{c++} END{print c+0}' "$1"; }
probe_user() { "$WORK/lsprobe" "$BID" "file://$APP/" > "$1" 2>&1; }
probe_system() {
  local plist=/Library/LaunchDaemons/com.slack.lsprobe.plist
  sudo launchctl bootout system/com.slack.lsprobe 2>/dev/null
  sudo rm -f /tmp/lsprobe.out
  sudo tee "$plist" >/dev/null <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.slack.lsprobe</string>
  <key>ProgramArguments</key><array><string>$WORK/lsprobe</string><string>$BID</string><string>file://$APP/</string></array>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>/tmp/lsprobe.out</string>
  <key>StandardErrorPath</key><string>/tmp/lsprobe.out</string>
</dict></plist>
PLIST
  sudo launchctl bootstrap system "$plist"
  sleep 3
  sudo launchctl bootout system/com.slack.lsprobe 2>/dev/null
  sudo rm -f "$plist"
  sudo cat /tmp/lsprobe.out > "$1" 2>&1
}

echo "### reset"
pkill -f "$EXE" 2>/dev/null; sleep 1
sudo launchctl bootout "system/$LABEL" 2>/dev/null; launchctl bootout "gui/$MYUID/$LABEL" 2>/dev/null
sudo rm -rf "$APP" "$SHIPIT_DIR" "$LOG" "$HOME/Library/Application Support/squirrel-pid-test"
sudo security authorizationdb write com.apple.ServiceManagement.daemons.modify allow

echo "### install $VARIANT 1.0.0 owned by root"
sudo cp -R "$WORK/$VARIANT-1.0.0/SquirrelPidTest.app" /Applications/
sudo chown -R root:wheel "$APP"; sudo chmod -R go-w "$APP"
ls -ld "$APP"
echo "variant: $(cat "$APP/Contents/Resources/squirrel-variant.txt")  version: $(version)"

echo "### launch in the GUI session"
sudo launchctl asuser "$MYUID" sudo -u "$ME" open -n --env SQ_FEED_URL=http://127.0.0.1:8765/feed.json "$APP"
for _ in $(seq 60); do grep -q ' ready ' "$LOG" 2>/dev/null && break; sleep 0.5; done
grep -q ' ready ' "$LOG" 2>/dev/null || echo "app never logged ready"
echo "app pid: $(app_pid)"

if [ "$MODE" = ls-restart ]; then
  echo "### restart launchservicesd (pid $(pgrep -x launchservicesd))"
  sudo killall launchservicesd; sleep 2
  echo "launchservicesd now pid $(pgrep -x launchservicesd)"
fi

for _ in $(seq 60); do grep -qE 'update-downloaded|updater-error' "$LOG" 2>/dev/null && break; sleep 2; done
STAGED=no; grep -q 'update-downloaded' "$LOG" 2>/dev/null && STAGED=yes
echo "update staged: $STAGED"

echo "### Launch Services view once the update is staged"
probe_user "$OUT/lsprobe-user.txt"; probe_system "$OUT/lsprobe-system.txt"
echo "--- as $ME"; cat "$OUT/lsprobe-user.txt"
echo "--- as root in the system launchd domain"; cat "$OUT/lsprobe-system.txt"
LS_USER=$(matches "$OUT/lsprobe-user.txt") LS_SYSTEM=$(matches "$OUT/lsprobe-system.txt")
grep -q '^probe uid=0 ' "$OUT/lsprobe-system.txt" || LS_SYSTEM="probe failed"

echo "### ShipIt job"
sudo launchctl print "system/$LABEL" 2>/dev/null | grep -E 'state =|pid =|program =|domain =' | head -5
SHIPIT_PID=$(pgrep -x ShipIt | head -1)
SHIPIT_USER=none; [ -n "$SHIPIT_PID" ] && SHIPIT_USER=$(ps -o user= -p "$SHIPIT_PID" | tr -d ' ')
echo "ShipIt pid: ${SHIPIT_PID:-none} user: $SHIPIT_USER"

echo "### 45 s with the app still running"
sleep 45
STILL=no; [ -n "$(app_pid)" ] && STILL=yes
V_RUNNING=$(version)
echo "app still running: $STILL   version on disk: $V_RUNNING"
shipit_log > "$OUT/shipit-while-running.txt"
echo "--- ShipIt stderr"; cut -c1-240 "$OUT/shipit-while-running.txt"
WAITED=no; grep -q 'to terminate before installing' "$OUT/shipit-while-running.txt" && WAITED=yes
grep -q 'Waiting for' "$OUT/shipit-while-running.txt" && WAITED=yes
[ "$SHIPIT_USER" = none ] && grep -q . "$OUT/shipit-while-running.txt" && SHIPIT_USER="exited"

echo "### quit the app"
pkill -f "$EXE"
for _ in $(seq 30); do [ "$(version)" = 2.0.0 ] && break; sleep 1; done
sleep 3
V_QUIT=$(version)
echo "version on disk after quit: $V_QUIT"
shipit_log > "$OUT/shipit-after-quit.txt"
echo "--- ShipIt stderr after quit"; tail -8 "$OUT/shipit-after-quit.txt" | cut -c1-240
cp "$LOG" "$OUT/app.log" 2>/dev/null
echo "--- app log"; grep -v '"tick"\|new-renderer-ok' "$OUT/app.log" 2>/dev/null | cut -c1-240

pkill -f "$EXE" 2>/dev/null
sudo launchctl bootout "system/$LABEL" 2>/dev/null

VERDICT="waited for quit"
[ "$V_RUNNING" = 2.0.0 ] && VERDICT="**installed under the running app**"
[ "$STAGED" = no ] && VERDICT="update not staged"
echo "| $VARIANT | $LABEL_NAME | $LS_USER | $LS_SYSTEM | $SHIPIT_USER | $WAITED | $V_RUNNING | $V_QUIT | $VERDICT |" >> "$WORK/results/rows.md"
[ "$STAGED" = yes ]
