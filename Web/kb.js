'use strict';
// 本地知识库：只读检索。数据由原生侧扫描后经桥推入，页面不直连文件系统。
let kb={state:'loading'},kbFilter='',kbDir='',kbView='graph';
const kbNotes=()=>kb.state==='ok'&&Array.isArray(kb.notes)?kb.notes:[];
const kbTime=x=>x?date(x,true):'未记录';

function kbSummary(x){
  const why=String(x.why||'').trim();
  if(why)return why;
  const line=String(x.body||'').split('\n').map(s=>s.trim())
    .find(s=>s&&!/^(#|>|!|\||-{3,}|<!--|<\/?|AUTO:)/.test(s));
  return line?line.slice(0,160):'没有 why 记录';
}
function kbResolve(target){
  const t=String(target||'').trim(),list=kbNotes();
  return list.findIndex(n=>(n.title||'')===t||(n.path||'')===t
    ||(n.path||'')===t+'.md'||(n.path||'').endsWith('/'+t+'.md')
    ||(n.path||'').replace(/\.md$/,'')===t||(n.path||'').replace(/\.md$/,'').endsWith('/'+t));
}
// 只渲染 Markdown 子集；所有文本先转义，禁止库内 HTML 注入。
function kbInline(s){
  let out=esc(s);
  out=out.replace(/`([^`\n]+)`/g,(m,c)=>`<code>${c}</code>`);
  out=out.replace(/\*\*([^*\n]+)\*\*/g,(m,c)=>`<b>${c}</b>`);
  out=out.replace(/\[\[([^\]|\n]+)(?:\|([^\]\n]+))?\]\]/g,(m,target,alias)=>{
    const i=kbResolve(target);
    const label=alias||target;
    return i>=0?`<button class="link" data-act="kbopen:${i}">${label}</button>`:`<span class="muted">${label}</span>`;
  });
  out=out.replace(/!\[([^\]]*)\]\(([^)\s]+)[^)]*\)/g,(m,alt)=>`<span class="chip">图片 ${alt||'未命名'}</span>`);
  out=out.replace(/\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)/g,(m,text,url)=>`<button class="link" data-kburl="${url}">${text}</button>`);
  return out;
}
function kbMarkdown(body){
  const lines=String(body||'').replace(/\r\n?/g,'\n').split('\n');
  const isTable=ln=>/^\s*\|.*\|\s*$/.test(ln);
  let out='',para=[],list=null,quote=null,i=0;
  const flushPara=()=>{if(para.length){out+=`<p>${para.join('<br>')}</p>`;para=[]}};
  const flushList=()=>{if(list){out+=`<${list.t}>${list.items.join('')}</${list.t}>`;list=null}};
  const flushQuote=()=>{if(quote){out+=`<blockquote>${quote.join('<br>')}</blockquote>`;quote=null}};
  const splitCells=line=>{
    const out=[];let cur='',depth=0;
    for(let i=0;i<line.length;i++){
      const ch=line[i];
      if(ch==='['&&line[i+1]==='['){depth++;cur+='[[';i++;continue}
      if(ch===']'&&line[i+1]===']'&&depth>0){depth--;cur+=']]';i++;continue}
      if(ch==='|'&&depth===0){out.push(cur);cur='';continue}
      cur+=ch;
    }
    out.push(cur);
    if(out.length&&!out[0].trim())out.shift();
    if(out.length&&!out[out.length-1].trim())out.pop();
    return out.map(c=>c.trim());
  };
  const table=start=>{
    const rows=[];let j=start;
    while(j<lines.length&&isTable(lines[j])){rows.push(lines[j]);j++}
    const parsed=rows.map(r=>splitCells(r.trim().replace(/^\|/,'').replace(/\|$/,'')))
      .filter(cells=>!cells.every(c=>/^:?-{2,}:?$/.test(c)));
    if(!parsed.length)return['',j];
    const head=parsed[0].map(c=>`<th>${kbInline(c)}</th>`).join('');
    const rowsHtml=parsed.slice(1).map(r=>`<tr>${r.map(c=>`<td>${kbInline(c)}</td>`).join('')}</tr>`).join('');
    return[`<div class="tablewrap"><table><thead><tr>${head}</tr></thead><tbody>${rowsHtml}</tbody></table></div>`,j];
  };
  while(i<lines.length){
    const line=lines[i],trim=line.trim();
    if(/^```/.test(trim)){
      const code=[];i++;
      while(i<lines.length&&!/^```/.test(lines[i].trim())){code.push(lines[i]);i++}
      i++;
      flushPara();flushList();flushQuote();
      out+=`<pre><code>${esc(code.join('\n'))}</code></pre>`;
      continue;
    }
    if(!trim){flushPara();flushList();flushQuote();i++;continue}
    if(isTable(line)){
      flushPara();flushList();flushQuote();
      const[html,next]=table(i);out+=html;i=next;continue;
    }
    const h=line.match(/^#{1,6}\s+(.*)$/);
    if(h){flushPara();flushList();flushQuote();out+=`<h3>${kbInline(h[1])}</h3>`;i++;continue}
    if(/^\s*([-*_])\1{2,}\s*$/.test(line)){flushPara();flushList();flushQuote();out+='<hr>';i++;continue}
    const ul=line.match(/^\s*[-*+]\s+(.*)$/),ol=line.match(/^\s*\d+[.)]\s+(.*)$/);
    if(ul||ol){
      flushPara();flushQuote();
      const type=ul?'ul':'ol';
      if(!list||list.t!==type)flushList();
      if(!list)list={t:type,items:[]};
      list.items.push(`<li>${kbInline((ul||ol)[1])}</li>`);
      i++;continue;
    }
    if(/^>\s?/.test(trim)){
      flushPara();flushList();
      if(!quote)quote=[];
      quote.push(kbInline(trim.replace(/^>\s?/,'')));
      i++;continue;
    }
    if(trim==='---'){i++;continue}
    flushList();flushQuote();
    para.push(kbInline(trim));
    i++;
  }
  flushPara();flushList();flushQuote();
  return out||'<p class="sub">（正文为空）</p>';
}
function kbOpen(i){
  const x=kbNotes()[i];if(!x)return;
  const tags=(x.tags||[]).map(t=>chip(esc(t))).join('');
  box(x.title,`<p class="sub mb">${esc(x.path)} · ${esc(kbTime(x.date))}</p>`
    +(x.status==='draft'?notice('未经审核'):'')+(tags?`<div class="kbdirs">${tags}</div>`:'')
    +(x.why?`<p class="sub mb">为什么存：${esc(x.why)}</p>`:'')
    +`<div class="kb-body">${kbMarkdown(x.body)}</div>`
    +`<p class="sub mt">只读预览 · ${esc((kb.root||'03_Wiki')+'/'+x.path)}</p>`);
}
function kbDirRow(list){
  const dirs=[...new Set(list.map(x=>x.dir))].sort();
  return `<div class="kbdirs"><button class="chip ${kbDir?'':'blue'}" data-act="kbdir:*">全部 ${list.length}</button>`
    +dirs.map(d=>{const n=list.filter(x=>x.dir===d).length;return `<button class="chip ${kbDir===d?'blue':''}" data-act="kbdir:${esc(d)}">${esc(d)} ${n}</button>`}).join('')
    +'</div>';
}
const kbSkyPanel=()=>`<div class="kbsky-host" id="kbsky"></div>`;
views.knowledge=()=>{
  const head=heading('知识库',kb.state==='ok'?`${kbNotes().length} 篇 · 只读 · 本机扫描`:'只读 · 本机 Markdown',
    tools(btn('选择知识库目录','collabChooseKB'),btn('重新扫描','kbreload')));
  if(kb.state==='unconfigured')return head+panel('尚未接入知识库',blank('选择你的 Markdown 或 Obsidian 目录'));
  const viewTabs=tabs([['graph','星图'],['list','列表']],kbView,'kbview');
  if(kb.state==='loading')return head+stack(panel('正在读取知识库',`<p class="sub">扫描 ${esc(kb.root||'')} 中的 Markdown，首次会稍慢。</p>`));
  if(kb.state==='missing')return head+stack(panel('找不到知识库',
    `<p class="sub">没有在 <span class="mono">${esc(kb.root||'')}</span> 读到 Markdown 文件。目录被改名、移走或权限不足时会显示这个状态；控制台不会创建或修改它。</p>`
    +`<div class="mt">${btn('重新扫描','kbreload','primary')}</div>`));
  if(kb.state==='error')return head+stack(panel('无法读取知识库',`<p class="sub">${esc(kb.message||'读取失败')}</p><div class="mt">${btn('重试','kbreload','primary')}</div>`));
  const all=kbNotes();
  if(!all.length)return head+stack(panel('知识库是空的',`<p class="sub">${esc(kb.root||'')} 下没有 Markdown 文件。</p>`));
  const toolbar=`<div class="toolbar"><input id="kbq" type="search" placeholder="搜索标题、why、正文" value="${esc(kbFilter)}" aria-label="搜索知识库">${btn('清空','kbclear','mini')}${viewTabs}</div>`;
  if(kbView==='graph')return head+stack(toolbar+kbSkyPanel());
  const q=kbFilter.trim().toLowerCase();
  const list=all.map((x,i)=>({x,i})).filter(({x})=>{
    if(kbDir&&x.dir!==kbDir)return false;
    if(!q)return true;
    return (x.title+' '+(x.tags||[]).join(' ') +' '+(x.why||'')+' '+(x.body||'')+' '+x.path).toLowerCase().includes(q);
  });
  const rows=list.slice(0,300).map(({x,i})=>item(
    `<b class="break">${esc(x.title)}</b><div class="sub clamp">${esc(kbSummary(x))}</div>`,
    `${esc(x.dir)}<br>${esc(date(x.date).split(' ')[0])}`,'kbopen:'+i)).join('');
  const recent=all.slice(0,5).map(x=>item(esc(x.title),esc(x.dir)+' · '+esc(date(x.date).split(' ')[0]),'kbopen:'+all.indexOf(x))).join('');
  return head+stack(toolbar+kbDirRow(all)
    +panel(q||kbDir?`匹配 ${list.length} 篇`:`全部 ${all.length} 篇`,rows||blank('没有匹配的条目','换个关键词，或清空筛选。',btn('清空筛选','kbclear')))
    +grid('wide',panel('最近更新',recent)+panel('库概览',
      pair('根目录',kb.root||'—')+pair('扫描于',kbTime(kb.at))
      +pair('跳过',String((kb.skipped||0)+(kb.oversized||0))+' 篇（过大或读不出）')
      +pair('索引上限','最多 500 篇 · 单篇 256 KB'))) );
};
document.addEventListener('input',e=>{
  if(e.target.id!=='kbq')return;
  kbFilter=e.target.value;
  if(kbView!=='list'&&kbFilter.trim())kbView='list';
  if(!e.isComposing&&page==='knowledge')render();
});
document.addEventListener('compositionend',e=>{
  if(e.target.id!=='kbq'||page!=='knowledge')return;
  kbFilter=e.target.value;render();
});
document.addEventListener('click',e=>{
  const link=e.target.closest('[data-kburl]');
  if(!link)return;
  e.preventDefault();
  send('openExternal',link.dataset.kburl);
});
