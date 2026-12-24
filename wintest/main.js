// Checks src/syskeys.js of the packaged app on real Windows: which keys the RDP view gets and which stay local.
const { app, BrowserWindow } = require('electron'); const path = require('path'); const { spawnSync, spawn } = require('child_process');
const asar = path.join(__dirname, 'res', 'app.asar'); const sys = require(asar + '/src/syskeys.js'); const koffi = require(asar + '/node_modules/koffi');
const u = koffi.load('user32.dll'); const fg = u.func('GetForegroundWindow', 'void *', []); const st = u.func('GetAsyncKeyState', 'int16_t', ['int']);
const title = u.func('GetWindowTextW', 'int', ['void *', koffi.out('char16_t *'), 'int']); const front = u.func('SetForegroundWindow', 'int', ['void *']);
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const text = () => { const b = Buffer.alloc(400); const n = title(fg(), b, 200); return b.toString('utf16le', 0, n * 2); };
const press = (...seq) => new Promise((res) => { const p = spawn(process.execPath, [path.join(__dirname, 'send.js'), JSON.stringify(seq)], { env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' }, stdio: 'inherit' }); p.on('exit', res); });
app.whenReady().then(async () => {
  const w = new BrowserWindow({ width: 700, height: 500, title: 'SVTEST', webPreferences: { nodeIntegration: true, contextIsolation: false } });
  await w.loadURL('data:text/html,<title>SVTEST</title><script>window.k=[];for(const t of ["keydown","keyup"])addEventListener(t,e=>{k.push(t[3]+":"+e.code);e.preventDefault()})</script>');
  w.show(); w.focus(); w.moveTop(); await wait(1500);
  let got = []; let bad = 0;
  const run = async (name, seq, want) => {
    got = []; await w.webContents.executeJavaScript('k.length=0'); const before = text();
    await press(...seq); await wait(900);
    const dom = await w.webContents.executeJavaScript('k.join(" ")'); const g = got.map(([c, d]) => c.toString(16) + (d ? '+' : '-')).join(' ');
    const stuck = [0x5b, 0x11, 0x12, 0x10].filter((v) => st(v) & 0x8000).map((v) => v.toString(16));
    const ok = want === undefined || (g === want && text() === 'SVTEST' && !stuck.length); if (!ok) bad++;
    console.log(`${want === undefined ? 'INFO' : ok ? 'PASS' : 'FAIL'} ${name} | remote: ${g} | page: ${dom} | front: "${before}" -> "${text()}" | stuck: ${stuck}`);
  };
  const WIN = 0x5b, R = 0x52, TAB = 9, ALT = 0xa4, CTRL = 0xa2, ESC = 0x1b, F4 = 0x73, D = 0x44;
  console.log('start:', sys.start((c, d) => got.push([c, d])));
  await run('Win', [[WIN, 1], [WIN, 0]], 'e05b+ e05b-');
  await run('Win+R', [[WIN, 1], [R, 1], [R, 0], [WIN, 0]], 'e05b+ 13+ 13- e05b-');
  await run('Win+D', [[WIN, 1], [D, 1], [D, 0], [WIN, 0]], 'e05b+ 20+ 20- e05b-');
  await run('Alt+Tab', [[ALT, 1], [TAB, 1], [TAB, 0], [ALT, 0]], 'f+ f-');
  await run('Alt+F4', [[ALT, 1], [F4, 1], [F4, 0], [ALT, 0]], '3e+ 3e-');
  await run('Ctrl+Esc', [[CTRL, 1], [ESC, 1], [ESC, 0], [CTRL, 0]], '1+ 1-');
  await run('Ctrl+C goes the normal way', [[CTRL, 1], [0x43, 1], [0x43, 0], [CTRL, 0]], '');
  for (let i = 0; i < 40; i++) { sys.stop(); sys.start((c, d) => got.push([c, d])); await wait(5); } // focus coming and going
  await run('Win after 40 restarts', [[WIN, 1], [WIN, 0]], 'e05b+ e05b-');
  sys.stop();
  await run('after stop: typing', [[D, 1], [D, 0]], '');
  await run('after stop: Win (stays local)', [[WIN, 1], [WIN, 0]]);
  if (got.length) { bad++; console.log('FAIL keys still caught after stop'); }
  console.log(bad ? `RESULT ${bad} failed` : 'RESULT all passed'); app.exit(bad ? 1 : 0);
});
