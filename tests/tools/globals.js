// Lists global reads and writes of a Lua file (a write is usually a missing `local`).  node tools/globals.js <file.lua>
const fs=require('fs'),lp=require('luaparse');
const src=fs.readFileSync(process.argv[2],'utf8');
const ast=lp.parse(src,{luaVersion:'5.1',scope:true,locations:true});
const reads=new Map(),writes=new Map();
function walk(n,parent,key){
  if(!n||typeof n!=='object')return;
  if(Array.isArray(n)){n.forEach(x=>walk(x,parent,key));return}
  if(n.type==='Identifier'&&n.isLocal===false){
    const isWrite=parent&&parent.type==='AssignmentStatement'&&key==='variables';
    const m=isWrite?writes:reads; m.set(n.name,(m.get(n.name)||[]).concat(n.loc.start.line));
  }
  for(const k of Object.keys(n)){ if(k==='loc'||k==='range')continue; const v=n[k]; if(v&&typeof v==='object')walk(v,n,k)}
}
walk(ast,null,null);
console.log('GLOBAL WRITES:',[...writes.keys()]);
console.log('GLOBAL READS:',[...reads.keys()].sort().join(' '));
