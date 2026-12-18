'use strict';

const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const vm=require('node:vm');
const context=vm.createContext({views:{},document:{addEventListener(){}}});
for(const file of ['entity-layout.js','entity-graph.js']){
 vm.runInContext(readFileSync(join(__dirname,'..','Web',file),'utf8'),context);
}
const {entityData,entityLayout,entityBounds,visibleEntities}=context;
const note=(path,title,body='')=>({path,title,body,folder:path.split('/').slice(0,-1).join('/')});
const records=[
 note('技能/界面/入口.md','界面入口',[
  '包含：[[面板#示例|详情]]、[[技能/后端/面板]]',
  '## 来源资料',
  '- [[记录]]',
  '## 正文',
  '<!--',
  '引用：[[孤立条目]]',
  '-->',
  '\x60\x60\x60md',
  '示例：[[孤立条目]]',
  '\x60\x60\x60',
  '\x60[[孤立条目]]\x60',
  '相关 [[孤立条目]]',
  '依赖：[[不存在]]'
 ].join('\n')),
 note('技能/界面/面板.md','面板'),
 note('技能/后端/面板.md','面板','用于：[[03_Wiki/技能/界面/入口]]'),
 note('记录.md','记录','[[面板]]'),
 note('孤立条目.md','孤立条目'),
];
const typed=entityData(records);
const rootMismatch=entityData([
 note('目录/入口.md','目录入口','引用：[[03_Wiki/目标]]、[[/目标]]、[[./目标]]、[[../目录/目标]]'),
 note('目录/目标.md','目标'),
]);
assert.equal(rootMismatch.relations.length,1);
assert.equal(rootMismatch.relations[0].to,1);
const missingRoot=entityData([note('目录/入口.md','入口','[[03_Wiki/目标]]'),note('目录/目标.md','目标')]);
assert.equal(missingRoot.relations.length,0);
const relativeWikiDirectory=entityData([
 note('目录/入口.md','入口','[[./03_Wiki/目标]]'),
 note('目录/目标.md','目标'),
 note('目录/03_Wiki/目标.md','嵌套目标')
]);
assert.equal(relativeWikiDirectory.relations[0].to,2);
assert.equal(JSON.stringify(typed.relations),JSON.stringify([
 {from:0,to:1,kind:'包含',line:1},{from:0,to:2,kind:'包含',line:1},
 {from:0,to:3,kind:'来源',line:3},{from:0,to:4,kind:'相关',line:12},{from:2,to:0,kind:'用于',line:1}
]));
assert.equal(visibleEntities(typed,{related:false,isolated:false}).nodes.length,4);
assert.equal(visibleEntities(typed,{related:false,isolated:false,selectedPath:'孤立条目.md'}).nodes.length,5);

const small=entityLayout(entityData([
 note('同组/核心.md','核心','包含：[[条目甲]]、[[条目乙]]'),
 note('同组/条目甲.md','一个较长的相邻知识条目名称'),
 note('同组/条目乙.md','另一个较长的相邻知识条目名称')
])).positions;
const [hub,left,right]=[small.get(0),small.get(1),small.get(2)];
assert.ok(Math.abs(left.x-right.x)>145&&Math.abs(hub.y-left.y)>35);

const themes=['文档','数据','流程','发布','界面','测试','本机','运营'];
const dense=Array.from({length:75},(_,i)=>{
 const group=Math.floor(i/10),member=i%10,name=themes[group]+(member||'中心');
 const hub=themes[group]+'中心',other=themes[(group+1)%themes.length]+'中心';
 return note(themes[group]+'/'+name+'.md',name,member?'依赖：[['+hub+']]':'引用：[['+other+']]');
});
const graph=entityData(dense);
assert.equal(graph.relations.length,75);
const {positions}=entityLayout(graph);
const compact=entityBounds(graph.nodes,positions);
for(const [i,p] of positions){
 assert.ok(Number.isFinite(p.x)&&Number.isFinite(p.y));
 assert.ok(p.x-p.r>=compact.x&&p.x+p.r<=compact.x+compact.width);
 for(const [j,q] of positions)if(j>i)assert.ok(Math.hypot(p.x-q.x,p.y-q.y)>p.r+q.r+20);
}
const repeated=entityLayout(graph).positions;
for(const [i,p] of positions)assert.deepEqual(repeated.get(i),p);
console.log('图谱关系提取、过滤、75 条目布局和稳定性检查通过');
