'use strict';
let collab={rules:{},runs:[],executors:[],preferences:{coordinatorId:'auto',reviewerId:'auto',defaultAutopilot:true}},collabId='',collabFocusId='';
const collabExecutors=()=>collab.executors||[];
const collabPrefs=()=>collab.preferences||{coordinatorId:'auto',reviewerId:'auto',defaultAutopilot:true};
const executorById=id=>collabExecutors().find(e=>e.id===id);
function collabExecutorOptions(selectedId,autoLabel='自动推荐（优先本机可用）'){
 const list=collabExecutors();
 const ready=list.filter(e=>e.canAutoRun&&e.ready);
 const other=list.filter(e=>!(e.canAutoRun&&e.ready));
 const opt=e=>`<option value="${esc(e.id)}" ${selectedId===e.id?'selected':''}>${esc(e.name)} · ${e.canAutoRun?(e.ready?'已就绪':'可自动执行'):'人工接力'}</option>`;
 return `<option value="auto" ${!selectedId||selectedId==='auto'?'selected':''}>${esc(autoLabel)}</option>`
  +ready.map(opt).join('')
  +(other.length?`<optgroup label="其他已识别 / 待配置">${other.map(opt).join('')}</optgroup>`:'');
}
function collabSaveTeamPrefs(){
 const coord=$('#collab-pref-coord')?.value||'auto';
 const rev=$('#collab-pref-rev')?.value||'auto';
 const run=activeCollab();
 collabSend('savePreferences',{id:run?.id||'',coordinatorId:coord,reviewerId:rev,defaultAutopilot:true});
}
function collabAssignCardSelect(cardId,agentId){
 const run=activeCollab();
 if(!run)return;
 collabSend('assignCard',{id:run.id,card:cardId,agentId});
}
const runStates={draft:'待确认',active:'执行中',accept:'待验收',done:'已验收',cancelled:'已取消'};
const cardStates={ready:'可开始',blocked:'等待依赖',running:'正在审核',dispatched:'待回执',awaitingDecision:'待总管答复',done:'已交付',cancelled:'已取消'};
const dispatchStates={active:'待回执',delivered:'已交付',changes:'退回修改',returned:'已退回',needsEvidence:'待补证据',failed:'执行结束',interrupted:'中断',superseded:'已失效',cancelled:'已取消'};
const activeCollab=()=>collab.runs.find(x=>x.id===collabId)??collab.runs[0];
const collabSend=(op,fields={})=>send('collaboration',{op,...fields});
function collabForm(title,kind,content,id='') {
 storedOperationForm(kind,title,content,id);
}
function collabPlan(){
 const source=[['custom','自定义任务'],['host','核对服务器磁盘和内存'],['services','核对服务和容器'],['backups','核对最新备份'],['full','核对全部快照指标']];
 const prefs=collabPrefs();
 collabForm('新建协同任务','collabPlan',
  `<label>要做什么（目标）<textarea name="goal" rows="3" maxlength="3000" placeholder="直接用大白话描述想完成的事，例如：优化小程序首页视觉并做回归验证"></textarea></label>
  <div class="grid">
   <label>流程档位<select name="tierMode">
    <option value="auto">智能自动定档（推荐）</option>
    <option value="0">简单 · 总管直做（1 步完成）</option>
    <option value="1">普通 · 一写一审（执行 + 独立审核）</option>
    <option value="2">困难 · 拆分并行 + 独立审核 + 风控</option>
   </select></label>
   <label>任务来源<select name="source">${source.map(([v,t])=>`<option value="${v}">${t}</option>`).join('')}</select></label>
  </div>
  <div class="grid">
   <label>本次总管（拆解与统筹）<select name="coordinatorId">${collabExecutorOptions(prefs.coordinatorId,'跟随默认总管（自动推荐）')}</select></label>
   <label>独立审核官<select name="reviewerId">${collabExecutorOptions(prefs.reviewerId,'跟随默认审核官（与总管分开）')}</select></label>
  </div>
  <label>验收条件（可选，留空自动生成）<textarea name="acceptance" rows="2" maxlength="2000" placeholder="例如：编译零报错、核心功能无回归"></textarea></label>
  <label>工作范围（可选）<input name="scope" maxlength="1500" placeholder="例如 某项目目录或功能模块"></label>
  <div class="grid">
   <label>目标 Git 仓库（可选 · 自动建 worktree 隔离）<input name="repoPath" maxlength="1000" placeholder="例如 /path/to/project"></label>
   <label>协作回传模式<select name="handoffMode">
    <option value="orchestrate">编排回传（落盘 + 瘦身 JSON 摘要，省总管 Token）</option>
    <option value="handoff">彻底交接（--no-parent，独立 worktree 不回流）</option>
   </select></label>
  </div>
  <label>共享缓存目录（APFS 零拷贝，逗号分隔，可选）<input name="sharedDirs" maxlength="500" placeholder="默认：node_modules, .cache, .venv, .build, Pods"></label>
  <div class="actions">
   <label class="inline"><input name="startNow" type="checkbox" checked>创建后立即全自动执行（免手动逐步点）</label>
   <label class="inline"><input name="useKnowledgeBase" type="checkbox" checked>必读知识库（自动注入 Skill 与代码规范）</label>
   <label class="inline"><input name="codeChange" type="checkbox" checked>包含代码变更 · 独立审核</label>
   <label class="inline"><input name="research" type="checkbox">先查证</label>
   <label class="inline"><input name="sensitive" type="checkbox">涉及敏感操作</label>
  </div>`);
}
function collabSubmit(kind,id,v) {
 if(!kind?.startsWith('collab'))return false;
 const [run,card,dispatch]=id.split('|');
 if(kind==='collabPlan'){
  if(v.source==='custom'&&!v.goal?.trim()){toast('请填写任务目标');return true}
  collabId='';collabSend('plan',{
   ...v,minimum:0,tierMode:v.tierMode||'auto',
   sensitive:!!v.sensitive,research:!!v.research,
   codeChange:v.source==='custom'&&!!v.codeChange,
   useKnowledgeBase:!!v.useKnowledgeBase,
   autopilot:!!v.startNow,startNow:!!v.startNow,
   coordinatorId:v.coordinatorId||'auto',reviewerId:v.reviewerId||'auto',
   repoPath:(v.repoPath||'').trim(),
   sharedDirs:(v.sharedDirs||'').trim(),
   handoffMode:v.handoffMode||'orchestrate'
  });
 }
 if(kind==='collabFinish'){
  if(!v.result.trim()||!v.evidence.trim()||!v.owner.trim()){toast('请填写交付人、结果和证据');return true}
  collabSend('finish',{id:run,card,dispatch,...v});
 }
 if(kind==='collabDispatch'){
  if(!v.owner?.trim()){toast('请填写执行人');return true}
  collabSend('dispatch',{id:run,card,...v});
 }
 if(kind==='collabDeepSeekDispatch')collabSend('deepSeekDispatch',{id:run,card,material:v.material||''});
 if(kind==='collabRepoHooks')collabSend('configureWorktreeHooks',{id:run,...v});
 if(kind==='collabAgentDispatch'){
  const agent=usageAgents().find(a=>a.id===v.agentId);
  if(!agent){toast('请选择目标 Agent');return true}
  const canApi=agent.mode==='api'&&!!agent.chatEndpoint&&!!agent.chatModel;
  if(canApi)collabSend('agentDispatch',{id:run,card,agentId:agent.id,material:v.material||''});
  else collabSend('dispatch',{id:run,card,owner:agent.name});
 }
 if(kind==='collabReceipt'){
  if(!v.receipt?.trim()){toast('请粘贴回执');return true}
  collabSend('receipt',{id:run,card,dispatch,...v});
 }
 if(kind==='collabEndDispatch'||kind==='collabDecision'){
  if(!v.evidence?.trim()){toast(kind==='collabDecision'?'请填写答复':'请填写结束原因');return true}
  collabSend(kind==='collabDecision'?'decision':'endDispatch',{id:run,card,dispatch,...v});
 }
 if(kind==='collabReturn'||kind==='collabAccept'){
  if(!v.evidence.trim()){toast('请补充依据');return true}
  collabSend(kind==='collabAccept'?'accept':'return',{id:run,card,...v});
 }
 closeBox();return true;
}
function handbookBody(){
 const g=collab.rules||{};
 if(!g.levels?.length)return blank('说明书待加载');
 return stack(panel(g.title,`<p>${esc(g.principle)}</p>`,chip('v'+g.version,'blue'))+
  grid('three',g.levels.map(x=>panel(x.name,`<h3>${esc(x.badge)}</h3><p class="sub mt">${esc(x.detail)}</p><p class="sub mt">${esc(x.sample)}</p>`)).join(''))+
  panel('各阶段的规则',g.steps.map(x=>item(label(x.name,x.rule),esc(x.time))).join(''))+
  panel('执行条件',g.limits.map(x=>item(esc(x))).join('')));
}
function collaborationStages(run){
 const cardsFor=(...kinds)=>run.cards.filter(card=>kinds.includes(card.kind));
 const confirmed=run.state==='cancelled'?run.events.some(event=>event.message.startsWith('目标已确认')):run.state!=='draft';
 const stages=[{title:'任务书',icon:'docs',target:'coop-overview',state:confirmed?'done':'ready',
  label:confirmed?'已确认':'待确认',detail:'总管',segs:2,filled:confirmed?2:1}];
 for(const [title,icon,cards] of [
  ['资料查证','search',cardsFor('research')],
  ['执行交付','tasks',cardsFor('plan','work','snapshot')],
  ['独立复核','security',cardsFor('review','codex','risk','lead')]
 ]){
  if(!cards.length)continue;
  const done=cards.filter(card=>card.status==='done').length;
  const group=cards.filter(card=>card.kind!=='plan');
  const participants=group.length?group:cards;
  const owners=[...new Set(participants.filter(card=>card.status==='done').map(card=>card.owner).filter(Boolean))];
  const running=cards.find(card=>['running','dispatched'].includes(card.status)),ready=cards.find(card=>card.status==='ready');
  const waiting=cards.find(card=>card.status==='awaitingDecision');
  const blocked=cards.find(card=>card.status==='blocked');
  const next=waiting||running||ready||blocked||participants[0];
  const state=done===cards.length?'done':waiting?'ready':running?'running':ready?'ready':'blocked';
  const label=waiting?'待总管答复':state==='done'?'已交付':state==='running'?'执行中':state==='ready'?'可开始':'等待前序';
  const people=owners.length?'交付 · '+owners.join('、'):next.role?'分工 · '+next.role:'';
  const activePartial=cards.some(c=>['running','dispatched','awaitingDecision'].includes(c.status))?1:0;
  const segs=Math.max(2,cards.length);
  const filled=done===cards.length?segs:Math.min(segs-1,done+activePartial);
  stages.push({title,icon,target:'coop-card-'+next.id,state,label,detail:people,
   count:done+' / '+cards.length,segs,filled,tint:title==='资料查证'?'#73d8f8':''});
 }
 const acceptState={done:'done',accept:'ready',cancelled:'cancelled'}[run.state]||'blocked';
 stages.push({title:'验收',icon:'check',target:'coop-overview',state:acceptState,
  label:{done:'已验收',accept:'待确认',cancelled:'已取消'}[run.state]||'等待交付',detail:'总管',
  segs:2,filled:run.state==='done'?2:run.state==='accept'?1:0});
 if(run.state==='cancelled'){
  for(const stage of stages)if(stage.state!=='done'&&stage.state!=='cancelled')Object.assign(stage,{state:'cancelled',label:'已取消',filled:0});
 }
 return stages;
}
function collaborationProgress(run){
 const stages=collaborationStages(run),completed=run.cards.filter(card=>card.status==='done').length;
 const cols=stages.map(s=>`${s.segs||2}fr`).join(' ');
 return `<div class="coop-progress coop-phasebar" aria-label="任务执行流程">
 <div class="coop-progress-head"><span class="sub">执行阶段</span><span class="sub">${completed} / ${run.cards.length} 项已交付</span></div>
 <div class="coop-stages-row" style="grid-template-columns:${cols}">${stages.map((stage,idx)=>{
  const cls=stage.state==='ready'||stage.state==='running'?'blue':stage.state==='done'?'':'muted';
  const segs=Array.from({length:stage.segs||2},(_,si)=>`<i class="${si<(stage.filled||0)?'filled':''}"${stage.tint&&si<(stage.filled||0)?` style="background:${stage.tint}"`:''}></i>`).join('');
  return `<button type="button" class="coop-stage ${stage.state} ${cls}" data-act="collabStage:${esc(stage.target)}" aria-label="${esc(stage.title+' · '+stage.label)}" title="${esc([stage.title,stage.label,stage.count,stage.detail].filter(Boolean).join(' · '))}">
   <span class="coop-stage-head"><b>${idx+1} ${esc(stage.title)}</b><small>${esc(stage.count||stage.label)}</small></span>
   <div class="segments">${segs}</div>
  </button>`;
 }).join('')}</div></div>`;
}
function currentDispatch(card){
 const attempt=card.dispatches?.at(-1);
 return attempt?.status==='active'?attempt:null;
}
let collabProgress={};
function updateCollabProgress(value){
 collabProgress=value||{};
 document.querySelectorAll('[data-collab-live]').forEach(node=>{
  const progress=collabProgress[node.dataset.collabLive];
  node.hidden=!progress;
  if(!progress)return;
  const output=node.querySelector('pre'),summary=node.querySelector('summary');
  const elapsed=`${Math.floor(progress.elapsed/60)} 分 ${progress.elapsed%60} 秒`;
  const signal=progress.running?'进程在线':'等待回执';
  const heartbeat=progress.lastOutput===undefined?'等待首条输出':`${progress.lastOutput} 秒前有输出`;
  summary.textContent=`${signal} · 已耗时 ${elapsed} · ${heartbeat}${progress.warn?' · 接近超时':''}`;
  if(output.textContent!==progress.lines){
   const follow=output.scrollHeight-output.scrollTop-output.clientHeight<25;
   output.textContent=progress.lines||'等待输出…';
   if(follow)output.scrollTop=output.scrollHeight;
  }
 });
}
function collabLiveHtml(card){
 const attempt=currentDispatch(card);
 if(!attempt||!['antigravity-folder','minimax-folder'].includes(attempt.channel)&&!attempt.channel?.startsWith('cli:'))return '';
 return `<details class="coop-live-log" data-collab-live="${esc(attempt.id)}" open><summary>等待执行进度…</summary><pre class="ops-log"></pre></details>`;
}
function annotationList(annotations){
 return annotations?.length?`<details open><summary>行级批注（${annotations.length}）</summary><ul class="coop-checklist">${annotations.map(a=>
  `<li><code>${esc(a.file)}:${esc(a.line)}</code> ${a.side==='old'?'（原行）':''} · ${esc(a.comment)}</li>`).join('')}</ul></details>`:'';
}
function dispatchPackage(run,card,attempt){
 return JSON.stringify({
   runId:run.id,taskId:card.id,dispatchId:attempt.id,worker:attempt.worker,guideVersion:run.guideVersion,
   workspace:{path:run.workspace,materials:'资料',workingFiles:'工作',registeredDeliveries:'交付',taskRecords:'任务记录'},
   goal:run.goal,task:card.title,instructions:card.brief,scope:run.scope,forbidden:run.forbidden,
   acceptance:run.acceptance,deliverable:card.output,
   knowledgeReference:run.useKnowledgeBase!==false&&run.knowledgeRefs?.length?'资料/知识库规范与参考.md':'',
   knowledgeFiles:run.knowledgeRefs||[],
   dependencies:card.needs.map(id=>run.cards.find(item=>item.id===id)).filter(Boolean)
     .map(item=>{
       if(item.handoffMode==='handoff'){
         return {card:item.id,task:item.title,status:'handed_off',note:'已彻底交接（独立执行，不回流总管上下文）'};
       }
       if(item.briefReceipt){
         return item.briefReceipt;
       }
       const delivery=item.dispatches?.at(-1);
       const artifacts=delivery?.status==='delivered'?(delivery.artifacts??[]).map(file=>({
         path:['交付',item.id,delivery.id,file.digest,file.name].join('/'),sha256:file.digest
       })):[];
       return {task:item.title,summary:(item.result||'').slice(0,240),evidence:item.evidence,artifacts};
     }),
   revisionNote:card.note,question:attempt.note,decision:attempt.decision,
   worktree:card.worktree?.path,reviewAnnotations:card.reviewAnnotations||[],
   replyInstructions:'可访问本机路径时，从同一个任务文件夹读取资料，在「工作」内按分工改动文件。已有交付仅供读取。远程实例请由总管传入需要的文件。返回 receipt 对象并保留三个编号，填写结果、证据及相对路径，未执行的检查如实说明。outcome 可填 succeeded、failed 或 needs_input。有模型原始回包的 usage 时可附在回执中。',
   receipt:{runId:run.id,taskId:card.id,dispatchId:attempt.id,outcome:'succeeded',result:'',evidence:''}
 },null,2);
}
function dispatchHistory(card,run){
 const attempts=card.dispatches||[];
 if(!attempts.length)return '';
 const active=currentDispatch(card);
 const canAudit=run.cards.some(item=>item.kind==='codex'&&item.status==='ready'&&item.needs.includes(card.id));
 return `<details class="coop-dispatch"${active?' open':''}><summary>派发记录（${attempts.length}）</summary>
 ${attempts.map((attempt,index)=>({attempt,index})).reverse().map(({attempt,index})=>`
 <div class="coop-dispatch-entry">
 <div class="row"><strong>第 ${index+1} 次 · ${esc(attempt.worker)}</strong>
 ${tag(dispatchStates[attempt.status]||attempt.status,attempt.status==='delivered'?'green':attempt.status==='active'?'blue':'muted')}</div>
 <small class="sub break">${esc(attempt.id)} · ${esc(date(attempt.startedAt))}</small>
 <div class="sub mono">${esc(dispatchTokenLabel(attempt.tokenUsage))}</div>
 ${attempt.note?`<p class="sub break">${esc(attempt.note)}</p>`:''}
 ${annotationList(attempt.reviewAnnotations)}
 ${attempt.decision?pair('答复',attempt.decision):''}
 ${attempt.result?`<details><summary>结果与依据</summary><blockquote>${esc(attempt.result)}</blockquote><p class="sub break">${esc(attempt.evidence)}</p></details>`:''}
 ${attempt.artifacts?.length?`<ul class="coop-artifacts">${attempt.artifacts.map((file,fileIndex)=>{
 const reference=card.id+'|'+attempt.id+'|'+fileIndex;
 const audit=canAudit&&index===attempts.length-1&&attempt.status==='delivered'&&/\.(patch|diff)$/i.test(file.name);
 return `<li><div class="row"><strong>${esc(file.name)}</strong>
 ${tools(mini('另存','collabExport:'+reference),audit?mini('用作审核差异','collabAuditEvidence:'+reference):'')}</div>
 <span class="sub break">${esc(file.size)} 字节 · SHA-256 ${esc(file.digest)}</span></li>`;}).join('')}</ul>`:''}
 </div>`).join('')}</details>`;
}
function collabAgentPool(){
 const pMap=Object.fromEntries(usageProviders().map(p=>[p.id,p]));
 const list=[];
 for(const [id,name,action] of [['codex','Codex','usageRefresh'],['claude','Claude','usageRefresh'],['antigravity','Antigravity','usageRefresh'],['deepseek','DeepSeek','usageKey']]){
  const p=pMap[id];
  list.push({id,name,state:p?.state||'unconfigured',message:p?.message||'尚未检测',action,custom:false,mode:id==='deepseek'?'api':'local',canApiDispatch:id==='deepseek'});
 }
 for(const a of usageAgents()){
  const p=pMap['agent:'+a.id];
  const canApi=a.mode==='api'&&!!a.chatEndpoint&&!!a.chatModel;
  list.push({id:a.id,name:a.name,state:p?.state||'unconfigured',message:p?.message||'尚未检测',action:'agentEdit:'+a.id,custom:true,mode:a.mode,canApiDispatch:canApi,model:a.chatModel||''});
 }
 return list;
}
function collabAgentsBar(){
 const pool=collabAgentPool();
 const execs=collabExecutors();
 const prefs=collabPrefs();
 const autoReady=execs.filter(e=>e.canAutoRun&&e.ready);
 const resolvedCoord=(prefs.coordinatorId&&prefs.coordinatorId!=='auto'?executorById(prefs.coordinatorId):null)||autoReady[0]||execs.find(e=>e.canAutoRun);
 const resolvedRev=(prefs.reviewerId&&prefs.reviewerId!=='auto'?executorById(prefs.reviewerId):null)||autoReady.find(e=>e.id!==resolvedCoord?.id)||resolvedCoord;
 const run=activeCollab();
 const canReassign=run&&['draft','active'].includes(run.state);
 const items=pool.map(x=>{
  const color=x.state==='ok'?'green':['login','stale','offline'].includes(x.state)?'orange':['error','quota'].includes(x.state)?'red':'muted';
  const modeTag=x.canApiDispatch?'API':x.mode==='api'?'API 检测':'本机';
  return `<button type="button" class="coop-agent-pill" data-act="${esc(x.action)}" title="${esc(x.name+' · '+(x.message||''))}">${dot(color)}<b>${esc(x.name)}</b><span class="sub">${esc(modeTag)} · ${esc(usageLabels[x.state]||x.state)}</span></button>`;
 }).join('');
 const teamPreview=`总管：<b>${esc(resolvedCoord?.name||'未检测到可用自动 Agent')}</b> · 独立审核：<b>${esc(resolvedRev?.name||'待检测')}</b> · 自动执行池：<b>${esc(autoReady.map(e=>e.name).join('、')||'请先点「一键适配本机环境」')}</b>`;
 const kbInfo=collab.knowledge||{};
 const kbRow=`<div class="coop-kb-bar"><span class="grow break">${kbInfo.exists?dot('green'):dot('orange')}<b>个人知识库（每次任务必读）</b> · <code class="mono">${esc(kbInfo.root||'未配置')}</code>${kbInfo.exists?' · 自动注入 Skill 与代码规范':' · 未找到目录，请点击右侧选择'}</span>${tools(mini('选择知识库目录','collabChooseKB'))}</div>`;
 return `<section class="coop-agents" aria-label="本机协同团队与自动适配">
  <div class="row"><div class="title"><h2>本机协同团队</h2><span class="sub">${autoReady.length} 个可全自动执行 · 共识别 ${pool.length} 个本机 Agent / 模型</span></div>${tools(btn('一键适配本机环境','agentDiscover','primary mini','search'),mini('手动添加','agentAdd'),mini('重新检测','usageRefresh'))}</div>
  <div class="coop-team-bar">
   <label><span>总管 Agent（拆解与统筹）</span><select id="collab-pref-coord">${collabExecutorOptions(prefs.coordinatorId,'自动推荐（优先本机可用）')}</select></label>
   <label><span>独立审核官（代码与质量把关）</span><select id="collab-pref-rev">${collabExecutorOptions(prefs.reviewerId,'自动择优（与总管分开）')}</select></label>
   ${canReassign?`<div class="coop-team-act">${btn('按当前团队重新排阵','collabAutoAssign:'+run.id,'mini')}</div>`:''}
  </div>
  ${kbRow}
  <p class="sub coop-team-preview">${teamPreview}</p>
  <div class="coop-agent-list">${items}</div>
 </section>`;
}
function syncCollabAgentDispatch(){
 const sel=$('#collab-agent-select');
 if(!sel)return;
 const agent=usageAgents().find(a=>a.id===sel.value);
 const p=agent?usageProviders().find(x=>x.id==='agent:'+agent.id):null;
 const canApi=!!(agent&&agent.mode==='api'&&agent.chatEndpoint&&agent.chatModel);
 const matWrap=$('#collab-agent-material'),hint=$('#collab-agent-hint'),submitBtn=modal.querySelector('form button[type="submit"]');
 if(matWrap)matWrap.hidden=!canApi;
 if(hint){
  const statusText=p?`${usageLabels[p.state]||p.state} · ${p.message||''}`:'尚未检测';
  hint.textContent=canApi
   ?`将以 API 自动执行（模型 ${agent.chatModel}），返回结果会保存到「交付」目录。当前状态：${statusText}`
   :`将以本机/人工接力方式生成任务卡派发包（执行人：${agent?.name||''}）。当前状态：${statusText}`;
 }
 if(submitBtn)submitBtn.textContent=canApi?'发送给 API 执行':'创建接力任务卡';
}
function tokenCount(value){
 return value.toLocaleString('zh-CN');
}
function dispatchTokenLabel(usage){
 if(!usage)return 'Token 未采集';
 const fields=[[usage.promptTokens==null?'未缓存输入':'输入',usage.promptTokens??usage.inputTokens],
   ['缓存命中',usage.cacheReadTokens],['缓存写入',usage.cacheWriteTokens],
   ['输出',usage.outputTokens],['合计',usage.totalTokens]];
 const values=fields.filter(([,value])=>value!=null).map(([label,value])=>label+' '+tokenCount(value));
 if(usage.cacheReadTokens==null)values.push('缓存命中未采集');
 return (usage.source==='receipt_usage'?'回执 Token':'实测 Token')+' · '+values.join(' · ');
}
function cardTokenLabel(usage){
 if(!usage?.measuredCalls)return 'Token 未采集';
 const total=usage.totalTokens!=null?'实测 '+tokenCount(usage.totalTokens)+' tok':'有实测分项';
 return usage.uncollectedCalls?total+' · '+usage.uncollectedCalls+' 次未采集':total;
}
function cacheHealthBar(run){
 const ch=run?.cacheHealth,tu=run?.tokenUsage;
 if(!ch&&!tu)return '';
 const showEstimate=ch&&ch.level!=='idle';
 const warning=showEstimate&&['expired','expiring'].includes(ch.level);
 const cache=tu?.cacheReadTokens==null?'缓存命中未采集':'回包缓存命中 '+tokenCount(tu.cacheReadTokens)+' tok';
 const hitRate=tu?.cacheHitRatePct==null?'':`（${tu.cacheRatedCalls} 次回包的命中率 ${tu.cacheHitRatePct}%）`;
 const timing=ch?.ttlSource==='usage_timestamp'?'参考实测用量时间':'参考任务活动时间';
 const syncBtn=mini('补录本机派发用量','collabSyncTokens:'+run.id);
 return `<div class="coop-cache-bar ${warning?esc(ch.level):''}">
  <div class="grow break"><b>${esc(cardTokenLabel(tu))}</b> · ${esc(cache+hitRate)}
   ${showEstimate?`<div class="sub">${esc(ch.advice)} ${esc(timing)}</div>`:''}
  </div>${tools(syncBtn)}
 </div>`;
}
function collabApplyPatchModal(info){
 if(!info)return;
 if(info.review){
  box('审查交付差异',`<p class="sub break">${esc(info.patchLabel)} · SHA-256 ${esc(info.patchSHA256)}</p>
   <div id="collab-diff"></div><div class="actions mt">${btn('关闭','close')}
   <button type="button" class="btn primary" id="collab-return-lines" disabled>退回原作者</button></div>`);
  collabMountDiff(info);
  return;
 }
 if(!info.ok){
  box('应用补丁到原仓库',notice(info.message||'无法执行预检','warn')+`<div class="actions mt">${btn('关闭','close')}</div>`);
  return;
 }
 const dirtyWarn=info.dirtyFilesCount>0?notice(`注意：原仓库当前有 ${info.dirtyFilesCount} 处未提交改动，合入前请确认不会冲突。`,'warn'):'';
 const statHtml=info.stat?`<pre class="ops-log coop-apply-stat">${esc(info.stat)}</pre>`:'';
 const statusNotice=info.alreadyApplied
  ?notice(info.message,'info')
  :info.canApply
   ?notice('git apply --check 预检已通过，不会破坏原仓库历史，合入后可用 git diff 核对或 git checkout 回退。','info')
   :notice(info.message,'warn');
 box('应用已验收补丁到原仓库（二次确认）',
  `${statusNotice}${dirtyWarn}
  <dl class="coop-dl">
   <dt>目标原仓库</dt><dd class="mono break">${esc(info.repoPath)}</dd>
   <dt>终版补丁</dt><dd class="mono break">${esc(info.patchLabel)} · SHA-256 ${esc((info.patchSHA256||'').slice(0,16))}…</dd>
  </dl>
  ${statHtml}
  <div id="collab-diff"></div>
  <div class="actions mt">${btn('取消','close')}${info.canApply?btn('确认应用到原仓库','collabApplyPatchConfirm:'+info.runId,'primary'):''}</div>`);
 collabMountDiff(info);
}
function collabMountDiff(info){
 const host=modal.querySelector('#collab-diff'),sendButton=modal.querySelector('#collab-return-lines');
 const rows=info.rows||[],comments=new Map(),pageSize=400;
 let page=0,openRow=-1;
 if(!rows.length){host.textContent='没有可显示的差异行。';return}
 const pages=Math.ceil(rows.length/pageSize);
 const updateButton=()=>{
  if(!sendButton)return;
  sendButton.disabled=comments.size===0||comments.size>20;
  sendButton.textContent=comments.size?`退回原作者（${comments.size} 条）`:'退回原作者';
 };
 const draw=(scrollTop=0)=>{
  const start=page*pageSize;
  host.innerHTML=`${info.review?'<p class="sub">点击带「+」的代码行写批注。每次最多退回 20 条。</p>':''}
   <div class="coop-diff" aria-label="交付差异">${rows.slice(start,start+pageSize).map((row,offset)=>{
    const i=start+offset, line=row.new||row.old;
    const color=row.text.startsWith('+')?'added':row.text.startsWith('-')?'removed':'';
    const numbers=`<span class="coop-diff-gutter">${row.old??''}</span><span class="coop-diff-gutter">${row.new??''}</span>`;
    const content=`${numbers}<span class="coop-diff-marker">${row.anchor?(comments.has(i)?'●':'+'):''}</span><code>${esc(row.text)}</code>`;
    return (row.anchor
     ?`<button type="button" class="coop-diff-line ${color}" data-diff-row="${i}" aria-expanded="${openRow===i}" aria-label="${esc(row.anchor.file)} 第 ${line} 行批注">${content}</button>`
     :`<div class="coop-diff-line ${color}">${content}</div>`)
     +(openRow===i?`<label class="coop-diff-comment">第 ${line} 行批注<textarea rows="2" maxlength="500" placeholder="说明需要修改的内容">${esc(comments.get(i)||'')}</textarea></label>`:'');
   }).join('')}</div>
   ${pages>1?`<div class="row mt"><button type="button" class="btn mini" data-diff-page="-1" ${page===0?'disabled':''}>上一页</button>
    <span class="sub">${page+1} / ${pages}</span><button type="button" class="btn mini" data-diff-page="1" ${page+1===pages?'disabled':''}>下一页</button></div>`:''}`;
  host.querySelector('.coop-diff').scrollTop=scrollTop;
 };
 host.onclick=event=>{
  const line=event.target.closest('[data-diff-row]'),pager=event.target.closest('[data-diff-page]');
  if(line){
   const previous=host.querySelector('.coop-diff').scrollTop;
   const index=Number(line.dataset.diffRow);
   openRow=openRow===index?-1:index;
   draw(previous);
   host.querySelector('textarea')?.focus({preventScroll:true});
  }else if(pager){
   page+=Number(pager.dataset.diffPage);openRow=-1;draw();
  }
 };
 host.oninput=event=>{
  if(event.target.tagName!=='TEXTAREA'||openRow===-1)return;
  const comment=event.target.value.trim();
  if(comment)comments.set(openRow,comment);else comments.delete(openRow);
  host.querySelector(`[data-diff-row="${openRow}"] .coop-diff-marker`).textContent=comment?'●':'+';
  updateButton();
 };
 if(sendButton)sendButton.onclick=()=>collabSend('returnReviewAnnotations',{
  id:info.runId,patchSHA256:info.patchSHA256,
  annotations:[...comments].map(([i,comment])=>({...rows[i].anchor,comment}))
 });
 draw();
}
function preflightHtml(run){
 const pf=run?.preflight;
 if(!pf)return '';
 const kb=(pf.totalBytes/1024).toFixed(1);
 const gateOk=pf.gatePassed!==undefined?pf.gatePassed:pf.ready;
 const statusTag=gateOk?tag('0 Token 门禁通过','green'):tag('0 Token 门禁拦截','orange');
 const checksHtml=(pf.checks||[]).length?`<div class="coop-gate-checks">${pf.checks.map(c=>`<div class="coop-gate-item">${c.ok?dot('green'):dot('orange')}<b>${esc(c.name)}</b><span class="sub">${esc(c.detail)}</span></div>`).join('')}</div>`:'';
 const warns=(pf.warnings||[]).length?`<ul class="coop-checklist">${pf.warnings.map(w=>`<li>${esc(w)}</li>`).join('')}</ul>`:'';
 return `<div class="coop-preflight"><div class="row"><strong>审核前 0 Token 硬门禁</strong>${statusTag}</div>
  <div class="coop-preflight-meta">
   <span>差异：${pf.patchAttached?`<code class="mono">${esc(pf.patchSHA256.slice(0,10))}…</code>`:'未登记'}</span>
   <span>文本证据：<b>${pf.textEvidenceCount||0}</b> 份</span>
   <span>截图直传：<b>${pf.imageEvidenceCount||0}</b> 张</span>
   <span>体积：<b>${kb}</b> / 180 KB</span>
  </div>${checksHtml}${warns}${run.worktreeVerification?.patchDigest===run.patchDigest&&run.worktreeVerification?.output?
   `<details><summary>verify 输出摘要</summary><pre class="ops-log">${esc(run.worktreeVerification.output)}</pre></details>`:''}</div>`;
}
function missingEvidenceHtml(card){
 const list=card?.missingEvidence||card?.dispatches?.at(-1)?.missingEvidence||[];
 if(!list.length||card?.status==='done')return '';
 return `<div class="coop-missing"><div class="row"><strong>Codex 缺口清单（${list.length} 项）</strong>${tag('需补齐','orange')}</div>
  <ul class="coop-checklist">${list.map(item=>`<li>${esc(item)}</li>`).join('')}</ul></div>`;
}
function cardWorktreeHtml(card,run){
 const wt=card.worktree;
 if(!wt&&!(run.repoPath&&card.kind==='work'))return '';
 if(!wt){
  if(['done','cancelled'].includes(run.state))return '';
  return `<div class="coop-wt-bar"><span class="sub grow">已绑定仓库 · 尚未创建独立 worktree</span>${tools(mini('创建独立 Worktree','collabPrepareWT:'+card.id))}</div>`;
 }
 const stTag=wt.state==='extracted'?tag('已导出差异','green'):wt.state==='cleaned'?tag('已清理','muted'):tag('隔离运行中','blue');
 const cacheInfo=wt.sharedLinked?.length?`APFS 克隆：${wt.sharedLinked.join('、')}`:'无共享缓存命中';
 const patchInfo=wt.patchSHA256?` · 补丁 ${wt.patchSHA256.slice(0,8)}…`:'';
 return `<div class="coop-wt-bar">
  <div class="grow break"><b>Worktree</b> <code class="mono">${esc(wt.branch)}</code> ${stTag}<div class="sub">${esc(cacheInfo+patchInfo)}</div></div>
  ${wt.state!=='cleaned'?tools(mini('打开目录','collabOpenWT:'+card.id),mini('自动导出差异','collabExtractPatch:'+card.id)):''}
 </div>`;
}
function cardBriefReceiptHtml(card){
 const b=card.briefReceipt;
 if(!b)return '';
 const modeTag=b.status==='handed_off'?tag('彻底交接 · 不回流','orange'):tag('瘦身回执 · 省上下文','green');
 const meta=[b.branch?`分支 ${b.branch}`:'',b.patchSHA256?`补丁 ${b.patchSHA256.slice(0,8)}…`:'',b.checks||''].filter(Boolean).join(' · ');
 return `<div class="coop-brief-box">
  <div class="row"><strong>结构化回执</strong>${tools(modeTag,b.fullReport?mini('打开完整报告','collabOpenReport:'+card.id):'')}</div>
  <p class="mt">${esc(b.summary)}</p>
  ${meta?`<p class="sub mt mono break">${esc(meta)}</p>`:''}
  ${b.risks?.length?`<ul class="coop-checklist">${b.risks.map(r=>`<li>${esc(r)}</li>`).join('')}</ul>`:''}
 </div>`;
}
function cardAssignBar(card,run){
 if(card.status==='done'||card.kind==='snapshot'||['done','cancelled'].includes(run.state))return '';
 const assigned=card.assignedAgent?executorById(card.assignedAgent):null;
 const reason=card.assignReason||(assigned?`已分配：${assigned.name}`:'待按本机 Agent 自动分配');
 const isHandoff=card.handoffMode==='handoff';
 const modeToggle=['work','research'].includes(card.kind)
  ?`<button type="button" class="btn mini" data-act="collabToggleHandoff:${esc(card.id)}" title="切换编排回传或彻底交接（--no-parent）">${isHandoff?'模式：彻底交接':'模式：编排回传'}</button>`
  :'';
 return `<div class="coop-assign-bar">
  <span class="sub grow">${esc(reason)}</span>
  ${modeToggle}
  <select class="coop-assign-select" data-assign-card="${esc(card.id)}" aria-label="切换此卡负责 Agent">${collabExecutorOptions(card.assignedAgent||'auto','自动分配 Agent')}</select>
 </div>`;
}
function cardActionsHtml(x,run){
 let actions='';
 const assignedExec=x.assignedAgent?executorById(x.assignedAgent):null;
 const autoLabel=assignedExec?`自动执行（${assignedExec.name}）`:'一键自动执行';
 const autoCardBtn=btn(autoLabel,'collabAutoCard:'+x.id,'primary');
 if(x.status==='ready'){
    if(x.kind==='codex'){
      const hasDelivery=run.cards.some(card=>card.status==='done'&&card.dispatches?.at(-1)?.artifacts?.length);
      const evidenceCount=run.patchDigest===run.reviewSupplement?.patchDigest?(run.reviewSupplement?.files?.length||0)+(run.reviewSupplement?.images?.length||0):0;
      const preflightOk=run.preflight?run.preflight.gatePassed:true;
      const revName=run.preflight?.imageEvidenceCount?'Codex 图文审核':(assignedExec?.name||run.reviewerName||'独立审核官');
      actions=tools(btn('一键收集补丁与证据','collabAutoPrepare:'+run.id),
        btn(run.patchDigest?'更换交付差异':'登记交付差异','collabPatch:'+run.id),
        run.patchDigest&&!run.reconsiderRejectedPatch?btn(evidenceCount?`证据 ${evidenceCount} 项（文本/截图）`:'补充证据（文本/截图）','collabReviewSupplement:'+run.id):'',
        run.patchDigest&&run.repoHooks?.verifyCmd?(run.verifyRunning?tag('正在验证','blue'):btn('运行 verify','collabVerifyWT:'+run.id)):'',
        run.patchDigest&&run.isFrontend&&run.repoHooks?.previewCmd?(run.screenshotRunning?tag('正在截图','blue'):btn('抓取验收截图','collabCaptureReview:'+run.id)):'',
        !run.patchDigest&&run.rejectedDigest?btn('补证复审原差异','collabReconsiderRejected:'+run.id):'',
        preflightOk&&!run.screenshotRunning&&(run.patchDigest||hasDelivery)?btn(run.preflight?.imageEvidenceCount?revName:`交给 ${revName} 审核`,'collabReview:'+run.id,'primary'):'');
    }else if(x.kind==='snapshot')actions=tools(btn('执行只读核对','collabSnapshot:'+x.id,'primary'));
    else if(['review','risk','lead'].includes(x.kind)){
      const target=x.target||run.cards.find(c=>c.kind==='work'&&c.status==='done')?.id||run.cards.find(c=>c.kind==='snapshot'&&c.status==='done')?.id;
      actions=tools(autoCardBtn,btn('人工通过并记录','collabFinish:'+x.id),target?mini('退回修改','collabReturn:'+target):'');
    }else if(['research','work'].includes(x.kind)){
      actions=x.reviewAnnotations?.length?tools(btn('继续原作者返工','collabAutoCard:'+x.id,'primary')):tools(autoCardBtn,mini('彻底交接','collabHandoffCard:'+x.id),mini('手动发卡','collabDispatch:'+x.id),
        x.kind==='work'?mini('派给 DeepSeek','collabDeepSeekDispatch:'+x.id):'',
        x.kind==='work'?mini('派给其他 Agent','collabAgentDispatch:'+x.id):'',
        mini('手动登记','collabFinish:'+x.id));
    }else actions=tools(autoCardBtn,btn('人工提交','collabFinish:'+x.id));
 }
 if(x.status==='dispatched'&&currentDispatch(x)){
  const attempt=currentDispatch(x);
  const isApi=attempt.channel==='deepseek'||attempt.channel?.startsWith('api:');
  actions=['antigravity-folder','minimax-folder'].includes(attempt.channel)?tools('<span class="sub">从任务文件夹自动收回执</span>',mini('打开任务文件夹','collabWorkspace:'+run.id),mini('结束本次派发','collabEndDispatch:'+x.id)):
   isApi||attempt.channel?.startsWith('cli:')?tools(mini('结束本次派发','collabEndDispatch:'+x.id)):
   tools(attempt.worker==='Antigravity'&&x.kind==='research'?coordinatorButton:'',btn('复制派发包','collabCopyDispatch:'+x.id),btn('登记证据文件','collabEvidence:'+x.id),
    btn('接收回执','collabReceipt:'+x.id,'primary'),mini('手动登记','collabFinish:'+x.id),mini('结束本次派发','collabEndDispatch:'+x.id));
 }
 if(x.status==='awaitingDecision'&&currentDispatch(x)){
  actions=tools(btn('答复执行人','collabDecision:'+x.id,'primary'),mini('结束本次派发','collabEndDispatch:'+x.id));
 }
 if(x.status==='done'&&['active','accept'].includes(run.state))actions=tools(mini('退回修改','collabReturn:'+x.id));
 return actions;
}
function cardPalette(card,idx){
 if(card.kind==='research')return '#b190f3';
 if(card.kind==='plan')return '#929ffd';
 if(card.kind==='codex')return '#dba549';
 if(card.kind==='risk')return '#e29760';
 if(card.kind==='lead')return '#ae694d';
 if(card.kind==='review')return '#74a8ff';
 return ['#74a8ff','#53d4bb','#c096ed','#929ffd','#f0b361'][idx%5];
}
function cardBadgeText(card){
 const raw=(card.dispatches?.at(-1)?.worker||card.owner||card.role||card.kind||'').trim();
 if(/deepseek/i.test(raw))return 'DS';
 if(/codex/i.test(raw)||card.kind==='codex')return 'Codex';
 if(/claude/i.test(raw))return 'Claude';
 if(/antigravity/i.test(raw))return 'AGY';
 if(/minimax/i.test(raw))return 'MM';
 if(/lm\s*studio/i.test(raw))return 'LMS';
 if(/chrome/i.test(raw))return 'Web';
 if(card.kind==='research')return '查证';
 if(card.kind==='plan')return '规划';
 if(card.kind==='snapshot')return '核对';
 if(card.kind==='risk')return '风控';
 if(card.kind==='lead')return '总管';
 if(card.kind==='review')return '复核';
 return raw.length>6?raw.slice(0,5):raw||'执行';
}
function cardProgressValue(card){
 if(card.status==='done')return 100;
 if(card.status==='awaitingDecision')return 80;
 if(card.status==='running'||card.status==='dispatched')return 65;
 if(card.status==='ready')return 24;
 return 0;
}
function cardWasReturned(card){
 return card.status!=='done'&&((card.dispatches||[]).some(d=>['returned','changes'].includes(d.status))||(card.history||[]).length>0);
}
function pickFocusCard(run){
 if(collabFocusId&&run.cards.some(c=>c.id===collabFocusId))return run.cards.find(c=>c.id===collabFocusId);
 return run.cards.find(c=>['running','dispatched','awaitingDecision'].includes(c.status))
  ||run.cards.find(c=>c.status==='ready')
  ||run.cards.find(c=>c.kind==='work')
  ||run.cards[0];
}
function liveFlowBoard(run){
 const workCards=run.cards.filter(c=>['research','plan','work','snapshot'].includes(c.kind));
 const reviewCards=run.cards.filter(c=>['codex','review','risk','lead'].includes(c.kind));
 const allExec=workCards.length?workCards:run.cards;
 const focused=pickFocusCard(run)||run.cards[0];
 const hasLive=run.cards.some(c=>['running','dispatched'].includes(c.status));
 const totalDispatches=run.cards.reduce((s,c)=>s+(c.dispatches?.length||0),0);
 const totalArtifacts=run.cards.reduce((s,c)=>s+(c.dispatches||[]).reduce((k,d)=>k+(d.artifacts?.length||0),0),0);
 const doneCount=run.cards.filter(c=>c.status==='done').length;
 const latestEvent=run.events?.at(-1);
 const grade=collab.rules.levels?.[run.level]?.name||'分档待核对';
 const headline=run.state==='done'?'任务已验收完成':run.state==='accept'?'全部分工已交付，等待最终验收':run.state==='draft'?'任务书待确认':run.state==='cancelled'?'任务已取消':hasLive?'多 Agent 正在并行处理中':'等待下一步派发或复核';
 const leadAction=run.state==='draft'
  ?tools(btn('确认并自动推进','collabConfirmAuto:'+run.id,'primary mini'),mini('仅确认','collabConfirm:'+run.id))
  :run.state==='accept'
   ?btn('确认验收','collabAccept:'+run.id,'primary mini')
   :run.state==='active'
    ?tools(run.autopilot?btn('暂停自动推进','collabAutopilotOff:'+run.id,'mini'):btn('开启全自动推进','collabAutopilotOn:'+run.id,'primary mini'),
      !hasLive?mini('自动执行下一步','collabAutoStep:'+run.id):'')
    :'';

 const jobNodes=allExec.map((card,i)=>{
  const c=cardPalette(card,i);
  const returned=cardWasReturned(card);
  const statusText=returned?'退回修改':(cardStates[card.status]||card.status);
  const statusCls=card.status==='done'?'green':returned||card.status==='awaitingDecision'?'orange':card.status==='ready'||card.status==='dispatched'||card.status==='running'?'blue':'muted';
  const prog=cardProgressValue(card);
  const attempts=card.dispatches?.length||0;
  const files=(card.dispatches||[]).reduce((k,d)=>k+(d.artifacts?.length||0),0);
  const summary=card.note||(card.result?card.result.split('\n')[0]:card.brief);
  const milestones=card.kind==='research'?['排队','查证','整理','已核对']:card.kind==='snapshot'?['就绪','核对','留证','已交付']:['就绪','派发','执行','自测','交付'];
  const filledSteps=card.status==='done'?milestones.length:card.status==='awaitingDecision'?milestones.length-1:card.status==='dispatched'||card.status==='running'?Math.max(2,Math.floor(milestones.length*0.6)):card.status==='ready'?1:0;
  const isLiveCard=['dispatched','running'].includes(card.status);
  const metaRight=[cardTokenLabel(card.tokenUsage),attempts?attempts+' 次派发':'',files?files+' 份证据':''].filter(Boolean).join(' · ');
  const kbChip=run.useKnowledgeBase!==false?`<span class="coop-mini-kb" title="已接入个人知识库 Skill 与规范">KB</span>`:'';
  const wireState=isLiveCard?'live':card.status==='done'?'done':card.status==='blocked'?'blocked':'ready';
  return `<button type="button" class="job ${focused?.id===card.id?'chosen':''} ${isLiveCard?'is-running':card.status==='done'?'is-done':''}" style="--job:${c}" data-wire-job="${i}" data-wire-color="${c}" data-wire-state="${wireState}" data-act="collabFocus:${esc(card.id)}">
   <div class="inline">${badge(cardBadgeText(card),c)}<b class="ellipsis grow">${esc(card.title)}</b>${kbChip}<small class="${statusCls}">${esc(statusText)}</small></div>
   <div class="jobbody">${bar(prog,c)}
    <div class="milestones">${milestones.map((m,mi)=>`<span class="${mi<filledSteps?'lit':''} ${isLiveCard&&mi===filledSteps?'active-step':''}">${m}</span>`).join('')}</div>
    ${row(`<small class="ellipsis">› ${esc(summary)}</small>`,`<small>${esc(metaRight)}</small>`)}
   </div></button>`;
 }).join('');

 const kbEnabled=run.useKnowledgeBase!==false;
 const kbRefs=run.knowledgeRefs||[];
 const reviewLive=reviewCards.some(r=>['ready','running'].includes(r.status));
 // Wires are drawn after render in real pixel coordinates (see drawCoopWires) so they always hit the cards.
 const wires=()=>`<div class="coop-wire-gap" aria-hidden="true"></div>`;
 const leftWires='',rightWires='';

 const kbNodeHtml=`<div class="coop-kb-node ${kbEnabled?'connected':'disabled'}" data-wire="kb" data-wire-on="${kbEnabled?1:0}">
  <div class="row"><div class="inline"><span class="kb-pulse ${kbEnabled?'on':''}"></span><b>个人知识库</b></div>${kbEnabled?(kbRefs.length?tag(`已连接 · ${kbRefs.length} 篇`,'green'):tag('已连接 · 待摘录','blue')):tag('未启用','muted')}</div>
  <p class="sub mt">${kbEnabled?(kbRefs.length?`已注入 ${run.knowledgeSkillCount||0} 篇 Skill/规范并连线至所有执行 Agent`:'已连接本机知识库，派发时自动注入 Skill 与代码规范'):'当前任务未启用知识库注入'}</p>
  ${kbEnabled&&kbRefs.length?`<div class="coop-kb-node-chips">${kbRefs.slice(0,3).map(p=>`<span class="chip">${esc(p.split('/').at(-1))}</span>`).join('')}${kbRefs.length>3?`<span class="chip">+${kbRefs.length-3}</span>`:''}</div>`:''}
  ${kbEnabled?`<div class="actions mt">${kbRefs.length?mini('查看规范','collabOpenKBRef:'+run.id):''}${mini('刷新连接','collabRefreshKB:'+run.id)}</div>`:''}
 </div>`;

 const reviewRows=reviewCards.length?reviewCards.map((card,i)=>{
  const c=cardPalette(card,i),returned=cardWasReturned(card);
  const st=card.status==='done'?tag('通过'):card.status==='running'?chip('在审','blue'):returned?chip('退回修改','orange'):card.status==='ready'?chip('可开始','blue'):`<small>${esc(cardStates[card.status]||'等待')}</small>`;
  return `<button type="button" class="coop-review-row ${focused?.id===card.id?'chosen':''}" data-act="collabFocus:${esc(card.id)}">${badge(cardBadgeText(card),c)}<span class="grow ellipsis">${esc(card.title)}</span><small class="sub">${esc(cardTokenLabel(card.tokenUsage))}</small>${st}</button>`;
 }).join(''):`<p class="sub mt">简单档任务 · 由总管直接核对验收。</p>`;

 const allWorkDone=allExec.every(c=>c.status==='done');
 const allReviewDone=!reviewCards.length||reviewCards.every(c=>c.status==='done');
 const acceptChecks=[
  ['确认任务书',run.state!=='draft'&&run.state!=='cancelled'],
  ['全部分工交付',allWorkDone],
  ['独立复核通过',allReviewDone&&allWorkDone],
  ['总管最终验收',run.state==='done']
 ];

 const eventFeed=[...(run.events||[])].reverse().map(e=>{
  const msg=e.message||'';
  let b='总管',col='#ae694d';
  if(/codex/i.test(msg)){b='Codex';col='#dba549'}
  else if(/deepseek/i.test(msg)){b='DS';col='#74a8ff'}
  else if(/资料|查证|人生选择器/i.test(msg)){b='查证';col='#b190f3'}
  else if(/退回|失败|中断/i.test(msg)){b='退回';col='#ff776c'}
  else if(/验收|通过|交付/i.test(msg)){b='交付';col='#53d4bb'}
  return `<div class="coop-feed-row"><small class="mono">${esc(clock(e.at))}</small>${badge(b,col)}<span class="grow break">${esc(msg)}</span></div>`;
 }).join('')||'<p class="sub">暂无实况记录</p>';

 const focusColor=focused?cardPalette(focused,Math.max(0,allExec.indexOf(focused))):'#74a8ff';
 const focusWaits=(focused?.needs||[]).map(id=>run.cards.find(c=>c.id===id)?.title||id);
 const focusDetail=focused?`<div class="coop-focus-detail">
  <div class="row mt"><div class="inline">${badge(cardBadgeText(focused),focusColor)}<b>${esc(focused.title)}</b></div>${tag(cardStates[focused.status]||focused.status,focused.status==='done'?'green':focused.status==='ready'?'blue':focused.status==='blocked'?'muted':'orange')}</div>
  <dl class="coop-dl">
   <dt>负责</dt><dd>${esc(focused.owner||(focused.assignedAgent?executorById(focused.assignedAgent)?.name:'')||focused.role||'待分配')}</dd>
   <dt>目标</dt><dd>${esc(focused.brief||'—')}</dd>
   <dt>交付物</dt><dd>${esc(focused.output||'—')}</dd>
   ${focusWaits.length?`<dt>依赖</dt><dd>${esc(focusWaits.join('、'))}</dd>`:''}
   ${focused.kind==='codex'&&run.patchDigest?`<dt>绑定差异</dt><dd class="mono break">${esc(run.patchLabel)} · SHA-256 ${esc(run.patchDigest.slice(0,16))}…</dd>`:''}
  </dl>
  ${cardAssignBar(focused,run)}
  ${cardWorktreeHtml(focused,run)}
  ${focused.kind==='codex'?preflightHtml(run):''}
  ${missingEvidenceHtml(focused)}
  ${focused.note?notice(focused.note,'info'):''}
  ${annotationList(focused.reviewAnnotations)}
  ${collabLiveHtml(focused)}
  ${cardBriefReceiptHtml(focused)}
  ${!focused.briefReceipt&&focused.result?`<blockquote class="coop-quote">${esc(focused.result)}</blockquote><p class="sub break">${esc(focused.evidence||'')}</p>`:''}
  ${dispatchHistory(focused,run)}
  <div class="mt">${cardActionsHtml(focused,run)||mini('定位到完整台账 ↓','collabStage:coop-card-'+focused.id)}</div>
 </div>`:'<p class="sub mt">点击上方任意任务卡或审查项查看详情。</p>';

 return `<section class="flow coop-live ${hasLive?'playing':''}" aria-label="实时协同处理看板">
  ${collaborationProgress(run)}
  ${cacheHealthBar(run)}
  <div class="caption"><h3 class="blue">${esc(headline)}</h3>${run.autopilot?tag('全自动推进中','green'):''}<span class="grow break">${esc(run.autopilotNote||(latestEvent?latestEvent.message:'已创建任务书，等待确认与派发。'))}</span><span class="muted">交付 <b class="blue">${doneCount}/${run.cards.length}</b> · 派发 <b>${totalDispatches}</b> 次 · 证据 <b>${totalArtifacts}</b> 份</span></div>
  <div class="flowboard coop-flowboard" data-review-live="${reviewLive?1:0}">
   <div class="owner">
    <div class="request"><div class="row"><small>任务目标</small>${chip(grade,'blue')}</div><p class="mt coop-goal" title="${esc(run.goal)}">${esc(run.goal)}</p></div>
    <div class="lead" data-wire="lead" data-wire-on="1"><div class="avatar">总管</div><h3>${esc(run.coordinator||'协同总管')}</h3><small>${esc(runStates[run.state]||run.state)}</small>
     <dl><dt>分档</dt><dd>${esc(run.reasons.join('；')||grade)}</dd><dt>范围</dt><dd>${esc(run.scope||'—')}</dd><dt>验收</dt><dd title="${esc(run.acceptance||'')}">${esc(run.acceptance||'—')}</dd></dl>
     <div class="actions mt" style="justify-content:center">${leadAction}${mini('打开任务文件夹','collabWorkspace:'+run.id)}</div>
    </div>
    ${kbNodeHtml}
   </div>
   ${wires(leftWires)}
   <div class="joblist">${jobNodes}</div>
   ${wires(rightWires)}
   <div class="review">
    <div class="reviewbox" data-wire="review"><div class="row"><small>独立复核 · 写和审分开</small><small>${reviewCards.filter(c=>c.status==='done').length}/${reviewCards.length}</small></div><div class="coop-review-list">${reviewRows}</div></div>
    <div class="reviewbox ${allWorkDone?'':'pending'}"><h3>验收与交付</h3>
     ${acceptChecks.map(([labelText,ok])=>`<div class="item"><span>${esc(labelText)}</span><span class="right">${ok?ico('check','green'):'<small>等待</small>'}</span></div>`).join('')}
     ${run.verification?`<p class="sub break mt">${esc(run.verification)}</p>`:''}
     ${leadAction?`<div class="mt">${leadAction}</div>`:''}
    </div>
   </div>
  </div>
  <div class="grid flowlog">
   <div class="reviewbox">${row('<h3>实况</h3>',`<small>共 ${run.events?.length||0} 条</small>`)}<div class="feed coop-feed">${eventFeed}</div></div>
   <div class="reviewbox">${row('<h3>当前任务详情</h3>','<small>点上方任意节点切换</small>')}${focusDetail}</div>
  </div>
 </section>`;
}
function cooperationCard(x,run){
 const waits=x.needs.map(id=>run.cards.find(c=>c.id===id)?.title||id);
 const actions=cardActionsHtml(x,run);
 const report=x.result?`<blockquote>${esc(x.result)}</blockquote><p class="sub break">${esc(x.evidence)}</p>`:'';
 const history=x.history.length?`<details><summary>历史交付与审核记录（${x.history.length}）</summary>${x.history.map(x=>`<pre class="ops-log">${esc(x)}</pre>`).join('')}</details>`:'';
 return `<div class="coop-card" id="coop-card-${esc(x.id)}" tabindex="-1"><div class="row"><h3>${esc(x.title)}</h3>${tag(cardStates[x.status]||x.status,x.status==='done'?'green':x.status==='ready'?'blue':x.status==='blocked'?'muted':'orange')}</div>
 <p class="sub">${esc(x.role)} · ${esc(x.brief)}</p>${waits.length?`<small>依赖 ${esc(waits.join('、'))}</small>`:''}
 ${x.kind==='codex'&&run.patchDigest?`<p class="sub break">${esc(run.patchLabel)} · SHA-256 ${esc(run.patchDigest)}</p>`:''}${cardAssignBar(x,run)}${cardWorktreeHtml(x,run)}${x.kind==='codex'?preflightHtml(run):''}${missingEvidenceHtml(x)}${x.note?notice(x.note,'info'):''}${annotationList(x.reviewAnnotations)}${collabLiveHtml(x)}${cardBriefReceiptHtml(x)}${!x.briefReceipt?report:''}${dispatchHistory(x,run)}${history}${actions}</div>`
}
function collaborationHome(){
 const run=activeCollab();
 const archive=collab.runs.some(r=>['done','cancelled'].includes(r.state)&&r.cards.some(c=>c.worktree));
 const header=heading('协同','任务台账 · 实时协同看板 · Codex 审核',tools(archive?btn('清理归档 Worktree','collabCleanupArchived'):'',btn('新建任务','collabNew','primary','plus')));
 const nav=tabs([['live','工作台'],['handbook','说明书']],tab||'live');
 const head=header+toolbar(nav);
 if(tab==='handbook')return head+handbookBody();
 const agentsBar=collabAgentsBar();
 if(!run)return head+agentsBar+panel('',blank('还没有协同任务','输入目标后，按难度生成任务书。',btn('新建任务','collabNew','primary')));
 const grade=collab.rules.levels?.[run.level]?.name||'分档待核对';
 const options=run.state==='draft'
  ?tools(btn('确认并自动推进','collabConfirmAuto:'+run.id,'primary'),btn('仅确认任务书','collabConfirm:'+run.id))
  :run.state==='accept'
   ?btn('确认验收','collabAccept:'+run.id,'primary')
   :run.state==='active'
    ?tools(run.autopilot?btn('暂停自动推进','collabAutopilotOff:'+run.id):btn('开启全自动推进','collabAutopilotOn:'+run.id,'primary'),
      btn('自动执行下一步','collabAutoStep:'+run.id))
    :'';
 const side=panel('任务记录',collab.runs.map(r=>item(label(r.goal,date(r.created)),tag(runStates[r.state],r.state==='done'?'green':'blue'),'collabPick:'+r.id,r.id===run.id?'coop-selected':'')).join(''));
 const kbRefs=run.knowledgeRefs||[];
 const kbBlock=run.useKnowledgeBase===false
  ?pair('知识库参考','本次未启用')
  :`<div class="coop-kb-run"><div class="row"><strong>知识库 Skill 与规范</strong>${tools(kbRefs.length?tag(`已挂载 ${kbRefs.length} 篇（含 ${run.knowledgeSkillCount||0} 篇 Skill/规范）`,'green'):tag('尚未挂载','muted'),kbRefs.length?mini('打开参考文档','collabOpenKBRef:'+run.id):'',mini('刷新摘录','collabRefreshKB:'+run.id))}</div>${kbRefs.length?`<div class="coop-kb-chips">${kbRefs.map(p=>`<span class="chip">${esc(p.split('/').slice(-2).join(' / '))}</span>`).join('')}</div>`:'<p class="sub mt">点击「刷新摘录」即可按当前任务目标从本机知识库只读匹配 Skill 与代码规范。</p>'}</div>`;
 const activeWTCount=run.cards.filter(c=>c.worktree&&c.worktree.state!=='cleaned').length;
 const canApplyRepo=run.state==='done'&&!!run.repoPath&&!!run.patchDigest;
 const alreadyApplied=canApplyRepo&&run.appliedPatchDigest===run.patchDigest;
 const applyBtn=canApplyRepo?(alreadyApplied?tag('已安全合入原仓库','green'):btn('应用补丁到原仓库','collabPreviewApply:'+run.id,'primary mini')):'';
 const wtBlock=`<div class="coop-kb-run"><div class="row"><strong>Git Worktree 隔离 · APFS 共享缓存</strong>${tools(run.repoPath?tag(activeWTCount?`${activeWTCount} 个活跃 Worktree`:'仓库已绑定','blue'):tag('未绑定仓库','muted'),applyBtn,run.repoPath?mini('仓库 Hook','collabRepoHooks:'+run.id):'',!['done','cancelled'].includes(run.state)&&!run.cards.some(c=>c.worktree)?mini(run.repoPath?'更换仓库':'绑定 Git 仓库','collabChooseRepo:'+run.id):'')}</div><p class="sub mt break">${run.repoPath?`<code class="mono">${esc(run.repoPath)}</code>${alreadyApplied?' · 已于 '+esc(date(run.appliedAt,true))+' 合入':''}`:'绑定本地 Git 仓库后，执行卡可在独立 Worktree 中改动并导出 Git 差异。'}</p></div>`;
 const reviewDiff=(run.patchDigest||run.rejectedDigest)&&run.state!=='done'?btn('查看 Diff / 行级批注','collabPreviewReview:'+run.id):'';
 const mainPanel=panel(run.goal,pair('分档依据',run.reasons.join('；'))+pair('范围',run.scope)+pair('验收条件',run.acceptance)+pair('说明书','v'+run.guideVersion)+kbBlock+wtBlock+
  (run.verification?pair('验收证据',run.verification):''),
  tools(chip(grade,'blue'),chip(runStates[run.state]),btn('打开任务文件夹','collabWorkspace:'+run.id),reviewDiff,
    run.patchDigest&&run.screenshotPatchDigest===run.patchDigest?mini('查看验收截图','collabShowReview:'+run.id):'',
    options,!['done','cancelled'].includes(run.state)?mini('取消任务','collabCancel:'+run.id):''));
 const jobs=panel('分工与证据台账',run.cards.map(x=>cooperationCard(x,run)).join(''));
 const events=panel('执行记录',[...run.events].reverse().map(e=>item(esc(e.message),date(e.at))).join(''));
 const handoff=run.stageHandoff;
 const audit=run.cards.find(card=>card.kind==='codex')?.dispatches?.find(attempt=>attempt.id===handoff?.auditId);
 const auditStatus={delivered:'已通过',changes:'退回修改',needsEvidence:'完整验收待补充'}[audit?.status];
 const handoffPanel=handoff?panel('阶段验收与本地交接',
  `<div class="row">${tag('模拟器阶段通过','green')}${tag('Antigravity 交接已同步','blue')}${auditStatus?tag('Codex '+auditStatus,audit.status==='delivered'?'green':'orange'):''}</div>
  <p class="sub mt break">${esc(handoff.scope)}</p>
  <div class="actions mt">${handoff.evidence.map((file,index)=>btn(file.path.split('/').at(-1),'collabStageEvidence:'+index)).join('')}</div>`):'';
 return head+agentsBar+handoffPanel+liveFlowBoard(run)+grid('wide top mt',stack(`<div id="coop-overview" tabindex="-1">${mainPanel}</div>`+jobs+events)+side);
}
views.flow=()=>collaborationHome();
// Pixel-accurate animated wiring for the live collaboration board.
// Measures real card positions after render so curves always land on the cards,
// regardless of how tall the left column grows.
function drawCoopWires(){
 const board=document.querySelector('.coop-flowboard');
 if(!board)return;
 board.querySelector(':scope > svg.coop-wire-layer')?.remove();
 const box=board.getBoundingClientRect();
 if(!box.width)return;
 const rel=el=>{const r=el.getBoundingClientRect();return {l:r.left-box.left,r:r.right-box.left,t:r.top-box.top,b:r.bottom-box.top,cy:r.top-box.top+r.height/2}};
 const lead=board.querySelector('[data-wire="lead"]');
 const kb=board.querySelector('[data-wire="kb"][data-wire-on="1"]');
 const review=board.querySelector('[data-wire="review"]');
 const jobs=[...board.querySelectorAll('[data-wire-job]')];
 if(!lead||!jobs.length)return;
 const reviewLive=board.dataset.reviewLive==='1';
 const curve=(x1,y1,x2,y2)=>{const dx=Math.max(24,(x2-x1)*0.55);return `M${x1.toFixed(1)} ${y1.toFixed(1)} C${(x1+dx).toFixed(1)} ${y1.toFixed(1)} ${(x2-dx).toFixed(1)} ${y2.toFixed(1)} ${x2.toFixed(1)} ${y2.toFixed(1)}`};
 let defs='',paths='',uid=0;
 // mode: live (fast bright comets), done (calm steady flow), ready (slow faint), blocked (dashed, static)
 const wire=(d,color,mode,delay)=>{
  const id='cw'+(uid++);
  if(mode==='blocked')return `<path d="${d}" class="cw-idle" stroke="${color}"/>`;
  const dur=mode==='live'?1.5:mode==='done'?3.6:5.2;
  let out=`<path d="${d}" class="cw-base cw-${mode}" stroke="${color}"/>`;
  const comets=mode==='live'?2:1;
  for(let k=0;k<comets;k++){
   const begin=(delay+k*dur/comets).toFixed(2);
   out+=`<path d="${d}" pathLength="100" class="cw-comet cw-${mode}" stroke="${color}" style="color:${color};animation-duration:${dur}s;animation-delay:-${begin}s"/>`;
   out+=`<circle r="${mode==='live'?3.4:2.6}" class="cw-head" fill="${color}" style="color:${color}"><animateMotion dur="${dur}s" begin="-${begin}s" repeatCount="indefinite" path="${d}"/></circle>`;
  }
  return out;
 };
 const L=rel(lead),K=kb?rel(kb):null,R=review?rel(review):null;
 jobs.forEach((job,i)=>{
  const J=rel(job),color=job.dataset.wireColor||'#74a8ff',state=job.dataset.wireState||'ready';
  // Coordinator -> worker
  paths+=wire(curve(L.r,L.cy,J.l,J.cy),color,state,i*0.45);
  // Knowledge base -> worker (teal), always flowing while connected
  if(K)paths+=wire(curve(K.r,K.cy,J.l,J.cy+6),'#53d4bb',state==='live'?'live':state==='blocked'?'ready':'done',i*0.6+0.3);
  // Worker -> independent review
  if(R&&R.l>J.r+8){
   const ry=Math.min(R.b-14,Math.max(R.t+14,R.t+22+i*10));
   const mode=state==='done'?(reviewLive?'live':'done'):'blocked';
   paths+=wire(curve(J.r,J.cy,R.l,ry),color,mode,i*0.4+0.2);
  }
 });
 board.insertAdjacentHTML('afterbegin',`<svg class="coop-wire-layer" width="${box.width}" height="${board.scrollHeight}" aria-hidden="true"><defs>${defs}</defs>${paths}</svg>`);
}
if(typeof ResizeObserver!=='undefined'){
 let coopWireRaf=0;
 new ResizeObserver(()=>{cancelAnimationFrame(coopWireRaf);coopWireRaf=requestAnimationFrame(drawCoopWires)}).observe(document.querySelector('#main')||document.body);
}
function collaborationAction(key,value){
 if(key==='collabNew'){collabPlan();return true}
 if(key==='collabStage'){
  const dest=document.getElementById(value);
  dest?.focus({preventScroll:true});
  dest?.scrollIntoView({block:'center',behavior:'smooth'});
  return true;
 }
 if(key==='collabPick'){collabId=value;collabFocusId='';render();return true}
 if(key==='collabFocus'){collabFocusId=value;render();return true}
 if(key==='collabConfirm'){collabSend('confirm',{id:value});return true}
 if(key==='collabConfirmAuto'){collabSend('confirmAndAuto',{id:value});return true}
 if(key==='collabAutopilotOn'){collabSend('setAutopilot',{id:value,enabled:true});return true}
 if(key==='collabAutopilotOff'){collabSend('setAutopilot',{id:value,enabled:false});return true}
 if(key==='collabAutoStep'){collabSend('autoStep',{id:value});return true}
 if(key==='collabAutoPrepare'){collabSend('autoPrepareReview',{id:value});return true}
 if(key==='collabAutoAssign'){collabSend('autoAssign',{id:value});return true}
 if(key==='collabAutoCard'){collabSend('autoDispatchCard',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabChooseKB'){collabSend('chooseKnowledgeFolder',{id:activeCollab()?.id||''});return true}
 if(key==='collabRefreshKB'){collabSend('refreshKnowledge',{id:value});return true}
 if(key==='collabOpenKBRef'){collabSend('openKnowledgeRef',{id:value});return true}
 if(key==='collabChooseRepo'){collabSend('chooseRepoFolder',{id:value});return true}
 if(key==='collabRepoHooks'){
  const hooks=activeCollab()?.repoHooks||{};
  collabForm('仓库 Hook','collabRepoHooks',
   field('setupCmd','Setup 命令',hooks.setupCmd||'','text','maxlength="2000" placeholder="例如 npm ci"')+
   field('verifyCmd','Verify 命令',hooks.verifyCmd||'','text','maxlength="2000" placeholder="例如 npm test"')+
   field('previewCmd','前端预览命令',hooks.previewCmd||'','text','maxlength="2000" placeholder="例如 npm run dev -- --host 127.0.0.1 --port &quot;$PORT&quot;"')+
   field('previewPath','截图页面路径',hooks.previewPath||'/','text','maxlength="500"')+
   '<p class="sub">预览命令需在前台运行并监听系统分配的 $PORT。自动截图在差异对应的独立预览 Worktree 中生成。</p>',value);
  return true;
 }
 if(key==='collabVerifyWT'){collabSend('verifyWorktree',{id:value});return true}
 if(key==='collabCaptureReview'){collabSend('captureReviewScreenshot',{id:value});return true}
 if(key==='collabShowReview'){collabSend('showReviewScreenshot',{id:value});return true}
 if(key==='collabCleanupArchived'){
  box('清理归档 Worktree',`<p>清理已验收或已取消任务的 Worktree，以及已合入的 collab 分支。存在未交付改动或独立提交时会显示保留原因。</p><div class="actions mt">${btn('取消','close')}${btn('开始清理','collabCleanupArchivedYes','danger')}</div>`);
  return true;
 }
 if(key==='collabCleanupArchivedYes'){closeBox();collabSend('cleanupArchivedWorktrees',{confirmed:true});return true}
 if(key==='collabPrepareWT'){collabSend('prepareWorktree',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabExtractPatch'){collabSend('extractWorktreePatch',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabOpenWT'){collabSend('openWorktree',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabCleanupWT'){collabSend('cleanupWorktrees',{id:value});return true}
 if(key==='collabCleanupWTCard'){collabSend('cleanupWorktrees',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabOpenReport'){collabSend('openBriefReport',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabToggleHandoff'){
  const run=activeCollab(),card=run?.cards.find(c=>c.id===value);
  if(card)collabSend('setHandoffMode',{id:run.id,card:card.id,mode:card.handoffMode==='handoff'?'orchestrate':'handoff'});
  return true;
 }
 if(key==='collabHandoffCard'){
  const run=activeCollab(),card=run?.cards.find(c=>c.id===value);
  if(card){
   const exec=card.assignedAgent?executorById(card.assignedAgent):null;
   collabSend('handoffCard',{id:run.id,card:card.id,owner:exec?.name||card.owner||card.role||'独立执行人'});
  }
  return true;
 }
 if(key==='collabWorkspace'){collabSend('openWorkspace',{id:value});return true}
 if(key==='collabStageEvidence'){collabSend('openStageEvidence',{id:activeCollab()?.id,index:Number(value)});return true}
 if(key==='collabCoordinator'){collabSend('startCoordinator',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabPatch'){collabSend('attachPatch',{id:value});return true}
 if(key==='collabReviewSupplement'){collabSend('attachReviewSupplement',{id:value});return true}
 if(key==='collabReconsiderRejected'){collabSend('reconsiderRejectedPatch',{id:value});return true}
 if(key==='collabReview'){collabSend('review',{id:value,force:false});return true}
 if(key==='collabReviewForce'){collabSend('review',{id:value,force:true});return true}
 if(key==='collabPreviewApply'){collabSend('previewApplyPatch',{id:value});return true}
 if(key==='collabPreviewReview'){collabSend('previewReviewDiff',{id:value});return true}
 if(key==='collabSyncTokens'){collabSend('syncRealTokens',{id:value});toast('正在从本机派发日志补录 Token…');return true}
 if(key==='collabApplyPatchConfirm'){closeBox();collabSend('applyPatchToRepo',{id:value,confirmed:true});toast('正在通过 git apply --check 并合入原仓库…');return true}
 if(key==='collabSnapshot'){collabSend('snapshot',{id:activeCollab()?.id,card:value});return true}
 if(key==='collabCancel'){box('取消任务？',`<div class="actions">${btn('返回','close')}${btn('取消任务','collabCancelYes:'+value,'danger')}</div>`);return true}
 if(key==='collabCancelYes'){closeBox();collabSend('cancel',{id:value});return true}
 if(key==='collabExport'||key==='collabAuditEvidence'){
  const [card,dispatch,index]=value.split('|');
  collabSend(key==='collabExport'?'exportEvidence':'auditEvidence',{id:activeCollab()?.id,card,dispatch,index:+index});
  return true;
 }
 if(key==='collabDeepSeekDispatch'){
  const run=activeCollab(),card=run?.cards.find(c=>c.id===value);
  if(card)collabForm('派给 DeepSeek',key,
    '<p class="sub">把任务文件夹中需要的片段贴在下方。任务书、依赖摘要和这些材料会发送给 DeepSeek，返回的文件会保存到该任务的「交付」目录。</p><label>补充材料<textarea name="material" rows="6" maxlength="8000" placeholder="可粘贴本次要改的代码或接口约定"></textarea></label>',
    run.id+'|'+card.id);
  return true;
 }
 if(key==='collabAgentDispatch'){
  const run=activeCollab(),card=run?.cards.find(c=>c.id===value);
  if(!card)return true;
  const agents=usageAgents();
  if(!agents.length){
   box('派给其他 Agent',`<p class="sub">尚未导入其他 Agent 或模型。点「本机检测并导入」自动扫描本机已安装的 Agent（Antigravity、Gemini CLI、Cursor 等）与本地模型（Ollama / LM Studio），或手动添加 API 接口。</p><div class="actions mt">${btn('取消','close')}${btn('手动添加','agentAdd','','plus')}${btn('本机检测并导入','agentDiscover','primary','search')}</div>`);
   return true;
  }
  const pMap=Object.fromEntries(usageProviders().map(p=>[p.id,p]));
  const sorted=[...agents].sort((a,b)=>((b.mode==='api'&&b.chatEndpoint&&b.chatModel)?1:0)-((a.mode==='api'&&a.chatEndpoint&&a.chatModel)?1:0));
  const options=sorted.map(a=>{
   const p=pMap['agent:'+a.id];
   const kindTag=a.mode==='api'&&a.chatEndpoint&&a.chatModel?'API 自动执行':'本机/接力';
   const st=usageLabels[p?.state]||p?.state||'未检测';
   return `<option value="${esc(a.id)}">${esc(a.name)} · ${esc(kindTag)} · ${esc(st)}</option>`;
  }).join('');
  collabForm('派给其他 Agent',key,
   `<label>选择目标 Agent<select id="collab-agent-select" name="agentId" required>${options}</select></label>
   <p class="sub" id="collab-agent-hint"></p>
   <div id="collab-agent-material"><label>补充材料<textarea name="material" rows="6" maxlength="8000" placeholder="可粘贴本次要改的代码、接口约定或上下文片段"></textarea></label></div>`,
   run.id+'|'+card.id);
  syncCollabAgentDispatch();
  return true;
 }
 if(key==='collabPickOwner'){
  const input=modal.querySelector('input[name="owner"]');
  if(input){input.value=value;input.focus()}
  const found=collabAgentPool().find(a=>a.name===value);
  const note=$('#collab-owner-note');
  if(note&&found)note.textContent=found.state==='ok'?`已检测正常：${found.message}`:`注意：当前检测状态为「${usageLabels[found.state]||found.state}」（${found.message}），仍可发任务卡人工接力。`;
  return true;
 }
 if(['collabDispatch','collabCopyDispatch','collabEvidence','collabReceipt','collabEndDispatch','collabDecision'].includes(key)){
  const run=activeCollab(),card=run?.cards.find(c=>c.id===value);
  if(!card)return true;
  const attempt=currentDispatch(card);
  if(key==='collabDispatch'){
   const picks=collabAgentPool().map(a=>{
    const color=a.state==='ok'?'green':['login','stale','offline'].includes(a.state)?'orange':['error','quota'].includes(a.state)?'red':'muted';
    return `<button type="button" class="btn mini" data-act="collabPickOwner:${esc(a.name)}">${dot(color)}${esc(a.name)}</button>`;
   }).join('');
   collabForm('发任务卡',key,`<div class="agent-presets"><span class="sub">从已检测 Agent 选择：</span>${picks}</div>`+field('owner','执行人',card.owner,'text','required maxlength="100" placeholder="选择上方 Agent 或手填执行人"')+`<p class="sub" id="collab-owner-note"></p>`,run.id+'|'+card.id);
  }else if(attempt){
   const id=run.id+'|'+card.id+'|'+attempt.id;
   if(key==='collabCopyDispatch')collabSend('copyDispatch',{id:run.id,card:card.id,dispatch:attempt.id,text:dispatchPackage(run,card,attempt)});
   if(key==='collabEvidence')collabSend('attachEvidence',{id:run.id,card:card.id,dispatch:attempt.id});
   if(key==='collabReceipt')collabForm('接收回执',key,'<label>回执<textarea name="receipt" rows="8" required maxlength="30000" placeholder="粘贴执行人返回的 JSON"></textarea></label>',id);
   if(key==='collabEndDispatch')collabForm('结束本次派发',key,'<label>结束原因<textarea name="evidence" rows="3" required maxlength="2000"></textarea></label>',id);
   if(key==='collabDecision')collabForm('答复执行人',key,`<p>${esc(attempt.note)}</p><label>答复<textarea name="evidence" rows="3" required maxlength="2000"></textarea></label>`,id);
  }
  return true;
 }
 if(key==='collabAccept'||key==='collabReturn'){
  const accept=key==='collabAccept',run=activeCollab(),id=accept?value:run?.id+'|'+value;
  collabForm(accept?'记录验收':'退回修改',key,`<label>依据<textarea name="evidence" rows="4" required maxlength="2000"></textarea></label>`,id);
  return true;
 }
 if(key==='collabFinish'){
  const run=activeCollab(),card=run?.cards.find(c=>c.id===value);if(!card)return true;
  const attempt=currentDispatch(card);
  collabForm(card.title,'collabFinish',field('owner','交付人',attempt?.worker||card.owner,'text',attempt?'readonly required':'required maxlength="100"')+
   (['review','risk','lead'].includes(card.kind)?'<input type="hidden" name="verdict" value="pass">':'')+
   `<label>结果<textarea name="result" rows="4" required maxlength="8000"></textarea></label><label>证据<textarea name="evidence" rows="3" required maxlength="2000"></textarea></label>`,
   [run.id,value,attempt?.id||''].join('|'));
  return true;
 }
 return false;
}
