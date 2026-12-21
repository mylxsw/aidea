/* ================= state ================= */
const DEF = () => ({
  device:'mac', dark:false, scene:'home',
  loggedIn:true, hasMine:true,
  model:'sonnet', think:'think', perm:'ask', sandbox:true, allowPhone:true, notify:true,
  draft:'', proj:null, mode:null, attach:[],
  convo:null, menu:null, mpos:null, sub:null,
  modal:null, stab:'models', panel:null, pfile:'lib/utils/date.dart',
  open:{}, runs:{}, chats:{}, extra:[],
  drawer:false, psheet:null, view:'app', macOnline:true, paired:true,
  add:{key:'', prov:null, models:null}, ob:{key:''},
  rules:[{cmd:'git status', scope:'所有项目'}],
  exp:{aidea:true, photos:false, finance:false},
  toast:null,
  builtin:Object.fromEntries(BUILTIN.map(b=>[b.id,b.on])),
  conn:Object.fromEntries(CONNECTORS.map(c=>[c.id,c.on])),
  skill:Object.fromEntries(SKILLS.map(s=>[s.id,s.on])),
});
let S = DEF();
let timers = [];
const later = (fn, ms) => { const t = setTimeout(()=>{ timers = timers.filter(x=>x!==t); fn(); }, ms); timers.push(t); };
const clearTimers = () => { timers.forEach(clearTimeout); timers = []; };
const esc = s => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const model = () => MODELS.find(m=>m.id===S.model);
const proj = id => PROJECTS.find(p=>p.id===id);
const convo = id => S.extra.find(c=>c.id===id) || CONVOS.find(c=>c.id===id);
const allConvos = () => [...S.extra, ...CONVOS];
const touch = () => S.device==='phone';
const thinkOpts = () => (model()?.think)||[];
const thinkNow = () => {
  const opts=thinkOpts(), order=Object.keys(THINK);
  return opts.reduce((best,k)=>!best || Math.abs(order.indexOf(k)-order.indexOf(S.think)) <
    Math.abs(order.indexOf(best)-order.indexOf(S.think)) ? k : best, null);
};

/* ================= work flow engine ================= */
function buildEvents(perm, agent){
  const ev = [
    {k:'thought', sec:3},
    {k:'read', files:['lib/utils/date.dart','test/date_test.dart','lib/utils/format.dart']},
  ];
  if (perm==='plan') return [...ev, {k:'plan'}];
  return [...ev,
    {k:'cmd', cmd:'flutter test test/date_test.dart', res:'2 个失败', bad:true, rule:'flutter test',
      out:'00:02 +16 -2: Some tests failed.\n✗ DateRange.days across DST\n  Expected: <3>  Actual: <2>\n✗ DateRange.contains includes end date\n  Expected: true  Actual: false'},
    {k:'edit', file:'lib/utils/date.dart', add:7, del:2},
    {k:'cmd', cmd:'flutter test test/date_test.dart', res:'18 个通过', ok:true, rule:'flutter test',
      out:'00:02 +18: All tests passed!'},
    {k:'final'},
  ];
}
function startRun(id, text, perm){
  S.runs[id] = {text, perm, events:buildEvents(perm), i:0, log:[], pending:null, finished:false, stopped:false, t0:Date.now()};
  later(()=>advance(id), 700);
}
function ruleCovers(ev){ return ev.rule && S.rules.some(r=>r.cmd===ev.rule); }
function advance(id){
  const r = S.runs[id]; if (!r || r.finished || r.pending!==null || r.stopped) return;
  const ev = r.events[r.i]; if (!ev) return;
  // Harness semantics: default asks for edits and commands, acceptEdits asks for commands, bypass asks nothing.
  const need = ev.k==='cmd' ? (['ask','edit'].includes(S.perm) && !ruleCovers(ev)) : ev.k==='edit' ? (S.perm==='ask' && !r.autoEdit) : false;
  if (need){ r.pending = r.i; render(); return; }
  r.log.push({ev, st:'done'}); r.i++;
  if (ev.k==='final' || ev.k==='plan'){ r.finished = true; const c = convo(id); if (c) c.status='done'; render(); return; }
  render();
  later(()=>advance(id), ev.k==='thought' ? 500 : 1000);
}
function decide(id, allow, scope){
  const r = S.runs[id]; if (!r || r.pending===null) return;
  const ev = r.events[r.pending];
  if (!allow){
    r.log.push({ev, st:'denied'}); r.pending = null; r.finished = true; r.stopped = true;
    r.log.push({ev:{k:'stopped'}, st:'done'});
    const c = convo(id); if (c) c.status='done'; render(); return;
  }
  if (scope==='project' && ev.rule) S.rules.push({cmd:ev.rule, scope:proj(convo(id)?.project)?.name||'此项目'});
  if (scope==='task') r.autoEdit = true;
  r.log.push({ev, st:'done', approved:true}); r.i = r.pending + 1; r.pending = null;
  render(); later(()=>advance(id), 900);
}
function runStatus(id){
  const r = S.runs[id];
  if (!r) return convo(id)?.status==='run' ? 'run' : 'done';
  if (r.pending!==null) return 'wait';
  return r.finished ? 'done' : 'run';
}

/* ================= shared fragments ================= */
function statusIcon(id){
  const st = runStatus(id);
  if (st==='wait') return `<span class="st"><span class="dot"></span></span>`;
  if (st==='run') return `<span class="st"><span class="spin"></span></span>`;
  return '';
}
function providerIcon(m){
  if(m.p==='anthropic')return `<svg width="16" height="16" viewBox="0 0 20 20" aria-hidden="true">${Array.from({length:14},(_,i)=>`<path transform="rotate(${i*360/14} 10 10)" d="M10 1v6" stroke="#db7958" stroke-width="2" stroke-linecap="round"/>`).join('')}</svg>`;
  if(m.p==='google')return '<span class="gem">✦</span>';
  return mark(m.p,'s');
}
function modelPill(){
  const m=model(), level=thinkOpts().length>1 ? thinkNow() : null;
  const name=m?.name||'选择模型';
  return `<button class="chip picker" data-a="menu" data-v="${level?'think':'model'}" aria-haspopup="dialog" aria-expanded="${['model','think'].includes(S.menu)}" title="${name}">
    ${m?providerIcon(m):''}<b>${esc(touch()?name.replace(/^Claude Sonnet /,'Sonnet '):name)}</b>
    ${level?`<span class="depth" data-end="${level===thinkOpts().at(-1)}">${THINK[level].l}</span>`:''}</button>`;
}
function depthMenu(){
  const m=model(), opts=thinkOpts(), current=thinkNow(), i=opts.indexOf(current);
  const ticks=opts.map((_,n)=>`<i style="left:${100*n/(opts.length-1)}%"></i>`).join('');
  return `<div class="depthBox" data-end="${i===opts.length-1}">
    <output for="depth">${THINK[current].l}</output>
    <button class="chooseModel" data-a="menu" data-v="model">${providerIcon(m)}${esc(m.name)}${ic('right','xs')}</button>
    <button class="resetDepth" data-a="resetDepth" title="恢复默认深度" aria-label="恢复默认深度">${ic('retry','s')}</button>
    <div class="rail" style="--progress:${i/(opts.length-1)}">
      <div class="ticks">${ticks}</div><div class="trail"></div><div class="thumb"></div>
      <input type="range" id="depth" min="0" max="${opts.length-1}" step="1" value="${i}" aria-label="思考深度" aria-valuetext="${THINK[current].l}">
    </div>
    <div class="explain">${THINK[current].hint}</div></div>`;
}
function updateDepth(index){
  const opts=thinkOpts(), box=document.querySelector('.depthBox'), input=box.querySelector('input');
  S.think=opts[index];
  const {l,hint}=THINK[S.think], badge=document.querySelector('.picker .depth');
  box.dataset.end=badge.dataset.end=String(index===opts.length-1);
  box.querySelector('.rail').style.setProperty('--progress',index/(opts.length-1));
  box.querySelector('output').textContent=badge.textContent=l;
  box.querySelector('.explain').textContent=hint;
  input.value=index;
  input.setAttribute('aria-valuetext',l);
}
function composer(opts={}){
  const running = opts.running, inConvo = !!opts.convo;
  const projId = inConvo ? null : S.proj;
  const work = inConvo ? convo(opts.convo)?.kind==='work' : !!S.proj;
  const ph = running ? '补充或调整' : (S.mode==='image' ? '描述图片' : S.mode==='video' ? '描述视频' : (work ? '描述要做的事' : '给 AIdea 发消息'));

  const p = PERM[S.perm];
  const canSend = S.draft.trim().length>0;
  const left = [
    `<button class="chip ico" data-a="menu" data-v="plus" title="添加">${ic('plus')}</button>`,
    !inConvo ? (projId
      ? `<span class="chip on" data-a="menu" data-v="project">${ic('folder','s')}${esc(proj(projId).name)}<span class="x" data-a="clearproj">${ic('x','xs')}</span></span>`
      : `<button class="chip" data-a="menu" data-v="project" title="在项目中工作">${ic('folder','s')}项目</button>`) : '',
    S.mode ? `<span class="chip acc">${ic(S.mode==='image'?'image':'video','s')}${S.mode==='image'?'图片':'视频'}<span class="x" data-a="clearmode">${ic('x','xs')}</span></span>` : '',
  ].join('');
  const right = [
    work ? `<button class="chip ${S.perm==='full'?'warn':S.perm!=='ask'?'on':''}" data-a="menu" data-v="perm" title="⇧Tab 切换">${ic(p.i,'s')}${p.l}</button>` : '',
    modelPill(),
    !canSend && !running ? `<button class="chip ico" title="语音">${ic('mic')}</button>` : '',
    running && !canSend ? `<button class="send" data-a="stop" title="停止">${ic('stop','s')}</button>`
      : `<button class="send ${canSend?'':'off'}" data-a="send">${ic('up','s')}</button>`,
  ].join('');
  const attach = S.attach.length ? `<div class="attach-row">${S.attach.map(a=>`<span class="chip on" style="background:var(--fill2)">${ic('file','s')}${esc(a)}<span class="x" data-a="unattach" data-v="${esc(a)}">${ic('x','xs')}</span></span>`).join('')}</div>` : '';
  return `<div class="composer glass">${attach}<textarea id="ta" placeholder="${ph}" rows="1">${esc(S.draft)}</textarea>
    <div class="tools">${left}<span style="flex:1"></span>${right}</div></div>`;
}
function offlineBar(){
  return `<div class="composer glass"><div class="offline-note">${ic('wifiOff','s')}Mac mini 离线<span class="sp"></span><button class="btn sm" data-a="reconnect">重试</button></div></div>`;
}
function acts(){ return `<div class="acts"><button class="ib" title="复制">${ic('copy','s')}</button><button class="ib" title="重试">${ic('retry','s')}</button><button class="ib" title="更多" data-a="menu" data-v="msgmore">${ic('dots','s')}</button></div>`; }
function line(key, icon, text, body, opts={}){
  const open = S.open[key];
  return `<div class="line ${open?'open':''}" data-a="toggle" data-v="${key}">${icon}${opts.shim?`<span class="shim">${text}</span>`:`<span>${text}</span>`}${body?`<span class="ch">${ic('right','xs')}</span>`:''}</div>${open&&body?`<div class="detail fade">${body}</div>`:''}`;
}
function diffLines(file, max){
  const rows = DIFF[file].slice(0, max||999);
  return rows.map(r => r[0]==='h' ? `<div class="dl h"><span class="n"></span><span class="c">${esc(r[1])}</span></div>`
    : `<div class="dl ${r[0]==='+'?'a':r[0]==='-'?'d':''}"><span class="n">${r[1]}</span><span class="c">${r[0]===' '?' ':r[0]} ${esc(r[2])}</span></div>`).join('');
}

/* ================= conversation bodies ================= */
function userMsg(t, steer){ return `<div class="msg-u fade"><div class="b ${steer?'steer':''}">${esc(t).replace(/@(Codex|Claude Code|周报|GitHub)/g,'<span class="tok">@$1</span>')}</div></div>`; }

function renderEvent(id, item, idx){
  const {ev, st} = item; const key = id+':'+idx;
  switch(ev.k){
    case 'thought': return line(key, ic('think','s'), `思考了 ${ev.sec} 秒`, `<div style="padding:4px 0;line-height:1.6">先跑一遍失败的用例看具体断言，再看 <code>DateRange</code> 的实现。跨夏令时那条很可能是按 24 小时取整导致少一天。</div>`);
    case 'read': return line(key, ic('file','s'), `读取了 ${ev.files.length} 个文件`, ev.files.map(f=>`<div class="r"><span class="m">${f}</span></div>`).join(''));
    case 'cmd': {
      if (st==='denied') return `<div class="denied">${ic('xC','s')}已拒绝运行 <code style="font-family:var(--mono)">${esc(ev.cmd)}</code></div>`;
      const open = S.open[key];
      return `<div class="step fade"><span class="line ${open?'open':''}" data-a="toggle" data-v="${key}" style="margin:0">${ic('term','s')}<span class="m">${esc(ev.cmd)}</span><span class="res ${ev.bad?'bad':ev.ok?'ok':''}">${ev.res}</span><span class="ch">${ic('right','xs')}</span></span></div>${open?`<div class="out fade">${esc(ev.out).replace(/✗[^\n]*/g,m=>`<span class="bad">${m}</span>`).replace(/All tests passed!/,'<span class="ok">All tests passed!</span>')}</div>`:''}`;
    }
    case 'edit':
      if (st==='denied') return `<div class="denied">${ic('xC','s')}已拒绝修改 ${esc(ev.file)}</div>`;
      return `<div class="step fade">${ic('pencil','s')}<span>修改</span><span class="lk" data-a="panel" data-v="${ev.file}" style="font-family:var(--mono);font-size:12.5px;color:var(--label)">${ev.file}</span><span class="plus">+${ev.add}</span><span class="minus">−${ev.del}</span></div>`;
    case 'final': return `<div class="msg-a fade" style="margin-top:12px"><p>已修复，18 个测试全部通过。</p><ul><li><code>days</code> 原来按 24 小时取整，跨夏令时少算一天，改为按日历日计算。</li><li><code>contains</code> 漏掉了起止两天，改为闭区间。</li></ul></div>${changesCard(['lib/utils/date.dart'])}${acts()}`;
    case 'plan': return `<div class="msg-a fade" style="margin-top:12px"><h3>方案</h3><ol><li>运行 <code>flutter test test/date_test.dart</code> 确认两个失败用例。</li><li><code>DateRange.days</code> 改为按日历日计算，修复跨夏令时少一天。</li><li><code>contains</code> 改为闭区间，包含起止日期。</li><li>重新运行测试。</li></ol><p>预计改动 1 个文件。</p></div><div style="display:flex;gap:8px;margin:4px 0 10px"><button class="btn pri" data-a="execplan">按方案执行</button></div>`;
    case 'stopped': return `<div class="msg-a fade" style="margin-top:8px"><p>好的，没有改动任何文件。需要换个做法就告诉我。</p></div>`;
    case 'steer': return userMsg(ev.text, true);
  }
  return '';
}
function approval(id, ev){
  const who = model();
  const whoHtml = `<span class="who">${mark(who?.g==='agent'?who.p:'aidea','s')}${who?.g==='agent'?who.name:'AIdea'}</span>`;
  const allowMenu = S.menu==='allow';
  if (ev.k==='cmd') return `<div class="appr fade">
    <div class="hd">${ic('term','s')}运行命令${whoHtml}</div>
    <div class="cmd">${esc(ev.cmd)}</div>
    <div class="ft"><span class="sp"></span><button class="btn ghost" data-a="deny" data-v="${id}">拒绝</button>
      <span class="split"><button class="btn pri" data-a="allow" data-v="${id}">允许</button><button class="btn pri" data-a="menu" data-v="allow">${ic('down','xs')}</button></span></div></div>`;
  return `<div class="appr fade">
    <div class="hd">${ic('pencil','s')}修改 <span style="font-family:var(--mono);font-weight:500;font-size:13px">${ev.file}</span><span class="plus" style="color:var(--positive);font-family:var(--mono);font-size:12px;font-weight:500">+${ev.add}</span><span style="color:var(--critical);font-family:var(--mono);font-size:12px;font-weight:500">−${ev.del}</span>${whoHtml}</div>
    <div class="diff">${diffLines(ev.file)}</div>
    <div class="ft"><span class="sp"></span><button class="btn ghost" data-a="deny" data-v="${id}">拒绝</button>
      <span class="split"><button class="btn pri" data-a="allow" data-v="${id}">允许</button><button class="btn pri" data-a="menu" data-v="allow">${ic('down','xs')}</button></span></div></div>`;
}
function nextLabel(ev){
  return {thought:'思考中', read:'读取文件', cmd:'运行命令', edit:'修改文件', final:'整理结果', plan:'整理方案'}[ev?.k] || '处理中';
}
function changesCard(files){
  const rows = files.map(f=>{ const d = DIFF[f]; const a = d.filter(x=>x[0]==='+').length, r = d.filter(x=>x[0]==='-').length;
    return `<div class="f" data-a="panel" data-v="${f}">${ic('file','s')}${f}<span class="sp"></span><span style="color:var(--positive)">+${a}</span>${r?`<span style="color:var(--critical)">−${r}</span>`:''}</div>`; }).join('');
  return `<div class="changes fade"><div class="hd">${ic('diff','s')}${files.length} 个文件已修改<span class="sp"></span><button class="btn sm ghost" data-a="panel" data-v="${files[0]}">查看</button><button class="btn sm ghost" data-a="toast" data-v="已撤销改动">撤销</button></div>${rows}</div>`;
}
function workThread(id){
  const c = convo(id); const r = S.runs[id];
  let h = userMsg(r ? r.text : c.title);
  if (r){
    r.log.forEach((it, i)=>{ h += renderEvent(id, it, i); });
    if (r.pending!==null) h += approval(id, r.events[r.pending]);
    else if (!r.finished) h += `<div class="line" style="cursor:default"><span class="spin"></span><span class="shim">${nextLabel(r.events[r.i])}</span></div>`;
  }
  return h;
}
function codexThread(){
  const k = 'cx';
  return userMsg('@Codex 给 DateRange 补一个跨夏令时的单元测试') +
  `<div class="agent fade"><div class="hd">${mark('codex','s')}<span class="n">Codex</span><span class="sp"></span><span style="color:var(--label3);font-size:12.5px">1 分 12 秒</span></div><div class="bd">
    ${line(k+'r', ic('file','s'), '读取了 2 个文件', '<div class="r"><span class="m">lib/utils/date.dart</span></div><div class="r"><span class="m">test/date_test.dart</span></div>')}
    <div class="step">${ic('pencil','s')}<span>修改</span><span class="lk" data-a="panel" data-v="test/date_test.dart" style="font-family:var(--mono);font-size:12.5px;color:var(--label)">test/date_test.dart</span><span class="plus">+5</span></div>
    <div class="step">${ic('term','s')}<span class="m">dart test test/date_test.dart</span><span class="res ok">19 个通过</span></div>
  </div></div>
  <div class="msg-a"><p>Codex 新增了 <code>days across DST</code> 用例，覆盖 3 月夏令时切换当天，全部通过。</p></div>${changesCard(['test/date_test.dart'])}${acts()}`;
}
function chatThread(id){
  if (id==='c_cover') return userMsg('给第 46 周周报做一张封面图，暖色、极简') +
    line('cv1', ic('think','s'), '思考了 4 秒', '<div style="padding:4px 0">暖色渐变做底，留出标题区域，用抽象线条代表一周的进度。</div>') +
    `<div class="line" style="cursor:default">${ic('image','s')}<span>生成了 2 张图片</span></div>
    <div class="imgs">${[['#F6C9A8','#D4572C','#7A2E14'],['#F3E1C7','#E59A5B','#8C4A2F']].map((g,i)=>`<div class="img" style="background:linear-gradient(150deg,${g[0]},${g[1]} 60%,${g[2]})"><svg viewBox="0 0 400 300" style="position:absolute;inset:0;width:100%;height:100%"><path d="M0 ${200-i*20} C 120 ${150+i*30}, 220 ${260-i*30}, 400 ${170+i*10}" stroke="rgba(255,255,255,.55)" stroke-width="2" fill="none"/><path d="M0 ${230-i*10} C 140 ${190+i*20}, 260 ${280-i*20}, 400 ${210}" stroke="rgba(255,255,255,.3)" stroke-width="1.5" fill="none"/><text x="28" y="60" fill="#fff" font-size="26" font-weight="700" font-family="-apple-system,PingFang SC">第 46 周</text><text x="28" y="86" fill="rgba(255,255,255,.8)" font-size="13" font-family="-apple-system,PingFang SC">工作周报</text></svg><div class="ov"><button class="ib">${ic('pencil','s')}</button><button class="ib">${ic('dl','s')}</button></div></div>`).join('')}</div>` + acts();
  if (id==='c_issue') return userMsg('我名下还有哪些没关的 GitHub issue？') +
    line('is1', mark('github','s'), 'GitHub · 搜索 issue', '<div class="r"><span class="m">search_issues</span><span class="dim">assignee:@me state:open</span></div><div class="r"><span class="dim">返回 3 条</span></div>') +
    `<div class="msg-a"><p>还有 3 个未关闭：</p><ol><li><b>#212</b> iOS 后台任务被系统挂起 · aidea</li><li><b>#198</b> 模型列表搜索不支持拼音 · aidea</li><li><b>#87</b> 流式响应偶发截断 · aidea-server</li></ol><p>#212 最久没有更新（9 天）。</p></div>` + acts();
  const ch = S.chats[id];
  if (ch){
    let h = userMsg(ch.text);
    if (ch.stage===0) return h + `<div class="line" style="cursor:default"><span class="spin"></span><span class="shim">${ch.mode==='image'?'生成图片':'思考中'}</span></div>`;
    if (ch.mode==='image') return h + `<div class="line" style="cursor:default">${ic('image','s')}<span>生成了 1 张图片</span></div><div class="imgs"><div class="img" style="background:linear-gradient(160deg,#BFD4E8,#7FA6C9 55%,#3E5E80)"></div></div>` + acts();
    return h + line(id+'t', ic('think','s'), '思考了 2 秒', '<div style="padding:4px 0">先确认需求，再给出简洁可执行的步骤。</div>') + `<div class="msg-a fade"><p>好的。这是一个原型里的示例回复：真实版本会在这里流式输出答案，必要时调用联网搜索、Skills 或连接器。</p></div>` + acts();
  }
  const c = convo(id);
  if (id==='c_kyoto') return userMsg('带爸妈去京都 5 天，节奏慢一点，帮我排个行程') + line('ky', ic('think','s'), '思考了 5 秒', '') +
    `<div class="msg-a"><p>按每天一个区域、下午留出休息来排：</p><ol><li><b>第 1 天</b> 抵达，住四条河原町，晚上逛锦市场</li><li><b>第 2 天</b> 东山：清水寺 → 二年坂 → 八坂神社</li><li><b>第 3 天</b> 岚山：竹林 → 天龙寺 → 嵯峨野小火车</li><li><b>第 4 天</b> 北边：金阁寺 → 龙安寺，傍晚鸭川散步</li><li><b>第 5 天</b> 伏见稻荷早去早回，下午返程</li></ol><p>11 月下旬是红叶高峰，清水寺建议 8 点前到。</p></div>` + acts();
  return userMsg(c.title) + `<div class="msg-a"><p>…</p></div>` + acts();
}
function staticWork(id){
  const c = convo(id);
  if (id==='t_codex') return codexThread();
  return userMsg(c.title) + line(id+'r', ic('file','s'), '读取了 6 个文件', '') + `<div class="msg-a"><p>已完成。</p></div>` + acts();
}
function threadHtml(id){
  const c = convo(id);
  if (c.kind==='chat') return chatThread(id);
  if (S.runs[id]) return workThread(id);
  return staticWork(id);
}

/* ================= mac ================= */
function sidebarList(){
  const conv = allConvos();
  let h = `<div class="row ${!S.convo?'on':''}" data-a="new">${ic('compose','s')}<span class="t">新对话</span><span class="kbd">⌘N</span></div>`;
  h += `<div class="sec"><span>项目</span><button class="ib" data-a="menu" data-v="project" title="打开文件夹">${ic('plus','s')}</button></div>`;
  PROJECTS.forEach(p=>{
    const tasks = conv.filter(c=>c.kind==='work' && c.project===p.id);
    const hasWait = tasks.some(t=>runStatus(t.id)==='wait');
    const open = S.exp[p.id];
    h += `<div class="row" data-a="proj" data-v="${p.id}"><span class="ic">${ic('folder','s')}</span><span class="t">${p.name}</span>${!open&&hasWait?'<span class="st"><span class="dot"></span></span>':''}</div>`;
    if (open) tasks.slice(0,4).forEach(t=>{ h += `<div class="row sub ${S.convo===t.id?'on':''}" data-a="open" data-v="${t.id}"><span class="t">${esc(t.title)}</span>${statusIcon(t.id)}</div>`; });
  });
  h += `<div class="sec"><span>对话</span></div>`;
  conv.filter(c=>c.kind==='chat').forEach(c=>{ h += `<div class="row ${S.convo===c.id?'on':''}" data-a="open" data-v="${c.id}"><span class="t">${esc(c.title)}</span>${statusIcon(c.id)}</div>`; });
  return h;
}
function renderMac(){
  const c = S.convo && convo(S.convo);
  const running = c && runStatus(c.id)==='run';
  let main = '';
  const crumb = c ? (c.kind==='work'
    ? `<div class="crumb">${ic('folder','s')}<span>${proj(c.project).name}</span>${ic('right','xs')}<b>${esc(c.title)}</b></div>`
    : `<div class="crumb"><b>${esc(c.title)}</b></div>`) : '';
  const hasChanges = c && (c.id==='t_codex' || (S.runs[c.id]?.finished && !S.runs[c.id]?.stopped && S.runs[c.id]?.perm!=='plan'));
  const tbar = `<div class="tbar">${crumb}<span class="sp"></span>${hasChanges?`<button class="ib" data-a="panel" data-v="${c.id==='t_codex'?'test/date_test.dart':'lib/utils/date.dart'}" title="改动">${ic('diff')}</button>`:''}${c?`<button class="ib" data-a="menu" data-v="convmore">${ic('dots')}</button>`:''}</div>`;
  if (!c){
    const p = S.proj && proj(S.proj);
    const recent = p ? allConvos().filter(x=>x.kind==='work'&&x.project===p.id).slice(0,3) : [];
    main = `<div class="home">${p
      ? `<div class="ptitle"><div class="pic">${ic('folder')}</div><h1>${p.name}</h1></div>`
      : `<img class="logo" src="${LOGO}"><h1>有什么可以帮你？</h1>`}
      ${composer()}
      ${recent.length?`<div class="recent">${recent.map(t=>`<div class="row" data-a="open" data-v="${t.id}">${statusIcon(t.id)||`<span class="st">${ic('checkC','xs')}</span>`}<span class="t">${esc(t.title)}</span><span class="meta">${t.when||''}</span></div>`).join('')}</div>`:''}
    </div>`;
  } else {
    main = `<div class="scrollv" id="sv"><div class="thread">${threadHtml(c.id)}</div></div><div class="composer-dock">${composer({convo:c.id, running})}</div>`;
  }
  const panel = S.panel ? renderPanel() : '';
  return `<div class="app win ${S.dark?'dark':''}" id="app">
    <aside class="side glass"><div class="top"><div class="lights"><i></i><i></i><i></i></div><button class="ib" title="隐藏侧栏">${ic('sidebar','s')}</button><button class="ib" data-a="new" title="新对话">${ic('compose','s')}</button></div>
      <div class="search">${ic('search','s')}<span>搜索</span><span class="kbd">⌘K</span></div>
      <div class="scroll">${sidebarList()}</div>
      <div class="foot" data-a="menu" data-v="user" style="cursor:pointer">${S.loggedIn?`<span class="av">林</span><span class="n">林夏</span>`:`<span class="av" style="background:var(--fill);color:var(--label2)">${ic('user','s')}</span><span class="n">未登录</span>`}<button class="ib" data-a="settings" data-v="general" title="设置">${ic('gear','s')}</button></div>
    </aside>
    <section class="main">${tbar}${main}</section>${panel}
    ${renderMenu()}${renderModal()}${S.toast?`<div class="toast glass">${ic('check','s')}${esc(S.toast)}</div>`:''}
  </div>`;
}
function renderPanel(){
  const c = convo(S.convo); const files = c?.id==='t_codex' ? ['test/date_test.dart'] : ['lib/utils/date.dart'];
  const f = files.includes(S.pfile) ? S.pfile : files[0];
  return `<aside class="panel fade"><div class="hd">${ic('diff','s')}改动<span class="sp"></span><button class="ib" title="在编辑器中打开">${ic('ext','s')}</button><button class="ib" data-a="closepanel">${ic('x','s')}</button></div>
    <div class="tabs">${files.map(x=>`<button class="chip ${x===f?'on':''}" data-a="panel" data-v="${x}">${x}</button>`).join('')}</div>
    <div class="body">${diffLines(f)}</div>
    <div class="ft"><button class="btn ghost" data-a="toast" data-v="已撤销改动">撤销</button><button class="btn" data-a="toast" data-v="已复制到剪贴板">复制补丁</button></div></aside>`;
}

/* ================= menus ================= */
function menuItems(name){
  const T = touch();
  switch(name){
    case 'model': {
      const row = m => `<button class="mi modelRow" data-a="setmodel" data-v="${m.id}" aria-pressed="${m.id===S.model}">
        <span class="selected">${m.id===S.model?ic('check','xs'):''}</span>${providerIcon(m)}<span class="t">${m.name}</span>
        ${m.vision?'<small>视觉</small>':m.local?'<small>本机</small>':''}</button>`;
      let h = `<div class="modelHead">${thinkOpts().length>1?`<button data-a="menu" data-v="think">${ic('left','xs')} 选择模型</button>`:'选择模型'}
        <input id="modelSearch" placeholder="搜索" aria-label="搜索模型"></div><div class="modelRows"><div class="mh">AIdea</div>`;
      h += S.loggedIn ? MODELS.filter(m=>m.g==='cloud').map(row).join('') : `<div class="mi" data-a="modal" data-v="login">${mark('aidea','s')}<span class="t">登录后使用云端模型</span>${ic('right','xs')}</div>`;
      h += `<div class="mh">我的模型</div>`;
      h += S.hasMine ? MODELS.filter(m=>m.g==='mine').map(row).join('') : `<div class="mi" data-a="modal" data-v="addmodel">${ic('plus','s')}<span class="t">添加模型</span></div>`;
      h += `<div class="mh">本机 Agent</div>` + MODELS.filter(m=>m.g==='agent').map(row).join('');
      h += `</div><div class="msep"></div><div class="mi" data-a="settings" data-v="models">${ic('gear','s')}<span class="t">管理模型</span></div>`;
      return h;
    }
    case 'think': return depthMenu();
    case 'perm': return PERM_ORDER.map(k=>`<div class="mi two" data-a="setperm" data-v="${k}">${ic(PERM[k].i,'s')}<span class="t"><span>${PERM[k].l}</span><span class="sub">${PERM[k].d}</span></span>${S.perm===k?`<span class="ck">${ic('check','s')}</span>`:''}</div>`).join('');
    case 'plus': return `<div class="mi" data-a="attach">${ic('clip','s')}<span class="t">${T?'文件':'添加文件'}</span>${T?'':'<span class="kbd">⌘U</span>'}</div>${T?`<div class="mi" data-a="attach">${ic('image','s')}<span class="t">照片</span></div><div class="mi" data-a="attach">${ic('camera','s')}<span class="t">拍照</span></div>`:''}
      <div class="msep"></div><div class="mi" data-a="setmode" data-v="image">${ic('image','s')}<span class="t">生成图片</span></div><div class="mi" data-a="setmode" data-v="video">${ic('video','s')}<span class="t">生成视频</span></div>
      <div class="msep"></div><div class="mh">连接器</div>${CONNECTORS.map(c=>`<div class="mi" data-a="${c.st==='login'?'toast':'conn'}" data-v="${c.st==='login'?'已打开日历授权页':c.id}">${mark(c.id,'s')}<span class="t">${c.name}</span>${c.st==='login'?'<span class="sub">登录</span>':`<span class="tog ${S.conn[c.id]?'on':''}"></span>`}</div>`).join('')}
      <div class="msep"></div><div class="mi" data-a="insert" data-v="@">${ic('at','s')}<span class="t">Agent 和 Skills</span><span class="kbd">@</span></div>`;
    case 'at': return `<div class="mh">Agent</div>${MODELS.filter(m=>m.g==='agent').map(m=>`<div class="mi" data-a="insert" data-v="@${m.name} ">${mark(m.p,'s')}<span class="t">${m.name}</span></div>`).join('')}
      <div class="mh">Skills</div>${SKILLS.map(s=>`<div class="mi" data-a="insert" data-v="@${s.name} ">${ic('spark','s')}<span class="t">${s.name}</span></div>`).join('')}
      <div class="mh">连接器</div>${CONNECTORS.filter(c=>c.st==='ok').map(c=>`<div class="mi" data-a="insert" data-v="@${c.name} ">${mark(c.id,'s')}<span class="t">${c.name}</span></div>`).join('')}`;
    case 'project': {
      if (T) return REMOTE.map(pc=>`<div class="mh"><span style="display:flex;align-items:center;gap:6px">${ic('monitor','xs')}${pc.name}</span><span class="dot ${pc.online?'g':'gray'}"></span></div>` +
        (pc.online ? pc.projects.map(id=>{const p=proj(id);return `<div class="mi" data-a="setproj" data-v="${id}">${ic('folder','s')}<span class="t">${p.name}</span>${S.proj===id?`<span class="ck">${ic('check','s')}</span>`:''}</div>`;}).join('') : `<div class="mi dis"><span class="t">离线</span></div>`)).join('') +
        `<div class="msep"></div><div class="mi" data-a="setproj" data-v="">${ic('x','s')}<span class="t">不使用项目</span></div>`;
      return `<div class="mh">最近</div>${PROJECTS.map(p=>`<div class="mi two" data-a="setproj" data-v="${p.id}">${ic('folder','s')}<span class="t"><span>${p.name}</span><span class="sub">${p.path}</span></span>${S.proj===p.id?`<span class="ck">${ic('check','s')}</span>`:''}</div>`).join('')}<div class="msep"></div><div class="mi" data-a="toast" data-v="打开文件夹选择器">${ic('folderPlus','s')}<span class="t">打开文件夹…</span><span class="kbd">⌘O</span></div>`;
    }
    case 'allow': {
      const r = S.runs[S.convo]; const ev = r && r.events[r.pending];
      if (!ev) return '';
      return `<div class="mi" data-a="allow" data-v="${S.convo}">${ic('check','s')}<span class="t">仅这次</span></div>` + (ev.k==='cmd'
        ? `<div class="mi" data-a="allowp" data-v="${S.convo}">${ic('shieldCheck','s')}<span class="t">在此项目中始终允许 <code style="font-family:var(--mono);font-size:12px">${ev.rule}</code></span></div>`
        : `<div class="mi" data-a="allowt" data-v="${S.convo}">${ic('pencil','s')}<span class="t">本任务不再询问修改</span></div>`);
    }
    case 'user': return (S.loggedIn?`<div class="mi" data-a="settings" data-v="account">${ic('user','s')}<span class="t">账户</span></div>`:`<div class="mi" data-a="modal" data-v="login">${ic('user','s')}<span class="t">登录</span></div>`) +
      `<div class="mi" data-a="settings" data-v="general">${ic('gear','s')}<span class="t">设置</span><span class="kbd">⌘,</span></div>` + (S.loggedIn?`<div class="msep"></div><div class="mi" data-a="logout">${ic('logout','s')}<span class="t">退出登录</span></div>`:'');
    case 'msgmore': return `<div class="mi">${ic('copy','s')}<span class="t">复制</span></div><div class="mi" data-a="toast" data-v="${esc(model()?.name||'')} · ${THINK[thinkNow()]?.l||'默认'} · 1.2k tokens · 3 智慧果">${ic('list','s')}<span class="t">用量</span></div>`;
    case 'convmore': return `<div class="mi">${ic('pencil','s')}<span class="t">重命名</span></div>${convo(S.convo)?.kind==='work'?`<div class="mi">${ic('folder','s')}<span class="t">在访达中显示</span></div>`:''}<div class="msep"></div><div class="mi" style="color:var(--critical)">${ic('trash','s')}<span class="t">删除</span></div>`;
  }
  return '';
}
function renderMenu(){
  if (!S.menu) return '';
  if (touch()){
    const title = {model:'',think:'',perm:'权限',plus:'',project:'项目',at:'',allow:'',user:''}[S.menu]||'';
    return `<div class="pscrim" data-a="close"></div><div class="psheet fade"><div class="grab"></div>${title?`<h2>${title}</h2>`:''}<div class="menu" style="position:static;padding:0">${menuItems(S.menu)}</div></div>`;
  }
  const p = S.mpos||{x:20,y:20};
  const pos = (p.right!=null?`right:${p.right}px;`:`left:${p.x}px;`) + (p.bottom!=null?`bottom:${p.bottom}px;`:`top:${p.y}px;`);
  const w = {model:280, think:268, perm:250, project:270, plus:240}[S.menu]||220;
  return `<div class="scrimc" data-a="close"></div><div class="menu glass-thick fade" data-panel="${S.menu}" style="${pos};width:${w}px;max-height:520px;overflow:auto">${menuItems(S.menu)}</div>`;
}

/* ================= modals ================= */
function renderModal(){
  if (!S.modal) return '';
  if (S.modal==='settings') return `<div class="modal-scrim" data-a="closemodal-bg">${renderSettings()}</div>`;
  const body = {onboard:onboardSheet, addmodel:addModelSheet, login:loginSheet}[S.modal]();
  if (touch()) return `<div class="pscrim" data-a="closemodal"></div><div class="psheet fade"><div class="grab"></div>${body}</div>`;
  return `<div class="modal-scrim" data-a="closemodal-bg"><div class="sheet glass-thick fade">${body}</div></div>`;
}
function keyBlock(state, key){
  const detected = key.length>3;
  return `<div class="field mono"><input id="keyin" data-k="${state}" placeholder="粘贴 API Key" value="${esc(key)}"><button class="ib" data-a="pastekey" data-v="${state}" title="粘贴">${ic('paste','s')}</button></div>
    ${detected?`<div class="hint ok">${ic('checkC','s')}OpenAI · 14 个模型</div>`:''}`;
}
function onboardSheet(){
  const k = S.ob.key;
  return `<div class="hdr"><h2>开始使用</h2><button class="ib" data-a="closemodal">${ic('x','s')}</button></div>
    <div class="opt" data-a="modal" data-v="login">${mark('aidea','l')}<span class="t">登录 AIdea<small>使用云端模型</small></span>${ic('right','s')}</div>
    <div class="opt" data-a="useagent" data-v="claude">${mark('claude','l')}<span class="t">Claude Code<small>已在这台 Mac 上安装</small></span>${ic('right','s')}</div>
    <div class="or">或</div><div style="margin-top:14px">${keyBlock('ob', k)}</div>
    ${k.length>3?`<div style="display:flex;justify-content:flex-end;margin-top:14px"><button class="btn pri" data-a="obdone">开始</button></div>`:''}`;
}
function loginSheet(){
  return `<div class="hdr"><h2>登录 AIdea</h2><button class="ib" data-a="closemodal">${ic('x','s')}</button></div>
    <div class="field"><input placeholder="手机号或邮箱"></div>
    <button class="btn pri" style="width:100%;justify-content:center;margin-top:10px;height:38px;border-radius:19px" data-a="login">继续</button>
    <div class="or">或</div>
    <div style="display:flex;gap:8px;margin-top:14px"><button class="btn" style="flex:1;justify-content:center;height:38px;border-radius:19px" data-a="login"> Apple</button><button class="btn" style="flex:1;justify-content:center;height:38px;border-radius:19px" data-a="login">微信</button></div>`;
}
function addModelSheet(){
  const a = S.add;
  let h = `<div class="hdr"><h2>添加模型</h2><button class="ib" data-a="closemodal">${ic('x','s')}</button></div>`;
  if (a.prov==='ollama'){
    h += `<div class="opt" style="cursor:default">${mark('ollama','l')}<span class="t">Ollama<small>localhost:11434</small></span><span class="badge g">已连接</span></div>`;
    h += modelToggles(['qwen3:32b','llama4:scout','gemma3:27b']);
  } else if (a.prov==='custom'){
    h += `<div class="field" style="margin-bottom:8px"><input placeholder="接口地址，如 https://api.example.com/v1"></div>${keyBlock('add', a.key)}`;
    if (a.key.length>3) h += modelToggles(['gpt-5.2','gpt-5.2-mini','gpt-image-2','o4-mini']);
  } else {
    h += keyBlock('add', a.key);
    if (a.key.length>3) h += modelToggles(['gpt-5.2','gpt-5.2-mini','gpt-image-2','o4-mini']);
    else {
      h += `<div class="or">或选择</div><div class="grid4">${[['anthropic','Anthropic'],['openai','OpenAI'],['google','Gemini'],['deepseek','DeepSeek'],['qwen','通义千问'],['openrouter','OpenRouter'],['ollama','Ollama'],['custom','自定义']].map(([k,n])=>`<div class="prov" data-a="prov" data-v="${k}">${mark(k,'l')}<span>${n}</span>${k==='ollama'?'<span class="dot g" style="position:absolute;margin:-4px 0 0 28px"></span>':''}</div>`).join('')}</div>`;
    }
  }
  return h;
}
function modelToggles(list){
  return `<div class="group" style="margin:14px 0 0">${list.map((m,i)=>`<div class="gr"><span class="t" style="font-family:var(--mono);font-size:13px">${m}</span><span class="tog ${i<2?'on':''}" data-a="tog"></span></div>`).join('')}</div>
    <div style="display:flex;justify-content:flex-end;margin-top:14px"><button class="btn pri" data-a="addmodeldone">添加</button></div>`;
}

/* ================= settings ================= */
const STABS = [['general','通用','gear'],['models','模型','box'],['perm','权限','shield'],['tools','工具','plug'],['phone','手机','phone'],['account','账户','user']];
function renderSettings(){
  return `<div class="settings fade" data-stop="1"><nav class="nav"><div class="lights" data-a="closemodal" style="cursor:pointer"><i></i><i></i><i></i></div>
    ${STABS.map(([k,l,i])=>`<div class="row ${S.stab===k?'on':''}" data-a="stab" data-v="${k}"><span class="ic">${ic(i,'s')}</span><span class="t">${l}</span></div>`).join('')}</nav>
    <div class="content">${settingsBody()}</div></div>`;
}
const tog = (on, a, v) => `<span class="tog ${on?'on':''}" data-a="${a}" data-v="${v||''}"></span>`;
function settingsBody(){
  switch(S.stab){
    case 'general': return `<h2>通用</h2><div class="group">
      <div class="gr"><span class="t">外观</span><div class="seg2"><button data-a="theme" data-v="light" class="${!S.dark?'on':''}">浅色</button><button data-a="theme" data-v="dark" class="${S.dark?'on':''}">深色</button><button>自动</button></div></div>
      <div class="gr"><span class="t">任务完成或需要确认时通知</span>${tog(S.notify,'flip','notify')}</div>
      <div class="gr"><span class="t">语言</span><span class="v">简体中文</span></div></div>`;
    case 'models': return `<h2>模型</h2>
      <div class="glabel">AIdea</div><div class="group"><div class="gr">${mark('aidea')}<span class="t">${S.loggedIn?'林夏':'未登录'}</span>${S.loggedIn?`<button class="btn sm ghost" data-a="stab" data-v="account">账户</button>`:`<button class="btn sm pri" data-a="modal" data-v="login">登录</button>`}</div></div>
      <div class="glabel">我的模型<button class="btn sm ghost" data-a="modal" data-v="addmodel">${ic('plus','xs')}添加</button></div>
      <div class="group">${S.hasMine?`<div class="gr">${mark('openai')}<span class="t">OpenAI<small>GPT-5.2 mini</small></span>${tog(true,'tog')}</div><div class="gr">${mark('ollama')}<span class="t">Ollama<small>本机 · Qwen3 32B</small></span>${tog(true,'tog')}</div>`:`<div class="gr"><span class="t" style="color:var(--label3)">无</span></div>`}</div>
      <div class="glabel">本机 Agent</div><div class="group"><div class="gr">${mark('codex')}<span class="t">Codex<small>0.9.2</small></span>${tog(true,'tog')}</div><div class="gr">${mark('claude')}<span class="t">Claude Code<small>2.3.1</small></span>${tog(true,'tog')}</div><div class="gr" style="color:var(--label3)">${mark('custom')}<span class="t">Gemini CLI<small>未安装</small></span></div></div>
      <div class="glabel">默认</div><div class="group"><div class="gr"><span class="t">新对话</span><span class="v">Claude Sonnet 5.5</span>${ic('down','xs')}</div><div class="gr"><span class="t">思考</span><div class="seg2">${thinkOpts().map(k=>`<button data-a="setthink" data-v="${k}" class="${thinkNow()===k?'on':''}">${THINK[k].l}</button>`).join('')}</div></div></div>`;
    case 'perm': return `<h2>权限</h2>
      <div class="glabel">项目中默认</div><div class="group">${PERM_ORDER.map(k=>`<div class="gr" data-a="setperm" data-v="${k}" style="cursor:pointer">${ic(PERM[k].i,'s')}<span class="t">${PERM[k].l}<small>${PERM[k].d}</small></span>${S.perm===k?`<span style="color:var(--accent)">${ic('check','s')}</span>`:''}</div>`).join('')}</div>
      <div class="group"><div class="gr"><span class="t">沙盒<small>命令只能写入项目文件夹</small></span>${tog(S.sandbox,'flip','sandbox')}</div></div>
      <div class="glabel">始终允许</div><div class="group">${S.rules.length?S.rules.map((r,i)=>`<div class="gr">${ic('term','s')}<span class="t"><span style="font-family:var(--mono);font-size:12.5px">${esc(r.cmd)}</span><small>${esc(r.scope)}</small></span><button class="btn sm danger" data-a="rmrule" data-v="${i}">移除</button></div>`).join(''):`<div class="gr"><span class="t" style="color:var(--label3)">无</span></div>`}</div>`;
    case 'tools': return `<h2>工具</h2>
      <div class="glabel">内置</div><div class="group">${BUILTIN.map(b=>`<div class="gr">${ic(b.i,'s')}<span class="t">${b.name}</span>${tog(S.builtin[b.id],'flipb',b.id)}</div>`).join('')}</div>
      <div class="glabel">连接器<button class="btn sm ghost" data-a="toast" data-v="打开添加连接器">${ic('plus','xs')}添加</button></div><div class="group">${CONNECTORS.map(c=>`<div class="gr">${mark(c.id,'s')}<span class="t">${c.name}</span>${c.st==='login'?`<button class="btn sm">登录</button>`:tog(S.conn[c.id],'flipc',c.id)}</div>`).join('')}</div>
      <div class="glabel">Skills<button class="btn sm ghost" data-a="toast" data-v="选择 Skill 文件夹">${ic('plus','xs')}添加</button></div><div class="group">${SKILLS.map(s=>`<div class="gr">${ic('spark','s')}<span class="t">${s.name}</span>${tog(S.skill[s.id],'flips',s.id)}</div>`).join('')}</div>`;
    case 'phone': return `<h2>手机</h2>
      <div class="group"><div class="gr" style="padding:20px;gap:24px;align-items:center">${S.allowPhone?qrSvg():`<div class="qr" style="display:grid;place-items:center;color:#999;background:var(--fill2)">${ic('qr','l')}</div>`}
        <div class="t"><div style="font-size:16px;font-weight:650;margin-bottom:6px">用 iPhone 上的 AIdea 扫码</div><small style="font-size:13px;line-height:1.6">两台设备需要登录同一个 Tailscale 网络</small>
        <div style="display:flex;align-items:center;gap:6px;margin-top:14px;color:var(--label2)"><span class="dot g"></span>Tailscale · mac-mini</div></div></div>
        <div class="gr"><span class="t">允许手机连接</span>${tog(S.allowPhone,'flip','allowPhone')}</div></div>
      <div class="glabel">已连接</div><div class="group">${S.paired?`<div class="gr">${ic('phone','s')}<span class="t">林夏的 iPhone<small>2 分钟前</small></span><button class="btn sm danger" data-a="unpair">移除</button></div>`:`<div class="gr"><span class="t" style="color:var(--label3)">无</span></div>`}</div>`;
    case 'account': return S.loggedIn ? `<h2>账户</h2>
      <div class="group"><div class="gr"><span class="av" style="width:40px;height:40px;font-size:16px">林</span><span class="t" style="font-weight:600">林夏<small>lin***@example.com</small></span></div></div>
      <div class="group"><div class="gr"><span class="t">智慧果<small>本月已用 2,140</small></span><span style="font-size:20px;font-weight:650;font-variant-numeric:tabular-nums">1,280</span><button class="btn sm pri">充值</button></div><div class="gr" style="cursor:pointer"><span class="t">用量明细</span>${ic('right','xs')}</div></div>
      <div class="group"><div class="gr" data-a="logout" style="cursor:pointer;color:var(--critical)"><span class="t">退出登录</span></div></div>`
      : `<h2>账户</h2><div class="group"><div class="gr"><span class="t">未登录</span><button class="btn sm pri" data-a="modal" data-v="login">登录</button></div></div>`;
  }
  return '';
}
function qrSvg(){
  let seed = 7; const rnd = () => (seed = (seed*9301+49297)%233280)/233280;
  const n = 25, s = 144/n; let r = '';
  const finder = (x,y) => `<rect x="${x*s}" y="${y*s}" width="${7*s}" height="${7*s}" fill="#111"/><rect x="${(x+1)*s}" y="${(y+1)*s}" width="${5*s}" height="${5*s}" fill="#fff"/><rect x="${(x+2)*s}" y="${(y+2)*s}" width="${3*s}" height="${3*s}" fill="#111"/>`;
  for (let y=0;y<n;y++) for (let x=0;x<n;x++){
    if ((x<8&&y<8)||(x>n-9&&y<8)||(x<8&&y>n-9)) continue;
    if (rnd()>.52) r += `<rect x="${x*s}" y="${y*s}" width="${s+.2}" height="${s+.2}" fill="#111"/>`;
  }
  return `<div class="qr"><svg viewBox="0 0 144 144" width="144" height="144">${r}${finder(0,0)}${finder(n-7,0)}${finder(0,n-7)}<rect x="58" y="58" width="28" height="28" rx="6" fill="#fff"/><image href="${LOGO}" x="61" y="61" width="22" height="22"/></svg></div>`;
}

/* ================= iPhone ================= */
function renderPhone(){
  const pendingAny = allConvos().some(c=>runStatus(c.id)==='wait');
  let inner = '';
  if (S.view==='lock') inner = lockScreen();
  else if (S.view==='scan') inner = scanScreen();
  else if (S.view==='other') inner = otherApp();
  else {
    const c = S.convo && convo(S.convo);
    const running = c && runStatus(c.id)==='run';
    const top = c
      ? `<div class="ptop"><button class="ib" data-a="drawer">${ic('sidebar')}${pendingAny&&runStatus(c.id)!=='wait'?'<span class="dot" style="position:absolute;margin:-18px 0 0 18px"></span>':''}</button>
          <div style="text-align:center;min-width:0;flex:1;padding:0 8px"><div style="font-weight:650;font-size:16px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(c.title)}</div>${c.kind==='work'?`<div style="font-size:12px;color:var(--label3)">${proj(c.project).name} · Mac mini</div>`:''}</div>
          <button class="ib" data-a="new">${ic('compose')}</button></div>`
      : `<div class="ptop"><button class="ib" data-a="drawer">${ic('sidebar')}${pendingAny?'<span class="dot" style="position:absolute;margin:-18px 0 0 18px"></span>':''}</button><button class="ib" data-a="new">${ic('compose')}</button></div>`;
    let main;
    if (!c){
      const p = S.proj && proj(S.proj);
      main = `<div class="home">${p?`<div class="ptitle"><div class="pic">${ic('folder')}</div><div><h1 style="margin:0">${p.name}</h1><div style="color:var(--label3);font-size:13px">Mac mini</div></div></div>`:`<img class="logo" src="${LOGO}"><h1>有什么可以帮你？</h1>`}</div><div class="home-bot">${composer()}</div>`;
    } else {
      const off = c.kind==='work' && !S.macOnline;
      main = `<div class="scrollv" id="sv"><div class="thread">${off?`<div class="banner">${ic('wifiOff','s')}Mac mini 离线，显示的是 14:32 的内容</div>`:''}${threadHtml(c.id)}</div></div><div class="composer-dock">${off?offlineBar():composer({convo:c.id, running})}</div>`;
    }
    inner = `<div class="sbar"><span>9:41</span><span style="display:flex;gap:5px;align-items:center">${sigIcons()}</span></div>${top}<div class="pmain">${main}</div>
      ${S.drawer?phoneDrawer():''}${renderMenu()}${renderModal()}${S.psheet?phoneSheet():''}`;
  }
  return `<div class="phone"><div class="app touch screen ${S.dark&&S.view==='app'?'dark':''}" id="app">${S.view!=='lock'&&S.view!=='scan'?islandHtml():''}${inner}${S.toast?`<div class="toast glass">${ic('check','s')}${esc(S.toast)}</div>`:''}</div></div>`;
}
const sigIcons = () => `<svg width="18" height="12" viewBox="0 0 18 12"><rect x="0" y="8" width="3" height="4" rx="1" fill="currentColor"/><rect x="5" y="5" width="3" height="7" rx="1" fill="currentColor"/><rect x="10" y="2.5" width="3" height="9.5" rx="1" fill="currentColor"/><rect x="15" y="0" width="3" height="12" rx="1" fill="currentColor"/></svg><svg width="26" height="13" viewBox="0 0 26 13"><rect x=".5" y=".5" width="22" height="12" rx="3.5" fill="none" stroke="currentColor" opacity=".4"/><rect x="2" y="2" width="17" height="9" rx="2" fill="currentColor"/><rect x="23.5" y="4" width="1.8" height="5" rx="1" fill="currentColor" opacity=".4"/></svg>`;
function islandHtml(){
  if (S.view!=='other') return `<div class="island"></div>`;
  const r = S.runs.t_fix; const wait = r && r.pending!==null;
  return `<div class="island wide"><img src="${LOGO}" style="width:20px;height:20px"><span style="font-size:13px;font-weight:600;color:${wait?'#FF9F0A':'#fff'}">${wait?'等你确认':'<span class="spin" style="border-color:rgba(255,255,255,.25);border-top-color:#fff;display:inline-block;vertical-align:-1px"></span>'}</span></div>`;
}
function phoneDrawer(){
  const conv = allConvos();
  let h = `<div class="search" style="margin:0 6px 8px;height:38px;border-radius:12px;background:var(--fill2);display:flex;align-items:center;gap:8px;padding:0 12px;color:var(--label3);font-size:16px">${ic('search','s')}搜索</div>
    <div class="row" data-a="new">${ic('compose','s')}<span class="t">新对话</span></div>`;
  h += `<div style="flex:1;overflow:auto">`;
  if (S.paired){
    h += `<div class="sec"><span style="display:flex;align-items:center;gap:6px">${ic('monitor','xs')}Mac mini</span><span class="dot ${S.macOnline?'g':'gray'}"></span></div>`;
    PROJECTS.forEach(p=>{
      const tasks = conv.filter(c=>c.kind==='work'&&c.project===p.id);
      h += `<div class="row" data-a="proj" data-v="${p.id}"><span class="ic">${ic('folder','s')}</span><span class="t">${p.name}</span></div>`;
      if (S.exp[p.id]) tasks.slice(0,3).forEach(t=>{ h += `<div class="row sub ${S.convo===t.id?'on':''}" data-a="open" data-v="${t.id}"><span class="t">${esc(t.title)}</span>${statusIcon(t.id)}</div>`; });
    });
  } else {
    h += `<div class="sec"><span>电脑</span></div><div class="row" data-a="scan">${ic('qr','s')}<span class="t">连接电脑</span></div>`;
  }
  h += `<div class="sec"><span>对话</span></div>`;
  conv.filter(c=>c.kind==='chat').slice(0,6).forEach(c=>{ h += `<div class="row ${S.convo===c.id?'on':''}" data-a="open" data-v="${c.id}"><span class="t">${esc(c.title)}</span></div>`; });
  h += `</div><div class="row" style="height:52px;border-top:.5px solid var(--sep);border-radius:0;margin-top:6px" data-a="psheet" data-v="settings"><span class="av">林</span><span class="t" style="font-weight:600">林夏</span>${ic('gear','s')}</div>`;
  return `<div class="drawer"><div class="pane fade">${h}</div><div class="rest" data-a="drawer"></div></div>`;
}
function phoneSheet(){
  if (S.psheet==='settings') return `<div class="pscrim" data-a="psheet"></div><div class="psheet fade"><div class="grab"></div><h2>设置</h2>
    <div class="glabel">电脑</div><div class="group">${S.paired?`<div class="gr">${ic('monitor','s')}<span class="t">Mac mini<small>${S.macOnline?'在线':'离线'}</small></span><span class="dot ${S.macOnline?'g':'gray'}"></span></div>`:''}<div class="gr" data-a="scan" style="cursor:pointer;color:var(--accent)">${ic('qr','s')}<span class="t">连接电脑</span></div></div>
    <div class="group"><div class="gr" data-a="settingsP" data-v="models">${ic('box','s')}<span class="t">模型</span>${ic('right','xs')}</div><div class="gr">${ic('bell','s')}<span class="t">通知</span>${tog(S.notify,'flip','notify')}</div><div class="gr">${ic('user','s')}<span class="t">账户</span>${ic('right','xs')}</div></div></div>`;
  return '';
}
function lockScreen(){
  const r = S.runs.t_fix; const wait = r && r.pending!==null; const ev = wait && r.events[r.pending];
  const done = r && r.finished;
  return `<div class="lock"><div class="sbar" style="width:100%;color:#fff"><span></span><span style="display:flex;gap:5px;align-items:center">${sigIcons()}</span></div>
    <div class="time">9:41</div><div class="date">12月21日 星期一</div>
    <div style="margin-top:auto;display:flex;flex-direction:column;align-items:center">
    ${done?`<div class="notif fade"><img src="${LOGO}"><div><div class="t">修复 date_test 里失败的测试</div><div class="s">已完成 · 18 个测试通过</div></div></div>`:''}
    <div class="la fade"><div class="hd"><img src="${LOGO}" style="width:18px;height:18px;border-radius:5px">aidea-mobile · Mac mini<span style="margin-left:auto">${wait?'':done?'✓':'<span class="spin" style="display:inline-block;border-color:rgba(255,255,255,.25);border-top-color:#fff"></span>'}</span></div>
      <div class="tt">${done?'已完成':wait?(ev.k==='cmd'?'运行命令？':'修改文件？'):'修复测试中'}</div>
      <div class="cm">${wait?(ev.k==='cmd'?esc(ev.cmd):ev.file):done?'1 个文件已修改':nextLabel(r?.events[r?.i])}</div>
      ${wait?`<div class="bt"><button data-a="deny" data-v="t_fix">拒绝</button><button class="p" data-a="allow" data-v="t_fix">允许</button></div>`:''}
    </div></div>
    <div style="width:134px;height:5px;border-radius:3px;background:#fff;margin:6px 0 8px"></div></div>`;
}
function scanScreen(){
  return `<div class="cam"><button class="ib" data-a="closescan" style="position:absolute;top:56px;left:16px;color:#fff;background:rgba(255,255,255,.15)">${ic('x')}</button>
    <div class="frame">${S.scanned?`<div style="position:absolute;inset:0;display:grid;place-items:center"><div style="width:120px;height:120px;border-radius:30px;background:rgba(48,209,88,.9);display:grid;place-items:center">${ic('check','l')}</div></div>`:`<div style="position:absolute;inset:40px;opacity:.9">${qrSvg().replace('class="qr"','class="qr" style="width:160px;height:160px;padding:8px"')}</div>`}</div>
    <div style="margin-top:36px;font-size:17px;font-weight:600">${S.scanned?'已连接 Mac mini':'扫描电脑上的二维码'}</div>
    ${S.scanned?'':`<div style="margin-top:8px;font-size:14px;opacity:.6">AIdea 设置 › 手机</div>`}</div>`;
}
function otherApp(){
  return `<div class="sbar"><span>9:41</span><span style="display:flex;gap:5px;align-items:center">${sigIcons()}</span></div>
    <div style="flex:1;background:linear-gradient(180deg,#F2F2F7,#E5E5EA);display:flex;flex-direction:column;padding:20px">
      <div style="font-size:30px;font-weight:700;margin:20px 0 16px;color:#111">备忘录</div>
      ${['周一例会','京都行程清单','采购','读书笔记'].map(t=>`<div style="background:#fff;border-radius:12px;padding:14px;margin-bottom:8px;color:#111;font-size:16px">${t}</div>`).join('')}
      <div style="margin-top:auto;text-align:center"><button class="btn" data-a="backapp">回到 AIdea</button></div>
    </div>`;
}

/* ================= scenes ================= */
const SCENES = [
  ['mac', 'home', 'Mac · 新对话'],
  ['mac', 'homeproj', 'Mac · 在项目中开始'],
  ['mac', 'work', 'Mac · 项目任务（可交互：按权限运行）'],
  ['mac', 'workdone', 'Mac · 任务完成与改动'],
  ['mac', 'codex', 'Mac · 交给 Codex'],
  ['mac', 'chatimg', 'Mac · 对话：生成图片'],
  ['mac', 'chatmcp', 'Mac · 对话：连接器'],
  ['mac', 'menumodel', 'Mac · 选择模型'],
  ['mac', 'menuthink', 'Mac · 思考'],
  ['mac', 'menuperm', 'Mac · 权限'],
  ['mac', 'onboard', 'Mac · 首次使用'],
  ['mac', 'addmodel', 'Mac · 添加模型'],
  ['mac', 'setmodels', 'Mac · 设置 › 模型'],
  ['mac', 'setperm', 'Mac · 设置 › 权限'],
  ['mac', 'settools', 'Mac · 设置 › 工具'],
  ['mac', 'setphone', 'Mac · 设置 › 手机'],
  ['phone', 'phome', 'iPhone · 新对话'],
  ['phone', 'pdrawer', 'iPhone · 侧栏（电脑与项目）'],
  ['phone', 'pproject', 'iPhone · 选择项目'],
  ['phone', 'pwork', 'iPhone · 远程任务等你确认'],
  ['phone', 'pmodel', 'iPhone · 模型与思考'],
  ['phone', 'pother', 'iPhone · 切到其他 App（灵动岛）'],
  ['phone', 'plock', 'iPhone · 锁屏实时活动'],
  ['phone', 'pscan', 'iPhone · 扫码连接电脑'],
  ['phone', 'poffline', 'iPhone · 电脑离线'],
];
function primeFix(pendingAt){ // run t_fix to a pending approval instantly
  const r = {text:'修复 date_test 里失败的测试', perm:'ask', events:buildEvents('ask'), i:0, log:[], pending:null, finished:false};
  while (r.i < pendingAt){ r.log.push({ev:r.events[r.i], st:'done'}); r.i++; }
  r.pending = pendingAt; S.runs.t_fix = r;
}
function primeDone(id){
  const r = {text:'修复 date_test 里失败的测试', perm:'ask', events:buildEvents('ask'), i:0, log:[], pending:null, finished:true};
  r.events.forEach(ev=>r.log.push({ev, st:'done'})); r.i = r.events.length; S.runs[id] = r; convo(id).status='done';
}
function setScene(name){
  clearTimers();
  const dark = S.dark; CONVOS.forEach(c=>{ if (c.id==='t_fix') c.status='run'; });
  S = DEF(); S.dark = dark; S.scene = name;
  const dev = SCENES.find(s=>s[1]===name)[0]; S.device = dev;
  switch(name){
    case 'homeproj': S.proj = 'aidea'; break;
    case 'work': S.convo='t_fix'; S.runs.t_fix=null; delete S.runs.t_fix; startRun('t_fix','修复 date_test 里失败的测试', 'ask'); break;
    case 'workdone': S.convo='t_fix'; primeDone('t_fix'); S.panel=true; S.pfile='lib/utils/date.dart'; break;
    case 'codex': S.convo='t_codex'; S.open.cxr=true; break;
    case 'chatimg': S.convo='c_cover'; break;
    case 'chatmcp': S.convo='c_issue'; S.open.is1=true; break;
    case 'menumodel': S.menu='model'; break;
    case 'menuthink': S.draft='把这份季度数据整理成三条结论'; S.menu='think'; break;
    case 'menuperm': S.proj='aidea'; S.draft='把 date.dart 的时区处理改成 UTC'; S.menu='perm'; S.mpos={right:150, bottom:470}; break;
    case 'onboard': S.loggedIn=false; S.hasMine=false; S.model=null; S.modal='onboard'; break;
    case 'addmodel': S.modal='addmodel'; break;
    case 'setmodels': S.modal='settings'; S.stab='models'; break;
    case 'setperm': S.modal='settings'; S.stab='perm'; S.rules.push({cmd:'flutter test', scope:'aidea-mobile'}); break;
    case 'settools': S.modal='settings'; S.stab='tools'; break;
    case 'setphone': S.modal='settings'; S.stab='phone'; break;
    case 'pdrawer': primeFix(2); S.drawer=true; break;
    case 'pproject': S.menu='project'; break;
    case 'pwork': S.convo='t_fix'; primeFix(2); break;
    case 'pmodel': S.convo='c_kyoto'; S.menu='think'; break;
    case 'pother': S.view='other'; primeFix(2); break;
    case 'plock': S.view='lock'; primeFix(2); break;
    case 'pscan': S.view='scan'; S.paired=false; later(()=>{ S.scanned=true; render(); later(()=>{ S.view='app'; S.paired=true; S.drawer=true; S.scanned=false; render(); }, 1200); }, 1800); break;
    case 'poffline': S.convo='t_fix'; primeDone('t_fix'); S.macOnline=false; break;
  }
  render(); syncBar();
}

/* ================= events ================= */
function toast(t){ S.toast=t; render(); later(()=>{ S.toast=null; render(); }, 1600); }
function send(){
  const text = S.draft.trim(); if (!text) return;
  const cur = S.convo && convo(S.convo);
  if (cur){
    const r = S.runs[cur.id];
    if (r && !r.finished){ r.log.push({ev:{k:'steer', text}, st:'done'}); S.draft=''; render(); return; }
    toast('原型：已发送'); S.draft=''; return;
  }
  if (!model()){ S.modal='onboard'; render(); return; }
  const id = 'n'+Date.now();
  if (S.proj){
    S.extra.unshift({id, kind:'work', project:S.proj, title:text.slice(0,24), status:'run', when:'刚刚'});
    S.exp[S.proj] = true; S.convo = id; startRun(id, text, S.perm);
  } else {
    S.extra.unshift({id, kind:'chat', title:text.slice(0,18), status:'run'});
    S.chats[id] = {text, stage:0, mode:S.mode}; S.convo = id;
    later(()=>{ S.chats[id].stage=1; convo(id).status='done'; render(); }, 1500);
  }
  S.draft=''; S.mode=null; S.attach=[]; render();
}
function place(el){
  const app = document.getElementById('app'); const ar = app.getBoundingClientRect(), r = el.getBoundingClientRect();
  const k = ar.width / app.offsetWidth;
  const pos = {};
  const midX = (r.left + r.width/2 - ar.left)/k;
  if (midX > app.offsetWidth*0.55) pos.right = Math.max(8, (ar.right - r.right)/k); else pos.x = Math.max(8, (r.left - ar.left)/k);
  if ((r.top - ar.top)/k > app.offsetHeight*0.5) pos.bottom = (ar.bottom - r.top)/k + 6; else pos.y = (r.bottom - ar.top)/k + 6;
  return pos;
}
document.addEventListener('click', e => {
  const el = e.target.closest('[data-a]'); if (!el) return;
  const a = el.dataset.a, v = el.dataset.v;
  if (a!=='closemodal-bg') e.stopPropagation();
  switch(a){
    case 'menu': S.menu = S.menu===v ? null : v; S.mpos = touch()?null:place(el); break;
    case 'close': S.menu=null; break;
    case 'setmodel':
      S.model=v;
      S.menu=thinkOpts().length>1?'think':null;
      break;
    case 'resetDepth': updateDepth(Math.max(0,thinkOpts().indexOf('think'))); return;
    case 'setthink': S.think=v; S.menu=null; break;
    case 'setperm': S.perm=v; S.menu=null; break;
    case 'setproj': S.proj=v||null; S.menu=null; if (touch()) S.convo=null; break;
    case 'clearproj': S.proj=null; S.menu=null; break;
    case 'setmode': S.mode=v; S.menu=null; break;
    case 'clearmode': S.mode=null; break;
    case 'attach': S.attach.push(['季度数据.xlsx','合同.pdf','IMG_2031.jpg'][S.attach.length%3]); S.menu=null; break;
    case 'unattach': S.attach = S.attach.filter(x=>x!==v); break;
    case 'insert': S.draft = (S.draft.replace(/@$/,'') + v); S.menu = v==='@' ? 'at' : null; break;
    case 'conn': S.conn[v]=!S.conn[v]; break;
    case 'new': S.convo=null; S.proj=null; S.drawer=false; S.panel=null; break;
    case 'open': S.convo=v; S.drawer=false; S.panel=null; break;
    case 'proj': S.exp[v]=!S.exp[v]; break;
    case 'toggle': S.open[v]=!S.open[v]; break;
    case 'send': send(); return;
    case 'stop': { const r = S.runs[S.convo]; if (r){ r.finished=true; r.stopped=true; r.pending=null; r.log.push({ev:{k:'stopped'},st:'done'}); clearTimers(); } break; }
    case 'allow': S.menu=null; decide(v, true, 'once'); return;
    case 'allowp': S.menu=null; decide(v, true, 'project'); return;
    case 'allowt': S.menu=null; decide(v, true, 'task'); return;
    case 'deny': S.menu=null; decide(v, false); return;
    case 'execplan': { const id=S.convo; const text=S.runs[id].text; S.perm='edit'; startRun(id, text, 'edit'); break; }
    case 'panel': S.panel=true; S.pfile=v; break;
    case 'closepanel': S.panel=null; break;
    case 'settings': S.modal='settings'; S.stab=v||'general'; S.menu=null; if (touch()){ S.modal=null; S.psheet='settings'; } break;
    case 'settingsP': S.psheet=null; S.device='mac'; S.modal='settings'; S.stab=v; syncBar(); break;
    case 'stab': S.stab=v; break;
    case 'modal': S.modal=v; S.menu=null; break;
    case 'closemodal': S.modal=null; break;
    case 'closemodal-bg': if (e.target===el){ S.modal=null; } else return; break;
    case 'theme': S.dark = v==='dark'; syncBar(); break;
    case 'flip': S[v]=!S[v]; break;
    case 'flipb': S.builtin[v]=!S.builtin[v]; break;
    case 'flipc': S.conn[v]=!S.conn[v]; break;
    case 'flips': S.skill[v]=!S.skill[v]; break;
    case 'tog': el.classList.toggle('on'); return;
    case 'rmrule': S.rules.splice(+v,1); break;
    case 'unpair': S.paired=false; break;
    case 'pastekey': S[v==='ob'?'ob':'add'].key='sk-proj-••••••••••••3F9a'; break;
    case 'prov': S.add.prov=v; if (v!=='ollama'&&v!=='custom') S.add.key=''; break;
    case 'addmodeldone': S.modal=null; S.hasMine=true; S.add={key:'',prov:null}; toast('已添加 OpenAI'); return;
    case 'obdone': S.modal=null; S.hasMine=true; S.model='my-gpt'; toast('已连接 OpenAI'); return;
    case 'useagent': S.modal=null; S.model=v; toast('已使用 Claude Code'); return;
    case 'login': S.loggedIn=true; S.modal=null; if (!S.model) S.model='sonnet'; toast('已登录'); return;
    case 'logout': S.loggedIn=false; S.menu=null; S.modal=null; if (model()?.g==='cloud') S.model = S.hasMine?'my-gpt':'claude'; break;
    case 'toast': S.menu=null; toast(v); return;
    case 'drawer': S.drawer=!S.drawer; break;
    case 'psheet': S.psheet = S.psheet ? null : v; S.drawer=false; break;
    case 'scan': S.psheet=null; S.drawer=false; S.view='scan'; S.scanned=false; render(); later(()=>{ S.scanned=true; render(); later(()=>{ S.view='app'; S.paired=true; S.drawer=true; S.scanned=false; render(); }, 1100); }, 1500); return;
    case 'closescan': clearTimers(); S.view='app'; break;
    case 'reconnect': S.macOnline=true; toast('已重新连接'); return;
    case 'backapp': S.view='app'; S.convo='t_fix'; break;
  }
  render();
});
document.addEventListener('input', e => {
  if (e.target.id==='modelSearch'){
    const query=e.target.value.trim().toLowerCase();
    document.querySelectorAll('[data-a="setmodel"]').forEach(row=>{
      row.style.display=row.textContent.toLowerCase().includes(query)?'':'none';
    });
    document.querySelectorAll('.menu .mh').forEach(h=>h.style.display=query?'none':'');
    return;
  }
  if (e.target.id==='depth'){
    updateDepth(Number(e.target.value));
    return;
  }
  if (e.target.id==='ta'){
    const before = S.draft; S.draft = e.target.value;
    if (S.draft.endsWith('@') && !before.endsWith('@')){ S.menu='at'; S.mpos = touch()?null:place(e.target); render(); return; }
    const has = S.draft.trim().length>0;
    if (!!before.trim() !== has) render();
  }
  if (e.target.id==='keyin'){ const k = e.target.dataset.k; S[k==='ob'?'ob':'add'].key = e.target.value; if (e.target.value.length===4 || e.target.value.length===3) render(); }
});
document.addEventListener('keydown', e => {
  if (e.key==='Escape' && S.menu==='model' && thinkOpts().length>1){ S.menu='think'; render(); return; }
  if (e.key==='Escape'){ if (S.menu) S.menu=null; else if (S.modal) S.modal=null; else if (S.panel) S.panel=null; render(); return; }
  if (e.target.id==='ta' && e.key==='Enter' && !e.shiftKey && !e.isComposing){ e.preventDefault(); send(); return; }
  if (e.key==='Tab' && e.shiftKey){ const c = S.convo && convo(S.convo); if (S.proj || c?.kind==='work'){ e.preventDefault(); S.perm = PERM_ORDER[(PERM_ORDER.indexOf(S.perm)+1)%4]; render(); } }
});

/* ================= render / fit ================= */
function render(){
  const ta = document.getElementById('ta'); const focused = ta && document.activeElement===ta;
  const kin = document.getElementById('keyin'); const kf = kin && document.activeElement===kin;
  const sv = document.getElementById('sv'); const atBottom = sv && (sv.scrollHeight - sv.scrollTop - sv.clientHeight < 60); const st = sv && sv.scrollTop;
  document.getElementById('fit').innerHTML = S.device==='mac' ? renderMac() : renderPhone();
  document.body.classList.toggle('dk', S.dark);
  const nsv = document.getElementById('sv'); if (nsv){ nsv.scrollTop = (atBottom || st==null) ? nsv.scrollHeight : st; }
  const nta = document.getElementById('ta'); if (nta){ if (focused){ nta.focus(); nta.setSelectionRange(nta.value.length, nta.value.length); } }
  const nk = document.getElementById('keyin'); if (nk && kf){ nk.focus(); nk.setSelectionRange(nk.value.length, nk.value.length); }
  fit();
  if (!touch() && ['model','think'].includes(S.menu)){
    // Both layers stay anchored to the composer, even after a model change.
    const anchor=document.querySelector('.picker'), menu=document.querySelector('#app .menu');
    if(anchor && menu){
      const pos=place(anchor);
      menu.style.cssText='width:'+(S.menu==='model'?280:268)+'px;overflow:auto';
      const app=document.getElementById('app');
      const edge=pos.right??Math.max(8,app.offsetWidth-pos.x-anchor.offsetWidth);
      const gap=S.menu==='think'?(menu.offsetWidth-anchor.offsetWidth)/2:0;
      menu.style.right=Math.max(8,Math.min(edge-gap,app.offsetWidth-menu.offsetWidth-8))+'px';
      const box=anchor.getBoundingClientRect(), bounds=app.getBoundingClientRect();
      const scale=bounds.width/app.offsetWidth;
      const offset=(bounds.bottom-box.top)/scale+8;
      menu.style.bottom=offset+'px';
      menu.style.maxHeight=(app.offsetHeight-offset-10)+'px';
    }
  }
}
function fit(){
  const st = document.getElementById('stage'), f = document.getElementById('fit');
  const w = S.device==='mac' ? 1280 : 393, h = S.device==='mac' ? 800 : 852;
  const k = Math.min(1, (st.clientWidth-40)/w, (st.clientHeight-30)/h);
  f.style.transform = `scale(${k})`;
}
function syncBar(){
  document.querySelectorAll('#dev button').forEach(b=>b.classList.toggle('on', b.dataset.d===S.device));
  document.querySelectorAll('#thm button').forEach(b=>b.classList.toggle('on', (b.dataset.t==='dark')===S.dark));
  const sel = document.getElementById('scene'); sel.value = S.scene;
}
function initBar(){
  const sel = document.getElementById('scene');
  sel.innerHTML = SCENES.map(s=>`<option value="${s[1]}">${s[2]}</option>`).join('');
  sel.onchange = () => setScene(sel.value);
  document.querySelectorAll('#dev button').forEach(b=>b.onclick = e => { e.stopPropagation(); setScene(b.dataset.d==='mac'?'home':'phome'); });
  document.querySelectorAll('#thm button').forEach(b=>b.onclick = e => { e.stopPropagation(); S.dark = b.dataset.t==='dark'; render(); syncBar(); });
  window.addEventListener('resize', fit);
  const q = new URLSearchParams(location.search);
  if (q.get('dark')==='1') S.dark = true;
  setScene(q.get('s') || 'home');
}
initBar();
