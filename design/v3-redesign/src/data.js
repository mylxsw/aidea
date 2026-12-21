/* ---------- icons ---------- */
const ICONS = {
  plus:'<path d="M12 5v14M5 12h14"/>',
  folder:'<path d="M3 7.5A1.5 1.5 0 0 1 4.5 6H9l2 2h8.5A1.5 1.5 0 0 1 21 9.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5z"/>',
  folderPlus:'<path d="M3 7.5A1.5 1.5 0 0 1 4.5 6H9l2 2h8.5A1.5 1.5 0 0 1 21 9.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5z"/><path d="M12 11v5M9.5 13.5h5"/>',
  down:'<path d="m6 9 6 6 6-6"/>',
  right:'<path d="m9 6 6 6-6 6"/>',
  left:'<path d="m15 6-6 6 6 6"/>',
  up:'<path d="M12 19V5M6 11l6-6 6 6"/>',
  stop:'<rect x="7" y="7" width="10" height="10" rx="2" fill="currentColor" stroke="none"/>',
  mic:'<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/>',
  sidebar:'<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9 4v16"/>',
  compose:'<path d="M12 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-6"/><path d="M18.4 3.6a1.9 1.9 0 0 1 2.7 2.7L13 14.4 9.5 15l.6-3.5z"/>',
  search:'<circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/>',
  gear:'<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
  fast:'<path d="M13 3 5 13.5h6L10 21l8-10.5h-6z"/>',
  think:'<path d="M9 18h6M10 21h4"/><path d="M12 3a6 6 0 0 0-3.6 10.8c.5.4.8 1 .8 1.7V16h5.6v-.5c0-.7.3-1.3.8-1.7A6 6 0 0 0 12 3z"/>',
  deep:'<path d="M9 18h6M10 21h4"/><path d="M12 3a6 6 0 0 0-3.6 10.8c.5.4.8 1 .8 1.7V16h5.6v-.5c0-.7.3-1.3.8-1.7A6 6 0 0 0 12 3z"/><path d="M12 6.5v3l2 1.5"/>',
  shield:'<path d="M12 3 5 6v5.5c0 4.3 3 7.9 7 9.5 4-1.6 7-5.2 7-9.5V6z"/>',
  shieldCheck:'<path d="M12 3 5 6v5.5c0 4.3 3 7.9 7 9.5 4-1.6 7-5.2 7-9.5V6z"/><path d="m9 12 2 2 4-4"/>',
  pencil:'<path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L8 18l-4 1 1-4z"/>',
  map:'<path d="M9 4 3 6.5v13.5L9 17.5l6 2.5 6-2.5V4l-6 2.5z"/><path d="M9 4v13.5M15 6.5V20"/>',
  unlock:'<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7.5a4 4 0 0 1 7.7-1.5"/>',
  lock:'<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7.5a4 4 0 0 1 8 0V11"/>',
  check:'<path d="m5 12.5 4.5 4.5L19 7.5"/>',
  checkC:'<circle cx="12" cy="12" r="9"/><path d="m8 12.5 3 3 5-6"/>',
  x:'<path d="M6 6l12 12M18 6 6 18"/>',
  xC:'<circle cx="12" cy="12" r="9"/><path d="m9 9 6 6M15 9l-6 6"/>',
  at:'<circle cx="12" cy="12" r="4"/><path d="M16 8v5a3 3 0 0 0 6 0v-1a10 10 0 1 0-4 8"/>',
  clip:'<path d="m20 11.5-8.2 8.2a5 5 0 0 1-7.1-7.1L13 4.3a3.3 3.3 0 0 1 4.7 4.7l-8.3 8.3a1.7 1.7 0 0 1-2.4-2.4l7.6-7.6"/>',
  image:'<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="1.8"/><path d="m4 18 5.5-5.5 4 4 2.5-2.5 4 4"/>',
  video:'<rect x="3" y="6" width="13" height="12" rx="2.5"/><path d="m16 10.5 5-3v9l-5-3"/>',
  plug:'<path d="M9 3v5M15 3v5M6.5 8h11v3a5.5 5.5 0 0 1-11 0zM12 16.5V21"/>',
  spark:'<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z"/><path d="M19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"/>',
  term:'<rect x="3" y="4" width="18" height="16" rx="3"/><path d="m7 9 3 3-3 3M13 15h4"/>',
  file:'<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/>',
  diff:'<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5M9 13h6M12 10v6M9 18h6"/>',
  dots:'<circle cx="5.5" cy="12" r="1.3" fill="currentColor"/><circle cx="12" cy="12" r="1.3" fill="currentColor"/><circle cx="18.5" cy="12" r="1.3" fill="currentColor"/>',
  copy:'<rect x="8" y="8" width="12" height="12" rx="2.5"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>',
  retry:'<path d="M20 11a8 8 0 1 0-2.3 5.7"/><path d="M20 5v6h-6"/>',
  dl:'<path d="M12 4v11M7 10.5l5 5 5-5M5 20h14"/>',
  phone:'<rect x="7" y="3" width="10" height="18" rx="2.5"/><path d="M11 18h2"/>',
  monitor:'<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>',
  laptop:'<rect x="5" y="5" width="14" height="10" rx="1.5"/><path d="M3 19h18"/>',
  qr:'<rect x="4" y="4" width="6" height="6" rx="1"/><rect x="14" y="4" width="6" height="6" rx="1"/><rect x="4" y="14" width="6" height="6" rx="1"/><path d="M14 14h2v2M20 14v2M14 20h6M18 18h2"/>',
  wifiOff:'<path d="M2 2l20 20M8.5 16.5a5 5 0 0 1 7 0M5 13a10 10 0 0 1 5-2.7M12 20h.01M19 13a10 10 0 0 0-2.4-1.7M2 8.8A15 15 0 0 1 6.7 6M22 8.8A15 15 0 0 0 11 5"/>',
  user:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
  logout:'<path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l-5-5 5-5M5 12h11"/>',
  key:'<circle cx="8" cy="15" r="4"/><path d="m11 12 9-9M17 6l3 3M15 8l2 2"/>',
  agent:'<rect x="4" y="7" width="16" height="12" rx="3"/><path d="M12 3v4M9 12v1.5M15 12v1.5M2 13h2M20 13h2"/>',
  globe:'<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>',
  trash:'<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>',
  bell:'<path d="M6 16V11a6 6 0 0 1 12 0v5l2 2H4z"/><path d="M10 21h4"/>',
  sun:'<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
  camera:'<path d="M4 8h3l2-3h6l2 3h3a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V9a1 1 0 0 1 1-1z"/><circle cx="12" cy="13.5" r="3.5"/>',
  ext:'<path d="M14 4h6v6M20 4l-9 9M18 14v4a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4"/>',
  box:'<path d="M21 8 12 3 3 8v8l9 5 9-5z"/><path d="M3 8l9 5 9-5M12 13v8"/>',
  cloud:'<path d="M7 18a4.5 4.5 0 0 1-.6-9A6 6 0 0 1 18 9.5a4.3 4.3 0 0 1-.5 8.5z"/>',
  eye:'<path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
  paste:'<rect x="6" y="4" width="12" height="17" rx="2"/><path d="M9 4V3h6v1"/>',
  list:'<path d="M9 6h11M9 12h11M9 18h11M4 6h.01M4 12h.01M4 18h.01"/>',
  play:'<path d="M7 4.5v15l12-7.5z"/>',
  ok:'<circle cx="12" cy="12" r="9" fill="currentColor" stroke="none"/><path d="m8 12.5 3 3 5-6" stroke="#fff"/>',
};
const ic = (n, c='') => `<svg class="i ${c}" viewBox="0 0 24 24">${ICONS[n]||''}</svg>`;

/* ---------- product data ---------- */
const MARK = {
  aidea:{c:'linear-gradient(140deg,#F08A4B,#C2410C)',l:'Ai'},
  anthropic:{c:'#C96442',l:'A'}, openai:{c:'#0F8F6F',l:'O'}, google:{c:'#3B78E7',l:'G'},
  deepseek:{c:'#4D6BFE',l:'D'}, qwen:{c:'#6A4BE0',l:'Q'}, ollama:{c:'#2B2B2E',l:'Ol'},
  openrouter:{c:'#64748B',l:'R'}, custom:{c:'#8E8E93',l:'+'},
  codex:{c:'#111111',l:'Cx'}, claude:{c:'#D97757',l:'C'},
  github:{c:'#24292F',l:'GH'}, notion:{c:'#37352F',l:'N'}, cal:{c:'#E5484D',l:'31'},
};
const mark = (k, s='') => { const m = MARK[k]||MARK.custom; return `<span class="mark ${s}" style="background:${m.c}">${m.l}</span>`; };

// Illustrative capability sets for the offline picker.
const MODELS = [
  {id:'sonnet', g:'cloud', p:'anthropic', name:'Claude Sonnet 5.5', vision:true, think:['fast','think','deep','extra','max']},
  {id:'gpt', g:'cloud', p:'openai', name:'GPT-5.2', vision:true, think:['fast','think','deep']},
  {id:'gemini', g:'cloud', p:'google', name:'Gemini 3 Pro', vision:true, think:['fast','think','deep']},
  {id:'ds', g:'cloud', p:'deepseek', name:'DeepSeek V4', think:['fast','think']},
  {id:'my-gpt', g:'mine', p:'openai', name:'GPT-5.2 mini', think:['fast','think','deep']},
  {id:'qwen', g:'mine', p:'ollama', name:'Qwen3 32B', think:[] , local:true},
  {id:'codex', g:'agent', p:'codex', name:'Codex', think:['fast','think','deep']},
  {id:'claude', g:'agent', p:'claude', name:'Claude Code', think:['fast','think','deep']},
];
const THINK = {
  fast:{l:'轻度', hint:'最快，适合简单问题'},
  think:{l:'中等', hint:'速度与深度均衡'},
  deep:{l:'高', hint:'思考更充分，适合复杂问题'},
  extra:{l:'超高', hint:'深入推理，更慢，消耗更多积分'},
  max:{l:'极致', hint:'最大推理深度，最慢，消耗最多积分'},
};
// Harness permission modes: default / acceptEdits / plan / bypassPermissions
const PERM = {
  ask:{l:'询问', i:'shield', d:'修改和命令前询问'},
  edit:{l:'自动编辑', i:'pencil', d:'直接修改文件，命令前询问'},
  plan:{l:'仅规划', i:'map', d:'只读，给出方案'},
  full:{l:'完全访问', i:'unlock', d:'不再询问'},
};
const PERM_ORDER = ['ask','edit','plan','full'];

const COMPUTERS = [
  {id:'local', name:'本机', online:true},
];
const PROJECTS = [
  {id:'aidea', name:'aidea-mobile', path:'~/Work/aidea-mobile', host:'Mac mini'},
  {id:'photos', name:'照片整理', path:'~/Pictures/照片整理', host:'Mac mini'},
  {id:'finance', name:'2025 财务', path:'~/Documents/财务/2025', host:'Mac mini'},
];
const REMOTE = [ // seen from iPhone
  {id:'macmini', name:'Mac mini', online:true, projects:['aidea','photos','finance']},
  {id:'mbp', name:'MacBook Pro', online:false, projects:[]},
];

// conversations. kind: chat | work
const CONVOS = [
  {id:'t_fix', kind:'work', project:'aidea', title:'修复 date_test 里失败的测试', status:'run', when:'刚刚'},
  {id:'t_codex', kind:'work', project:'aidea', title:'给 DateRange 补单元测试', status:'done', when:'1 小时前'},
  {id:'t_pr', kind:'work', project:'aidea', title:'检查 PR #182 的改动', status:'done', when:'昨天'},
  {id:'t_rename', kind:'work', project:'photos', title:'按拍摄日期重命名京都照片', status:'done', when:'周一'},
  {id:'c_cover', kind:'chat', title:'周报封面图', status:'done'},
  {id:'c_issue', kind:'chat', title:'我名下的 GitHub issue', status:'done'},
  {id:'c_kyoto', kind:'chat', title:'京都 5 日行程', status:'done'},
  {id:'c_laptop', kind:'chat', title:'出差笔记本怎么选', status:'done'},
  {id:'c_http3', kind:'chat', title:'HTTP/3 的 0-RTT 风险', status:'done'},
];

const SKILLS = [
  {id:'weekly', name:'周报', on:true},
  {id:'contract', name:'合同审阅', on:true},
  {id:'pdf', name:'PDF 处理', on:true},
];
const CONNECTORS = [
  {id:'github', name:'GitHub', on:true, st:'ok'},
  {id:'notion', name:'Notion', on:true, st:'ok'},
  {id:'cal', name:'日历', on:false, st:'login'},
];
const BUILTIN = [
  {id:'web', name:'联网搜索', i:'globe', on:true},
  {id:'img', name:'图片生成', i:'image', on:true},
  {id:'vid', name:'视频生成', i:'video', on:true},
  {id:'browser', name:'浏览器', i:'monitor', on:true},
  {id:'shell', name:'终端与文件', i:'term', on:true},
];

const DIFF = {
  'lib/utils/date.dart':[
    ['h','@@ -18,9 +18,13 @@ class DateRange'],
    [' ',18,'  DateRange(this.start, this.end);'],
    [' ',19,''],
    ['-',20,'  int get days => end.difference(start).inDays;'],
    ['+',20,'  /// Counts calendar days, inclusive of both ends.'],
    ['+',21,'  int get days {'],
    ['+',22,'    final s = DateTime(start.year, start.month, start.day);'],
    ['+',23,'    final e = DateTime(end.year, end.month, end.day);'],
    ['+',24,'    return e.difference(s).inDays + 1;'],
    ['+',25,'  }'],
    [' ',26,''],
    ['-',27,'  bool contains(DateTime d) => d.isAfter(start) && d.isBefore(end);'],
    ['+',27,'  bool contains(DateTime d) => !d.isBefore(start) && !d.isAfter(end);'],
  ],
  'test/date_test.dart':[
    ['h','@@ -41,6 +41,12 @@ void main() {'],
    [' ',41,'  });'],
    [' ',42,''],
    ['+',43,"  test('days across DST', () {"],
    ['+',44,'    final r = DateRange(DateTime(2025, 3, 8, 23), DateTime(2025, 3, 10, 1));'],
    ['+',45,'    expect(r.days, 3);'],
    ['+',46,'  });'],
    ['+',47,''],
    [' ',48,'}'],
  ],
};
