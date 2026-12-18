'use strict';

const entityState={related:false,isolated:false,query:'',selectedPath:'',zoom:1,center:null};
const previousGraph=views.graph;
let entityCache;
const entityKinds='相关|依赖|引用|属于|包含|示例|使用|实现|来源|版本|对照|支持|用于|基于';
const entityField=new RegExp('^('+entityKinds+')(?:条目|概念|材料|资料|项)?(?:\\s*[:：]\\s*|\\s+(?=\\[\\[))');
const entityHeading=new RegExp('^('+entityKinds+')(?:条目|概念|材料|资料|项)?$');

function entityData(notes){
 const nodes=notes.map((n,index)=>({name:n.title,path:n.path,dir:n.folder?.split('/').slice(0,2).join('/')||n.dir||'根目录',index}));
 const paths=new Map(),aliases=new Map();
 const clean=s=>s.normalize('NFC').trim().replace(/\.md$/i,'');
 for(const n of nodes){
  const path=clean(n.path);
  paths.set(path,n.index);
  for(const key of new Set([path.split('/').at(-1),clean(n.name)])){
   aliases.set(key,aliases.has(key)?null:n.index);
  }
 }
 const relations=[],seen=new Set();
 for(const [i,n] of notes.entries()){
  const base=clean(n.path).split('/').slice(0,-1).join('/');
  const sections=[];
  let fence='';
  const lines=String(n.body||'').replace(/<!--[\s\S]*?(?:-->|$)/g,comment=>comment.replace(/[^\r\n]/g,' ')).split(/\r?\n/);
  for(const [lineIndex,original] of lines.entries()){
   const marker=original.trimStart().match(/^(`{3,}|~{3,})/);
   if(marker){
    const token=marker[1];
    if(!fence)fence=token;
    else if(fence[0]===token[0]&&token.length>=fence.length&&original.trim()===token)fence='';
    continue;
   }
   if(fence)continue;
   const line=original.replace(/`[^`]*`/g,'').trim();
   const heading=line.match(/^(#{1,6})\s+(.+?)\s*#*$/);
   if(heading){
    const level=heading[1].length;
    while(sections.length&&sections.at(-1).level>=level)sections.pop();
    sections.push({level,kind:heading[2].match(entityHeading)?.[1]});
   }
   const field=line.replace(/^(?:[-*+]\s+|\d+[.)]\s+)/,'').replace(/\*\*/g,'').match(entityField);
   const kind=field?.[1]||sections.findLast(s=>s.kind)?.kind||'链接';
   for(const match of line.matchAll(/\[\[([^\]|#]+)(?:[#|][^\]]*)?\]\]/g)){
    const raw=match[1].trim(),target=clean(raw);
    if(!target)continue;
    const rooted=raw.startsWith('/')||raw.startsWith('03_Wiki/');
    const relative=raw.startsWith('./')||raw.startsWith('../');
    let to;
    if(rooted)to=paths.get(target.replace(/^\/?(?:03_Wiki\/)?/,''));
    else if(!relative&&target.includes('/'))to=paths.get(target);
    else if(relative){
     const parts=base?base.split('/'):[];
     let valid=true;
     for(const part of target.split('/')){
      if(part==='..'){
       if(!parts.length){valid=false;break}
       parts.pop();
      }else if(part!=='.'&&part)parts.push(part);
     }
     if(valid)to=paths.get(parts.join('/'));
    }else to=(base?paths.get(base+'/'+target):undefined)??paths.get(target)??aliases.get(target);
    const key=i+'|'+to+'|'+kind;
    if(to==null||to===i||seen.has(key))continue;
    seen.add(key);
    relations.push({from:i,to,kind,line:lineIndex+1});
   }
  }
 }
 return {nodes,relations};
}

function entityGraph(){
 const notes=kbNotes();
 if(entityCache?.notes===notes)return entityCache;
 const data=entityData(notes);
 entityCache={notes,...data,...entityLayout(data)};
 return entityCache;
}

function visibleEntities(graph,state){
 const relations=graph.relations.filter(edge=>state.related||edge.kind!=='相关');
 const connected=new Set(relations.flatMap(edge=>[edge.from,edge.to]));
 const nodes=graph.nodes.filter(n=>state.isolated||connected.has(n.index)||n.path===state.selectedPath);
 return {nodes,relations};
}

function entityCamera(frame){
 const width=frame.width/entityState.zoom,height=frame.height/entityState.zoom;
 const center=entityState.center||{x:frame.x+frame.width/2,y:frame.y+frame.height/2};
 return [center.x-width/2,center.y-height/2,width,height];
}

function entityNodeLabel(name){
 const letters=Array.from(name);
 const lines=[''];
 for(const ch of letters){
  const i=lines.length-1;
  const weight=text=>Array.from(text).reduce((n,x)=>n+(x.codePointAt(0)>255?2:1),0);
  if(weight(lines[i]+ch)<=16)lines[i]+=ch;
  else if(lines.length===1)lines.push(ch);
  else {lines[i]=lines[i].trimEnd()+'…';break}
 }
 return lines;
}

function entityLine(edge,positions,bend){
 const a=positions.get(edge.from),b=positions.get(edge.to);
 const dx=b.x-a.x,dy=b.y-a.y,dist=Math.hypot(dx,dy)||1;
 const start={x:a.x+dx/dist*(a.r+2),y:a.y+dy/dist*(a.r+2)};
 const end={x:b.x-dx/dist*(b.r+4),y:b.y-dy/dist*(b.r+4)};
 const mx=(start.x+end.x)/2,my=(start.y+end.y)/2;
 const offset=bend*(edge.from<edge.to?1:-1);
 const cx=mx-dy/dist*offset,cy=my+dx/dist*offset;
 return {path:'M'+start.x+' '+start.y+'Q'+cx+' '+cy+' '+end.x+' '+end.y,x:(mx+cx)/2,y:(my+cy)/2-5};
}

function entityBoard(source,view,selected){
 const selectedIndex=selected?.index,positions=source.positions;
 const selectedEdges=view.relations.filter(x=>x.from===selectedIndex||x.to===selectedIndex);
 const near=new Set(selectedEdges.flatMap(x=>[x.from,x.to]));
 const frame=entityBounds(view.nodes,positions);
 const labels=[];
 const nodes=view.nodes.slice().sort((a,b)=>(b.index===selectedIndex)-(a.index===selectedIndex)||
  Number(near.has(b.index))-Number(near.has(a.index))||positions.get(b.index).r-positions.get(a.index).r);
 const circles=nodes.map(n=>{
  const p=positions.get(n.index),focus=n.index===selectedIndex;
  const lines=entityNodeLabel(n.name),y=p.y+p.r+15;
  labels.push({x:p.x,y:p.y,width:p.r+3,height:2*p.r+4},
   {x:p.x,y:y+4,width:Math.max(...lines.map(x=>x.length))*6+8,height:lines.length*13+2});
  const label=lines.map((text,i)=>`<tspan x="${p.x}" dy="${i?13:0}">${esc(text)}</tspan>`).join('');
  return `<g data-act="entity:${encodeURIComponent(n.path)}" role="button" tabindex="0" class="entity-node ${focus?'active':selected&&!near.has(n.index)?'dim':''}" aria-label="${esc(n.name)}" aria-pressed="${focus}">
  <title>${esc(n.name)}</title><circle cx="${p.x}" cy="${p.y}" r="${p.r}" fill="${p.color}"/>
  <text x="${p.x}" y="${y}">${label}</text></g>`;
 }).reverse().join('');
 const pairs=new Map();
 for(const edge of view.relations){
  const key=edge.from<edge.to?edge.from+':'+edge.to:edge.to+':'+edge.from;
  if(!pairs.has(key))pairs.set(key,[]);
  pairs.get(key).push(edge);
 }
 const lines=[];
 const edgeLabels=[];
 for(const group of pairs.values()){
  for(const [i,edge] of group.entries()){
   const line=entityLine(edge,positions,(i-(group.length-1)/2)*15);
   const focus=edge.from===selectedIndex||edge.to===selectedIndex;
   lines.push(`<g class="entity-edge ${edge.kind==='相关'?'related':''} ${focus?'focus':selected?'dim':''}"><path d="${line.path}" ${focus?'marker-end="url(#entity-arrow)"':''}/>
   <title>${esc(source.nodes[edge.from].name+' → '+source.nodes[edge.to].name+' · '+edge.kind)}</title></g>`);
   if(focus||(!selected&&!['链接','相关'].includes(edge.kind)))edgeLabels.push({...line,focus,kind:edge.kind});
  }
 }
 const text=edgeLabels.sort((a,b)=>Number(b.focus)-Number(a.focus)).map(edge=>{
  const box={x:edge.x,y:edge.y,width:edge.kind.length*7+5,height:13};
  if(labels.some(x=>Math.abs(x.x-box.x)<x.width+box.width&&Math.abs(x.y-box.y)<(x.height+box.height)/2))return '';
  labels.push(box);
  return `<text class="entity-edge-label${edge.focus?' focus':''}" x="${edge.x}" y="${edge.y}">${esc(edge.kind)}</text>`;
 }).join('');
 return `<div class="entity-viewport"><svg viewBox="${entityCamera(frame).join(' ')}" role="group" aria-label="Wiki 双链关系图">
 <defs><marker id="entity-arrow" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="5" markerHeight="5" orient="auto"><path d="M0 0 L8 4 L0 8Z"/></marker></defs>
 ${lines.join('')}${text}${circles}</svg></div>`;
}

function entityDetails(source,view,selected){
 if(!selected)return '';
 const n=source.notes[selected.index];
 const links=view.relations.filter(e=>e.from===selected.index||e.to===selected.index);
 return `<aside class="entity-detail">
  <div class="panel-head"><h2>${esc(selected.name)}</h2>${ib('close','entityClear','清除选中')}</div>
  <p class="sub break">${esc(selected.path)}${n.status==='draft'?' · 未经审核':''}</p>
  <p class="entity-summary">${esc(kbSummary(n))}</p>
  ${links.length?`<div class="entity-neighbors">${links.map(edge=>{
   const outgoing=edge.from===selected.index,other=source.nodes[outgoing?edge.to:edge.from];
   const evidence=source.nodes[edge.from].path+' · 正文第 '+edge.line+' 行';
   return `<div class="entity-neighbor">${item(esc(other.name),esc((outgoing?'→ ':'← ')+edge.kind),'entity:'+encodeURIComponent(other.path))}
   <button class="btn mini" type="button" data-act="entityOpen:${encodeURIComponent(source.nodes[edge.from].path)}" title="${esc(evidence)}" aria-label="${esc('查看关系原文 '+evidence)}">原文</button></div>`;
  }).join('')}</div>`:'<p class="sub">当前没有显示的直接关系</p>'}
  ${btn('查看原文','entityOpen:'+encodeURIComponent(selected.path),'primary')}
 </aside>`;
}

function entityView(allowNew=true){
 const source=entityGraph();
 const selected=source.nodes.find(x=>x.path===entityState.selectedPath);
 const view=visibleEntities(source,entityState);
 const controls=tools(btn('重新扫描','kbreload'),btn('全图','entityReset'),ib('minus','entityZoom:-1','缩小图谱'),ib('plus','entityZoom:1','放大图谱'),allowNew?btn('新窗口打开','graphWindow'):'');
 const head=heading('知识图谱','按主题查看 Wiki 条目与它们的引用关系',controls);
 if(kb.state==='loading')return head+panel('',blank('正在读取正式 Wiki'));
 if(kb.state==='missing'||kb.state==='error')return head+panel('',blank('暂时无法读取正式 Wiki','核对 Wiki 路径，或重新扫描。'));
 const shown=new Set(view.nodes.map(n=>n.dir));
 const legend=source.clusters.filter(g=>shown.has(g.name));
 const topics=legend.slice(0,10).map(g=>`<span class="entity-topic"><i style="--topic:${g.color}"></i>${esc(g.name)}</span>`).join('');
 const counts=`显示 ${view.nodes.length} / ${source.nodes.length} 个条目 · ${view.relations.length} / ${source.relations.length} 条关系`;
 return head+`<section class="entity-card" aria-label="条目关系">
 <div class="entity-bar">
  <form class="entity-toolbar" data-kind="entitySearch">
   <input id="entity-query" name="query" type="text" inputmode="search" enterkeyhint="search" aria-label="搜索 Wiki 条目" value="${esc(entityState.query)}" placeholder="搜索标题或路径" required>
   <button class="btn mini" type="submit">定位</button>
   <label><input type="checkbox" id="show-related" ${entityState.related?'checked':''}>显示「相关」</label>
   <label><input type="checkbox" id="show-isolated" ${entityState.isolated?'checked':''}>显示孤立条目</label>
  </form>
  <div class="entity-meta"><span>${counts}</span><span>扫描于 ${kb.at?date(kb.at,true):'未记录'}</span></div>
 </div>
 <div class="entity-stage">
 ${view.nodes.length?entityBoard(source,view,selected):blank(source.nodes.length?'当前筛选下没有条目':'Wiki 暂无条目',source.nodes.length?'可以开启「显示孤立条目」或「显示相关」查看。':'')}
 ${entityDetails(source,view,selected)}
 </div>
 ${legend.length?`<div class="entity-legend" aria-label="主题颜色">${topics}${legend.length>10?`<span class="sub">还有 ${legend.length-10} 个主题</span>`:''}</div>`:''}
 </section>`;
}

views.graph=()=>(entityView());

function entitySearch(query){
 entityState.query=query.trim();
 const q=entityState.query.toLowerCase();
 if(!q)return false;
 const source=entityGraph();
 const n=source.nodes.find(x=>x.name.toLowerCase()===q||x.path.toLowerCase()===q)||
  source.nodes.find(x=>(x.name+' '+x.path).toLowerCase().includes(q));
 if(!n)return false;
 entityState.selectedPath=n.path;
 const p=source.positions.get(n.index);
 entityState.center={x:p.x,y:p.y};
 entityState.zoom=1.65;
 return true;
}

function entityAction(k,n){
 if(k==='entity'||k==='entityOpen'){
  let path;
  try{path=decodeURIComponent(n)}catch{return true}
  const node=entityGraph().nodes.find(x=>x.path===path);
  if(!node){
   box('条目已变化',notice('重新扫描后，原文件已经移走或无法读取。','info'));
  }else if(k==='entityOpen')kbOpen(node.index);
  else entityState.selectedPath=node.path;
  return true;
 }
 if(k==='entityClear'){Object.assign(entityState,{selectedPath:'',zoom:1,center:null});return true}
 if(k==='entityZoom'){entityState.zoom=Math.max(.65,Math.min(4,entityState.zoom*(+n>0?1.25:.8)));return true}
 if(k==='entityReset'){Object.assign(entityState,{selectedPath:'',query:'',zoom:1,center:null});return true}
 return false;
}

function entityChange(e,renderPage){
 if(e.target.id==='show-related')entityState.related=e.target.checked;
 else if(e.target.id==='show-isolated')entityState.isolated=e.target.checked;
 else return;
 renderPage();
 document.getElementById(e.target.id)?.focus({preventScroll:true});
}

document.addEventListener('input',e=>{
 if(e.target.id==='entity-query')entityState.query=e.target.value;
});

let entityDrag;
function entityMoveView(svg,cx,cy,width,height){
 entityState.center={x:cx,y:cy};
 svg.setAttribute('viewBox',[cx-width/2,cy-height/2,width,height].join(' '));
}
document.addEventListener('pointerdown',e=>{
 const svg=e.target.closest('.entity-viewport svg');
 if(!svg||e.button!==0||e.target.closest('.entity-node'))return;
 const transform=svg.getScreenCTM()?.inverse();
 if(!transform)return;
 const {x,y,width,height}=svg.viewBox.baseVal;
 entityDrag={svg,id:e.pointerId,x:e.clientX,y:e.clientY,cx:x+width/2,cy:y+height/2,width,height,transform};
 svg.setPointerCapture(e.pointerId);
 svg.classList.add('dragging');
});
document.addEventListener('pointermove',e=>{
 const d=entityDrag;
 if(!d||d.id!==e.pointerId)return;
 const dx=e.clientX-d.x,dy=e.clientY-d.y,t=d.transform;
 entityMoveView(d.svg,d.cx-dx*t.a-dy*t.c,d.cy-dx*t.b-dy*t.d,d.width,d.height);
});
for(const type of ['pointerup','pointercancel','lostpointercapture']){
 document.addEventListener(type,e=>{
  if(entityDrag?.id!==e.pointerId)return;
  entityDrag.svg.classList.remove('dragging');
  entityDrag=undefined;
 });
}
document.addEventListener('wheel',e=>{
 const svg=e.target.closest('.entity-viewport svg');
 if(!svg||!e.deltaY)return;
 e.preventDefault();
 const {x,y,width,height}=svg.viewBox.baseVal;
 const transform=svg.getScreenCTM()?.inverse();
 if(!transform)return;
 const pos=new DOMPoint(e.clientX,e.clientY).matrixTransform(transform);
 const previous=entityState.zoom;
 entityState.zoom=Math.max(.65,Math.min(4,previous*Math.exp(-e.deltaY*.0025)));
 const scale=previous/entityState.zoom;
 entityMoveView(svg,pos.x+(x+width/2-pos.x)*scale,pos.y+(y+height/2-pos.y)*scale,width*scale,height*scale);
},{passive:false});
