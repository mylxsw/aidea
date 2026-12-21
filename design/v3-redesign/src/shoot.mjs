// Screenshot every prototype scene and run interaction checks via Chrome DevTools Protocol.
// Usage: node shoot.mjs <html> <outdir> [scene,...]
import { spawn } from 'node:child_process';
import { writeFileSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';

const [html, outdir, only] = process.argv.slice(2);
mkdirSync(outdir, { recursive: true });
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const profile = mkdtempSync(join(process.cwd(), '.chrome-'));
const port = 9300 + Math.floor(Math.random() * 500);
const chrome = spawn(CHROME, ['--headless=new', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`, '--hide-scrollbars', '--remote-allow-origins=*', '--no-sandbox', '--disable-gpu', '--disable-crash-reporter', '--disable-breakpad', '--no-first-run', '--force-device-scale-factor=2', '--window-size=1400,900', 'about:blank'], { stdio: 'ignore' });
const sleep = ms => new Promise(r => setTimeout(r, ms));
let ws, id = 0; const pending = new Map(); const errors = [];
async function connect() {
  for (let i = 0; i < 50; i++) {
    try { const list = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); const p = list.find(t => t.type === 'page'); if (p) return p.webSocketDebuggerUrl; } catch {}
    await sleep(200);
  }
  throw new Error('chrome not ready');
}
const send = (method, params = {}) => new Promise((res, rej) => { const i = ++id; pending.set(i, { res, rej }); ws.send(JSON.stringify({ id: i, method, params })); });
const evaluate = async expr => { const r = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true }); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text); return r.result.value; };
async function shot(name) { const r = await send('Page.captureScreenshot', { format: 'png' }); writeFileSync(join(outdir, name + '.png'), Buffer.from(r.data, 'base64')); }
const url = s => 'file://' + resolve(html) + '?s=' + s;
async function go(s, dark) { await send('Page.navigate', { url: url(s) + (dark ? '&dark=1' : '') }); await sleep(700); }
const click = sel => evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(sel)}); if(!e) throw new Error('missing ${sel.replace(/'/g, '')}'); e.click(); return true})()`);
const text = () => evaluate('document.getElementById("app").innerText');
const checks = [];
const expect = (name, ok) => { checks.push([name, !!ok]); console.log((ok ? 'PASS ' : 'FAIL ') + name); };

try {
  ws = new WebSocket(await connect());
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = e => j(new Error('ws error')); });
  ws.onclose = () => { for (const p of pending.values()) p.rej(new Error('ws closed')); };
  ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id && pending.has(d.id)) { const p = pending.get(d.id); pending.delete(d.id); d.error ? p.rej(new Error(d.error.message)) : p.res(d.result); } if (d.method === 'Runtime.exceptionThrown') errors.push(d.params.exceptionDetails.exception?.description); if (d.method === 'Runtime.consoleAPICalled' && d.params.type === 'error') errors.push(JSON.stringify(d.params.args.map(a => a.value))); };
  await send('Page.enable'); await send('Runtime.enable');
  await send('Emulation.setDeviceMetricsOverride', { width: 1400, height: 900, deviceScaleFactor: 2, mobile: false });
  const scenes = await (async () => { await go('home'); return evaluate('SCENES.map(s=>s[1])'); })();
  const list = only ? only.split(',') : scenes;
  for (const s of list) { await go(s); await sleep(s === 'work' ? 2600 : 300); await shot(s); }
  if (!only) {
    for (const s of ['work', 'setmodels', 'pwork']) { await go(s, true); await sleep(s === 'work' ? 2600 : 300); await shot(s + '-dark'); }

    // 1) ask mode: run stops at command approval, "always allow in project" saves rule, edit asks, final shows changes.
    await go('work'); await sleep(3200);
    expect('ask: pauses for command approval', (await text()).includes('运行命令'));
    await click('[data-a="menu"][data-v="allow"]'); await sleep(200);
    await click('[data-a="allowp"]'); await sleep(2300);
    expect('ask: then pauses for file edit', await evaluate('!!document.querySelector(".appr .diff")'));
    await click('.appr [data-a="allow"]'); await sleep(3200);
    const t1 = await text();
    expect('ask: second test run auto-allowed by saved rule', t1.includes('18 个通过'));
    expect('ask: finishes with changes card', t1.includes('1 个文件已修改'));
    expect('ask: rule visible in settings', await evaluate('S.rules.some(r=>r.cmd==="flutter test")'));
    await click('.changes .f'); await sleep(200);
    expect('diff panel opens', await evaluate('!!document.querySelector(".panel")'));

    // 2) deny path
    await go('work'); await sleep(3200);
    await click('.appr [data-a="deny"]'); await sleep(300);
    const t2 = await text();
    expect('deny: stops without changes', t2.includes('没有改动任何文件') && !t2.includes('个文件已修改'));

    // 3) new work task from home with plan mode, then execute plan
    await go('homeproj');
    await evaluate('S.perm="plan"; S.draft="把时区处理改成 UTC"; render(); true');
    await click('[data-a="send"]'); await sleep(3500);
    expect('plan: shows plan with execute button', (await text()).includes('按方案执行'));
    await click('[data-a="execplan"]'); await sleep(3200);
    expect('plan→edit: asks before command only', (await text()).includes('运行命令') && await evaluate('S.perm==="edit"'));

    // 4) full access: runs without asking
    await go('homeproj');
    await evaluate('S.perm="full"; S.draft="修复测试"; render(); true');
    await click('[data-a="send"]'); await sleep(6500);
    const t4 = await text();
    expect('full: completes without approval', t4.includes('18 个通过') && !t4.includes('拒绝'));

    // 5) chat from home + thinking menu + model menu
    await go('home');
    await click('.picker');
    expect('one composer picker', await evaluate(`document.querySelectorAll('.composer .picker').length===1 && !document.querySelector('.tbar [data-v="model"]')`));
    await evaluate(`(()=>{const r=document.querySelector('#depth'); r.value=4; r.dispatchEvent(new Event('input',{bubbles:true}));return true})()`);
    expect('slider updates composer', await evaluate(`document.querySelector('.depth').textContent==='极致'`));
    await click('.chooseModel');
    await click('[data-a="setmodel"][data-v="qwen"]');
    await click('.picker');
    expect('no slider for unsupported model', await evaluate(`!document.querySelector('#depth') && !!document.querySelector('[data-a="setmodel"]')`));
    await click('[data-a="setmodel"][data-v="ds"]');
    expect('DeepSeek fallback', await evaluate(`thinkNow()==='think' && document.querySelector('#depth').max==='1'`));
    await click('.chooseModel');
    await click('[data-a="setmodel"][data-v="gpt"]');
    expect('clamp to highest supported depth', await evaluate(`thinkNow()==='deep' && S.think==='max'`));
    expect('maximum uses violet', await evaluate(`document.querySelector('.depthBox').dataset.end==='true'`));
    await click('.resetDepth');
    expect('reset stays open', await evaluate(`thinkNow()==='think' && S.menu==='think' && document.querySelector('.depth').textContent==='中等'`));
    await click('.chooseModel');
    await click('.modelHead button');
    expect('back to depth', await evaluate(`S.menu==='think' && !!document.querySelector('#depth')`));
    await click('.scrimc');
    await evaluate('S.draft="解释一下 0-RTT"; render(); true');
    await click('[data-a="send"]'); await sleep(1900);
    expect('chat: reply rendered', (await text()).includes('示例回复'));
    expect('chat: no permission chip in chat', !(await evaluate('!!document.querySelector(\'[data-v="perm"]\')')));

    // 6) steer while running
    await go('homeproj');
    await evaluate('S.perm="full"; S.draft="修复测试"; render(); true');
    await click('[data-a="send"]'); await sleep(900);
    await evaluate('S.draft="顺便看下 format.dart"; render(); true');
    await click('[data-a="send"]'); await sleep(200);
    expect('steer: message inserted into running task', await evaluate('!!document.querySelector(".msg-u .b.steer")'));

    // 7) onboarding: paste key
    await go('onboard');
    await click('[data-a="pastekey"]'); await sleep(150);
    await click('[data-a="obdone"]'); await sleep(200);
    expect('onboard: model ready after key', await evaluate('S.model==="my-gpt" && !S.modal'));

    // 8) phone: approve from lock screen
    await go('plock');
    await click('[data-a="allow"]'); await sleep(200);
    expect('lock: approval advances task', await evaluate('S.runs.t_fix.pending===null'));
    await go('pscan'); await sleep(3600);
    expect('scan: paired and drawer shows Mac mini', await evaluate('S.paired && S.drawer') && (await text()).includes('Mac mini'));
    await go('poffline');
    expect('offline: composer replaced with retry', (await text()).includes('重试'));
    await click('[data-a="reconnect"]'); await sleep(200);
    expect('offline: reconnect restores composer', await evaluate('!!document.getElementById("ta")'));

    // perf: render cost
    await go('work');
    const ms = await evaluate('(()=>{const t=performance.now(); for(let i=0;i<50;i++) render(); return (performance.now()-t)/50})()');
    console.log('avg render ms', ms.toFixed(2));
    expect('render under 16ms', ms < 16);
  }
  console.log('JS errors:', errors.length ? errors : 'none');
  const failed = checks.filter(c => !c[1]);
  console.log(`checks: ${checks.length - failed.length}/${checks.length} passed`);
  if (failed.length || errors.length) process.exitCode = 1;
} catch (e) { console.error('ERROR', e.message); process.exitCode = 2; }
finally { try { ws?.close(); } catch {} chrome.kill(); await sleep(300); rmSync(profile, { recursive: true, force: true }); }
