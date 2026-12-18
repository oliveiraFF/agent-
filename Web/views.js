'use strict';
const views={},refreshBtn=()=>ib('refresh','refresh','刷新数据',refreshing?'spin':'');
const tools=(...a)=>`<div class="actions">${a.join('')}</div>`;
const mini=(s,a)=>btn(s,a,'mini');
const add=(s,k)=>btn(s,'edit:'+k,'primary','plus');
const barColors=['#559fff','#41c8b3','#b692fb','#ffab55','#ed7885','#78d78e'];
const label=(x,y)=>`<b>${esc(x)}</b><div class="sub">${esc(y)}</div>`;
const toolbar=(...x)=>`<div class="toolbar">${x.join('')}</div>`;
const nothing=()=>blank('没有匹配的记录','试试其他关键词。',mini('清空搜索','reset'));
const dataPage=(t,body,extra='',hint='')=>heading(t,hint||sourceNote()+' · '+date(ops.at,true),tools(extra,refreshBtn()))+stack((!statusOK()&&ops.at?notice(sourceNote()+'，以下为 '+date(ops.at,true)+' 的记录。'):'')+(ops.at?body:blankOps()));
const sum=(a,k)=>a.reduce((s,x)=>s+(Number(x[k])||0),0);
const money=n=>'$'+Number(n).toFixed(2);
const cadence={daily:'每日',weekly:'每周',monthly:'每月'};
const backupName=b=>({shop:'商城',hq:'总部'}[b.id]||b.id);
const verified=b=>b.verification?.ok===true&&b.files?.length&&b.files[0].name===b.verification.file;
const serviceState=s=>s.ActiveState==='active'?tag(s.SubState==='waiting'?'等待触发':s.SubState==='exited'?'已执行':'运行中'):s.ActiveState==='failed'||s.Result&&s.Result!=='success'?tag('异常','red'):s.ActiveState==='inactive'&&s.Result==='success'&&s.ExecMainExitTimestamp?tag('上次成功','blue'):tag(s.ActiveState||'未知','muted');
const select=(id,a,c)=>`<select aria-label="筛选" id="${id}">${a.map(([k,t])=>`<option value="${esc(k)}" ${k===c?'selected':''}>${esc(t)}</option>`).join('')}</select>`;
const curSym=c=>c==='CNY'?'¥':'$';
const fmtMoneyPair=(usd,cny)=>{const u=Number(usd)||0,y=Number(cny)||0;if(u>0&&y>0)return '$'+u.toFixed(2)+' + ¥'+y.toFixed(2);if(y>0)return '¥'+y.toFixed(2);return '$'+u.toFixed(2)};
const accountValue=a=>a.week??a.short??a.quota??null;
const usageRingAccounts=()=>usageAccounts().filter(a=>a.balance!=null||accountValue(a)!=null);
const usageShort=a=>{const t=usageTitle(a);return t.length>18?t.slice(0,17)+'…':t};
const accountRings=()=>usageRingAccounts().map(a=>{const balance=a.balance!=null,isFreeLocal=a.billingMode==='free_local'&&a.quota!=null,val=accountValue(a),inner=a.week!=null&&a.short!=null?a.short:null,amount=(a.currency==='USD'?'$':'¥')+Number(a.balance).toFixed(2),line=balance?'API 余额':isFreeLocal?(a.modelCount?a.modelCount+' 个本地模型':'本地免费'):a.week!=null?'5 小时剩 '+(a.short!=null?Math.round(a.short)+'%':'—'):a.quota!=null?(a.quotaLabel||'账号池额度'):'本周剩余',hint=balance?usageAt(a.collectedAt):isFreeLocal?'本地推理 · $0.00':(a.weekReset||a.shortReset||a.resetAt?date(a.weekReset||a.shortReset||a.resetAt)+' 重置':'自动采集');return [usageShort(a),val,inner,line,hint,'go:usage',balance?amount:isFreeLocal?'不限':null]});
function usageCard(a,i){const balance=a.balance!=null,isFreeLocal=a.billingMode==='free_local',has=balance||a.week!=null||a.short!=null||a.quota!=null,customOnly=!!a.custom&&!has;let body;
 if(balance){const spentM=Number(a.spentMonth)||0;const rightLabel=spentM>0?'本月消耗':'状态';const rightVal=spentM>0?(curSym(a.currency)+spentM.toFixed(2)):(a.available===false?'余额不足':'可用');body=`<div class="grid">${[['余额',curSym(a.currency)+Number(a.balance).toFixed(2)],[rightLabel,rightVal]].map(([t,v])=>`<div><small>${t}</small><h2 class="mono">${esc(v)}</h2></div>`).join('')}</div>`}
 else if(a.week!=null||a.short!=null){const cells=[];if(a.short!=null)cells.push(['5 小时',+a.short]);if(a.week!=null)cells.push(['本周',+a.week]);body=`<div class="grid">${cells.map(([t,v])=>`<div><small>${t}</small><h2>${Math.round(v)}%</h2>${bar(v)}</div>`).join('')}</div>`}
 else if(a.quota!=null&&isFreeLocal){body=`<div class="grid"><div><small>本地额度</small><h2>不限</h2>${bar(100,'#5ed980')}</div><div><small>本地计费</small><h2 class="mono">$0.00</h2><small>${a.modelCount?a.modelCount+' 个模型':'零 API 费用'}</small></div></div>`}
 else if(a.quota!=null){const v=+a.quota,hasCost=a.monthlyCost!=null;body=`<div class="grid"><div><small>${esc(a.quotaLabel||'账号额度')}</small><h2>${Math.round(v)}%</h2>${bar(v)}</div>${hasCost?`<div><small>月度计费</small><h2 class="mono">${esc(curSym(a.billingCurrency)+Number(a.monthlyCost).toFixed(2))}</h2></div>`:''}</div>`}
 else if(customOnly){const ok=a.state==='ok';const quotaText=ok?(a.billingMode==='subscription'?'订阅可用':'已连通'):a.state==='login'?'待登录':a.state==='missing'?'未安装':'待检测';const billVal=a.monthlyCost!=null?(curSym(a.billingCurrency)+Number(a.monthlyCost).toFixed(2)+'/月'):isFreeLocal?'$0.00':a.billingMode==='payg'?'按量计费':'待设月费';body=`<div class="grid"><div><small>额度状态</small><h2>${esc(quotaText)}</h2>${bar(ok?100:0,ok?'#509fff':'#555')}</div><div><small>计费同步</small><h2 class="mono">${esc(billVal)}</h2></div></div>`}
 else body=`<p class="sub">等待连接后自动读取额度</p>`;
 const reset=a.weekReset||a.shortReset||a.resetAt,foot=a.custom?usageAt(a.collectedAt):!has?'尚未采集':balance?usageAt(a.collectedAt):(a.weekReset||a.shortReset?[a.weekReset?'本周 '+date(a.weekReset):'',a.shortReset?'5 小时 '+date(a.shortReset):''].filter(Boolean).join(' · ')+' 重置':reset?usageReset(reset):'最近一次调用更新');
 const action=a.custom&&a.agentId&&!balance?'agentEdit:'+a.agentId:'usageFocus:'+i;
 return `<button class="quota" data-act="${esc(action)}"><h3>${dot(a.state==='ok'?'green':['quota','error'].includes(a.state)?'red':'orange')} ${esc(usageTitle(a))}</h3><small>${esc(a.subtitle||a.source||'')} · ${esc(usageLabels[a.state]||a.state||'')}</small>${body}<small>${esc(foot)}</small><p class="${a.state==='ok'?'green':['quota','error'].includes(a.state)?'red':'orange'}">${esc(a.message||'')}</p></button>`}
function usageSources(){const map=Object.fromEntries(usageProviders().map(p=>[p.id,p])),names={codex:'Codex',claude:'Claude',antigravity:'Antigravity',deepseek:'DeepSeek',life:'人生选择器账号池'};
 const builtin=['codex','claude','antigravity','deepseek','life'].map(id=>{const p=map[id]||{id,name:names[id],state:'unconfigured',message:'尚未采集'};const action=id==='deepseek'?'usageKey':id==='life'&&['login','offline'].includes(p.state)?'life':'usageRefresh';return item(label(p.name||names[id],p.message||''),chip(usageLabels[p.state]||p.state,usageColor(p.state)),action)});
 const seen=new Set();
 const custom=usageAgents().map(a=>{seen.add(a.id);const p=map['agent:'+a.id];const state=p?.state||'unconfigured';const modeText=a.mode==='api'?'API 检测':'本机检测';return item(label(a.name,modeText+' · '+(p?.message||'尚未检测')),chip(usageLabels[state]||state,usageColor(state)),'agentEdit:'+a.id)});
 for(const p of usageProviders()){if(p.custom&&p.agentId&&!seen.has(p.agentId)){const modeText=p.mode==='api'?'API 检测':'本机检测';custom.push(item(label(p.name,modeText+' · '+(p.message||'')),chip(usageLabels[p.state]||p.state,usageColor(p.state)),'agentEdit:'+p.agentId))}}
 return panel('账户来源',builtin.concat(custom).join('')+`<p class="sub mt">点「本机检测并导入」自动扫描本机已安装的 AI Agent、本地模型（Ollama / LM Studio）和环境变量 Key 并直接导入。令牌和 API Key 不会显示在页面里。</p>`,tools(mini('本机检测并导入','agentDiscover'),mini('手动添加','agentAdd')),'自动采集 · 每 5 分钟')}
function usageTrend(){const list=usageAccounts().filter(a=>a.history&&((a.history.d7||[]).length));
 if(!list.length)return panel('额度趋势',blank('还没有趋势记录','额度每 5 分钟采集一次，保留 7 天趋势。'),'','');
 if(usageFocus>=list.length)usageFocus=0;
 const a=list[usageFocus],span=usageSpan==='h24'?'h24':'d7',raw=a.history[span]||[],balance=a.balance!=null;
 const keys=balance?[a.currency==='USD'?'美元':'余额']:(a.week!=null||a.short!=null?['本周','5 小时']:['剩余']);
 const points=raw.map(p=>[span==='h24'?clock(p[0]):prettyDay(new Date(p[0])),balance?[p[3]]:(a.week!=null||a.short!=null?[p[1],p[2]]:[p[4]])]).filter(p=>p[1].every(v=>v!=null));
 if(!points.length)return panel('额度趋势',blank('这个窗口暂时没有采样','继续使用后会积累趋势。'));
 let max=100;if(balance)max=Math.ceil(Math.max(1,...points.map(p=>p[1][0]))*1.15);
 return panel('额度趋势',toolbar(tabs(list.map((x,i)=>[i,usageShort(x)]),usageFocus,'usageFocus'),tabs([['h24','24 小时'],['d7','7 天']],span,'usageSpan','mini'))+chart(keys,points,false,balance?'':'%',max),'','每 15 分钟一个点')}
const trendData=()=> (ops.history||[]).filter(x=>new Date(ops.at)-new Date(x.at)<=range*3600000);
const rangeUI=()=>tabs([[1,'1 小时'],[6,'6 小时'],[24,'24 小时']],range,'range','mini');
const plusDay=(d,n)=>{let e=new Date(d);e.setDate(e.getDate()+n);return e};
const rangeDays=n=>Array.from({length:n},(_,i)=>plusDay(now(),i-n+1));
const prettyDay=d=>(d.getMonth()+1)+'/'+d.getDate();
const today=()=>stamp(now());
const legend=keys=>`<div class="legend">${keys.map((k,i)=>`<span><i class="swatch" style="background:${barColors[i%6]}"></i>${esc(k)}</span>`).join('')}</div>`;
let plotted=[];
function chart(keys,points,bars=false,unit='%',fixedMax=null){
 if(!points.length)return blank('暂无采样','收到采集数据后，这里会显示变化趋势。');
 const width=740,H=188,L=43,W=686,dx=W/(points.length-(bars?0:1)||1),max=bars?Math.max(1,...points.map(p=>p[1].reduce((x,y)=>x+y,0))):(fixedMax||100);
 const y=n=>H+9-H*n/max,x=i=>L+i*dx+(bars?dx/2:0);
 const id=plotted.push({points,keys,unit,x,dx,bars})-1;
 let svg='';
 for(let i=0;i<=4;i++){
   let a=i*max/4;svg+=`<line x1="${L}" x2="729" y1="${y(a)}" y2="${y(a)}"/><text text-anchor="end" x="37" y="${y(a)+4}">${fmt(+a.toFixed(1))}${unit}</text>`
 }
 if(bars)points.forEach((p,i)=>{let offset=0;p[1].forEach((a,j)=>{if(a)svg+=`<rect x="${x(i)-dx*.33}" y="${y(offset+a)}" width="${dx*.66}" height="${a/max*H}" fill="${barColors[j%6]}" rx="2"/>`;offset+=a})});
 else keys.forEach((k,j)=>{let coords=points.map((p,i)=>[x(i).toFixed(1),y(p[1][j]).toFixed(1)].join(',')).join(' ');svg+=`<polygon points="${L},197 ${coords} ${x(points.length-1)},197" fill="${barColors[j]}" opacity=".055"/><polyline points="${coords}" fill="none" stroke-width="2.3" stroke="${barColors[j]}" stroke-linejoin="round"/><circle cx="${x(points.length-1)}" cy="${y(points.at(-1)[1][j])}" r="3.4" fill="${barColors[j]}"/>`});
 points.forEach((p,i)=>{if(i%Math.ceil(points.length/7)===0)svg+=`<text text-anchor="middle" x="${x(i)}" y="218">${esc(p[0])}</text>`});
 return legend(keys)+`<div class="plot" data-plot="${id}"><svg viewBox="0 0 ${width} 226">${svg}<line visibility="hidden" class="tracker" y1="8" y2="197"/></svg></div><div class="plot-value">${esc(chartValue(plotted[id],points.length-1))}</div>`
}
function chartValue(t,i){let p=t.points[i];return p[0]+'　'+t.keys.map((k,j)=>k+' '+fmt(p[1][j])+t.unit).join('　')}
function trend(){return chart(['磁盘使用率','内存使用率'],trendData().map(h=>[clock(h.at),[+h.disk,+h.memory]]))}
function usageChart(){
 const keys=([...new Set(cfg.bills.map(b=>b.title))].slice(0,5));
 if(!keys.length)return blank('还没有用量记录','填写日期、模型、Token 数和费用后，即可查看趋势。',add('记一笔','bills'));
 if((cfg.bills.some(b=>!keys.includes(b.title))))keys.push('其余模型');
 return chart(keys,rangeDays(28).map(d=>[prettyDay(d),keys.map((k,j)=>(sum(cfg.bills.filter(b=>b.date===stamp(d)&&(j===5?!keys.slice(0,5).includes(b.title):b.title===k)),'tokens')))]),true,'')
}
const events=()=>(cfg.events);
const eventTime=e=>new Date(e.date+'T'+e.time);
function upcoming(){
 let a=((events())).filter(e=>eventTime(e)>=now()).sort((a,b)=>eventTime(a)-eventTime(b)).slice(0,5).map(e=>item(`<div class="inline"><span class="time">${e.time}</span><span class="ellipsis">${esc(e.title)}</span></div>`,e.date===today()?'今天':e.date===stamp(plusDay(now(),1))?'明天':prettyDay(eventTime(e)),'edit:events:'+e.id));
 {
   for(const t of cfg.tasks.filter(t=>!t.done))if(a.length<5)a.push(item(esc(t.title),chip('待办','blue'),'edit:tasks:'+t.id));
   for(const t of ops.checks||[])if(!t.checkedAt&&a.length<5)a.push(item(esc(t.title),cadence[t.cadence]||'待核对','go:tasks:checks'))
 }
 return panel('接下来',a.join('')||blank('接下来没有安排','本机日程和待办会显示在这里。',add('新建日程','events')),all('calendar'),'','compact')
}
function recent(){
 let a=([...(ops.backups||[]).flatMap(b=>[[backupName(b)+'产生备份',b.latestAt,'backups'],[backupName(b)+'备份校验',b.verification?.checkedAt,'backups']]),...(ops.checks||[]).filter(x=>x.checkedAt).map(t=>[t.title,t.checkedAt,'tasks:checks']),...cfg.changes.map(c=>[c.title,c.at,c.page]),['读取服务器快照',ops.at,'services']].filter(x=>x[1]).sort((a,b)=>new Date(b[1])-new Date(a[1])).slice(0,6));
 return panel('最近发生的事',a.map(([name,time,to])=>item(`<span class="ellipsis">${esc(name)}</span>`,(date(time)),'go:'+to)).join('')||blank('暂无记录'),all('docs:changes'),'','compact')
}
function quick(full=false){let p=full?Object.keys(pages).filter(k=>k!=='links'):['services','backups','calendar','docs','flow','tasks'];return `<div class="quick ${full?'quick-large':''}">${p.map((k,i)=>`<button data-act="go:${k}"><i style="background:${['#2787eb','#2dab70','#e68c35','#815bca','#4476d2','#c56589'][i%6]}">${ico(k)}</i>${pages[k]}</button>`).join('')}</div>`}
const liveTotal=(key)=>ops[key]?.length??'—';
function homeStats(){
 const services=ops.services||[],containers=ops.containers||[],back=ops.backups||[],probes=Object.values(ops.health||{}),sb=syncedBilling();
 const hasTodaySpend=sb.todayUSD>0||sb.todayCNY>0||sb.todayBills>0;
 let data=([['登记项目',liveTotal('projects'),'运维看板范围','projects'],['运行中服务',ops.at?services.filter(s=>s.ActiveState==='active').length+' / '+services.length:'—','包含定时器','services'],['容器运行',ops.at?containers.filter(s=>s.State==='running').length+' / '+containers.length:'—','Docker','services:containers'],['接口响应',probes.length?probes.filter(s=>s>=200&&s<300).length+' / '+probes.length:'—','HTTP 2xx','services:health'],['备份已校验',back.length?back.filter(verified).length+' / '+back.length:'—','匹配最新文件','backups'],['今天花费',hasTodaySpend?sb.todayDisplay:(sb.rows.length?'$0.00':'—'),hasTodaySpend?'账单 + 余额同步':(sb.rows.length?sb.rows.length+' 个模型已同步':'尚未记账'),'usage']]);
 return grid('six',data.map(a=>stat(...a)).join(''))
}
views.home=()=>{
 const t=now(),hrs=t.getHours(),ringList=usageRingAccounts(),rs=(ringList.length?accountRings().slice(0,7):resourceRings()),ai=(ringList.length);
 const summary=(!ops.at?(refreshing?'正在读取':'看板未连接'):!statusOK()?sourceNote():ops.errors||ops.failed?.length||ops.findings?.length?'有项目待核实':'采集正常');
 let tail=(['最新备份','存储空间','AI 浏览器']);
 const lower=[((ops.backups||[]).map(b=>[backupName(b),date(b.latestAt)])),([...(ops.resources?.mounts||[])].map(r=>[r.path.split('/').pop(),size(r.free)+' 可用'])),(life.state==='ok'?life.instances.slice(0,3).map(i=>[i.name,i.status]):[])];
 return heading(hrs<6?'夜深了':hrs<12?'早上好':hrs<18?'下午好':'晚上好',t.toLocaleDateString('zh-CN',{month:'long',day:'numeric',weekday:'long'})+(('　·　'+(ops.at?'采集于 '+date(ops.at):'个人控制台'))),`<button class="pill ${(summary==='采集正常')?'green':'orange'}" data-act="${('go:settings')}">${dot('small')}${esc(summary)}</button>`+((refreshBtn())))+
 stack(homeStats()+grid('wide',panel(ai?'AI 剩余额度':'资源使用率',rs.length?rings(rs):blankOps(),all(ai?'usage':'host'),ai?(('自动采集 · 本周 / 5 小时 / 余额')):'外圈磁盘，内圈内存')+upcoming())+
 section('主机',(''), 'host')+hostCards(false)+grid('wide',panel(('服务器资源趋势'),(trend()),(rangeUI()),(''))+recent())+
 ((grid('three',tail.map((t,i)=>panel(t,lower[i].map(a=>pair(...a)).join('')||(i===2?blank(lifeLabel(),'',''+mini('查看连接','go:browsers')):blank('暂无记录')),all(['backups','backups:storage','browsers'][i]))).join(''))+
 grid('',panel('协作任务',(((collab.runs||[]).slice(0,2).map(r=>item(label(r.goal,date(r.created)),tag(runStates[r.state]||r.state,r.state==='done'?'green':'blue'),'go:flow')).join('')+cfg.tasks.filter(t=>!t.done).slice(0,3).map(t=>item(esc(t.title),'待办','edit:tasks:'+t.id)).join('')))||blank('暂无协作任务','前往协同工作台新建任务或添加待办。',mini('打开协同','go:flow')),all('flow'))+panel('常用入口',quick(),all('links'))))))
};
views.host=()=>{
 const mode=tab||'overview',db=ops.db?.[0],c=db?.cloud||{},m=ops.mac||{},r=ops.resources||{};
 let body=hostCards(true);
 if(mode==='trend')body=panel('服务器资源趋势',trend(),rangeUI(),'按采集时间')+row(`<p class="sub">${trendData().length} 条采样 · 截至 ${date(ops.at)}</p>`,btn('导出 CSV','export'));
 if(mode==='db')body=db?grid('',panel('云监控',pair('采样时间',date(c.sampledAt,true))+pair('查询时间',date(c.queriedAt,true))+pair('CPU',percent(c.cpuPercent))+pair('内存',percent(c.memoryPercent))+pair('存储',size(c.storageUsedBytes)+' / '+size(c.storageTotalBytes)),tag(cloudFresh()?'数据有效':'待核实',cloudFresh()?'green':'orange'))+panel('数据库',db.databases.map(d=>pair(d.name,d.status)).join('')+`<p class="sub mt">${esc(db.engine)} · 检查时间 ${date(db.checkedAt)}</p>`)):blankOps();
 if(mode==='network')body=panel('HTTP 探测',healthTable())+panel('域名证书',certTable());
 if(mode==='overview')body+=grid('',panel('云服务器',ops.host?pair('操作系统',ops.host.system)+pair('内核',ops.host.kernel)+pair('平均负载',(r.load||[]).join(' / '))+pair('根盘可用',size(r.disk?.free)):blankOps())+panel(macName,pair('系统',m.version)+pair('内存总量',size(m.ram))+pair('磁盘可用',size(m.free))+pair('运行时间',m.uptime?Math.floor(m.uptime/3600)+' 小时':'—')))+panel('资源趋势',trend(),rangeUI());
 return heading('主机与网络',(sourceNote()+' · '+date(ops.at)),(refreshBtn()))+stack(((tabs([['overview','主机'],['trend','资源趋势'],['db','数据库'],['network','网络与证书']],mode)))+body)
};
const healthTable=()=>table(['端口','关联项目','HTTP 响应'],Object.entries(ops.health||{}).filter(([p,v])=>matching(p,v,ops.projects?.find(a=>String(a.port).includes(p))?.name)).map(([p,v])=>[esc(p),esc(ops.projects?.find(a=>String(a.port).includes(p))?.name),chip(v,v>=200&&v<300?'green':'orange')]));
const certTable=()=>table(['域名','证书到期时间','剩余时间'],(ops.certs||[]).map(c=>{let n=Math.floor((new Date(c.expiresAt)-now())/86400000);return [esc(c.domain),date(c.expiresAt,true),Number.isFinite(n)?chip(n+' 天',n<15?'orange':'green'):'—']}));
views.services=()=>{
 const k=tab||'services',list=ops[k]||[];
 let content=k==='health'?healthTable():k==='containers'?table(['容器','镜像','状态','运行情况'],list.map((c,i)=>[link(c.Names,'container:'+i),`<div class="break">${esc(c.Image)}</div>`,tag(c.State,c.State==='running'?'green':'orange'),esc(c.Status)]).filter((r,i)=>matching(list[i].Names,list[i].Image,list[i].State))):table(['服务名称','运行状态','启动方式','最近结果','重启次数'],list.map((s,i)=>[link(s.Id,'service:'+i),serviceState(s),esc(s.UnitFileState),esc(s.Result||'—'),esc(s.NRestarts)]).filter((r,i)=>matching(list[i].Id,list[i].SubState,list[i].ActiveState)));
 return dataPage('服务中心',toolbar(tabs([['services','系统服务'],['containers','容器'],['health','接口探测']],k),searchField())+panel('',content.includes('<tbody></tbody>')?nothing():content),btn('打开原看板','dashboard'))
};
const projectUnits=p=>(ops.services||[]).filter(s=>(p.services||[p.service]).includes(s.Id));
const projectContainers=p=>p.containerPrefix?(ops.containers||[]).filter(c=>c.Names?.startsWith(p.containerPrefix)):[];
views.projects=()=>dataPage('全部项目',toolbar(searchField('搜索项目、类型或目录'))+(grid('three',(ops.projects||[]).map((p,i)=>!matching(p.name,p.kind,p.path)?'':`<button class="panel tile-link project" data-act="project:${i}">${row(`<h2>${esc(p.name)}</h2>`,chip(p.kind,'blue'))}<p class="sub">${esc(p.description)}</p><div class="mono muted">${esc(p.path)}</div>${row(p.exists===true?tag('目录存在'):tag(p.exists===false?'目录缺失':'目录待核实','orange'),`<span class="blue">查看详情 ›</span>`)}</button>`).join('')))+notice('这里列出原运维看板登记的项目。目录、服务和接口响应只能说明对应检查结果，业务验收请以专项记录为准。','info'),btn('打开原看板','dashboard'));
views.backups=()=>{
 const bs=ops.backups||[],r=ops.resources||{},mode=tab||'archive';
 let body=mode==='storage'?panel('服务器磁盘',[r.disk,...(r.mounts||[])].filter(Boolean).map(d=>`<div class="item"><div class="grow">${row(`<b class="mono">${esc(d.path)}</b>`,`<span>${percent(d.percent)}</span>`)}<div class="mt mb">${bar(d.percent,d.percent>85?'#ffa44c':undefined)}</div><small>已用 ${size(d.used)} / ${size(d.total)}　剩余 ${size(d.free)}</small></div></div>`).join(''))+panel('目录占用',table(['服务器目录','大小'],(ops.directories||[]).map(d=>[esc(d.path),size(d.bytes)])),'',date(ops.storageAt)):
 grid('',bs.map(b=>panel(backupName(b)+'备份',pair('最近备份',date(b.latestAt,true))+pair('保留文件',b.count+' 份 · '+size(b.bytes))+pair('校验时间',date(b.verification?.checkedAt,true))+pair('上次校验对象',b.verification?.file),verified(b)?chip('最新文件已校验','green'):chip(b.verification?.ok===false?'校验失败':'待核实','orange'))).join(''))+
 panel('备份文件',table(['来源','文件名','时间','大小','校验'],bs.flatMap(b=>b.files.map(f=>[esc(backupName(b)),`<span class="mono">${esc(f.name)}</span>`,date(f.modifiedAt,true),size(f.bytes),b.verification?.file===f.name?chip(b.verification.ok?'通过':'未通过',b.verification.ok?'green':'red'):'—']))))+notice('文件校验来自运维看板。云端备份、服务器外副本和隔离恢复需要各自的验收记录。','info');
 return dataPage('备份与存储',tabs([['archive','备份记录'],['storage','存储空间']],mode)+body)
};

function lifeLabel(){return ({login:'人生选择器需要重新登录',loading:'正在读取实例',ok:'已连接人生选择器',offline:'暂时无法连接人生选择器',missing:'未找到本机接入脚本',format:'暂时无法识别实例列表'})[life.state]||'未连接'}
const lifeTools=()=>tools(life.state==='login'?btn('复制登录命令','loginCommand'):'',btn(life.state==='loading'?'读取中…':'重新连接','life','','refresh'));
const lifePanel=()=>panel('人生选择器',life.state==='ok'?pair('实例',life.instances.length+' 个')+pair('读取时间',date(life.at,true)):`<p class="sub">${life.state==='login'?'点「复制登录命令」，在 Mac 终端粘贴并完成登录，然后点「重新连接」。验证码只需在终端输入。':'通过本机 life.py 读取实例概要。未连接时，其余功能依然可用。'}</p>`,tag(lifeLabel(),life.state==='ok'?'green':'orange'));
views.browsers=()=>{
 const a=(life.instances||[]);
 return heading('AI 浏览器',(lifeLabel()),(lifeTools()))+stack(((lifePanel()))+(a.length?grid('',a.map(x=>panel(x.name||'实例 '+x.id,`<div class="browser-screen">${ico('browsers')}<h3>${esc(x.region||x.country||'未标注地区')}</h3><small>${esc(x.mode||'浏览器实例')}</small></div>`+pair('编号',x.id),chip(x.status||'状态未知','blue'))).join('')):life.state==='ok'?blank('暂无实例'):''))
};
views.mcp=()=>heading('MCP','本机连接与可用范围',lifeTools())+stack(lifePanel()+panel('连接详情',pair('调用方式','本机命令行')+pair('只读工具','workbench_overview')+pair('可用数据','实例名称、类型、地区和状态')+item('查看实例','AI 浏览器 ›','go:browsers'))+panel('其他数据来源',item(label('服务器运维看板','127.0.0.1:8787 · HTTP 只读接口'),sourceNote(),'go:settings')+item(label('本机资源','macOS 系统接口'),'查看主机 ›','go:host')));
function syncedBilling(){
 const dayBills=cfg.bills.filter(x=>x.date===today()),monBills=cfg.bills.filter(x=>x.date.startsWith(today().slice(0,7)));
 let todayUSD=sum(dayBills,'cost'),todayCNY=0,monthUSD=sum(monBills,'cost'),monthCNY=0;
 const rows=[];
 for(const a of usageAccounts()){
  const bMode=a.billingMode||(a.balance!=null?'payg':'subscription');
  const bCur=(a.billingCurrency||a.currency||'USD')==='CNY'?'CNY':'USD';
  const isFree=bMode==='free_local';
  const models=Array.isArray(a.models)?a.models:[];
  const quotaText=a.balance!=null?('余额 '+curSym(a.currency)+Number(a.balance).toFixed(2))
   :(a.week!=null||a.short!=null?[a.week!=null?'本周 '+Math.round(a.week)+'%':'',a.short!=null?'5 小时 '+Math.round(a.short)+'%':''].filter(Boolean).join(' · ')
   :(isFree&&a.quota!=null?'本地不限 (100%)':a.quota!=null?(Math.round(a.quota)+'%'):(a.state==='ok'?'订阅可用':usageLabels[a.state]||a.state||'未知')));
  const billingLabel=isFree?'本地免费':bMode==='payg'?'按量余额':'按月订阅';
  let rowMonthCost=0,rowCur=bCur,costText='—',autoToday=0,autoMonth=0;
  if(a.balance!=null){
   autoToday=Number(a.spentToday)||0;autoMonth=Number(a.spentMonth)||0;
   rowMonthCost=autoMonth;rowCur=a.currency==='CNY'?'CNY':'USD';
   if(rowCur==='CNY'){todayCNY+=autoToday;monthCNY+=autoMonth}else{todayUSD+=autoToday;monthUSD+=autoMonth}
   costText=autoMonth>0?('本月 '+curSym(rowCur)+autoMonth.toFixed(2)):'本月 '+curSym(rowCur)+'0.00';
  }else if(isFree){
   costText='$0.00（本地免费）';
  }else if(a.monthlyCost!=null){
   rowMonthCost=Number(a.monthlyCost)||0;
   if(rowCur==='CNY')monthCNY+=rowMonthCost;else monthUSD+=rowMonthCost;
   costText=curSym(rowCur)+rowMonthCost.toFixed(2)+'/月';
  }else{
   costText=a.custom?'未设月费':'见订阅/账单';
  }
  const editAction=a.custom&&a.agentId?'agentEdit:'+a.agentId:(a.provider==='deepseek'?'usageKey':'');
  if(isFree&&models.length){
   for(const m of models){
    rows.push({title:m,sub:usageTitle(a)+' · 本地模型',quotaText,billingLabel,costText,rowMonthCost:0,rowCur:'USD',billName:m,editAction,state:a.state,isFree:true});
   }
  }else{
   const billName=models[0]||usageTitle(a);
   rows.push({title:usageTitle(a),sub:models.length?models.slice(0,3).join('、')+(a.modelCount>3?' 等':''):(a.subtitle||a.source||''),
    quotaText,billingLabel,costText,rowMonthCost,rowCur,billName,editAction,state:a.state,isFree});
  }
 }
 return {todayBills:dayBills.length,monthBills:monBills.length,todayTokens:sum(dayBills,'tokens'),todayUSD,todayCNY,monthUSD,monthCNY,
  todayDisplay:fmtMoneyPair(todayUSD,todayCNY),monthDisplay:fmtMoneyPair(monthUSD,monthCNY),rows};
}
function costSummary(){
 const sb=syncedBilling();
 return grid('four',[
  ['今日花费',(sb.todayDisplay)],
  ['本月花费',(sb.monthDisplay)],
  ['已同步计费模型',(sb.rows.length+' 个')],
  ['本月账单',(sb.monthBills+' 笔 · '+fmt(sb.todayTokens)+' 今日 Token')]
 ].map(([t,n])=>`<div class="stat"><span class="muted">${t}</span><strong>${n}</strong></div>`).join(''))
}
function usageBillingPanel(){
 const sb=syncedBilling();
 if(!sb.rows.length)return '';
 const body=table(['检测模型 / Agent','额度状态','计费方式','本月同步计费','操作'],sb.rows.map(r=>[
  label(r.title,r.sub),
  chip(r.quotaText,r.state==='ok'?'green':['error','quota'].includes(r.state)?'red':'orange'),
  esc(r.billingLabel),
  `<span class="mono">${esc(r.costText)}</span>`,
  tools(mini('记一笔','billModel:'+r.billName),r.editAction?mini('设置',''+r.editAction):'')
 ]));
 return panel('已检测模型计费同步',body,mini('本机检测并导入','agentDiscover'),'自动汇总余额消耗、本地免费与月度订阅');
}
views.usage=()=>{
 const a=usageAccounts(),b=cfg.bills.slice().sort((x,y)=>y.date.localeCompare(x.date));
 return heading('用量与花费','AI 账户额度自动采集并同步至计费；支持一键检测导入本机 Agent 与模型。',tools(btn('本机检测并导入','agentDiscover','','search'),btn('手动添加','agentAdd','','plus'),btn('刷新额度','usageRefresh'),add('记一笔','bills')))+stack(costSummary()
  +panel('AI 剩余额度',a.length?grid('three',a.map(usageCard).join('')):blank('还没有可自动采集的账户','Codex 与 Claude 读取本机登录态；人生选择器读取账号池；点「本机检测并导入」可自动扫描本机其他 Agent 与模型。',tools(btn('本机检测并导入','agentDiscover','primary','search'),btn('手动添加','agentAdd','','plus'),btn('刷新额度','usageRefresh'))),all('models'),'自动采集 · 每 5 分钟')
  +usageBillingPanel()
  +usageSources()+usageTrend()
  +panel('每日用量',usageChart(),'','近 28 天 · Token')
  +panel('账单明细',b.length?table(['日期','模型','Token','费用',''],b.map(x=>[esc(x.date),esc(x.title),fmt(x.tokens),money(x.cost),link('编辑','edit:bills:'+x.id)])):blank('暂无账单','手工记录的模型与费用会显示在这里，也可在上方计费同步表点「记一笔」快速带出模型名。',add('记一笔','bills'))))
};
views.models=()=>(heading('账户接入','内置额度自动采集，支持一键扫描并导入本机 Agent 与模型并同步计费。',tools(btn('本机检测并导入','agentDiscover','primary','search'),btn('手动添加','agentAdd','','plus'),btn('刷新额度','usageRefresh'),btn('数据来源','go:settings')))+stack(usageSources()+(usageAccounts().length?grid('three',usageAccounts().map(usageCard).join('')):blank('还没有接入的账户','点「本机检测并导入」自动发现并导入本机 Agent 与本地模型，或手动添加 API 入口。',tools(btn('本机检测并导入','agentDiscover','primary','search'),btn('手动添加','agentAdd','','plus'),btn('刷新额度','usageRefresh'))))+panel('说明',item(label('自动采集','每 5 分钟一次；保留 30 天采样、7 天趋势'))+item(label('本机一键检测','自动识别已安装的 Agent/IDE/CLI、本地模型服务（Ollama / LM Studio）和环境变量 Key 并直接导入'))+item(label('计费同步','本地模型自动记为 $0.00 无限本地额度；API 余额采样自动统计今日/本月消耗；订阅制 Agent 可设月费并同步到用量花费与模型榜'))+item(label('只读','令牌和 API Key 只在内存里用于一次请求，不写入页面或日志')))));
views.ranking=()=>{
 const k=tab||'tokens',byTitle=new Map();
 for(const b of cfg.bills){
  const cur=byTitle.get(b.title)||{title:b.title,cost:0,cny:0,tokens:0,source:'本机账单',quota:'—'};
  cur.cost+=Number(b.cost)||0;cur.tokens+=Number(b.tokens)||0;byTitle.set(b.title,cur);
 }
 for(const r of syncedBilling().rows){
  const cur=byTitle.get(r.title)||{title:r.title,cost:0,cny:0,tokens:0,source:'自动同步',quota:r.quotaText};
  if(cur.source==='本机账单')cur.source='账单 + 同步';
  cur.quota=r.quotaText;
  if(r.rowCur==='CNY')cur.cny+=r.rowMonthCost;else cur.cost+=r.rowMonthCost;
  byTitle.set(r.title,cur);
 }
 const a=[...byTitle.values()].sort((x,y)=>k==='cost'?(y.cost+y.cny/7.2)-(x.cost+x.cny/7.2):(y.tokens-x.tokens)||((y.cost+y.cny)-(x.cost+x.cny)));
 const top=k==='cost'?Math.max(0.01,...a.map(x=>x.cost+x.cny/7.2)):Math.max(1,...a.map(x=>x.tokens));
 return heading('模型榜','按本机账单与已检测模型同步汇总',tools(btn('本机检测并导入','agentDiscover','','search'),add('记一笔','bills')))+stack(tabs([['tokens','按用量'],['cost','按花费']],k)+panel('模型排行',a.length?table(['排名','模型','来源 / 额度','相对占比','Token','费用'],a.map((x,i)=>[i+1,esc(x.title),`${chip(x.source,'blue')} <span class="sub">${esc(x.quota)}</span>`,bar(pct(k==='cost'?(x.cost+x.cny/7.2):x.tokens,top)),fmt(x.tokens),esc(fmtMoneyPair(x.cost,x.cny))])):blank('暂无排名','记录模型用量或点「本机检测并导入」即可生成榜单。',all('usage'))))
};
const dayNames=['一','二','三','四','五','六','日'];
const weekStart=d=>plusDay(d,-((d.getDay()+6)%7));
const calColor=e=>barColors[+e.color]||barColors[0];
views.calendar=()=>{
 const weekly=calMode==='week',first=weekStart(weekly?day:new Date(day.getFullYear(),day.getMonth(),1)),dates=Array.from({length:weekly?7:42},(_,i)=>plusDay(first,i)),a=events().slice().sort((a,b)=>eventTime(a)-eventTime(b));
 const dayEvents=d=>a.filter(e=>e.date===stamp(d));
 const when=d=>d.toLocaleDateString('zh-CN',{month:'long',day:'numeric'});
 const head=heading(('日程'),weekly?first.getFullYear()+' 年　'+when(first)+' – '+when(dates[6]):day.getFullYear()+' 年 '+(day.getMonth()+1)+' 月',(add('新建日程','events')));
 const bar=row(tools(ib('back','move:-1','上一页'),btn('今天','today'),ib('next','move:1','下一页')),tabs([['week','周'],['month','月']],calMode,'calMode'));
 const ev=(e,style='')=>`<button class="event" style="--ev:${calColor(e)};${style}" data-act="edit:events:${esc(e.id)}" title="${esc(e.time+' '+e.title)}"><b>${esc(e.title)}</b> <span>${esc(e.time)}${weekly?' – '+clock(new Date(+eventTime(e)+60000*e.duration)):''}</span></button>`;
 let h='';
 if(weekly){
 const inWeek=dates.flatMap(d=>dayEvents(d)),start=Math.min(8,...inWeek.map(e=>+e.time.slice(0,2))),height=55;
 const cells=dates.map((d,i)=>{let list=dayEvents(d),startMin=e=>+e.time.slice(0,2)*60+(+e.time.slice(3,5));return `<div class="daycol ${stamp(d)===today()?'current':''}">${Array.from({length:24-start},(_,j)=>`<button class="slot" aria-label="${stamp(d)} ${j+start} 点" data-act="slot:${stamp(d)}:${j+start}"></button>`).join('')}${stamp(d)===today()&&now().getHours()>=start?`<i class="now-mark" style="top:${(now().getHours()-start+now().getMinutes()/60)*height}px"></i>`:''}${list.map(e=>{let n=startMin(e),over=list.filter(b=>startMin(b)<n+(+e.duration)&&startMin(b)+(+b.duration)>n);return ev(e,`top:${(n-start*60)*height/60+1}px;height:${Math.max(21,Math.min(1440-n,+e.duration)*height/60-2)}px;width:calc(${100/over.length}% - 5px);left:calc(${over.indexOf(e)*100/over.length}% + 2px)`)}).join('')}</div>`}).join('');
 h=`<div class="week-grid"><span></span>${dates.map((d,i)=>`<button data-act="date:${stamp(d)}" class="dayheader ${stamp(d)===today()?'blue':''}">周${dayNames[i]}　<b>${d.getDate()}</b></button>`).join('')}<div class="hourcol">${Array.from({length:24-start},(_,i)=>`<div>${pad(i+start)}:00</div>`).join('')}</div>${cells}</div>`
 }else h=`<div class="month-grid">${dayNames.map(n=>`<div class="dayheader">星期${n}</div>`).join('')}${dates.map(d=>`<div class="month-day"><button class="${stamp(d)===today()?'blue':d.getMonth()!==day.getMonth()?'muted':''}" data-act="date:${stamp(d)}">${d.getDate()}</button>${dayEvents(d).map(e=>ev(e)).join('')}</div>`).join('')}</div>`;
 return head+stack(bar+panel('',h)+panel('日程清单',dates.flatMap(d=>dayEvents(d)).map(e=>item(label(e.title,e.date+'　'+e.time),e.duration+' 分钟','edit:events:'+e.id)).join('')||blank('本期暂无日程')))
};
views.tasks=()=>{
 const k=tab||'mine',list=cfg.tasks.filter(t=>matching(t.title,t.note)&&(k==='done'?t.done:!t.done));
 return heading('任务','本机待办独立保存，运维清单按原看板显示。',add('新建任务','tasks'))+stack(toolbar(tabs([['mine','待办'],['done','已完成'],['checks','运维清单']],k),searchField())+(k==='checks'?panel('运维清单',(ops.checks||[]).filter(t=>matching(t.title,t.detail)).map(t=>item(label(t.title,t.detail),`${esc(cadence[t.cadence])} · ${t.checkedAt?date(t.checkedAt):'待核对'}`)).join('')||(ops.at?nothing():blankOps()),mini('打开原看板','dashboard'),sourceNote()):panel(k==='mine'?'待办事项':'已完成',list.map(t=>`<div class="item"><input type="checkbox" aria-label="切换完成状态" data-task="${esc(t.id)}" ${t.done?'checked':''}><button class="grow break" data-act="edit:tasks:${esc(t.id)}">${label(t.title,t.note||'')}</button>${link('编辑','edit:tasks:'+t.id)}</div>`).join('')||(filter?nothing():blank(k==='mine'?'暂无待办事项':'还没有已完成的任务','',k==='mine'?add('新建任务','tasks'):''))))+panel('协同',((collab.runs||[]).slice(0,3).map(r=>item(label(r.goal,date(r.created)),tag(runStates[r.state]||r.state,r.state==='done'?'green':'blue'),'go:flow')).join(''))||item(label('协同工作台','按任务书拆分执行与独立审核'),chip('前往工作台','blue'),'go:flow'),all('flow')))
};
views.links=()=>heading('快捷入口','按 ⌘ K 搜索页面、项目、服务和日程')+stack(panel('我的控制台',quick(true))+panel('本机',item(label('服务器运维看板',cfg.dashboardURL||'未接入'),cfg.dashboardURL?'用浏览器打开 ↗':'接入 ›',cfg.dashboardURL?'dashboard':'editDashboard')+item('个人控制台数据目录','在访达中打开 ↗','dataFolder')));
views.settings=()=>heading('通用设置','个人控制台 1.16 · macOS',refreshBtn())+stack(panel('数据来源',item(label('服务器运维看板',cfg.dashboardURL||'未接入'),'配置地址 ›','editDashboard')+pair('最近采集',date(ops.at,true))+item('自动读取间隔',select('interval',[[0,'关闭'],[15,'15 秒'],[30,'30 秒'],[60,'1 分钟'],[300,'5 分钟']],cfg.interval))+item(label('本机数据','日程、任务、用量记录和上次运维快照'),'在访达中打开 ›','dataFolder'))+lifePanel()+lifeTools()+usageSources()+panel('显示与操作',item('显示或隐藏侧栏','⌘ B','sidebar')+item('搜索或跳转','⌘ K','search')+item('刷新数据','⌘ R','refresh')+item('返回概览','⌘ 1','go:home')+item('权限与隐私','安全 ›','go:security')));
views.security=()=>heading('安全','本机数据和访问范围')+stack(panel('访问范围',pair('服务器运维','只读本地看板快照')+pair('人生选择器','只读实例概要与账号池')+pair('AI 账户与 Agent 检测','只读本机 Codex / Claude / Antigravity 配额、本地模型、DeepSeek 余额及自定义 Agent 检测')+pair('协同工作台','任务书与交付保存在本机任务文件夹，外部派发前自动拦截疑似凭据')+pair('日程、任务与账单','仅保存在当前 Mac 用户目录'))+panel('本机文件',`<p class="sub">控制台使用本机 JSON 文件保存数据，未额外加密。DeepSeek 与自定义 Agent 的 API Key 保存在本机数据目录的 secrets.json（权限 600），不会显示在页面或日志里。请勿将登录口令或验证码填入日程、任务或账单。</p>`+item('查看账户接入','模型入口 ›','go:models')+item('查看本机文件','打开访达 ›','dataFolder'))+panel('域名证书',ops.at?certTable():blankOps(),refreshBtn(),date(ops.at,true)));


function manual(){

 let a=[];
 const put=(g,name,desc,state,act,host='云服务器',parent='')=>a.push({g,name,desc,state,act,host,parent});
 for(const [i,p] of (ops.projects||[]).entries())put('应用与发布',p.name,p.description,p.exists?'目录存在':p.exists===false?'目录缺失':'待核实','project:'+i);
 for(const [i,s] of (ops.services||[]).entries())put('系统服务',s.Id,[s.SubState,s.UnitFileState].filter(Boolean).join(' · '),s.ActiveState==='active'?'运行中':s.ActiveState==='failed'?'异常':s.Result==='success'&&s.ExecMainExitTimestamp?'上次成功':'未运行','service:'+i,'云服务器',ops.projects.find(p=>(p.services||[p.service]).includes(s.Id))?.name);
 for(const [i,c] of (ops.containers||[]).entries())put('容器',c.Names,c.Status,c.State==='running'?'运行中':c.State,'container:'+i,'云服务器',ops.projects.find(p=>p.containerPrefix&&c.Names.startsWith(p.containerPrefix))?.name);
 for(const b of ops.backups||[])put('备份',backupName(b)+'备份',date(b.latestAt)+' · '+size(b.bytes),verified(b)?'已校验':'待核实','go:backups');
 for(const d of ops.db?.[0]?.databases||[])put('数据库',d.name,'最近检查 '+date(ops.db[0].checkedAt),d.status,'go:host:db','商城 RDS');
 for(const x of ops.resources?.mounts||[])put('数据与存储',x.path.split('/').pop(),x.path,percent(x.percent)+' 已用','go:backups:storage');
 if(ops.mac)put('管理与编排','个人控制台','本机日程、任务及运维采集','运行中','go:settings',macName);
 return a
}
const healthy=x=>['运行中','在线','已校验','目录存在','healthy','上次成功','ok'].includes(x.state);
const stateColor=x=>healthy(x)?'green':['异常','目录缺失','failed'].includes(x.state)?'red':'blue';
const by=(a,key)=>[...new Set(a.map(x=>x[key]))].map(k=>[k,a.filter(x=>x[key]===k)]);
let zoom=1,domain='',machine='',graphFocus='',audience='',runFilter='';
const changeList=()=>(cfg.changes.map(c=>item(esc(c.title),date(c.at,true),'go:'+c.page)).join('')||blank('暂无本机变更','新建、修改或删除本机记录后会显示在这里。'));
const zoomTools=()=>tools(mini('缩小','zoom:-1'),mini('适应宽度','zoom:0'),mini('放大','zoom:1'),`<small>${Math.round(zoom*100)}%</small>`);
function architecture(a){
 return panel('架构图',`<p class="sub mb">${dot()} 已观测　　 ${dot('blue')} 其他状态　　 选择名称查看详情</p><div class="diagram"><div class="node-map" style="width:${zoom*100}%;min-width:580px">${by(a,'host').map(([h,s])=>`<section><h3>${esc(h)} <small>${s.length} 项</small></h3>${by(s,'g').map(([g,l])=>`<div class="diagram-line"><b>${esc(g)}</b><div>${l.map(x=>`<button data-node="${a.indexOf(x)}" data-act="relation:${a.indexOf(x)}" title="${esc(x.name)}">${dot(stateColor(x))}<span class="ellipsis">${esc(x.name)}</span></button>`).join('')}</div></div>`).join('')}</section>`).join('')}</div></div>`+relationNote(a),zoomTools(),'选中节点查看关联')+panel('项目与组件',a.filter(x=>x.parent).map(x=>item(esc(x.parent)+' → '+esc(x.name),'查看 ›','entry:'+a.indexOf(x))).join('')||((blank('没有登记关联'))))
}
function guide(){
 return panel('使用指南',[
 ['查找项目','按 ⌘ K 搜索项目、服务、容器、任务或日程，按回车进入详情。'],['看懂数据','概览上的时间来自本机运维看板。离线或采集过期时，会标出快照时间。'],['查看服务','点开系统服务查看运行状态、最近结果或启动时间。待触发的定时器不计为故障。'],['查看备份','按文件名核对最近一次校验对象。目录存在、文件校验及恢复演练分别记录。'],['管理日程','在周视图中点选时间格，或在月视图中选中日期。点击已有日程可以修改或删除。'],['协同工作台','在协同页新建任务书，自动按难度拆分查证、执行与独立审查；通过三栏实时流程图点击任意节点查看详情与证据。']].map(([x,y])=>item(label(x,y))).join(''))
}
views.docs=()=>{
 let k=tab||'overview',s=sub||'manual',a=manual(),groups=by(a,'g'),hosts=by(a,'host'),count=a.filter(x=>x.state==='在线').length;
 const toolTabs=[['rules','AI 协作规范'],['manual','服务器说明书'],['access','接入文档（Skills/MCP）'],['prompt','Prompt 模板']];
 const h=heading(toolTabs.find(x=>x[0]===s)[1],(a.length+' 项登记 · '+sourceNote()+' · '+date(ops.at)),(btn('刷新','refresh')))+toolbar(tabs(toolTabs,s,'sub'));
 if(s==='rules')return h+handbookBody();
 if(s==='prompt')return h+panel('Prompt 模板',['汇总本次快照中各项目的可见状态、采集时间和缺失证据。请区分服务运行与业务验收。','按备份组核对最新文件、校验对象与时间。列出仍需确认的云端副本和恢复演练。','把需求拆成可独立验收的任务。为每个任务写清依赖、交付物和验收标准。'].map((t,i)=>item(label(['项目核对','备份复核','任务拆分'][i],t),'选取文本 ›','prompt:'+i)).join(''));
 if(s==='access')return h+stack(panel('MCP',(item('人生选择器',esc(lifeLabel()),'go:mcp')))+panel('说明书',a.map((x,i)=>item(label(x.name,x.desc),tag(x.state,stateColor(x)),'entry:'+i)).join(''),'',a.length+' 份 · 根据登记信息生成'));
 const nav=tabs([['overview','总览'],['catalog','能力目录'],['map','架构图'],['status','状态'],['changes','变更'],['guide','使用指南']],k,'tab','line');
 let content='';
 if(k==='overview')content=tools(`<span class="pill">${(a.length+' 已登记')}</span><span class="pill">${(hosts.length+' 台主机')}</span>`)+grid('wide top',panel('按领域找',groups.map(([g,l])=>item(`<b>${esc(g)}</b><p class="sub clamp">${esc(l.map(x=>x.name).join('、'))}</p>`,l.length+' 项'+(('')),'domain:'+g)).join(''),'','点一行看里面有什么')+stack(panel(('数据来源'),(item('运维看板',sourceNote(),'go:settings')+item('本机资源','macOS','go:host')+item('浏览器实例',lifeLabel(),'go:mcp')))+panel('机器',hosts.map(([t,x])=>item(`<b>${esc(t)}</b>　<small>${x.length} 项</small>`,t===macName?'本机':date((ops.at)),'machine:'+t)).join(''))));
 if(k==='catalog'||k==='status'){
 let shown=a.filter(x=>(!domain||x.g===domain)&&(!machine||x.host===machine)&&(!audience||x.aud?.includes(audience))&&(!runFilter||x.state===runFilter)&&matching(x.name,x.host,x.desc,x.state));
 content=toolbar(searchField('名称、用途或主机'),'领域',select('domain',[['','全部'],...groups.map(([g])=>[g,g])],domain),'主机',select('machine',[['','全部'],...hosts.map(([g])=>[g,g])],machine),(''),k==='status'?'运行状态 '+select('runFilter',[['','全部'],...[...new Set(a.map(x=>x.state))].map(s=>[s,s])],runFilter):'',mini('重置','reset'));
 content+=!shown.length?nothing():k==='catalog'?`<div class="catalog">${by(shown,'g').map(([g,list])=>panel(g,list.map(x=>item(`<div class="inline">${dot(stateColor(x))}<div class="break">${label(x.name,x.desc)}</div></div>`,(chip(x.host,'blue')),'entry:'+a.indexOf(x))).join(''),'',list.length+' 项')).join('')}</div>`:grid('four',hosts.map(([name,l])=>panel(name,((pair('记录',l.length+' 项')))+`<small>${name===macName?'本机':date((ops.at),true)}</small>`)).join(''))+panel('',table(['能力','领域 / 主机','状态',...(([]))],shown.map(x=>[link(x.name,'entry:'+a.indexOf(x)),esc(x.g+' / '+x.host),chip(x.state,stateColor(x)),...(([]))])))
 }
 if(k==='map')content=architecture(a);
 if(k==='changes')content=panel('需要核对',(!statusOK()?item(sourceNote()):(ops.findings||[]).map(x=>item(label(x.title,x.detail))).join('')||item('看板未列出异常项')))+panel(('本机变更时间线'),changeList())+((''));
 if(k==='guide')content=guide();
 return h+nav+stack(content)
};
views.graph=()=>{
 const a=manual(),gs=by(a,'g'),cx=550,cy=332;
 let edges='',nodes='',middle='';
 for(const [j,[name,list]] of gs.entries()){
 let angle=j*Math.PI*2/gs.length-.7,px=cx+Math.cos(angle)*331,py=cy+Math.sin(angle)*202,col=barColors[j%6],active=!graphFocus||name===graphFocus;
 edges+=`<path stroke="${col}" opacity=".45" d="M550 332 Q${px} 332 ${px} ${py}" fill="none"/>`;
 list.forEach((x,i)=>{let theta=i*2*Math.PI/list.length+.25,rx=list.length===1?65:106+(i%2)*22,xx=px+Math.cos(theta)*rx,yy=py+Math.sin(theta)*rx*.64;
 edges+=`<path stroke="${col}" opacity=".46" d="M${px} ${py} L${xx} ${yy}"/>`;
 nodes+=`<g data-act="entry:${a.indexOf(x)}" opacity="${active?1:.25}"><title>${esc(x.name)}</title><circle r="6" fill="${col}" cx="${xx}" cy="${yy}"/><text class="${list.length>9&&graphFocus!==name?'hide-label':''}" x="${xx}" y="${yy+19}">${esc(x.name.length>13?x.name.slice(0,11)+'…':x.name)}</text></g>`});
 middle+=`<g data-act="focus:${name}"><rect x="${px-56}" y="${py-15}" width="112" height="30" rx="15" fill="#212127" stroke="${col}"/><text class="strong" x="${px}" y="${py+5}">${name}</text></g>`
 }
 return heading('知识图谱','按说明书领域整理 · 选择节点查看详情',zoomTools())+stack(panel('',`<div class="graph"><svg viewBox="0 0 1100 664" style="width:${zoom*100}%">${edges}${nodes}${middle}<g data-act="go:docs"><circle cx="550" cy="332" r="52" fill="#17324e" stroke="#58aaff"/><text class="strong" x="550" y="337">服务器说明书</text></g></svg></div>`)+tools(...gs.map(([g])=>btn(g,'focus:'+g,'mini '+(graphFocus===g?'blue':''))))+(graphFocus?panel(graphFocus,a.map((x,i)=>x.g===graphFocus?item(esc(x.name),esc(x.host),'entry:'+i):'').join('')):''))
};

let related=-1;
function relations(a){
 const names=(a.filter(x=>x.parent).map(x=>[x.parent,x.name]));
 return names.map(p=>p.map(name=>a.findIndex(x=>x.name===name))).filter(p=>!p.includes(-1))
}
function relationNote(a){
 if(!a[related])return `<p class="sub mt">${('箭头从项目指向登记的服务或容器。')} 点选节点可突出关联，再点取消。</p>`;
 let x=a[related],pairs=relations(a).filter(p=>p.includes(related));return item(label(x.name,x.desc),mini('查看详情','entry:'+related))+`<div class="actions">${pairs.map(([i,j])=>mini(a[i].name+' → '+a[j].name,'relation:'+(related===i?j:i))).join('')||'<small>未登记其他关联</small>'}</div>`
}
function drawRelations(){
 const map=$('.node-map');if(!map)return;
 map.querySelector('svg')?.remove();
 const rect=map.getBoundingClientRect(),a=manual(),arrows=relations(a),node=n=>map.querySelector('[data-node="'+n+'"]');
 const pos=n=>{let b=node(n).getBoundingClientRect();return {left:b.left-rect.left,right:b.right-rect.left,y:b.top+b.height/2-rect.top,x:b.left+b.width/2-rect.left}};
 let out='';
 for(const [i,j] of arrows){
   if(!node(i)||!node(j))continue;
   let from=pos(i),to=pos(j),dir=from.x<to.x?1:-1,s=dir===1?from.right:from.left,e=dir===1?to.left:to.right;
   if(Math.abs(from.x-to.x)<10){dir=-1;s=from.right;e=to.right}
   let via=s+(s===from.right?4:-4),bend=e-dir*4,mid=to.y-20;
   let active=related===i||related===j;
   out+=`<path d="M${s} ${from.y} H${via} V${mid} H${bend} V${to.y} H${e}" stroke="${active?'#65bcff':'#8b8b96'}" opacity="${active?1:related===-1?.57:.1}" marker-end="url(#${active?'selectedArrow':'arrow'})"/>`;
   if(active){node(i).classList.add('associated');node(j).classList.add('associated')}
 }
 node(related)?.classList.add('picked');
 map.insertAdjacentHTML('afterbegin',`<svg class="relation-lines" width="${map.scrollWidth}" height="${map.scrollHeight}" aria-hidden="true"><defs>${['arrow','selectedArrow'].map((m,i)=>`<marker id="${m}" viewBox="0 0 6 6" refX="5" refY="3" markerWidth="5" markerHeight="5" orient="auto"><path d="M0 0L6 3 0 6Z" fill="${i?'#65bcff':'#8b8b96'}"/></marker>`).join('')}</defs>${out}</svg>`)
}
new ResizeObserver(()=>drawRelations()).observe($('#main'));
