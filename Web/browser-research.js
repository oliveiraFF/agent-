'use strict';
let researchDraft='', researchInstance='', researchRuns=[];
let researchActive=null;
const researchState={running:'搜索中',waiting:'等待结果',done:'已完成',empty:'暂无结果',attention:'需要处理',failed:'搜索失败'};
function escapeDomain(url){
 try{return new URL(url).hostname}catch{return ''}
}
function researchChoices(){
 return browserRows().filter(row=>row.browser_state==='running');
}
function selectResearchInstance(id){
 const item=browserRows().find(row=>row.id===id);
 if(!item)return;
 if(item.browser_state!=='running'){
  toast('请先开启这一个资料号的浏览器');return;
 }
 researchInstance=id;
 render();
 $('#research-query')?.focus();
}
function submitResearch(){
 const term=researchDraft.trim();
 if(!term)return;
 if(browserPending||researchActive){toast('等当前操作完成后再查询');return}
 const candidates=researchChoices();
 const lastUsed=id=>researchRuns.find(x=>x.id===id)?.started??0;
 const chosen=researchInstance?candidates.find(row=>row.id===researchInstance):
   [...candidates].sort((a,b)=>lastUsed(a.id)-lastUsed(b.id))[0];
 if(!chosen){toast(researchInstance?'所选资料号没有运行':'请先开启至少一个资料号');return}
 const request=crypto.randomUUID();
 researchActive={key:request,id:chosen.id,label:chosen.name||'资料号',query:term,started:Date.now(),state:'running',results:[]};
 callBrowser('research',{id:chosen.id,query:term,queryKey:request});
}
function finishResearch(reply,request){
 if(!researchActive||researchActive.key!==request.queryKey)return;
 const r=reply.research||{};
 const run=r.run||researchActive.run;
 const status=Object.keys(researchState).includes(r.state)&&r.state!=='running'?r.state:
   run||reply.state==='unknown'?'attention':'failed';
 const results=Array.isArray(r.results)?r.results.filter(x=>x&&typeof x.title==='string'&&escapeDomain(x.url)).slice(0,5):[];
 const item={...researchActive,run,state:status,message:reply.error||r.message||'',results,
  resumable:r.resumable===true,checkable:!!run&&(r.resumable===true||!!reply.error)};
 if(status==='waiting'&&run&&Date.now()-item.started<180000){
  researchActive=item;
  if(page==='browsers')render();
  setTimeout(()=>checkResearch(item),2500);
  return;
 }
 if(status==='waiting'){
  item.checkable=!!run;
  item.state=run?'attention':'failed';
 }
 researchRuns=[item,...researchRuns.filter(x=>x.key!==item.key)].slice(0,8);
 if(status!=='failed'&&browserEvidence[item.id]){
  const {image,mime,...known}=browserEvidence[item.id];
  browserEvidence[item.id]=known;
 }
 researchActive=null;
 if(page==='browsers')render();
 if(page!=='browsers'||modal.open)toast(status==='done'?'资料号已返回搜索结果':(item.message||researchState[item.state]));
}
function checkResearch(item){
 if(researchActive!==item)return;
 if(browserPending){setTimeout(()=>checkResearch(item),2500);return}
 callBrowser('researchCheck',{id:item.id,query:item.query,run:item.run,queryKey:item.key});
}
function continueResearchButton(item){
 return item.checkable?btn(item.resumable?'处理后继续':'查看查询结果','researchContinue:'+item.key):'';
}
function researchPanel(){
 const list=researchChoices(), current=researchActive||researchRuns[0], unavailable=list.length===0;
 const form=`<form class="research-form" id="research-form">
 <label class="research-keywords">查询内容<input id="research-query" name="query" type="search" value="${esc(researchDraft)}" placeholder="关键词、主题或 site: 站点限定" maxlength="240" required></label>
 <label>使用资料号<select id="research-instance"><option value="">自动选择运行中的资料号</option>${list.map(x=>`<option value="${esc(x.id)}" ${x.id===researchInstance?'selected':''}>${esc(x.name)}</option>`).join('')}${researchInstance&&!list.some(x=>x.id===researchInstance)?`<option value="${esc(researchInstance)}" selected>已选资料号未运行</option>`:''}</select></label>
 <button type="submit" class="btn primary" ${unavailable||browserPending||researchActive?'disabled':''}>${ico('search')}${researchActive?researchState[researchActive.state]:'开始搜索'}</button>
 </form>`;
 let content='';
 if(current){
  const color=current.state==='done'?'green':['waiting','running'].includes(current.state)?'blue':'orange';
  content=`<div class="research-latest">${row(label(current.query,current.label+' · DuckDuckGo · '+date(current.started)),tag(researchState[current.state],color))}
  ${current.message?notice(current.message,current.state==='empty'?'info':''):''}
  ${current.results.map((result,i)=>item(label(result.title,escapeDomain(result.url)),esc('打开来源 ›'),'researchRef:'+current.key+':'+i)).join('')}
  ${current.state==='attention'?tools(btn('查看资料号画面','browserPreview:'+current.id),btn('打开工作台','browserPortal'),continueResearchButton(current)):''}
  </div>`;
 }else if(unavailable)content=`<p class="sub mt">启动任一资料号后即可搜索。</p>`;
 const past=researchRuns.filter(x=>x.key!==current?.key);
 return panel('资料查询',form+content+(past.length?`<details class="research-history"><summary>本次打开软件后的其他查询（${past.length}）</summary>${past.map(x=>item(label(x.query,x.label+' · '+date(x.started)),esc(researchState[x.state]),'researchPast:'+x.key)).join('')}</details>`:''),'','公开网页搜索 · 新标签页');
}
function researchAction(op,key,index){
 if(op==='researchChoose'){selectResearchInstance(key);return true}
 if(op==='researchContinue'){
  const item=researchRuns.find(x=>x.key===key);
  if(!item?.checkable)return true;
  if(browserPending||researchActive){toast('等当前操作完成后再继续');return true}
  if(modal.open)closeBox();
  researchActive={...item,state:'running',results:[],started:Date.now(),message:''};
  callBrowser(item.resumable?'researchResume':'researchCheck',{id:item.id,query:item.query,run:item.run,queryKey:item.key});
  return true;
 }
 if(op==='researchRef'){
  const item=researchRuns.find(x=>x.key===key);
  const result=item?.results[Number(index)];
  if(result)callBrowser('researchOpen',{id:item.id,url:result.url});
  return true;
 }
 if(op==='researchPast'){
  const item=researchRuns.find(x=>x.key===key);
  if(item)box(item.query,`<p class="sub mb">${esc(item.label)} · ${date(item.started)}</p>${item.message?notice(item.message):''}${item.results.map((r,i)=>itemRow(r,key,i)).join('')}${item.checkable?tools(continueResearchButton(item),btn('打开工作台','browserPortal')):''}`);
  return true;
 }
 return false;
}
function itemRow(result,key,index){
 return item(label(result.title,escapeDomain(result.url)),'打开来源 ›','researchRef:'+key+':'+index)
}
document.addEventListener('input',e=>{if(e.target.id==='research-query')researchDraft=e.target.value});
document.addEventListener('change',e=>{if(e.target.id==='research-instance')researchInstance=e.target.value});
document.addEventListener('submit',e=>{
 if(e.target.id!=='research-form')return;
 e.preventDefault();submitResearch();
});
