'use strict';
const oldBrowserPage=views.browsers;
let serviceFilter='all', browserPending=null, unitLogRequest='', browserEvidence={};
const capacityStates=[['all','全部'],['normal','正常'],['issue','异常'],['unknown','待核对'],['retired','已下线'],['unregistered','未登记']];
const credentialStates=[['all','全部'],['valid','已验证有效'],['attention','需要处理'],['unknown','无法确认'],['missing','未接入']];
const authText=Object.fromEntries(credentialStates);
const capacityText=Object.fromEntries(capacityStates);
const pillFilter=(values,active,action)=>tabs(values.map(([k,t,count])=>[k,count==null?t:t+' '+count]),active,action,'mini');
const filterStats=(a,values,key)=>values.map(([k,t])=>[k,t,k==='all'?a.length:a.filter(x=>x[key]===k).length]);

function timeField(value) {
 if (!value || value==='n/a') return '—';
 return value.replace(/^\w{3} /,'').replace(/ (UTC|CST|EST|EDT)$/,' $1');
}
function memBytes(value) {
 if (value==null) return null;
 const m=String(value).trim().match(/^([\d.]+)\s*(B|kB|KiB|MB|MiB|GB|GiB|TB|TiB)$/i);
 if (!m) return null;
 const units={b:1,kb:1e3,kib:1024,mb:1e6,mib:1024**2,gb:1e9,gib:1024**3,tb:1e12,tib:1024**4};
 return Number(m[1])*units[m[2].toLowerCase()];
}
function unitMemory(unit) {
 const used=unit.MemoryCurrent,limit=unit.MemoryMax;
 const valid=x=>x!==''&&x!=null&&+x>=0&&+x<Number.MAX_SAFE_INTEGER;
 return valid(used)?size(+used)+(valid(limit)&&+limit>0?' / '+size(+limit):''):'—';
}
function runningUnits() {
 const units=new Map((ops.services||[]).map(s=>[s.Id,s]));
 for (const failed of ops.failed||[]) units.set(failed.Id,{...units.get(failed.Id),...failed});
 return [...units.values()].map(s=>({
  ...s, host:'云服务器 · Linux',
  mark:!statusOK()?'unknown':s.ActiveState==='failed'||s.Result&&s.Result!=='success'?'issue':
   s.ActiveState==='active'||s.ActiveState==='inactive'&&s.Result==='success'&&s.ExecMainExitTimestamp?'normal':'unknown'
 }));
}
function unitTable() {
 const rows=runningUnits();
 const shown=rows.filter(s=>(serviceFilter==='all'||s.mark===serviceFilter)&&matching(s.Id,s.host,s.SubState));
 const tableRows=shown.map(s=>{
  const detail=s.Id.endsWith('.timer')?'下次 '+timeField(s.NextElapseUSecRealtime):s.SubState==='exited'||s.ActiveState==='inactive'?'最近 '+timeField(s.ExecMainExitTimestamp):'启动 '+timeField(s.ExecMainStartTimestamp);
  return [
   label(s.Id,s.Id.endsWith('.timer')&&s.LastTriggerUSec?'上次触发 '+timeField(s.LastTriggerUSec):s.UnitFileState),
   s.mark==='unknown'?tag('待核对','orange'):s.mark==='issue'?tag('异常','red'):serviceState(s),esc(detail),esc(unitMemory(s)),(ops.services||[]).some(unit=>unit.Id===s.Id)?mini('日志','ulog:'+s.Id):'<small>未登记</small>'
  ];
 });
 return pillFilter(filterStats(rows,[['all','全部'],['normal','正常'],['issue','异常'],['unknown','待核对']],'mark'),serviceFilter,'serviceFilter')+
  panel('云服务器 · Linux',shown.length?table(['系统单元','状态','时间','内存','操作'],tableRows):nothing(),'',shown.length+' 项');
}
function containerInventory() {
 const list=(ops.containers||[]).map((c,i)=>({...c,index:i,mark:c.State==='running'?'running':'other'}));
 const running=list.filter(c=>c.mark==='running');
 const samples=list.filter(c=>memBytes(c.metrics?.memory?.split('/')[0])!=null);
 const total=samples.reduce((sum,c)=>sum+memBytes(c.metrics.memory.split('/')[0]),0);
 const newest=samples.map(c=>c.metrics.at||'').sort().at(-1);
 const shown=list.filter(c=>(serviceFilter==='all'||serviceFilter===c.mark)&&matching(c.Names,c.Image,c.Ports,c.State));
 const metric=(text,percent)=>text?bar(percent)+`<small>${esc(text)}</small>`:'<small>待采集</small>';
 const lines=shown.map(c=>[
  link(c.Names,'container:'+c.index)+`<small class="sub break">${esc(c.Image)}</small>`,
  tag(c.State||'未知',c.mark==='running'&&statusOK()?'green':'orange'),
  metric(c.metrics?.cpu,parseFloat(c.metrics?.cpu)),
  metric(c.metrics?.memory,parseFloat(c.metrics?.memoryPercent)),
  `<span class="mono break">${esc(c.Ports||'—')}</span>`
 ]);
 return row(pillFilter(filterStats(list,[['all','全部'],['running','运行中'],['other','其他']],'mark'),serviceFilter,'serviceFilter'),
  tools(cfg.portainer?btn('在 Portainer 中管理','portainer'):link('设置 Portainer 入口','editPortainer')))+
  panel(running.length+' 个容器运行',lines.length?table(['容器','状态','CPU','内存','端口'],lines):nothing(),'',
        samples.length?`已采样内存 ${size(total)} · ${samples.length}/${running.length} · ${date(newest)}`:'等待容器资源采样');
}
function capabilities() {
 const stored=cfg.capabilities||[];
 const byRef=new Map(stored.filter(x=>x.ref).map(x=>[x.ref,x]));
 const failed=runningUnits().filter(s=>!(ops.services||[]).some(o=>o.Id===s.Id)).map(s=>({
  name:s.Id,host:'云服务器',g:'系统服务',desc:'全局失败检查发现',state:'异常',unregistered:true
 }));
 const observed=manual().concat(failed).map(x=>{
  const ref=[x.host,x.g,x.name].join('|'), entry=byRef.get(ref);
  const state=entry?.status==='retired'?'retired':!statusOK()&&x.host!==macName?'unknown':healthy(x)?'normal':stateColor(x)==='red'?'issue':'unknown';
  return {...x,...entry,ref,state:x.unregistered&&!entry?'unregistered':state,observed:true};
 });
 const missingObserved=stored.filter(x=>!observed.some(o=>x.ref&&o.ref===x.ref))
  .map(x=>({...x,state:x.status==='retired'?'retired':'unknown'}));
 return [...observed,...missingObserved];
}
function capabilityView() {
 const list=capabilities();
 const visible=list.filter(x=>(serviceFilter==='all'||x.state===serviceFilter)&&
  (!registryRisk||x.risk===registryRisk)&&matching(x.name,x.desc,x.host,x.entry,x.g));
 return row(pillFilter(filterStats(list,capacityStates,'state'),serviceFilter,'serviceFilter'),tools(link('打开服务器说明书','go:docs'),btn('登记能力','capNew','primary','plus')))+
  toolbar(searchField('搜索名称、用途、主机或入口'),select('registryRisk',[['','全部风险'],['低','低风险'],['中','中风险'],['高','高风险']],registryRisk))+
  (visible.length?by(visible,'host').map(([host,items])=>panel(host,`<div class="overview-columns">${items.map(x=>item(label(x.name,[x.g,x.desc,x.entry].filter(Boolean).join(' · ')),chip(capacityText[x.state],x.state==='normal'?'green':x.state==='issue'?'red':'orange'),'capEdit:'+list.indexOf(x))).join('')}</div>`,'',items.length+' 项')).join(''):nothing());
}
let registryRisk='';
function credentialList() {
 const providerMeta={codex:['AI 账号','Codex 本机','设备授权'],claude:['AI 账号','Claude 本机','OAuth 登录'],antigravity:['AI 账号','Antigravity 本机','agy CLI 配额'],deepseek:['API Key','DeepSeek','余额查询'],life:['AI 账号','人生选择器账号池','账号池读取']};
 const agentById=new Map(usageAgents().map(a=>[a.id,a]));
 const seenAgents=new Set();
 const dynamic=(usageInfo.providers||[]).map(p=>{
  const isCustom=!!p.custom&&!!p.agentId;
  if(isCustom)seenAgents.add(p.agentId);
  const agent=isCustom?agentById.get(p.agentId):null;
  const mode=p.mode||agent?.mode;
  const meta=isCustom?[mode==='api'?'API Key':'AI 账号',p.name||agent?.name||p.id,mode==='api'?'API 检测':'本机检测']
   :(providerMeta[p.id]||['AI 账号',p.name||p.id,'接口检查']);
  const at=p.checkedAt||p.at||usageInfo.at;
  const fresh=at&&Number.isFinite(Date.parse(at))&&Date.now()-Date.parse(at)<900000;
  let status=p.state==='ok'&&fresh&&p.id!=='life'?'valid':
   ['login','error','quota'].includes(p.state)&&fresh?'attention':['missing','unconfigured','empty'].includes(p.state)&&fresh?'missing':'unknown';
  if(p.id==='life'&&p.state==='ok'&&fresh)status='valid';
  const action=isCustom?'agentEdit:'+p.agentId:p.id==='deepseek'?'usageKey':'checkUsage';
  return {group:meta[0],name:meta[1],method:meta[2],status,at:p.state==='offline'?null:at,message:p.message,action};
 });
 for(const a of usageAgents()){
  if(seenAgents.has(a.id))continue;
  dynamic.push({group:a.mode==='api'?'API Key':'AI 账号',name:a.name,method:a.mode==='api'?'API 检测':'本机检测',
   status:'unknown',at:null,message:'尚未检测',action:'agentEdit:'+a.id});
 }
 const fresh=life.at&&Date.now()-Date.parse(life.at)<900000;
 dynamic.push({group:'AI 账号',name:'浏览器工作台登录',method:'人生选择器会话',
  status:life.state==='ok'&&fresh?'valid':life.state==='login'?'attention':'unknown',
  at:life.at, message:lifeLabel(), action:'life'});
 const known=(cfg.authEntries||[]).map(x=>({...x,action:'authEdit:'+x.id}));
 return [...dynamic,...known];
}
function authView() {
 const a=credentialList();
 const shown=a.filter(x=>(serviceFilter==='all'||x.status===serviceFilter)&&matching(x.name,x.method,x.group,x.message));
 return row(pillFilter(filterStats(a,credentialStates,'status'),serviceFilter,'serviceFilter'),tools(btn('本机检测并导入','agentDiscover','','search'),btn('手动添加','agentAdd','','plus'),btn('登记授权','authNew'),btn('验证全部已接入来源','checkAll','primary')))+
  notice('自动验证覆盖内置来源与已添加的其他 Agent 检测项。其余授权可登记名称和人工验证记录。','info')+
  by(shown,'group').map(([g,l])=>panel(g,`<div class="overview-columns">${l.map(x=>item(label(x.name,x.method+' · '+(x.message||'待人工验证')+(x.at?' · '+date(x.at):'')),
    tag(authText[x.status]||'无法确认',x.status==='valid'?'green':x.status==='attention'?'orange':'muted'),x.action)).join('')}</div>`,'',l.length+' 项')).join('')+(shown.length?'':nothing());
}
views.services=()=>{
 const k=tab||'services';
 let body;
 switch(k){
 case 'containers': body=containerInventory();break;
 case 'registry':body=capabilityView();break;
 case 'auth':body=authView();break;
 case 'health':body=panel('HTTP 探测',healthTable());break;
 default:body=unitTable();
 }
 const nav=tabs([['services','运行'],['containers','容器'],['registry','能力登记'],['auth','登录授权'],['health','接口探测']],k);
 const header=heading('服务中心',sourceNote()+' · '+date(ops.at,true),tools(btn('打开运维看板','dashboard'),refreshBtn()));
 return header+stack(toolbar(nav,k==='registry'?'':searchField('搜索服务、容器或授权'))+body);
};


function storedOperationForm(k,title,fields,id='') {
 box(title,`<form class="stack" data-kind="${k}" data-id="${esc(id)}">${fields}<div class="actions mt">${btn('取消','close')}<button class="btn primary" type="submit">保存</button></div></form>`);
}
function capabilityEdit(index) {
 const x=capabilities()[index]||{};
 storedOperationForm('capability',x.name?'能力登记 · '+x.name:'登记能力',
  field('name','能力名称',x.name,'text','maxlength="100" required')+
  grid('',field('host','主机',x.host||macName,'text','maxlength="70" required')+field('g','类型',x.g||'其他','text','maxlength="60" required'))+
  field('entry','入口或路径',x.entry,'text','maxlength="250"')+
  field('desc','用途',x.desc,'text','maxlength="350"')+
  field('doc','说明书链接或路径',x.doc,'text','maxlength="250"')+
  field('verify','验证方法',x.verify,'text','maxlength="250"')+
  grid('',`<label>风险<select name="risk">${['','低','中','高'].map(t=>`<option value="${t}" ${x.risk===t?'selected':''}>${t||'未评估'}</option>`).join('')}</select></label>`+
       `<label>登记状态<select name="status"><option value="active">在用</option><option value="retired" ${x.status==='retired'?'selected':''}>已下线</option></select></label>`),
  x.id||'');
 const form=modal.querySelector('form');
 if(x.ref)form.dataset.ref=x.ref;
}
function authEdit(id) {
 const x=(cfg.authEntries||[]).find(x=>x.id===id)||{};
 storedOperationForm('authEntry',x.name?'授权登记 · '+x.name:'登记授权',
  field('name','授权名称',x.name,'text','maxlength="100" required')+
  field('group','类型',x.group||'其他','text','maxlength="60" required')+
  field('method','验证方式',x.method,'text','maxlength="120" required')+
  `<label>人工验证结果<select name="status">${credentialStates.slice(1).map(([k,t])=>`<option value="${k}" ${(x.status||'unknown')===k?'selected':''}>${t}</option>`).join('')}</select></label>`+
  field('message','验证依据或问题',x.message,'text','maxlength="300"'),id);
}
function submitOperation(kind,id,value) {
 if (kind==='capability' || kind==='authEntry') {
  for(const key of Object.keys(value))value[key]=value[key].trim();
  if(!value.name || !(value.host||value.method)){toast('请补齐名称与必填项');return true}
  const key=kind==='capability'?'capabilities':'authEntries';
  const existing=(cfg[key]||[]).find(x=>x.id===id);
  let ref=existing?.ref;
  if(kind==='capability')ref=modal.querySelector('form')?.dataset.ref||ref;
  if(kind==='authEntry'&&value.status==='valid'&&!value.message){toast('请补充人工验证依据');return true}
  const entry={...value,id:existing?.id||crypto.randomUUID(),...(ref?{ref}:{}),at:new Date().toISOString()};
  cfg[key]=[...(cfg[key]||[]).filter(x=>x.id!==entry.id&&(!ref||x.ref!==ref)),entry];
  closeBox();save('更新'+(kind==='capability'?'能力':'授权')+' · '+value.name,'services:'+tab);render();
  return true;
 }
 if(kind==='dashboardSettings'){
  const raw=value.url.trim();
  if(raw){
   let url;
   try{url=new URL(raw)}catch{toast('请输入完整链接');return true}
   const local=['127.0.0.1','localhost','[::1]'].includes(url.hostname);
   if((url.protocol!=='https:'&&!(url.protocol==='http:'&&local))||url.username||url.password||url.search||url.hash){toast('请输入 HTTPS 或本机 HTTP 看板地址');return true}
  }
  cfg.dashboardURL=raw;closeBox();save();render();
  return true;
 }
 if (kind==='portainer') {
  const raw=value.url.trim();
  if(raw&&!/^https?:\/\/[^ @]+$/i.test(raw)){toast('请输入 http 或 https 链接');return true}
  cfg.portainer=raw;save('更新 Portainer 入口','services:containers');closeBox();render();return true;
 }
 if(kind==='browserName'){closeBox();callBrowser('rename',{id,name:value.name});return true}
 if(kind==='browserLine'){closeBox();callBrowser('switch',{id,country:value.country,line:value.line});return true}
 return false;
}
const browserRows=()=>life.instances||[];
const browserStatus=x=>({running:'运行中',idle:'空闲',paused:'已暂停',off:'已关闭',starting:'启动中'})[x.browser_state]||'状态待核对';
function callBrowser(op,value={}) {
 if(browserPending){toast('等待当前工作台操作结束');return}
 const request=crypto.randomUUID();
 browserPending={op,...value,request};
 send('browserAction',browserPending);
 if(!modal.open&&page==='browsers')render();
}
let browserBatch=[];
function batchBrowser(){
 if(browserPending){toast('等待当前工作台操作结束');return}
 browserBatch=browserRows().filter(x=>x.browser_state==='running').map(x=>x.id);
 if(!browserBatch.length){toast('当前没有运行中的浏览器');return}
 callBrowser('ip',{id:browserBatch.shift()})
}
function browserReply(value) {
 const pending=browserPending;
 if(!pending || pending.request!==value.request)return;
 browserPending=null;
 if(['research','researchCheck','researchResume'].includes(pending.op)){finishResearch(value,pending);return}
 if(value.opened)toast('已在资料号中打开来源');
 const browser=browserRows().find(x=>x.id===pending.id);
 if(value.error)toast(value.error);
 else if(value.submitted){
  if(['switch','stop'].includes(pending.op))delete browserEvidence[pending.id];
  toast('工作台已受理，正在重新读取实例状态');
 }
 else if(pending.op==='preview'&&value.image&&['image/png','image/jpeg'].includes(value.mime)){
  browserEvidence[pending.id]={...browserEvidence[pending.id],image:value.image,mime:value.mime};
  if(page==='browsers'&&!modal.open)box(browser?.name||'浏览器画面',`<img class="browser-preview-large" alt="浏览器当前画面" src="data:${value.mime};base64,${esc(value.image)}">${tools(btn('到工作台接管','browserPortal'),btn('刷新画面','browserPreview:'+pending.id))}`);
 }else if(pending.op==='ip'){
  browserEvidence[pending.id]={...browserEvidence[pending.id],info:value.info||{},at:new Date().toISOString()};
  if(!Object.keys(value.info||{}).length)toast('工作台未返回出口检测字段');
 }else if(pending.op==='lines'){
  const choices=(value.lines||[]).map(x=>[x.id||x.node,x]).filter(([id])=>id);
  storedOperationForm('browserLine','选择线路',
   `<input type="hidden" name="country" value="${esc(pending.country)}"><label>线路<select name="line" required><option value="">请选择</option>${choices.map(([id,x])=>`<option value="${esc(id)}">${esc(x.name||x.label||id)} ${x.latency_ms!=null?esc(x.latency_ms)+' ms':''}</option>`).join('')}</select></label>`,
   pending.id);
 }
 if(browserBatch.length){callBrowser('ip',{id:browserBatch.shift()});return}
 if(page==='browsers'&&!modal.open)render();
}
function browserCard(instance) {
 const id=instance.id,x=browserEvidence[id]||{},info=x.info||{},running=instance.browser_state==='running';
 const count=browserPending?.id===id;
 const selected=life.countries?.find(c=>c.code===instance.country);
 const endpoint=[info.ip,info.city||info.region,info.isp,info.network_type].map(v=>v?String(v):'').filter(Boolean).join(' · ');
 const location=instance.country_name||selected?.name||instance.country||'地区待核对';
 const latency=info.latency_ms??info.elapsed_ms;
 const risk=info.risk_score??info.risk;
 const tags=(typeof risk==='number'||typeof risk==='string'?chip('风险 '+String(risk),+risk===0?'green':'orange'):'')+
  (typeof info.native==='boolean'?chip(info.native?'原生':'非原生',info.native?'green':'orange'):'');
 const preview=x.image?`<img class="browser-image" src="data:${x.mime};base64,${esc(x.image)}" alt="浏览器画面">`:
  `<div class="browser-empty">${ico('browsers')}<span>${running?'可以获取当前画面':'浏览器'+browserStatus(instance)}</span></div>`;
 const actions=tools(running?btn('用这个号查','researchChoose:'+id,'primary small'):'',
  running?btn('查看画面','browserPreview:'+id,'small'):'',
  running?mini('IP 检测','browserIP:'+id):'',mini(running?'停止':'启动',(running?'browserStop:':'browserStart:')+id),mini('线路','browserLine:'+id));
 return panel('',`<div class="browser-card">${preview}<div class="stack"><div>${row(`<h2>${esc(instance.name||id)}</h2>`,mini('改名','browserRename:'+id))}
 <div class="actions">${tag(count?'处理中':browserStatus(instance),running?'green':'orange')}${chip(location)}${chip('资料号','blue')}</div></div>
 ${endpoint?`<small class="break">${esc(endpoint)} · ${date(x.at)}</small>`:'<small>等待出口检测</small>'}
 ${tags?tools(tags):''}${latency==null?'':`<small>工作台检查 ${esc(latency)} 毫秒</small>`}${actions}</div></div>`);
}
views.browsers=()=>{

 const a=browserRows();
 return heading('AI 浏览器',lifeLabel(),tools(btn('打开工作台','browserPortal'),btn('全部 IP 检测','browserBatch'),lifeTools()))+
  stack(row(`<span class="pill">运行中 ${a.filter(x=>x.browser_state==='running').length} / ${a.length}</span>`,'')+
  researchPanel()+(a.length?grid('',a.map(browserCard).join('')):lifePanel()));
};
function handleOperations(key,value,element) {
 switch(key){
 case 'serviceFilter':serviceFilter=value;render();return true;
 case 'ulog':
  unitLogRequest=value;box(value,'<p class="sub">正在读取最近日志…</p>');send('unitLog',value);return true;
 case 'capNew':capabilityEdit(-1);return true;
 case 'capEdit':capabilityEdit(+value);return true;
 case 'authNew':authEdit('');return true;
 case 'authEdit':authEdit(value);return true;
 case 'checkUsage':send('usage');toast('正在验证已接入的模型来源');return true;
 case 'checkAll':send('usage');send('life');toast('正在验证已接入的来源');return true;
 case 'editDashboard':storedOperationForm('dashboardSettings','接入运维看板',field('url','看板地址（留空取消接入）',cfg.dashboardURL,'url','maxlength="1000"'));return true;
 case 'editPortainer':storedOperationForm('portainer','Portainer 管理入口',field('url','已配置的入口地址',cfg.portainer,'url','maxlength="1000"'));return true;
 case 'portainer':if(cfg.portainer)send('openExternal',cfg.portainer);return true;
 case 'browserPortal':callBrowser('portal');return true;
 case 'browserBatch':batchBrowser();return true;
 case 'browserIP':callBrowser('ip',{id:value});return true;
 case 'browserPreview':closeBox();callBrowser('preview',{id:value});return true;
 case 'browserStart':callBrowser('start',{id:value});return true;
 case 'browserStop':box('停止实例？',`<p class="sub">停止会中断实例里正在进行的操作。</p><div class="actions mt">${btn('取消','close')}${btn('停止实例','browserStopYes:'+value,'danger')}</div>`);return true;
 case 'browserStopYes':closeBox();callBrowser('stop',{id:value});return true;
 case 'browserRename':storedOperationForm('browserName','改名',field('name','名称',browserRows().find(x=>x.id===value)?.name,'text','maxlength="50" required'),value);return true;
 case 'browserLine':{
  const x=browserRows().find(x=>x.id===value);
  if(x?.status==='running'||x?.browser_state==='running'){toast('工作台要求实例停止后才可切换线路');return true}
  const countries=life.countries||[];
  box('选择地区',countries.length?tools(...countries.map(c=>mini(c.name||c.code,'browserLines:'+value+':'+c.code))):blank('工作台暂无可选地区'));
  return true;
 }
 case 'browserLines':closeBox();callBrowser('lines',{id:value,country:element.dataset.act.split(':')[2]});return true;
 default:return false;
 }
}
