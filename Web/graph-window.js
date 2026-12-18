'use strict';
const graphMain=$('#main'),modal=$('#modal');
function renderGraph(){
 const input=document.activeElement?.id==='entity-query';
 const caret=input?document.activeElement.selectionStart:null;
 const scroll=graphMain.scrollTop;
 graphMain.innerHTML=`<div class="shell">${entityView(false)}</div>`;
 graphMain.scrollTop=scroll;
 if(input){
  const field=$('#entity-query');
  field?.focus({preventScroll:true});
  field?.setSelectionRange(caret,caret);
 }
}
function box(title,html){
 if(modal.open)modal.close();
 modal.innerHTML=`<div class="panel-head"><h2>${esc(title)}</h2>${ib('close','close','关闭')}</div>${html}`;
 modal.showModal();
}
window.fromApp=(type,value)=>{if(type==='kb'){kb=value||{state:'error'};renderGraph()}};
function dispatchGraph(action){
 const [name,value]=action.split(':');
 if(entityAction(name,value))renderGraph();
 else if(name==='kbreload')send('kb');
 else if(name==='kbopen')kbOpen(Number(value));
 else if(name==='close'&&modal.open)modal.close();
}
document.addEventListener('click',e=>{const b=e.target.closest('[data-act]');if(b)dispatchGraph(b.dataset.act)});
document.addEventListener('keydown',e=>{
 if(e.isComposing)return;
 if(['Enter',' '].includes(e.key)&&e.target.matches('g.entity-node')){
  e.preventDefault();dispatchGraph(e.target.dataset.act);$('.entity-node.active')?.focus({preventScroll:true});
 }
 if(e.key==='Escape'&&!modal.open&&entityState.selectedPath)dispatchGraph('entityClear');
});
document.addEventListener('change',e=>entityChange(e,renderGraph));
document.addEventListener('submit',e=>{
 e.preventDefault();if(entitySearch(e.target.elements.query.value))renderGraph();
 else {const input=e.target.elements.query;input.setCustomValidity('没有找到匹配的条目');input.reportValidity();input.setCustomValidity('')}
});
renderGraph();send('ready');
