'use strict';
const $=s=>document.querySelector(s), $$=s=>[...document.querySelectorAll(s)];
const esc=x=>String(x??'—').replace(/[&<>\"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const send=(action,value)=>window.webkit.messageHandlers.app.postMessage({action,value:value??null});
const path={
home:'M3 10 12 3l9 7v11h-6v-7H9v7H3Z',
calendar:'M5 5h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V7q0-2 2-2M3 10h18M8 3v4m8-4v4',
projects:'M3 5h7l2 3h9v12H3ZM3 11h18',
host:'M5 3h14q2 0 2 2v10q0 2-2 2H5q-2 0-2-2V5q0-2 2-2M12 17v4m-5 0h10',
services:'M2 12h5l3-9 5 18 3-9h4',
backups:'M2 4h20v5H2zM4 9v12h16V9M9 13h6',
browsers:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2Q4 12 12 22Q20 12 12 2',
usage:'M4 20v-9m8 9V3m8 17v-6',
models:'M12 2 3 7v10l9 5 9-5V7ZM3 7l9 5 9-5M12 12v10',
ranking:'M7 3h10v6a5 5 0 0 1-10 0ZM7 5H2q0 7 5 7m10-7h5q0 7-5 7m-5 3v5m-5 1h10',
mcp:'M8 3v6m8-6v6M5 9h14v3a7 7 0 0 1-14 0ZM12 19v3',
links:'M3 5q0-2 2-2h3q2 0 2 2v3q0 2-2 2H5Q3 10 3 8ZM14 5q0-2 2-2h3q2 0 2 2v3q0 2-2 2h-3q-2 0-2-2ZM3 16q0-2 2-2h3q2 0 2 2v3q0 2-2 2H5q-2 0-2-2ZM14 16q0-2 2-2h3q2 0 2 2v3q0 2-2 2h-3q-2 0-2-2Z',
docs:'M5 3h11l4 4v14H5ZM9 10h7m-7 4h7',knowledge:'M3 5q0-2 2-2h5v18H5q-2 0-2-2ZM12 3h5q2 0 2 2v14q0 2-2 2h-5ZM12 3v18',
graph:'M8 5a3 3 0 1 1-6 0 3 3 0 1 1 6 0M22 8a3 3 0 1 1-6 0 3 3 0 1 1 6 0M13 19a3 3 0 1 1-6 0 3 3 0 1 1 6 0M8 5l8 2M6 8l3 8m3 1 6-7',
flow:'M3 3h7v6H3zM14 15h7v6h-7zM6 9v6q0 3 3 3h5M10 6h5q3 0 3 3v6',
tasks:'m3 5 2 2 4-4m3 2h9M3 12l2 2 4-4m3 2h9M3 19l2 2 4-4m3 2h9',
settings:'M3 7h3m5 0h10M3 17h10m5 0h3M11 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0M18 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0',
security:'M12 2 3 6v6q0 6 9 10 9-4 9-10V6Z',
search:'M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0m-2 6 6 6',
refresh:'M20 9a8 8 0 1 0-1 8M20 3v6h-6',sidebar:'M3 4h18v16H3ZM9 4v16',
close:'M6 6l12 12M6 18 18 6',plus:'M12 4v16M4 12h16',minus:'M4 12h16',back:'M15 5l-7 7 7 7',next:'m9 5 7 7-7 7',
check:'M4 12l5 5 11-11',clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2',
play:'M6 4v16l13-8Z',pause:'M8 5v14m8-14v14',exit:'M9 3H3v18h6m-1-9h13m-5-5 5 5-5 5',
server:'M3 3h18v7H3ZM3 14h18v7H3ZM6 6h1m-1 11h1',
cloud:'M7 19h11a4 4 0 1 0 0-8A7 7 0 0 0 4 10a5 5 0 0 0 3 9Z',
gift:'M2 8h20v4H2ZM4 12v9h16v-9M12 8v13M12 8Q3 8 6 4q3-3 6 4Q21 8 18 4q-3-3-6 4'
};
const ico=(name,cl='')=>`<svg aria-hidden="true" class="icon ${cl}" viewBox="0 0 24 24"><path d="${path[name]||path.home}"/></svg>`;
const groups=[['总览',['home','概览'],['calendar','日程'],['projects','全部项目']],['主机',['host','主机与网络'],['services','服务中心'],['backups','备份与存储'],['browsers','AI 浏览器']],['AI',['usage','用量与花费'],['models','模型入口'],['ranking','模型榜'],['mcp','MCP']],['资料',['links','快捷入口'],['docs','说明书与资料'],['graph','知识图谱'],['knowledge','知识库']],['协作',['flow','协同'],['tasks','任务']],['设置',['settings','通用设置'],['security','安全']]];
const pages=Object.fromEntries(groups.flatMap(g=>g.slice(1)));
const colors=['#f39a60','#6ea1ff','#45c8b3','#c38df0','#47c9b4','#b59bf7','#f0b361'];
let page='home',tab='',sub='',live={},life={state:'loading'},ops={},cfg={events:[],tasks:[],accounts:[],bills:[],interval:30,links:[],changes:[]},range=6,filter='',day=new Date(),calMode='week',selected='',refreshing=false;
let usageInfo={at:null,accounts:[],providers:[],agents:[]},usageFocus=0,usageSpan='d7';
const now=()=>(new Date());
const pad=n=>String(n).padStart(2,'0');
const stamp=d=>`${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}`;
function date(x,full=false){if(!x)return '未记录';const d=new Date(x);return isNaN(+d)?'未记录':`${full?d.getFullYear()+'/':''}${d.getMonth()+1}/${d.getDate()} ${pad(d.getHours())}:${pad(d.getMinutes())}`}
const clock=x=>date(x).split(' ').at(-1);
function ago(x){if(!x)return '未记录';let n=Math.max(0,(now()-new Date(x))/1000);return n<60?'刚刚':n<3600?Math.floor(n/60)+' 分钟前':n<86400?Math.floor(n/3600)+' 小时前':Math.floor(n/86400)+' 天前'}
function size(x){if(x==null||!Number.isFinite(+x))return '—';let n=+x,u=['B','KB','MB','GB','TB'],i=0;while(n>=1024&&i<4){n/=1024;i++}return `${+n.toFixed(i>=3?1:0)} ${u[i]}`}
const pct=(a,b)=>b&&a!=null?Math.round(a/b*100):null;
const percent=x=>x==null?'—':Math.round(x)+'%';
const clamp=x=>Math.max(0,Math.min(100,Number(x)||0));
const fmt=x=>x==null?'—':x>=1e9?+(x/1e9).toFixed(2)+'B':x>=1e6?+(x/1e6).toFixed(1)+'M':x>=1000?+(x/1000).toFixed(1)+'K':String(x);
const btn=(label,act,cl='',icon='')=>`<button type="button" data-act="${esc(act)}" class="btn ${cl}">${icon?ico(icon):''}${esc(label)}</button>`;
const ib=(i,act,label,cls='')=>`<button class="ib" data-act="${esc(act)}" title="${esc(label)}" aria-label="${esc(label)}">${ico(i,cls)}</button>`;
const link=(name,act)=>`<button class="link" data-act="${esc(act)}">${esc(name)}</button>`;
const dot=(cl='green')=>`<i class="dot ${cl}"></i>`;
const tag=(t,cl='green')=>`<span class="tag ${cl}">${dot('small')}${esc(t)}</span>`;
const chip=(t,cl='')=>`<span class="chip ${cl}">${esc(t)}</span>`;
const badge=(x,c)=>`<span class="badge" style="background:${c}">${esc(x)}</span>`;
const title=(t,h='')=>`<div class="title"><h2>${esc(t)}</h2>${h?`<span class="sub">${esc(h)}</span>`:''}</div>`;
const panel=(t,body,more='',hint='',cl='')=>`<section class="panel ${cl}">${t?`<div class="panel-head">${title(t,hint)}${more}</div>`:''}${body}</section>`;
const blank=(t,detail='',action='')=>`<div class="empty"><h3>${esc(t)}</h3>${detail?`<p class="sub">${esc(detail)}</p>`:''}${action}</div>`;
const notice=(t,cl='')=>`<div class="notice ${cl}">${esc(t)}</div>`;
const grid=(cl,content)=>`<div class="grid ${cl}">${content}</div>`;
const stack=c=>`<div class="stack">${c}</div>`;
const row=(a,b,cl='')=>`<div class="row ${cl}">${a}${b}</div>`;
const section=(t,h,go)=>`<div class="section-title">${title(t,h)}${go?link('全部','go:'+go):''}</div>`;
const item=(left,right='',action='',cl='')=>`<${action?'button data-act="'+esc(action)+'"':'div'} class="item ${cl}"><div class="grow">${left}</div><span class="right muted">${right}</span></${action?'button':'div'}>`;
const pair=(a,b)=>item(esc(a),esc(b));
const stat=(t,n,note,to)=>`<button class="stat" data-act="go:${to}"><span class="muted">${esc(t)}</span><strong>${esc(n)}</strong><span class="sub ellipsis">${esc(note)}</span></button>`;
const bar=(x,c='#509fff')=>`<span class="bar"><i style="width:${clamp(x)}%;--bar:${c}"></i></span>`;
const meter=(name,x,extra='',color)=>`<div class="meter"><span>${esc(name)}</span>${bar(x,color)}<b>${percent(x)}</b>${extra?`<span class="sub">${esc(extra)}</span>`:''}</div>`;
const tabs=(values,current,action='tab',cl='')=>`<div class="${cl==='line'?'tabline':'tabbar '+cl}">${values.map(([id,t])=>`<button type="button" aria-pressed="${id==current}" class="${id==current?'active':''}" data-act="${action}:${id}">${esc(t)}</button>`).join('')}</div>`;
const table=(head,rows)=>`<div class="tablewrap"><table><thead><tr>${head.map(t=>`<th>${esc(t)}</th>`).join('')}</tr></thead><tbody>${rows.map(r=>`<tr>${r.map(x=>`<td>${x}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;
const heading=(t,h='',tools='')=>`<header class="heading"><div class="inline"> <span class="menuBtn">${ib('sidebar','sidebar','显示侧栏')}</span><div><h1>${esc(t)}</h1>${h?`<p>${esc(h)}</p>`:''}</div></div><div class="actions">${('')}${tools}</div></header>`;
const all=key=>link('全部','go:'+key);
const usageAccounts=()=>usageInfo.accounts||[],usageProviders=()=>usageInfo.providers||[],usageAgents=()=>usageInfo.agents||[];
const usageLabels={ok:'正常',stale:'上次采集',quota:'额度用完',error:'读取失败',login:'需要登录',unconfigured:'未配置',empty:'暂无账号',offline:'暂时离线',missing:'未安装'};
const usageColor=s=>s==='ok'?'green':['stale','login','offline'].includes(s)?'orange':['error','quota'].includes(s)?'red':'';
const usageAt=x=>x?'采集于 '+date(x,true):'尚未采集';
const usageReset=x=>x?date(x,true)+' 重置':'未返回重置时间';
const usageTitle=a=>a.title||a.provider||'账户';
const searchField=(label='搜索名称或关键词')=>`<input id="filter" type="search" placeholder="${esc(label)}" value="${esc(filter)}" aria-label="${esc(label)}">`;
const matching=(...args)=>!filter||args.join(' ').toLowerCase().includes(filter.toLowerCase());
const statusOK=()=>ops.available&&ops.fresh==='live'&&now()-new Date(ops.at)<180000;
const sourceNote=()=>!ops.at?'暂未获取运维数据':!ops.available?'看板离线 · 显示上次快照':!statusOK()?'采集不完整或已过期':'只读采集';
const macName='这台 Mac';
const blankOps=()=>blank('尚未收到运维数据','接入自己的运维看板后，控制台会读取其数据。',btn('接入运维看板','editDashboard'));
function ring(r,i,count){
  const [label,val,inner,line,hint,act,txt,accent]=r,c=colors[i%colors.length];
  const arc=(rad,w,v,opacity)=>`<circle cx="48" cy="48" r="${rad}" stroke="#38383e" stroke-width="${w}"/><circle cx="48" cy="48" r="${rad}" pathLength="100" stroke="${c}" stroke-width="${w}" opacity="${opacity}" stroke-dasharray="${clamp(v)} 100" transform="rotate(-90 48 48)"/>`;
  return `<button class="ring" data-act="${esc(act)}"><div class="orb"><svg viewBox="0 0 96 96" fill="none" aria-hidden="true">${arc(43,8,val,1)}${inner!=null?arc(32,5,inner,.53):''}</svg><strong style="${txt?'font-size:12px':''}" class="${val!=null&&val<30&&act.includes('usage')?'orange':''}">${esc(txt||percent(val))}</strong></div><b>${esc(label)}</b><span class="sub">${esc(line)}</span><span class="sub">${esc(hint||'')}</span>${accent?`<span class="orange small">${esc(accent)}</span>`:''}</button>`
}
const rings=rs=>`<div class="rings" style="--count:${rs.length}">${rs.map(ring).join('')}</div>`;
function hostData(){

 const r=ops.resources||{},m=ops.mac||{},db=ops.db?.[0],cloud=db?.cloud||{},result=[];
 if(ops.host)result.push({name:'云服务器',meta:'运行 '+Math.floor(ops.host.uptime/86400)+' 天',state:statusOK()?'green':'orange',meters:[['内存',r.memory?.percent,size(r.memory?.used)+' / '+size(r.memory?.total)],['根磁盘',r.disk?.percent,size(r.disk?.used)+' / '+size(r.disk?.total)],['交换区',pct(r.memory?.swapUsed,r.memory?.swapTotal),size(r.memory?.swapUsed)+' / '+size(r.memory?.swapTotal)]],line:'系统负载  '+(r.load||[]).join('  ·  '),note:'Linux  ·  '+date(ops.at)+' 采集'});
 if(db)result.push({name:'商城 RDS',meta:cloud.vcpu?cloud.vcpu+' 核 · '+size(cloud.memoryTotalBytes):'资源未采集',state:cloudFresh()?'green':'orange',meters:[['CPU',cloud.cpuPercent],['内存',cloud.memoryPercent],['存储',cloud.storagePercent,size(cloud.storageUsedBytes)+' / '+size(cloud.storageTotalBytes)]],line:db.databases.length+' 个数据库  ·  '+(db.engine||'RDS'),note:cloudFresh()?'云监控  ·  '+date(cloud.sampledAt)+' 采样':'云端指标待核实'});
 if(m.ram)result.push({name:macName,meta:m.cores+' 核 · '+size(m.ram),state:'green',meters:[['内存',pct(m.ramUsed,m.ram),size(m.ramUsed)+' / '+size(m.ram)],['磁盘',pct(m.disk-m.free,m.disk),size(m.disk-m.free)+' / '+size(m.disk)]],line:'系统负载  '+(m.load||[]).map(x=>x.toFixed(2)).join('  ·  '),note:'macOS  ·  运行 '+Math.floor(m.uptime/3600)+' 小时'});
 return result
}
const cloudFresh=()=>{const c=ops.db?.[0]?.cloud;return statusOK()&&c?.status==='healthy'&&now()-new Date(c.sampledAt)<900000&&now()-new Date(c.queriedAt)<600000};
function hostCards(detail=false){
 let list=hostData();
 return grid((list.length===6&&!detail?'six hostgrid':'three')+' hosts',list.map((h,i)=>`<button class="host-card" data-act="host:${i}"><div class="row"><h3>${dot(h.state)}${esc(h.name)}</h3><small>${esc(h.meta)}</small></div><div class="meters">${h.meters.map(m=>meter(m[0],m[1],detail?m[2]:'')).join('')}</div><div class="sub">${esc(h.line)}<br>${esc(h.note)}</div></button>`).join(''))
}
function resourceRings(){
 const r=ops.resources||{},m=ops.mac||{},c=ops.db?.[0]?.cloud||{},a=r.mounts||[],v=[];
 if(r.disk)v.push(['云服务器',r.disk.percent,r.memory?.percent,'磁盘 · 内存',size(r.disk.free)+' 可用','go:host']);
 if(c.storagePercent!=null)v.push(['商城 RDS',c.storagePercent,c.memoryPercent,'存储 · 内存',size(c.storageUsedBytes)+' 已用','go:host:db']);
 if(m.disk)v.push(['本机 Mac',pct(m.disk-m.free,m.disk),pct(m.ramUsed,m.ram),'磁盘 · 内存',size(m.free)+' 可用','go:host']);
 for(const [i,label] of [[2,'更新包'],[1,'总部备份'],[0,'总部数据']])if(a[i])v.push([label,a[i].percent,null,'独立挂载',size(a[i].free)+' 可用','go:backups:storage']);
 if(r.memory?.swapTotal)v.push(['交换空间',pct(r.memory.swapUsed,r.memory.swapTotal),null,'服务器',size(r.memory.swapTotal)+' 总计','go:host']);
 return v
}
