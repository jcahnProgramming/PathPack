// Runs the static checks, then every scenario. Exit code 1 if anything failed.
//   node tools/run-all.js        (or: npm test)
const { spawnSync } = require('child_process');
const path = require('path');
const root = path.resolve(__dirname, '..');

// [mock, scenario, ...NAME=value]
const RUNS = [
  ['mocks/pom.lua', 'scenarios/pom_click.lua'],
  ['mocks/pom.lua', 'scenarios/pom_migrate.lua'],
  ['mocks/pom.lua', 'scenarios/pom_lazy.lua'],
  ['mocks/pom.lua', 'scenarios/pom_lazy.lua', 'LOCKCHILDREN=1'],
  ['mocks/generic.lua', 'scenarios/gear_secrets.lua'],
  ['mocks/generic.lua', 'scenarios/soulstone_secrets.lua'],
  ['mocks/guard.lua', 'scenarios/dsg_guard.lua'],
  ['mocks/guard.lua', 'scenarios/swd_guard.lua'],
];

const results = [];
function run(label, args) {
  const r = spawnSync(process.execPath, args, { cwd: root, encoding: 'utf8' });
  const out = (r.stdout || '') + (r.stderr || '');
  const ok = r.status === 0;
  if (!ok || process.argv.includes('-v')) process.stdout.write(out);
  const summary = (out.match(/\d+ passed, \d+ failed/g) || []).pop() || (out.match(/all \d+ files ok/) || [''])[0];
  results.push([ok, label, summary]);
}

run('static checks', ['tools/static.js']);
for (const [mock, scenario, ...sets] of RUNS) run([scenario, ...sets].join(' '), ['tools/run.js', mock, scenario, ...sets]);

console.log('');
for (const [ok, label, summary] of results) console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${summary ? '  (' + summary + ')' : ''}`);
process.exit(results.every(r => r[0]) ? 0 : 1);
