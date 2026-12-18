'use strict';

const entityColors=['#65b4ec','#ed8c76','#ae9df3','#54c6ac','#e8b460','#ea86b6','#88be74','#7c9cf1'];
const entityOrder=(a,b)=>a.localeCompare(b,'zh-CN');

function entityLayout(graph){
 const adjacency=graph.nodes.map(()=>new Set());
 for(const edge of graph.relations){
  adjacency[edge.from].add(edge.to);
  adjacency[edge.to].add(edge.from);
 }
 const groups=new Map();
 for(const node of graph.nodes){
  if(!groups.has(node.dir))groups.set(node.dir,{name:node.dir,nodes:[],links:new Map()});
  groups.get(node.dir).nodes.push(node);
 }
 for(const [from,neighbors] of adjacency.entries()){
  const group=groups.get(graph.nodes[from].dir);
  for(const to of neighbors){
   const dir=graph.nodes[to].dir;
   if(dir!==group.name)group.links.set(dir,(group.links.get(dir)||0)+1);
  }
 }
 const clusters=[...groups.values()].sort((a,b)=>entityOrder(a.name,b.name));
 for(const [i,group] of clusters.entries()){
  group.color=entityColors[i%entityColors.length];
  group.weight=[...group.links.values()].reduce((sum,n)=>sum+n,0);
  placeEntityCluster(group,adjacency);
 }
 const order=clusters.slice().sort((a,b)=>b.weight-a.weight||b.nodes.length-a.nodes.length||entityOrder(a.name,b.name));
 const placed=[];
 const positions=new Map();
 for(const group of order){
  const center=packEntityCluster(group,placed);
  placed.push({...center,group});
  for(const local of group.points){
   positions.set(local.node.index,{x:center.x+local.x,y:center.y+local.y,r:local.r,color:group.color});
  }
 }
 return {positions,clusters};
}

function placeEntityCluster(group,adjacency){
 const inGroup=new Set(group.nodes.map(n=>n.index));
 const rank=n=>[...adjacency[n.index]].filter(i=>inGroup.has(i)).length;
 const importance=new Map(group.nodes.map(n=>[n.index,rank(n)]));
 const remaining=group.nodes.slice().sort((a,b)=>importance.get(b.index)-importance.get(a.index)||
  adjacency[b.index].size-adjacency[a.index].size||entityOrder(a.path,b.path));
 const ordered=[];
 while(remaining.length){
  if(!ordered.length){ordered.push(remaining.shift());continue}
  const neighbors=adjacency[ordered.at(-1).index];
  const i=remaining.findIndex(n=>neighbors.has(n.index));
  ordered.push(remaining.splice(Math.max(i,0),1)[0]);
 }
 const point=(node,x,y)=>({node,x,y,r:7+Math.min(9,Math.sqrt(adjacency[node.index].size)*2.7)});
 const points=[point(ordered.shift(),0,0)];
 let distance=0;
 for(let ring=1;ordered.length;ring++){
  distance=group.nodes.length===2?124:ring*92;
  const layer=ordered.splice(0,Math.max(5,Math.floor(2*Math.PI*distance/105)));
  for(const [i,node] of layer.entries()){
   const angle=group.nodes.length===2?0:group.nodes.length===3?(-1-i*4)*Math.PI/6:
    i*2*Math.PI/layer.length-Math.PI/2+(ring-1)*.48;
   points.push(point(node,Math.cos(angle)*distance,Math.sin(angle)*distance));
  }
 }
 group.points=points;
 group.radius=distance+70;
}

function packEntityCluster(group,placed){
 if(!placed.length)return {x:0,y:0};
 const anchors=placed.slice().sort((a,b)=>(group.links.get(b.group.name)||0)-(group.links.get(a.group.name)||0)||
  a.x*a.x+a.y*a.y-b.x*b.x-b.y*b.y).slice(0,8);
 const bounds=placed.reduce((b,p)=>{
  const r=p.group.radius;
  return {minX:Math.min(b.minX,p.x-r),minY:Math.min(b.minY,p.y-r),
   maxX:Math.max(b.maxX,p.x+r),maxY:Math.max(b.maxY,p.y+r)};
 },{minX:0,minY:0,maxX:0,maxY:0});
 const r=group.radius;
 const candidates=[
  {x:bounds.maxX+r+16,y:(bounds.minY+bounds.maxY)/2},
  {x:(bounds.minX+bounds.maxX)/2,y:bounds.maxY+r+16},
 ];
 for(const p of anchors){
  for(let i=0;i<12;i++){
   const angle=(i+.25)*Math.PI/6,d=p.group.radius+r+16;
   candidates.push({x:p.x+Math.cos(angle)*d,y:p.y+Math.sin(angle)*d});
  }
 }
 let chosen=candidates[0],best=Infinity;
 for(const p of candidates){
  if(placed.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<r+q.group.radius+15))continue;
  const w=Math.max(bounds.maxX,p.x+r)-Math.min(bounds.minX,p.x-r);
  const h=Math.max(bounds.maxY,p.y+r)-Math.min(bounds.minY,p.y-r);
  const linked=placed.reduce((sum,q)=>sum+Math.hypot(p.x-q.x,p.y-q.y)*(group.links.get(q.group.name)||0),0);
  const score=Math.sqrt(w*h)*(1+.19*Math.abs(Math.log(w/h/1.35)))+.3*linked/Math.max(1,group.weight);
  if(score<best){best=score;chosen=p}
 }
 return chosen;
}

function entityBounds(nodes,positions){
 const points=nodes.map(n=>positions.get(n.index));
 if(!points.length)return {x:-300,y:-220,width:600,height:440};
 const left=Math.min(...points.map(p=>p.x))-82,right=Math.max(...points.map(p=>p.x))+82;
 const top=Math.min(...points.map(p=>p.y))-58,bottom=Math.max(...points.map(p=>p.y))+66;
 const width=Math.max(420,right-left),height=Math.max(300,bottom-top);
 return {x:(left+right-width)/2,y:(top+bottom-height)/2,width,height};
}
