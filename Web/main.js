'use strict';
const modal=$('#modal'),main=$('#main'),side=$('#sidebar');
let updater,toastTimer,searchIndex=0,initialized=false;
function toast(s){let t=$('#toast');t.textContent=s;t.classList.add('on');clearTimeout(toastTimer);toastTimer=setTimeout(()=>t.classList.remove('on'),2700)}
function closeBox(){if(modal.open)modal.close();modal.innerHTML=''}
function box(t,body){closeBox();modal.innerHTML=`<div class="panel-head"><h2 class="break">${esc(t)}</h2>${ib('close','close','关闭')}</div>${body}`;modal.showModal()}
function sidebar(){
 let sc=side.querySelector('.navbody')?.scrollTop||0;
 side.innerHTML=`<div class="brand"><span>我的控制台</span>${ib('sidebar','sidebar','隐藏侧栏　⌘ B')}</div>
 <button data-act="search" class="search-button inline">${ico('search')}搜索或跳转<kbd>⌘ K</kbd></button><div class="navbody">${groups.map(([name,...a])=>`<div class="group">${name}</div>${a.map(([k,t])=>`<button data-act="go:${k}" class="nav ${page===k?'active':''}" ${page===k?'aria-current="page"':''}>${ico(k)}${t}</button>`).join('')}`).join('')}</div>`;
 $('.navbody').scrollTop=sc
}
function render(reset=false){
 let scroll=reset?0:main.scrollTop,focus=document.activeElement?.id,sel=['filter','kbq','research-query','entity-query'].includes(focus)?$('#'+focus)?.selectionStart:null,navScroll=$('.navbody')?.scrollTop||0;
 ops=(live);plotted=[];
 sidebar();main.innerHTML=`<div class="shell">${(views[page]())}</div>`;main.scrollTop=scroll;drawRelations();if(typeof drawCoopWires==='function')requestAnimationFrame(drawCoopWires);if(typeof KBSky!=='undefined')KBSky.sync('#kbsky',KBSky.graphFromNotes(kbNotes()),{onOpen:path=>{const i=kbNotes().findIndex(n=>n.path===path);if(i>=0)kbOpen(i)}});
 if(reset){let active=$('.nav.active'),sc=$('.navbody'),r=active?.getBoundingClientRect(),bounds=sc.getBoundingClientRect();if(r&&r.bottom>bounds.bottom)sc.scrollTop=navScroll+r.bottom-bounds.bottom;if(r&&r.top<bounds.top)sc.scrollTop=navScroll+r.top-bounds.top}
 if(!reset&&['filter','kbq','research-query','entity-query'].includes(focus)&&$('#'+focus)){$('#'+focus).focus({preventScroll:true});$('#'+focus).setSelectionRange(sel,sel)}
}
function resetFields(){serviceFilter='all';registryRisk='';filter='';machine='';domain='';graphFocus='';audience='';runFilter='';kbFilter='';zoom=1;related=-1}
function go(k,mode=''){
 if(!pages[k])return;
 closeBox();

 if((k==='knowledge'||k==='graph')&&kb.state==='loading')send('kb');
 if(k==='browsers')send('life');
 resetFields();page=k;tab=mode;sub='';render(true)
}
function save(title,where=page){

 if(title)cfg.changes=[{at:new Date().toISOString(),title,page:where},...cfg.changes].slice(0,120);
 send('save',cfg)
}
function updateTimer(){clearInterval(updater);if(cfg.interval)updater=setInterval(()=>{if(!document.hidden)send('ops')},cfg.interval*1000)}
let usageTimer;function updateUsageTimer(){clearInterval(usageTimer);usageTimer=setInterval(()=>{if(!document.hidden)send('usage')},300000)}
function refresh(){;refreshing=true;send('ops');send('kb');send('usage');if(['settings','browsers','mcp'].includes(page))send('life');if(!modal.open&&page!=='flow')render()}
window.fromApp=(type,value)=>{
 switch(type){
 case 'init':
   for(const k of ['events','tasks','accounts','bills','changes','capabilities','authEntries'])if(Array.isArray(value[k]))cfg[k]=value[k].filter(x=>x&&typeof x==='object');
   if([0,15,30,60,300].includes(value.interval))cfg.interval=value.interval;
   if(typeof value.portainer==='string')cfg.portainer=value.portainer;
   if(typeof value.dashboardURL==='string')cfg.dashboardURL=value.dashboardURL;
   initialized=true;refresh();send('life');updateTimer();updateUsageTimer();break;
 case 'life':life=value;if((!modal.open)&&['home','settings','mcp','browsers','docs','services'].includes(page))render();break;
 case 'usage':usageInfo=value||{at:null,accounts:[],providers:[],agents:[]};if((!modal.open)&&(['home','usage','models','ranking','settings','services'].includes(page)||(page==='flow'&&tab!=='replay')))render();break;
 case 'agentDiscover':{const added=Array.isArray(value?.added)?value.added:[],matched=Number(value?.matched)||0;toast(added.length?'已自动导入 '+added.length+' 个：'+added.join('、'):matched?'本机检测到 '+matched+' 个，均已在列表中，已刷新状态':'未检测到新的本机 Agent 或本地模型，可点「手动添加」配置');break}
 case 'kb':kb=value||{state:'error'};if(['knowledge','graph'].includes(page)&&!modal.open)render();break;
 case 'browserAction':browserReply(value);break;
 case 'collaboration':collab=value;if(['flow','home','tasks'].includes(page)&&!modal.open)render();break;
case 'applyPatchPreview':if(typeof collabApplyPatchModal==='function')collabApplyPatchModal(value);break;
case 'reviewAnnotationsReturned':closeBox();if(page==='flow')render();toast(value.message);break;
case 'collabProgress':updateCollabProgress(value);break;
case 'reviewScreenshot':box('验收截图',`<img class="coop-review-shot" alt="待审页面截图" src="data:image/jpeg;base64,${esc(value.image)}"><p class="sub mono break">SHA-256 ${esc(value.patchSHA256)}</p>`);break;
case 'cleanupArchivedResult':box('归档清理结果',`<p>已清理 ${Number(value.worktrees)} 个 Worktree 和 ${Number(value.branches)} 个分支。</p>${value.kept?.length?`<ul class="coop-checklist">${value.kept.map(item=>`<li>${esc(item)}</li>`).join('')}</ul>`:''}`);break;
 case 'unitLog':if(modal.open&&value.id===unitLogRequest&&modal.querySelector('h2')?.textContent===value.id){box(value.id,value.error?notice(value.error):`<p class="sub">最近 50 行 · ${date(value.at,true)}</p><pre class="ops-log">${esc(value.log||'当前没有可读取的日志')}</pre>`)}break;
 case 'ops':{let explicit=refreshing;live=value;refreshing=false;if((!modal.open)&&(!['flow','calendar','usage','ranking','models','graph'].includes(page)||explicit&&!['flow','calendar'].includes(page))){render()}break}
 case 'refresh':refresh();break;
 case 'go':go(value.page);break;
 case 'sidebar':case 'search':act(type);break;
 case 'saved':toast('已保存到本机');break;
 case 'error':toast(value.message);break;
 }
};
const kindName={tasks:'任务',events:'日程',bills:'账单'},kindPage={tasks:'tasks',events:'calendar',bills:'usage'};
const field=(name,title,x,type='text',attr='')=>`<label>${title}<input name="${name}" type="${type}" value="${esc(x??'')}" ${attr}></label>`;
function detectedModelNames(){
 const names=[];
 const add=s=>{if(s&&!names.includes(s))names.push(s)};
 for(const a of usageAccounts()){
  if(Array.isArray(a.models)&&a.models.length){for(const m of a.models.slice(0,5))add(m)}
  add(usageTitle(a));
 }
 for(const a of usageAgents()){if(a.chatModel)add(a.chatModel);add(a.name)}
 return names.slice(0,12);
}
function editor(k,id='',defaults={}){
 if(!kindName[k])return;
 let x=cfg[k].find(x=>x.id===id)||defaults;

 let quickBills='';
 if(k==='bills'){
  const models=detectedModelNames();
  if(models.length)quickBills=`<div class="agent-presets"><span class="sub">已检测模型：</span>${models.map(m=>mini(m,'billPick:'+m)).join('')}</div>`;
 }
 let f=quickBills+field('title',({events:'日程名称',tasks:'任务名称',accounts:'账户别名',bills:'模型或账户'})[k],x.title,'text','required maxlength="90" autocomplete="off"');
 if(k==='tasks')f+=`<label>备注<textarea name="note" rows="4" maxlength="2000">${esc(x.note||'')}</textarea></label>`;
 if(k==='events')f+=grid('',field('date','日期',x.date||stamp(day),'date','required')+field('time','开始时间',x.time||'09:00','time','required'))+grid('',field('duration','时长（分钟）',x.duration||60,'number','required min="5" max="1440"')+`<label>颜色<select name="color">${['蓝','青','紫','橙','红','绿'].map((t,i)=>`<option value="${i}" ${+x.color===i?'selected':''}>${t}</option>`).join('')}</select></label>`);
 if(k==='bills')f+=field('date','账单日期',x.date||today(),'date','required max="'+today()+'"')+grid('',field('cost','花费（美元）',x.cost,'number','required min="0" max="10000000" step="0.000001"')+field('tokens','Token 数量',x.tokens??0,'number','required min="0" max="9999999999999"'));
 box((id?'编辑':'新建')+kindName[k],`<form class="stack" data-kind="${k}" data-id="${esc(id)}">${f}<div class="row mt">${id?btn('删除','delete:'+k+':'+id,'danger'):'<span></span>'}<div class="actions">${btn('取消','close')}<button class="btn primary" type="submit">保存</button></div></div></form>`);
 modal.querySelector('input').focus()
}
function usageKeyBox(){
 const p=usageProviders().find(x=>x.id==='deepseek');
 box('设置 DeepSeek API Key',`<form class="stack" data-kind="secret" data-id="deepseek"><label>API Key<input name="key" type="password" autocomplete="off" required placeholder="sk-..."></label><p class="sub">Key 只保存在本机数据目录（权限 600），不会显示在页面或日志里。保存时会调用一次余额接口验证。</p>${p&&p.state!=='unconfigured'?`<p class="sub">当前已配置；填新的 Key 会覆盖旧的。</p>`:''}<div class="row mt"><span></span><div class="actions">${p&&p.state!=='unconfigured'?btn('清除 Key','usageClear','danger'):''}${btn('取消','close')}<button class="btn primary" type="submit">保存并采集</button></div></div></form>`);
 modal.querySelector('input').focus()
}
const agentPresets={
 antigravity:{label:'Antigravity',name:'Antigravity',mode:'local',appPath:'/Applications/Antigravity.app',credentialPath:'~/.gemini/antigravity',credentialKey:'',envVar:''},
 gemini:{label:'Gemini CLI',name:'Gemini CLI',mode:'local',appPath:'gemini',credentialPath:'~/.gemini/oauth_creds.json',credentialKey:'access_token',envVar:'GEMINI_API_KEY'},
 cursor:{label:'Cursor',name:'Cursor',mode:'local',appPath:'/Applications/Cursor.app',credentialPath:'~/Library/Application Support/Cursor/User/globalStorage/state.vscdb',credentialKey:'',envVar:''},
 openrouter:{label:'OpenRouter',name:'OpenRouter',mode:'api',endpoint:'https://openrouter.ai/api/v1/key',authType:'bearer',headerName:'',extraHeader:'',balancePath:'data.limit_remaining',currency:'USD',chatEndpoint:'https://openrouter.ai/api/v1/chat/completions',chatModel:'openai/gpt-4o-mini'},
 openai:{label:'OpenAI API',name:'OpenAI API',mode:'api',endpoint:'https://api.openai.com/v1/models',authType:'bearer',headerName:'',extraHeader:'',balancePath:'',currency:'USD',chatEndpoint:'https://api.openai.com/v1/chat/completions',chatModel:'gpt-4o-mini'},
 anthropic:{label:'Anthropic API',name:'Anthropic API',mode:'api',endpoint:'https://api.anthropic.com/v1/models',authType:'x-api-key',headerName:'',extraHeader:'anthropic-version: 2023-06-01',balancePath:'',currency:'USD',chatEndpoint:'',chatModel:''},
 kimi:{label:'Kimi / Moonshot',name:'Kimi · Moonshot',mode:'api',endpoint:'https://api.moonshot.cn/v1/users/me/balance',authType:'bearer',headerName:'',extraHeader:'',balancePath:'data.available_balance',currency:'CNY',chatEndpoint:'https://api.moonshot.cn/v1/chat/completions',chatModel:'moonshot-v1-8k'},
 minimax:{label:'MiniMax Code',name:'MiniMax Code',mode:'local',appPath:'/Applications/MiniMax Code.app',credentialPath:'~/Library/Application Support/MiniMax',credentialKey:'',envVar:'MINIMAX_API_KEY',billingMode:'subscription',billingCurrency:'CNY'},
 custom:{label:'空白自定义',name:'',mode:'local',appPath:'',credentialPath:'',credentialKey:'',envVar:''}
};
let agentDraft=null;
function syncAgentAuthFields(){
 const auth=$('#agent-auth-type')?.value||'bearer';
 const headerWrap=$('#agent-header-wrap'),keyWrap=$('#agent-key-wrap');
 if(headerWrap)headerWrap.hidden=auth!=='header';
 if(keyWrap)keyWrap.hidden=auth==='none';
}
function agentEditorBox(id='',draft=null){

 const existing=id?usageAgents().find(x=>x.id===id):null;
 const cur=draft||{...(existing||{mode:'local',authType:'bearer',currency:'USD'})};
 const mode=cur.mode==='api'?'api':'local';
 const authType=cur.authType||'bearer';
 const provider=id?usageProviders().find(x=>x.id==='agent:'+id):null;
 agentDraft={...cur,id:id||'',mode};
 const presets=id?'':`<div class="notice info row"><span class="grow">自动扫描本机已安装的 Agent、本地模型（Ollama / LM Studio）和环境变量 Key 并直接导入。</span>${btn('一键扫描导入','agentDiscover','primary mini','search')}</div><div class="agent-presets"><span class="sub">或手动套用预设：</span>${Object.entries(agentPresets).map(([k,p])=>mini(p.label,'agentPreset:'+k)).join('')}</div>`;
 const statusBanner=provider?`<div class="notice info">${esc((usageLabels[provider.state]||provider.state)+' · '+(provider.message||''))}</div>`:'';
 const localFields=field('appPath','本机应用或 CLI 路径（可选）',cur.appPath,'text','maxlength="300" placeholder="如 /Applications/Antigravity.app 或 gemini"')+
  field('credentialPath','登录态 / 凭据文件路径（可选）',cur.credentialPath,'text','maxlength="300" placeholder="如 ~/.gemini/oauth_creds.json"')+
  grid('',field('credentialKey','JSON 校验字段（可选）',cur.credentialKey,'text','maxlength="120" placeholder="如 access_token"')+
       field('envVar','环境变量名（可选）',cur.envVar,'text','maxlength="64" placeholder="如 GEMINI_API_KEY"'));
 const apiFields=field('endpoint','检测接口地址（只读 GET）',cur.endpoint,'url','required maxlength="500" placeholder="https://api.openai.com/v1/models"')+
  grid('',`<label>鉴权方式<select id="agent-auth-type" name="authType">${[['bearer','Bearer Token'],['x-api-key','x-api-key'],['header','自定义 Header'],['none','无需鉴权']].map(([k,t])=>`<option value="${k}" ${authType===k?'selected':''}>${t}</option>`).join('')}</select></label>`+
       `<label>余额货币<select name="currency">${[['USD','USD（美元）'],['CNY','CNY（人民币）']].map(([k,t])=>`<option value="${k}" ${(cur.currency||'USD')===k?'selected':''}>${t}</option>`).join('')}</select></label>`)+
  `<div id="agent-header-wrap"${authType==='header'?'':' hidden'}>${field('headerName','自定义 Header 名称',cur.headerName,'text','maxlength="64" placeholder="如 api-key"')}</div>`+
  `<div id="agent-key-wrap"${authType==='none'?' hidden':''}>${field('apiKey',cur.hasSecret?'API Key / Token（留空保留已保存密钥）':'API Key / Token','','password','maxlength="512" autocomplete="off" placeholder="'+(cur.hasSecret?'已保存，输入新密钥可覆盖':'sk-...')+'"')}${cur.hasSecret?'<label class="inline mt"><input type="checkbox" name="clearKey" value="1">清除已保存的 API Key</label>':''}</div>`+
  grid('',field('balancePath','余额 JSON 字段路径（可选）',cur.balancePath,'text','maxlength="120" placeholder="如 data.available_balance"')+
       field('quotaPath','剩余额度 % 路径（可选）',cur.quotaPath,'text','maxlength="120" placeholder="如 data.remaining_percent"'))+
  field('extraHeader','额外请求头（可选）',cur.extraHeader,'text','maxlength="400" placeholder="如 anthropic-version: 2023-06-01"')+
  grid('',field('chatEndpoint','协同对话接口（OpenAI 兼容，可选）',cur.chatEndpoint,'url','maxlength="500" placeholder="https://.../v1/chat/completions"')+
       field('chatModel','协同模型名称（可选）',cur.chatModel,'text','maxlength="120" placeholder="如 gpt-4o-mini"'));
 const billingMode=cur.billingMode||'auto',billingCurrency=cur.billingCurrency||cur.currency||'USD';
 const billingFields=grid('three',
  `<label>计费同步方式<select name="billingMode">${[['auto','自动识别'],['free_local','本地免费 ($0)'],['subscription','按月订阅'],['payg','按量计费']].map(([k,t])=>`<option value="${k}" ${billingMode===k?'selected':''}>${t}</option>`).join('')}</select></label>`+
  field('monthlyCost','月费 / 预算（可选）',cur.monthlyCost??'','number','min="0" max="1000000" step="0.01" placeholder="如 20"')+
  `<label>计费货币<select name="billingCurrency">${[['USD','USD ($)'],['CNY','CNY (¥)']].map(([k,t])=>`<option value="${k}" ${billingCurrency===k?'selected':''}>${t}</option>`).join('')}</select></label>`);
 const footerLeft=id?tools(btn('删除','agentDelete:'+id,'danger'),btn('立即检测','agentCheck:'+id)):'<span></span>';
 box(id?'编辑 Agent 检测':'添加其他 Agent 检测',`<form class="stack" data-kind="agent" data-id="${esc(id)}">${presets}${statusBanner}<input type="hidden" name="mode" value="${mode}"><div class="row"><span class="sub">检测方式</span>${tabs([['local','本机检测'],['api','API 检测']],mode,'agentMode','mini')}</div>${field('name','Agent 名称',cur.name,'text','required maxlength="60" autocomplete="off" placeholder="如 Antigravity / Gemini CLI / OpenRouter"')}${mode==='api'?apiFields:localFields}${billingFields}<p class="sub">${mode==='api'?'仅发起只读 GET 请求；API Key 保存在本机 secrets.json（权限 600），不会显示在页面或日志里。':'仅检查本机路径、凭据文件或环境变量是否存在，不执行外部命令，凭据内容不会写入页面或日志。'}</p><div class="row mt">${footerLeft}<div class="actions">${btn('取消','close')}<button class="btn primary" type="submit">保存并检测</button></div></div></form>`);
 syncAgentAuthFields();
 modal.querySelector('input[name="name"]')?.focus();
}
modal.addEventListener('submit',e=>{
 e.preventDefault();;let f=e.target,k=f.dataset.kind,id=f.dataset.id,v=Object.fromEntries(new FormData(f));
 if(k==='secret'){let key=(v.key||'').trim();if(!key){f.elements.key.focus();return}send('usageSecret',{key});closeBox();toast('正在验证 DeepSeek Key…');return}
 if(k==='agent'){
  const mode=v.mode==='api'?'api':'local';
  const name=(v.name||'').trim();
  if(!name){f.elements.name?.focus();return}
  const payload={id:id||'',name,mode,billingMode:v.billingMode||'auto',billingCurrency:v.billingCurrency||'USD'};
  if(v.monthlyCost!=null&&String(v.monthlyCost).trim()!=='')payload.monthlyCost=Number(v.monthlyCost);
  if(mode==='local'){
   payload.appPath=(v.appPath||'').trim();
   payload.credentialPath=(v.credentialPath||'').trim();
   payload.credentialKey=(v.credentialKey||'').trim();
   payload.envVar=(v.envVar||'').trim();
   if(!payload.appPath&&!payload.credentialPath&&!payload.envVar){toast('请至少填写应用/CLI 路径、凭据文件或环境变量名之一');return}
  }else{
   payload.endpoint=(v.endpoint||'').trim();
   payload.authType=v.authType||'bearer';
   payload.headerName=(v.headerName||'').trim();
   payload.extraHeader=(v.extraHeader||'').trim();
   payload.balancePath=(v.balancePath||'').trim();
   payload.quotaPath=(v.quotaPath||'').trim();
   payload.currency=v.currency||'USD';
   payload.chatEndpoint=(v.chatEndpoint||'').trim();
   payload.chatModel=(v.chatModel||'').trim();
   payload.apiKey=(v.apiKey||'').trim();
   payload.clearKey=v.clearKey==='1';
   if(!payload.endpoint){f.elements.endpoint?.focus();return}
   if(payload.authType==='header'&&!payload.headerName){f.elements.headerName?.focus();toast('请填写自定义 Header 名称');return}
  }
  send('usageAgentSave',payload);closeBox();toast('正在保存并检测 '+name+'…');return;
 }
 if(collabSubmit(k,id||'',v)||submitOperation(k,id||'',v))return;
 let old=cfg[k].find(x=>x.id===id);
 v.title=v.title.trim();if(!v.title){f.elements.title.focus();return}
 if(k==='events'&&(+v.time.slice(0,2)*60+(+v.time.slice(3,5))+(+v.duration)>1440)){f.elements.duration.setCustomValidity('跨日安排请分成两条日程');f.reportValidity();return}
 let x={...old,...v,id:id||crypto.randomUUID(),updatedAt:new Date().toISOString()};
 if(old)Object.assign(old,x);else cfg[k].unshift(x);
 if(k==='events')day=eventTime(x);if(k==='tasks')tab=x.done?'done':'mine';
 save((old?'修改':'新建')+kindName[k]+' · '+x.title,kindPage[k]);closeBox();filter='';render()
});
function search(){
 box('搜索或跳转',`<input class="full mb" id="query" type="search" autocomplete="off" placeholder="搜索页面、项目、服务或任务"><div class="searchresults"></div>`);searchIndex=0;results();$('#query').focus()
}
function results(){
 const q=$('#query').value.trim().toLowerCase();
 let list=Object.entries(pages).map(([k,t])=>[t,'go:'+k,'页面',k]).concat(manual().map((x,i)=>[x.name,'entry:'+i,x.g,x.desc]),events().map(e=>[e.title,'edit:events:'+e.id,e.date,e.time]),(cfg.tasks.map(t=>[t.title,'edit:tasks:'+t.id,'任务',t.note])),kbNotes().map((x,i)=>[x.title,'kbopen:'+i,x.dir+' · 知识库',kbSummary(x)])).filter(([t,act,g,k])=>[t,g,k].join(' ').toLowerCase().includes(q));
 $('.searchresults').innerHTML=list.map(([t,a,g],i)=>item(esc(t),esc(g),a,i===searchIndex?'selected':'')).join('')||blank('找不到相关内容')
}
function info(k,n){
 let x;
 if(k==='host'){x=hostData()[n];if(x)box(x.name,pair('信息',x.meta)+x.meters.map(a=>meter(...a)).join('')+`<p class="sub mt">${esc(x.line)}<br>${esc(x.note)}</p>`+`<div class="mt">${btn('主机与网络','go:host'+(x.name==='商城 RDS'?':db':''))}</div>`)}
 if(k==='service'){x=ops.services[n];if(x)box(x.Id,item('状态',serviceState(x))+[['子状态','SubState'],['启动方式','UnitFileState'],['最近结果','Result'],['退出码','ExecMainStatus'],['重启次数','NRestarts'],['上次启动','ExecMainStartTimestamp'],['上次退出','ExecMainExitTimestamp']].map(([t,f])=>pair(t,x[f]||'—')).join('')+pair('采集于',date(ops.at,true)))}
 if(k==='container'){x=ops.containers[n];if(x)box(x.Names,pair('镜像',x.Image)+pair('状态',x.State)+pair('运行情况',x.Status)+pair('端口',x.Ports||'—')+pair('采集于',date(ops.at,true)))}
 if(k==='project'){x=ops.projects[n];if(!x)return;box(x.name,`<p class="sub">${esc(x.description)}</p>`+pair('类型',x.kind)+pair('目录',x.path)+pair('目录存在',x.exists===true?'是':x.exists===false?'否':'未知')+(x.port?pair('端口',x.port):'')+projectUnits(x).map(s=>item(esc(s.Id),serviceState(s),'service:'+ops.services.indexOf(s))).join('')+projectContainers(x).map(c=>item(esc(c.Names),esc(c.State),'container:'+ops.containers.indexOf(c))).join('')+Object.entries(ops.health||{}).filter(([p])=>String(x.port).includes(p)).map(([p,v])=>pair('HTTP · '+p,v)).join('')+(x.backup?item('备份','查看文件 ›','go:backups'):'')+pair('采集于',date(ops.at,true)))}
 if(k==='entry'){x=manual()[n];if(!x)return;box(x.name,`<p class="sub mb">${esc(x.desc)}</p>`+pair('领域',x.g)+pair('主机',x.host)+item('记录状态',tag(x.state,stateColor(x)))+pair('来源',(x.host===macName?'本机':sourceNote()))+(x.act?`<div class="mt">${btn('查看详情',x.act)}</div>`:''))}
}
function act(action,el){
 let [k,n,m]=action.split(':');
 if(researchAction(k,n,m)||collaborationAction(k,n)||handleOperations(k,n,el))return;
 if(entityAction(k,n)){render();return}
 switch(k){
 case 'graphWindow':send('graphWindow');return;
 case 'go':go(n,m);return;
 case 'sidebar':document.body.classList.toggle('collapsed');drawRelations();return;
 case 'search':search();return;
 case 'close':closeBox();if((ops!==live))render();return;
 case 'refresh':refresh();return;
 case 'usageRefresh':send('usage');toast('正在重新采集额度…');return;
 case 'usageFocus':usageFocus=+n;if(page!=='usage'){go('usage');return}break;
 case 'usageSpan':usageSpan=n;break;
 case 'usageKey':usageKeyBox();return;
 case 'usageClear':box('清除 DeepSeek Key？',`<p class="sub">清除后不再自动记录 DeepSeek 余额。</p><div class="actions mt">${btn('取消','close')}${btn('确认清除','usageClearYes','danger')}</div>`);return;
 case 'usageClearYes':send('usageClear');closeBox();toast('已清除 DeepSeek Key');return;
 case 'agentAdd':agentEditorBox('');return;
 case 'agentDiscover':;closeBox();send('usageAgentDiscover');toast('正在扫描本机已安装的 Agent 与模型…');return;
 case 'agentEdit':agentEditorBox(n);return;
 case 'agentPreset':{const p=agentPresets[n];if(p)agentEditorBox('',{...p,hasSecret:false});return}
 case 'agentMode':{const f=modal.querySelector('form[data-kind="agent"]');const current=f?Object.fromEntries(new FormData(f)):{};agentEditorBox(agentDraft?.id||'',{...agentDraft,...current,mode:n==='api'?'api':'local'});return}
 case 'agentCheck':send('usageAgentCheck',n);closeBox();toast('正在检测 Agent 状态…');return;
 case 'agentDelete':{const a=usageAgents().find(x=>x.id===n);box('删除 Agent 检测项？',`<p class="sub">将移除「${esc(a?.name||n)}」及其保存的检测密钥和采样记录。</p><div class="actions mt">${btn('取消','agentEdit:'+n)}${btn('确认删除','agentDeleteYes:'+n,'danger')}</div>`);return}
 case 'agentDeleteYes':send('usageAgentDelete',n);closeBox();toast('已删除 Agent 检测项');return;
 case 'billPick':{const input=modal.querySelector('input[name="title"]');if(input){input.value=action.slice(9);input.focus()}return}
 case 'billModel':{editor('bills','',{title:action.slice(10),cost:0});return}
 case 'life':life={state:'loading'};send('life');send('usage');break;
 case 'loginCommand':send(k);toast('已复制，请在终端粘贴后按回车');return;
 case 'dataFolder':case 'dashboard':case 'quit':send(k);return;
 case 'tab':resetFields();tab=n;break;
 case 'sub':resetFields();sub=n;tab='';break;
 case 'reset':resetFields();break;
 case 'relation':related=related===+n?-1:+n;break;
 case 'zoom':zoom=+n===0?1:Math.max(.65,Math.min(2.5,zoom+.15*(+n)));break;
 case 'domain':domain=n;tab='catalog';break;
 case 'machine':machine=n;tab='catalog';break;
 case 'focus':graphFocus=graphFocus===n?'':n;break;
 case 'prompt':{let txt=el.querySelector('.sub').textContent;box('选择并复制模板',`<textarea rows="5" class="full">${esc(txt)}</textarea><p class="sub mt">按 ⌘ C 复制</p>`);modal.querySelector('textarea').select();return}
 case 'range':range=+n;break;
 case 'kbview':kbView=n==='list'?'list':'graph';render();return;
 case 'kbopen':kbOpen(+n);return;
 case 'kbreload':kb={state:'loading'};send('kb');if(page==='knowledge')render();return;
 case 'kbdir':kbDir=n==='*'?'':n;render();return;
 case 'kbclear':kbFilter='';render();return;
 case 'host':case 'project':case 'service':case 'container':case 'entry':info(k,+n);return;
 case 'edit':editor(n,m);return;
 case 'delete':box('删除这条'+kindName[n]+'？',`<p class="sub">这会从本机移除这条记录，无法撤销。</p><div class="actions mt">${btn('取消','edit:'+n+':'+m)}${btn('确认删除','remove:'+n+':'+m,'danger')}</div>`);return;
 case 'remove':{cfg[n]=cfg[n].filter(x=>x.id!==m);save('删除一条'+kindName[n],kindPage[n]);closeBox();toast('已从本机移除')}break;
 case 'move':if(calMode==='week')day=plusDay(day,+n*7);else day=new Date(day.getFullYear(),day.getMonth()+(+n),1);break;
 case 'today':day=now();break;
 case 'date':day=new Date(n+'T12:00');if(calMode==='month'){calMode='week';break}editor('events','',{date:n});return;
 case 'slot':editor('events','',{date:n,time:pad(+m)+':00'});return;
 case 'calMode':calMode=n;break;
 case 'export':{let data=trendData();if(!data.length){toast('暂无可导出的采样');return}window.webkit.messageHandlers.app.postMessage({action:'export',text:['时间 UTC,磁盘使用率 (%),内存使用率 (%),系统负载',...data.map(d=>[new Date(d.at).toISOString(),+d.disk,+d.memory,+d.load].join(','))].join('\r\n')});return}
 }
 render()
}
document.addEventListener('click',e=>{let el=e.target.closest('[data-act]');if(!el)return;let a=el.dataset.act;if(el.closest('.searchresults'))closeBox();act(a,el)});
document.addEventListener('input',e=>{
 let t=e.target;
 if(t.id==='filter'){filter=t.value;if(!e.isComposing)render()}
 if(t.id==='query'){searchIndex=0;results()}
 if(t.closest('form')?.elements.duration)t.closest('form').elements.duration.setCustomValidity('');
});
document.addEventListener('compositionend',e=>{if(e.target.id==='filter'){filter=e.target.value;render()}});
document.addEventListener('change',e=>{
 const t=e.target;
 if(t.id==='show-related'||t.id==='show-isolated'){entityChange(e,render);return}
 if(t.id==='agent-auth-type'){syncAgentAuthFields();return}
 if(t.id==='collab-agent-select'){syncCollabAgentDispatch();return}
 if(t.id==='collab-pref-coord'||t.id==='collab-pref-rev'){collabSaveTeamPrefs();return}
 if(t.dataset.assignCard){collabAssignCardSelect(t.dataset.assignCard,t.value);return}
 if(t.id==='registryRisk'){registryRisk=t.value;render();return}
 if(t.dataset.task){let x=cfg.tasks.find(x=>x.id===t.dataset.task);x.done=t.checked;save((x.done?'完成':'重新打开')+'任务 · '+x.title,'tasks')}
 else if(t.id==='domain')domain=t.value;
 else if(t.id==='machine')machine=t.value;
 else if(t.id==='audience')audience=t.value;
 else if(t.id==='runFilter')runFilter=t.value;
 else if(t.id==='interval'){cfg.interval=+t.value;save();updateTimer();toast('已更新读取间隔')}
 else return;
 render()
});
document.addEventListener('keydown',e=>{
 if(e.isComposing)return;
 if(['Enter',' '].includes(e.key)&&e.target.matches('g.entity-node')){
   e.preventDefault();act(e.target.dataset.act);$('.entity-node.active')?.focus({preventScroll:true});return
 }
 if(e.key==='Escape'&&!modal.open&&page==='graph'&&entityState.selectedPath){act('entityClear');return}
 if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='k'){e.preventDefault();search();return}
 if(e.target.id==='query'){
   let a=$$('.searchresults button');if(!a.length)return;
   if(e.key==='Enter'){e.preventDefault();a[searchIndex].click()}
   if(['ArrowDown','ArrowUp'].includes(e.key)){e.preventDefault();a[searchIndex].classList.remove('selected');searchIndex=(searchIndex+(e.key==='ArrowDown'?1:-1)+a.length)%a.length;a[searchIndex].classList.add('selected');a[searchIndex].scrollIntoView({block:'nearest'})}
 }
});
document.addEventListener('pointermove',e=>{
 const p=e.target.closest('.plot');if(!p)return;
 let b=p.getBoundingClientRect(),d=plotted[p.dataset.plot],i=Math.max(0,Math.min(d.points.length-1,Math.round(((e.clientX-b.left)*740/b.width-43)/d.dx-(d.bars?.5:0)))),line=p.querySelector('.tracker');
 line.setAttribute('x1',d.x(i));line.setAttribute('x2',d.x(i));line.setAttribute('visibility','visible');p.nextElementSibling.textContent=chartValue(d,i)
});
document.addEventListener('pointerout',e=>{const p=e.target.closest('.plot');if(p&&!p.contains(e.relatedTarget))p.querySelector('.tracker').setAttribute('visibility','hidden')});
modal.addEventListener('click',e=>{if(e.target!==modal)return;let r=modal.getBoundingClientRect();if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)closeBox()});
document.addEventListener('submit',e=>{
 if(e.target.dataset.kind!=='entitySearch')return;
 e.preventDefault();if(entitySearch(e.target.elements.query.value))render();else toast('未找到匹配的知识条目');
});
send('ready');
