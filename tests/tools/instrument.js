// Rewrites Lua so every ==/~= goes through __EQ/__NE and every truthiness test through __T.
const lp=require('luaparse');
module.exports=function instrument(src){
  const ast=lp.parse(src,{luaVersion:'5.1',ranges:true});
  const edits=[]; // {pos, del, text, order}
  const wrap=(node,fn)=>{ const [s,e]=node.range; const len=e-s;
    edits.push({pos:s,del:0,text:fn+'(',kind:'open',len}); edits.push({pos:e,del:0,text:')',kind:'close',len,t:fn==='__T'}); };
  function realStart(n){ // include parentheses that luaparse leaves out of ranges
    let s=n.range[0]; return s; }
  function walk(n,parent){
    if(!n||typeof n!=='object')return;
    if(Array.isArray(n)){n.forEach(x=>walk(x,parent));return}
    if(n.type==='BinaryExpression'&&(n.operator==='=='||n.operator==='~=')){
      // find the operator between left end and right start
      const between=src.slice(n.left.range[1],n.right.range[0]);
      const k=between.indexOf(n.operator); if(k<0) throw new Error('op not found');
      const opPos=n.left.range[1]+k;
      // closing parens of a parenthesized left operand sit between left end and the operator: keep them
      const s=Math.min(n.range[0],n.left.range[0]); const e=Math.max(n.range[1],n.right.range[1]);
      // if text before left.range[0] up to s contains '(' we must start at s; luaparse's n.range[0] covers it
      edits.push({pos:s,del:0,text:(n.operator==='=='?'__EQ(':'__NE(')+'(',kind:'open',len:e-s});
      edits.push({pos:opPos,del:2,text:'),(',kind:'op',len:0});
      edits.push({pos:e,del:0,text:'))',kind:'close',len:e-s});
    }
    if(n.type==='LogicalExpression') wrap(n.left,'__T');
    if(n.type==='UnaryExpression'&&n.operator==='not') wrap(n.argument,'__T');
    if((n.type==='IfClause'||n.type==='ElseifClause'||n.type==='WhileStatement'||n.type==='RepeatStatement')&&n.condition) wrap(n.condition,'__T');
    for(const k of Object.keys(n)){ if(k==='range')continue; const v=n[k]; if(v&&typeof v==='object')walk(v,n)}
  }
  walk(ast,null);
  // apply from the end; same position: closes (inner first) before opens (outer first) when going backwards
  // Same position, applied from the end: text inserted later lands before text inserted earlier.
  // Wanted order at one position: closes, then the operator, then opens. Nested wrappers: outer
  // opens leftmost, outer closes rightmost. Outerness: longer span; equal span -> __T is outer.
  for(const ed of edits){ ed.outer=ed.len*2+(ed.text.startsWith('__T')||(ed.kind==='close'&&ed.t)?1:0); }
  edits.sort((a,b)=>{ if(a.pos!==b.pos) return b.pos-a.pos;
    const rank=x=>x.kind==='open'?0:(x.kind==='op'?1:2);
    if(rank(a)!==rank(b)) return rank(a)-rank(b);
    if(a.kind==='open') return a.outer-b.outer;   // inner first -> outer ends up leftmost
    return b.outer-a.outer; });                    // closes: outer first -> outer ends up rightmost
  let out=src;
  for(const ed of edits) out=out.slice(0,ed.pos)+ed.text+out.slice(ed.pos+ed.del);
  if(!process.env.NOCHECK) lp.parse(out,{luaVersion:"5.1"});
  return out;
};
if(require.main===module){ const fs=require('fs'); process.stdout.write(module.exports(fs.readFileSync(process.argv[2],'utf8'))); }
