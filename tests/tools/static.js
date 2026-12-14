// Static checks over every addon .lua file in the repo, third-party Libs/ excluded (or the files given):
//   * parses as Lua 5.1 (luaparse)
//   * top-level locals <= 200 (Lua 5.1: "too many local variables")
//   * upvalues per function <= 60 (Lua 5.1 limit)
//   * LF line endings (CLAUDE.md)
//   * every addon has <Addon>_Forever.toc, identical to its plain <Addon>.toc (when run on the whole repo)
//   node tools/static.js [file.lua ...]
const fs = require('fs');
const path = require('path');
const lp = require('luaparse');

const repo = path.resolve(__dirname, '..', '..');
function addonFiles() {
  const out = [];
  for (const d of fs.readdirSync(repo)) {
    const dir = path.join(repo, d);
    if (!fs.statSync(dir).isDirectory() || !fs.readdirSync(dir).some(f => f.endsWith('.toc'))) continue;
    (function walk(p) {
      for (const f of fs.readdirSync(p)) {
        const q = path.join(p, f);
        if (fs.statSync(q).isDirectory()) { if (f !== 'Libs') walk(q); } // Libs/: third-party, not ours
        else if (f.endsWith('.lua')) out.push(q);
      }
    })(dir);
  }
  return out;
}

function topLocals(ast) {
  let n = 0;
  for (const st of ast.body) {
    if (st.type === 'LocalStatement') n += st.variables.length;
    else if (st.type === 'FunctionDeclaration' && st.isLocal) n += 1;
  }
  return n;
}

// Approximate: a name declared in an enclosing function and used here counts as an upvalue.
function maxUpvalues(ast) {
  let max = 0, where = 0;
  function declsOf(body, params) {
    const s = new Set(params.map(p => p.name).filter(Boolean));
    (function w(n, top) {
      if (!n || typeof n !== 'object') return;
      if (Array.isArray(n)) { n.forEach(x => w(x, top)); return; }
      if (!top && (n.type === 'FunctionDeclaration' || n.type === 'FunctionExpression')) {
        if (n.type === 'FunctionDeclaration' && n.isLocal && n.identifier) s.add(n.identifier.name);
        return;
      }
      if (n.type === 'LocalStatement') n.variables.forEach(v => s.add(v.name));
      if (n.type === 'ForNumericStatement') s.add(n.variable.name);
      if (n.type === 'ForGenericStatement') n.variables.forEach(v => s.add(v.name));
      for (const k of Object.keys(n)) { if (k === 'loc' || k === 'range') continue; const v = n[k]; if (v && typeof v === 'object') w(v, false); }
    })(body, true);
    return s;
  }
  function visit(fn, stack) {
    const frame = { decl: declsOf(fn.body, fn.parameters || []), ups: new Set(), line: fn.loc.start.line };
    const st = stack.concat([frame]);
    (function w(n, parent, key) {
      if (!n || typeof n !== 'object') return;
      if (Array.isArray(n)) { n.forEach(x => w(x, parent, key)); return; }
      if ((n.type === 'FunctionDeclaration' || n.type === 'FunctionExpression') && n !== fn) {
        if (n.type === 'FunctionDeclaration' && n.identifier) w(n.identifier, n, 'identifier');
        visit(n, st);
        return;
      }
      if (n.type === 'Identifier' && !(parent && parent.type === 'MemberExpression' && key === 'identifier')
        && !(parent && parent.type === 'TableKeyString' && key === 'key')) {
        for (let i = st.length - 1; i >= 0; i--) {
          if (st[i].decl.has(n.name)) { for (let j = i + 1; j < st.length; j++) st[j].ups.add(n.name); break; }
        }
      }
      for (const k of Object.keys(n)) { if (k === 'loc' || k === 'range') continue; const v = n[k]; if (v && typeof v === 'object') w(v, n, k); }
    })(fn.body, fn, 'body');
    if (stack.length > 0 && frame.ups.size > max) { max = frame.ups.size; where = frame.line; }
  }
  visit({ type: 'Chunk', body: ast.body, parameters: [], loc: { start: { line: 0 } } }, []);
  return [max, where];
}

const files = process.argv.length > 2 ? process.argv.slice(2) : addonFiles();
let bad = 0;

// Every addon ships <Addon>_Forever.toc and (as a fallback) an identical <Addon>.toc.
if (process.argv.length <= 2) {
  for (const d of fs.readdirSync(repo)) {
    const dir = path.join(repo, d);
    if (!fs.statSync(dir).isDirectory() || !fs.readdirSync(dir).some(f => f.endsWith('.toc'))) continue;
    const forever = path.join(dir, d + '_Forever.toc'), plain = path.join(dir, d + '.toc');
    if (!fs.existsSync(forever)) { bad++; console.log('FAIL', `${d}/${d}_Forever.toc is missing`); continue; }
    if (fs.existsSync(plain) && fs.readFileSync(plain, 'utf8') !== fs.readFileSync(forever, 'utf8')) {
      bad++; console.log('FAIL', `${d}/${d}.toc and ${d}/${d}_Forever.toc differ (keep them identical)`); continue;
    }
    console.log('ok  ', `${d}: ${d}_Forever.toc` + (fs.existsSync(plain) ? ` = ${d}.toc` : ''));
  }
}
for (const f of files) {
  const rel = path.relative(repo, f).split(path.sep).join('/');
  const src = fs.readFileSync(f, 'utf8');
  const problems = [];
  if (src.includes('\r\n')) problems.push('CRLF line endings');
  let ast;
  try { ast = lp.parse(src, { luaVersion: '5.1', locations: true }); } catch (e) { problems.push('parse: ' + e.message); }
  let info = '';
  if (ast) {
    const locals = topLocals(ast);
    const [ups, line] = maxUpvalues(ast);
    if (locals > 200) problems.push(`${locals} top-level locals (limit 200)`);
    if (ups > 60) problems.push(`${ups} upvalues in the function at line ${line} (limit 60)`);
    info = `locals ${locals}, max upvalues ${ups}`;
  }
  if (problems.length) { bad++; console.log('FAIL', rel, '-', problems.join('; ')); }
  else console.log('ok  ', rel, `(${info})`);
}
console.log(bad ? `\n${bad} file(s) failed` : `\nall ${files.length} files ok`);
process.exit(bad ? 1 : 0);
