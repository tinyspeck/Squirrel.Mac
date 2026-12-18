// Minimal Electron app that stages an update through Squirrel.Mac and never calls
// quitAndInstall, so what ShipIt does while the app keeps running is observable.
const { app, autoUpdater, BrowserWindow } = require('electron');
const fs = require('fs');
const path = require('path');

const FEED = process.env.SQ_FEED_URL || 'http://192.168.64.1:8765/feed.json';
const logPath = path.join(app.getPath('home'), 'Library/Logs/squirrel-pid-test.log');
const log = (msg, extra) => {
  const line = `${new Date().toISOString()} pid=${process.pid} ${msg}${extra ? ' ' + JSON.stringify(extra) : ''}\n`;
  fs.appendFileSync(logPath, line);
  process.stdout.write(line);
};
const exeIdentity = () => {
  try { const s = fs.statSync(process.execPath); return { ino: s.ino, mtime: s.mtime.toISOString() }; }
  catch (e) { return { error: String(e) }; }
};

let windows = 0;
app.on('render-process-gone', (_e, wc, d) => log('render-process-gone', d));
app.on('child-process-gone', (_e, d) => log('child-process-gone', d));

app.whenReady().then(() => {
  // SQ_RELAUNCH_ONCE: exit and come back through app.relaunch(), so the relaunched
  // process's exec path and Launch Services record can be inspected.
  if (process.env.SQ_RELAUNCH_ONCE && !fs.existsSync('/tmp/sq-relaunched')) {
    fs.writeFileSync('/tmp/sq-relaunched', String(process.pid));
    log('relaunching', { exe: process.execPath });
    app.relaunch();
    app.exit(0);
    return;
  }
  log('ready', { version: app.getVersion(), exe: process.execPath, feed: FEED, identityAtLaunch: exeIdentity() });
  const win = new BrowserWindow({ width: 400, height: 200, show: true });
  win.loadURL('data:text/html,<h2>squirrel-pid-test ' + app.getVersion() + '</h2>');

  for (const ev of ['checking-for-update', 'update-available', 'update-not-available', 'before-quit-for-update']) {
    autoUpdater.on(ev, () => log(ev, { identity: exeIdentity() }));
  }
  autoUpdater.on('update-downloaded', (_e, notes, name, date, url) => log('update-downloaded', { name, url, identity: exeIdentity() }));
  autoUpdater.on('error', (err) => log('updater-error', { message: err.message }));

  // Re-check until an update is staged, so the feed can be brought up after launch.
  let downloaded = false;
  autoUpdater.on('update-downloaded', () => { downloaded = true; });
  autoUpdater.setFeedURL({ url: FEED });
  const check = () => { if (!downloaded) autoUpdater.checkForUpdates(); };
  setTimeout(check, 2000);
  setInterval(check, 15000);

  // Every 10s: report the on-disk identity of our executable and open a fresh
  // renderer, which is what breaks once the bundle has been swapped underneath us.
  setInterval(() => {
    log('tick', { identity: exeIdentity() });
    const w = new BrowserWindow({ width: 200, height: 100, show: false });
    w.webContents.once('did-finish-load', () => { windows++; log('new-renderer-ok', { windows }); setTimeout(() => w.destroy(), 1000); });
    w.loadURL('data:text/html,ok');
  }, 10000);
});
app.on('window-all-closed', () => {});
