let n=0;const check=(b,s)=>{if(!b)throw Error(s);n++};
check(initialized,'initialization');
for(const k of Object.keys(pages)){
 go(k);check($('h1')&&main.innerText.length>10,'render '+k);
 check(main.scrollWidth<=main.clientWidth+1,'overflow '+k);
 check(!main.innerText.includes('undefined')&&!main.innerText.includes('NaN'),'invalid '+k);
}
for(const [k,ts] of Object.entries({docs:['catalog','map','status','changes','guide'],host:['trend','db','network'],backups:['storage'],services:['containers','health'],tasks:['checks','done'],ranking:['cost']})){
 for(const t of ts){go(k,t);check(!!$('h1')&&!main.innerText.includes('undefined'),'tab '+k+t)}
}
go('docs');for(const s of ['access','rules','prompt','manual']){act('sub:'+s);check(!!$('h1'),'manual '+s)}
go('calendar');act('calMode:month');act('move:1');act('today');check($$('.month-day').length===42,'month');act('calMode:week');
function fill(k,data){editor(k);let f=$('form');for(let key in data)f.elements[key].value=data[key];f.requestSubmit();check(!modal.open&&cfg[k].length>0,k)}
fill('events',{title:'QA 日程 <strong> &',time:'13:30'});check(main.innerText.includes('QA 日程 <strong> &'),'calendar escaping');
go('tasks');fill('tasks',{title:'QA 工作'});$('[data-task]').click();check(cfg.tasks[0].done,'done');
go('usage');check((usageInfo.accounts||[]).length>=3,'automatic accounts');check(!!$('.quota'),'usage cards');check(!$('[data-act="edit:accounts"]'),'no manual account form');check(!!$('.plot'),'usage trend');fill('bills',{title:'QA',cost:1.25,tokens:7801});check(main.innerText.includes('$1.25'),'finance');
go('home');check(!!$('.ring'),'ring');
search();$('#query').value='QA 工作';results();$('.searchresults button').click();check($('form')?.dataset.kind==='tasks','search result');closeBox();
go('flow');check(!$('[data-act="tab:replay"]'),'no video replay tab');go('home');check(!main.innerText.includes('示例回放'),'no example replay on home');
let copy=live;window.fromApp('ops',{...live,available:false,fresh:'offline'});check(!statusOK()&&sourceNote().includes(live.at?'离线':'暂未'),'offline');window.fromApp('ops',{available:false,mac:live.mac});for(const k of Object.keys(pages)){go(k);check(!!$('h1'),'no sample '+k)}window.fromApp('ops',copy);go('home');
check(!$('[data-act="demo"]'),'no preloaded demo workspace');
go('tasks');const id=cfg.tasks[0].id;act('edit:tasks:'+id);$('form').elements.title.value='QA 修改';$('form').requestSubmit();check(cfg.tasks[0].title==='QA 修改','edit');
go('usage');const bill=cfg.bills[0].id;act('delete:bills:'+bill);check(modal.open,'confirm before delete');act('remove:bills:'+bill);check(!cfg.bills.length,'delete');
go('services');if(live.services?.length){act('service:0');check(modal.open&&modal.innerText.includes(live.services[0].Id),'service details');closeBox()}
go('projects');if(live.projects?.length){act('project:0');check(modal.open&&modal.innerText.includes(live.projects[0].name),'project details');closeBox()}
go('docs','map');if(relations(manual()).length)check(!!$('.relation-lines>path'),'live relations');
const savedKB=kb;
go('knowledge');act('kbview:graph');check(kbView==='graph'&&!!$('#kbsky canvas'),'kb sky mounts');
check(kb.state==='ok'&&kbNotes().length===3,'kb fixture notes');
check(KBSky.info().stars===3&&KBSky.info().links>=1,'kb sky graph data');
KBSky.settle();
check(KBSky.select(kbNotes().find(x=>x.title==='深色卡片风格参考').path)&&modal.open&&modal.innerText.includes('深色背景'),'kb star opens note');
closeBox();
act('kbview:list');check(!$('#kbsky'),'kb list view');
check(main.innerText.includes('深色卡片风格参考'),'kb list renders');
$('#kbq').value='深色';kbFilter='深色';render();
check($$('[data-act^="kbopen:"]').length>=1&&main.innerText.includes('匹配'),'kb search filters');
kbFilter='';render();
const kbIdx=kbNotes().findIndex(x=>x.title==='深色卡片风格参考');check(kbIdx>=0,'kb title lookup');
act('kbopen:'+kbIdx);check(modal.open&&modal.innerText.includes('深色背景'),'kb full text');
const wiki=modal.querySelector('.kb-body [data-act^="kbopen:"]');check(!!wiki,'kb wikilink present');
wiki.click();check(modal.innerText.includes('被引用的条目'),'kb wikilink jumps');closeBox();
check(kbNotes().some(x=>x.title==='另一个条目'),'kb second note');
check(!kbNotes().some(x=>x.title==='无前言条目'),'raw folder excluded');
act('kbdir:参考');const rp=main.querySelector('.stack > .panel');check(kbDir==='参考'&&!!rp&&rp.innerText.includes('匹配 1 篇')&&rp.innerText.includes('孤立条目'),'kb dir filter');
act('kbdir:*');check(kbDir===''&&main.querySelector('.stack > .panel').innerText.includes('深色卡片风格参考'),'kb dir reset');
search();$('#query').value='深色卡片';results();check($$('.searchresults button').some(b=>b.dataset.act.startsWith('kbopen:')),'kb in command search');closeBox();
window.fromApp('kb',{state:'missing',root:'/tmp/没有这个目录',notes:[]});go('knowledge');
check(main.innerText.includes('找不到知识库'),'kb missing state');window.fromApp('kb',savedKB);check(kbNotes().length===3,'kb restored');act('kbview:graph');check(!!$('#kbsky canvas'),'kb graph restored');
go('graph');check($$('.entity-node').length===2,'connected Wiki graph by default');
check(main.innerText.includes('显示 2 / 3 个条目'),'graph counts');
check($('.entity-edge title')?.textContent.includes('引用'),'graph typed links');
const graphInput=$('#entity-query');
graphInput.focus();graphInput.value='深色卡片';graphInput.form.requestSubmit();
check(!!entityState.selectedPath&&document.activeElement?.id==='entity-query','partial title lookup through the search form');
check($('.entity-node.active')&&$('.entity-edge.focus path[marker-end]'),'selection and directed relationships');
const relationSource=$('.entity-neighbor [data-act^="entityOpen:"]');
check(!!relationSource&&relationSource.title.includes('正文第'),'graph edge has evidence');
relationSource.click();check(modal.open&&modal.innerText.includes('深色背景'),'graph source opens Wiki note');
window.fromApp('kb',{...savedKB,notes:savedKB.notes.slice().reverse()});
closeBox();$('.entity-neighbor [data-act^="entityOpen:"]').click();
check(modal.open&&modal.innerText.includes('深色背景'),'graph source path survives note reordering');
closeBox();window.fromApp('kb',savedKB);
const zoomed=$('.entity-viewport svg').viewBox.baseVal.width;
act('entityZoom:-1');check($('.entity-viewport svg').viewBox.baseVal.width>zoomed,'graph zoom');
act('entityReset');check(!entityState.selectedPath&&entityState.center===null&&entityState.zoom===1,'fit clears camera selection');
check(entitySearch('孤立条目')&&!!entityState.selectedPath,'isolated entry can be found');render();
check($('.entity-node.active')&&$$('.entity-node').length===3,'search reveals a hidden entry');
act('entityClear');check($$('.entity-node').length===2,'clear returns to connected entries');
$('#show-isolated').click();check($$('.entity-node').length===3,'show isolated entries');$('#show-isolated').click();
go('services','registry');act('capNew');check(modal.open&&$('input[name=name]'),'capability editor');closeBox();
go('services','auth');check(main.innerText.includes('验证全部已接入来源'),'authorize page');
go('services','containers');check(!live.containers?.length && main.innerText.includes('0 个容器运行'),'container blank state');
const savedLive=live;
live={...live,at:new Date().toISOString(),available:true,containers:[{Names:'test-container',Image:'fixture-image',State:'running',Ports:'8080/tcp'}]};
go('services','containers');check(main.innerText.includes('test-container')&&main.innerText.includes('8080/tcp'),'container telemetry page');
live=savedLive;
go('flow');check(main.innerText.includes('协同'),'cooperation page');
const savedCollab=collab;
const exampleCard=(id,kind,status,owner='')=>({id,kind,status,owner,title:id,role:id,brief:'测试步骤',needs:[],history:[]});
const taskRun={id:'progress-fixture',workspace:'/fixture/shared',goal:'测试协同流程',state:'active',level:2,guideVersion:'1.1',reasons:[],events:[],cards:[
 exampleCard('research','research','done','资料号'),exampleCard('contract','plan','done','总管'),
 exampleCard('work','work','ready'),exampleCard('review','review','blocked')
]};
window.fromApp('collaboration',{...savedCollab,runs:[taskRun]});
check($$('.coop-stage').length===5&&$('.coop-stage.ready').textContent.includes('执行交付'),'workflow shows actual ready stage');
check($('.coop-progress-head').textContent.includes('2 / 4'),'workflow counts actual evidence');
check($('[data-act="collabWorkspace:progress-fixture"]').textContent.includes('打开任务文件夹'),'workflow links the shared task folder');
const runningCards=[...taskRun.cards,exampleCard('work2','work','running')];
const runningStep=collaborationStages({...taskRun,cards:runningCards}).find(stage=>stage.title==='执行交付');
check(runningStep.target==='coop-card-work2'&&runningStep.state==='running','workflow links to the running card before ready');
const mixedCards=taskRun.cards.map(card=>card.id==='work'?exampleCard('work','work','done','交付人'):card);
mixedCards.push(exampleCard('work2','work','blocked'));
const mixed=collaborationStages({...taskRun,cards:mixedCards}).find(stage=>stage.title==='执行交付');
check(mixed.target==='coop-card-work2'&&mixed.detail==='交付 · 交付人','blocked work points to its prerequisite and names only actual authors');

$('[data-act="collabStage:coop-card-work"]').click();
check(document.activeElement?.id==='coop-card-work','workflow stage opens evidence card');
const attemptsFixture=[{id:'old-dispatch',worker:'执行人',status:'returned',startedAt:'2026-12-11T11:00:00Z',note:'需要复测'},
 {id:'new-dispatch',worker:'执行人',status:'active',startedAt:'2026-12-11T11:10:00Z',note:'请确认范围',artifacts:[]}];
const dispatchedCard={...exampleCard('work','work','awaitingDecision'),dispatches:attemptsFixture};
window.fromApp('collaboration',{...savedCollab,runs:[{...taskRun,cards:taskRun.cards.map(card=>card.id==='work'?dispatchedCard:card)}]});
check($('#coop-card-work').innerText.includes('派发记录（2）')&&$('.coop-stage[aria-label*="待总管答复"]'),'workflow displays dispatch history and decision');
check(JSON.parse(dispatchPackage(taskRun,dispatchedCard,currentDispatch(dispatchedCard))).receipt.dispatchId==='new-dispatch','handoff package binds the new dispatch');
check(JSON.parse(dispatchPackage(taskRun,dispatchedCard,currentDispatch(dispatchedCard))).workspace.path===taskRun.workspace,'handoff package includes the shared task folder');
window.fromApp('collaboration',{...savedCollab,runs:[{...taskRun,state:'done',cards:taskRun.cards.map(card=>({...card,status:'done'}))}]});
check($$('.coop-stage.done').length===5,'workflow displays acceptance');
window.fromApp('collaboration',savedCollab);

const originalLife=life;
life={state:'ok',instances:[{id:'fixture-research',name:'测试资料号',browser_state:'running'}]};
go('browsers');check($('#research-form')&&$('#research-instance').options.length===2,'research form uses running browser instances');
researchActive={key:'test-query',query:'测试资料',id:'fixture-research',label:'测试资料号',started:Date.now(),state:'running',results:[]};
browserPending={op:'research',request:'test-query',queryKey:'test-query'};
render();box('查询中的其他操作','');
browserReply({request:'test-query',research:{state:'done',results:[{title:'<strong>引用标题</strong>',url:'https://example.com/source'}]}});
check(modal.open,'research completion preserves the open dialog');closeBox();
check(!browserPending&&main.innerText.includes('<strong>引用标题</strong>')&&!!$('[data-act="researchRef:test-query:0"]'),'research result bridge renders safe text and source');
researchRuns.push({...researchRuns[0],key:'paused-query',state:'attention',results:[],checkable:true,resumable:true});
act('researchPast:paused-query');
check(modal.open&&!!modal.querySelector('[data-act="researchContinue:paused-query"]'),'paused query can be continued from history');closeBox();
researchRuns=[];life=originalLife;
const savedUsage=usageInfo;
for(const [p,t] of [['models',''],['usage',''],['settings',''],['services','auth'],['flow','']]){
 go(p,t);check(!!$('[data-act="agentAdd"]')&&!!$('[data-act="agentDiscover"]'),'agent add and auto-discover entry on '+p+(t?':'+t:''));
}
go('models');act('agentAdd');
check(modal.open&&$('form[data-kind="agent"]')&&!!$('[data-act="agentDiscover"]')&&!!$('[data-act="agentPreset:gemini"]')&&!!$('[data-act="agentPreset:openrouter"]'),'agent modal, auto-discover and presets');
act('agentPreset:gemini');
check($('form input[name="mode"]').value==='local'&&$('form input[name="name"]').value==='Gemini CLI'&&$('form input[name="appPath"]').value==='gemini','local agent preset populates fields');
act('agentPreset:openrouter');
check($('form input[name="mode"]').value==='api'&&$('form input[name="endpoint"]').value.includes('openrouter.ai')&&$('#agent-header-wrap').hidden&&!$('#agent-key-wrap').hidden,'api agent preset populates fields');
$('#agent-auth-type').value='header';$('#agent-auth-type').dispatchEvent(new Event('change',{bubbles:true}));
check(!$('#agent-header-wrap').hidden&&!$('#agent-key-wrap').hidden,'custom header field visible');
$('#agent-auth-type').value='none';$('#agent-auth-type').dispatchEvent(new Event('change',{bubbles:true}));
check($('#agent-header-wrap').hidden&&$('#agent-key-wrap').hidden,'no-auth hides key input');
closeBox();
const customAgentsFixture=[
 {id:'qa-local',name:'Gemini CLI',mode:'local',appPath:'gemini',credentialPath:'~/.gemini/oauth_creds.json',credentialKey:'access_token',envVar:'GEMINI_API_KEY',billingMode:'subscription',monthlyCost:19.99,billingCurrency:'USD',hasSecret:false},
 {id:'qa-api',name:'OpenRouter',mode:'api',endpoint:'https://openrouter.ai/api/v1/key',authType:'bearer',headerName:'',extraHeader:'',balancePath:'data.limit_remaining',currency:'USD',billingMode:'payg',billingCurrency:'USD',chatEndpoint:'https://openrouter.ai/api/v1/chat/completions',chatModel:'openai/gpt-4o-mini',hasSecret:true},
 {id:'qa-lm',name:'LM Studio',mode:'api',endpoint:'http://127.0.0.1:1234/v1/models',authType:'none',headerName:'',extraHeader:'',balancePath:'',currency:'USD',billingMode:'free_local',monthlyCost:0,billingCurrency:'USD',chatEndpoint:'http://127.0.0.1:1234/v1/chat/completions',chatModel:'qwen/qwen3.5-9b',hasSecret:false}
];
const customProvidersFixture=[
 {id:'agent:qa-local',agentId:'qa-local',custom:true,mode:'local',name:'Gemini CLI',state:'ok',message:'已安装 · 检测到本机凭据',at:new Date().toISOString()},
 {id:'agent:qa-api',agentId:'qa-api',custom:true,mode:'api',name:'OpenRouter',state:'ok',message:'余额可用 · USD 18.40',at:new Date().toISOString()},
 {id:'agent:qa-lm',agentId:'qa-lm',custom:true,mode:'api',name:'LM Studio',state:'ok',message:'发现 1 个本机模型（qwen/qwen3.5-9b）',at:new Date().toISOString()}
];
const customAccountsFixture=[
 {key:'agent:qa-local',provider:'agent:qa-local',agentId:'qa-local',custom:true,mode:'local',title:'Gemini CLI',subtitle:'本机订阅',state:'ok',message:'已安装 · 检测到本机凭据',source:'本机 Agent 检测',collectedAt:new Date().toISOString(),week:null,short:null,balance:null,currency:null,available:null,quota:null,quotaLabel:null,billingMode:'subscription',monthlyCost:19.99,billingCurrency:'USD',models:[],modelCount:0,history:{h24:[],d7:[]}},
 {key:'agent:qa-api',provider:'agent:qa-api',agentId:'qa-api',custom:true,mode:'api',title:'OpenRouter',subtitle:'API 余额',state:'ok',message:'余额可用 · USD 18.40',source:'自定义 API 检测',collectedAt:new Date().toISOString(),week:null,short:null,balance:18.4,currency:'USD',available:true,spentToday:0.5,spentMonth:3.2,quota:null,quotaLabel:null,billingMode:'payg',monthlyCost:null,billingCurrency:'USD',models:[],modelCount:0,history:{h24:[],d7:[]}},
 {key:'agent:qa-lm',provider:'agent:qa-lm',agentId:'qa-lm',custom:true,mode:'api',title:'LM Studio',subtitle:'本地免费模型',state:'ok',message:'发现 1 个本机模型（qwen/qwen3.5-9b）',source:'自定义 API 检测',collectedAt:new Date().toISOString(),week:null,short:null,balance:null,currency:null,available:null,quota:100,quotaLabel:'本地不限',billingMode:'free_local',monthlyCost:0,billingCurrency:'USD',models:['qwen/qwen3.5-9b'],modelCount:1,history:{h24:[],d7:[]}}
];
window.fromApp('usage',{...savedUsage,agents:customAgentsFixture,providers:[...(savedUsage.providers||[]),...customProvidersFixture],accounts:[...(savedUsage.accounts||[]),...customAccountsFixture]});
go('models');
check(main.innerText.includes('Gemini CLI')&&main.innerText.includes('OpenRouter')&&main.innerText.includes('LM Studio')&&main.innerText.includes('不限')&&main.innerText.includes('$19.99/月')&&main.scrollWidth<=main.clientWidth+1,'custom agents render quota and billing on models page');
check(!!$('[data-act="agentEdit:qa-local"]')&&!!$('[data-act="agentEdit:qa-api"]')&&!!$('[data-act="agentEdit:qa-lm"]'),'custom agent edit links');
go('usage');
check(main.innerText.includes('已检测模型计费同步')&&main.innerText.includes('$23.19')&&main.innerText.includes('$0.50')&&main.innerText.includes('qwen/qwen3.5-9b'),'detected models sync into billing summary and table');
act('billModel:qwen/qwen3.5-9b');
check(modal.open&&$('form[data-kind="bills"] input[name="title"]').value==='qwen/qwen3.5-9b','billModel prefills detected model name');
closeBox();
go('ranking');
check(main.innerText.includes('qwen/qwen3.5-9b')&&main.innerText.includes('Gemini CLI')&&main.innerText.includes('自动同步'),'ranking includes synced detected models');
go('services','auth');
check(main.innerText.includes('Gemini CLI')&&main.innerText.includes('OpenRouter')&&main.innerText.includes('本机检测')&&main.innerText.includes('API 检测'),'custom agents render in auth page');
act('agentEdit:qa-api');
check(modal.open&&!!$('[data-act="agentDelete:qa-api"]')&&!!$('[data-act="agentCheck:qa-api"]')&&modal.innerText.includes('余额可用'),'edit custom agent modal');
closeBox();
go('flow');
check(!!$('.coop-agents')&&$('.coop-agents').innerText.includes('Gemini CLI')&&$('.coop-agents').innerText.includes('OpenRouter')&&!!$('[data-act="agentAdd"]'),'collaboration page shows detected agent pool');
window.fromApp('collaboration',{...savedCollab,runs:[taskRun]});
drawCoopWires();
check(!!$('.coop-live .flowboard')&&$$('.coop-live .coop-wire-layer path').length>=2,'live collaboration flowboard renders connected visual graph');
check($$('.coop-live .job').length===3&&$$('.coop-live .coop-review-row').length===1,'flowboard separates execution cards and review rows');
act('collabFocus:review');
check($('.coop-review-row.chosen')&&$('.coop-focus-detail').innerText.includes('review'),'clicking review node updates live detail pane');
act('collabFocus:work');
check($('.coop-live .job.chosen')&&$('.coop-focus-detail').innerText.includes('work'),'clicking execution node updates live detail pane');
check(main.scrollWidth<=main.clientWidth+1,'live collaboration flowboard has no horizontal overflow');
check(!!$('[data-act="collabAgentDispatch:work"]'),'work card offers dispatch to other agents');
act('collabDispatch:work');
check(modal.open&&!!$('[data-act="collabPickOwner:Gemini CLI"]'),'handoff modal lists detected agents');
act('collabPickOwner:Gemini CLI');
check($('form input[name="owner"]').value==='Gemini CLI','picking detected agent fills owner');
closeBox();
act('collabAgentDispatch:work');
check(modal.open&&$('#collab-agent-select')&&!$('#collab-agent-material').hidden,'api agent dispatch shows material box');
$('#collab-agent-select').value='qa-local';$('#collab-agent-select').dispatchEvent(new Event('change',{bubbles:true}));
check($('#collab-agent-material').hidden&&modal.querySelector('button[type="submit"]').textContent.includes('接力'),'local agent dispatch switches to handoff');
closeBox();
window.fromApp('collaboration',savedCollab);
check(usageRingAccounts().some(a=>a.agentId==='qa-api')&&usageRingAccounts().some(a=>a.agentId==='qa-lm')&&!usageRingAccounts().some(a=>a.agentId==='qa-local'),'quantified and local-free agents enter home rings');
window.fromApp('usage',savedUsage);
go('home');return 'passed '+n+' checks';
