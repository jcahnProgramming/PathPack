// Runs one Lua scenario in fengari (Lua 5.3 VM, Lua 5.1 syntax) against a mock WoW environment.
//   node tools/run.js <mock.lua> <scenario.lua> [NAME=value ...]
// Globals for the scenario: REPO (the repo root, forward slashes), LOAD_FILE(path, ns [, addonName])
// which loads an addon file instrumented by instrument.js (==, ~= and truthiness tests on a secret
// error), and every NAME=value given on the command line (as strings).
// Exit code: 0 when T.failures is 0 (and something passed), 1 otherwise.
const fs = require('fs');
const path = require('path');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');
const instrument = require('./instrument.js');

const [mock, scenario, ...sets] = process.argv.slice(2);
if (!mock || !scenario) {
  console.log('usage: node tools/run.js <mock.lua> <scenario.lua> [NAME=value ...]');
  process.exit(2);
}
const repo = path.resolve(__dirname, '..', '..').replace(/\\/g, '/');
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

function load(p, src) { return lauxlib.luaL_loadbuffer(L, to_luastring(src), null, to_luastring('@' + p)); }
function dofile(p) {
  if (load(p, fs.readFileSync(p, 'utf8')) !== 0 || lua.lua_pcall(L, 0, 0, 0) !== 0) {
    console.log('ERROR', to_jsstring(lauxlib.luaL_tolstring(L, -1)));
    process.exit(1);
  }
}
function setGlobalString(name, value) {
  lua.lua_pushstring(L, to_luastring(value));
  lua.lua_setglobal(L, to_luastring(name));
}

setGlobalString('REPO', repo);
for (const s of sets) {
  const k = s.indexOf('=');
  if (k > 0) setGlobalString(s.slice(0, k), s.slice(k + 1));
}
lua.lua_pushcfunction(L, function (L) {
  const p = to_jsstring(lauxlib.luaL_checkstring(L, 1));
  const src = instrument(fs.readFileSync(p, 'utf8'));
  if (load(p, src) !== 0) return lua.lua_error(L);
  if (lua.lua_isstring(L, 3)) lua.lua_pushvalue(L, 3); else lua.lua_pushstring(L, to_luastring('PathPack-Priest'));
  lua.lua_pushvalue(L, 2);
  lua.lua_call(L, 2, 0);
  return 0;
});
lua.lua_setglobal(L, to_luastring('LOAD_FILE'));

dofile(mock);
dofile(path.join(__dirname, 'guards.lua'));
dofile(scenario);
// The mock keeps the tally in T.failures / T.passes.
lua.lua_getglobal(L, to_luastring('T'));
lua.lua_getfield(L, -1, to_luastring('failures'));
const failures = lua.lua_tonumber(L, -1);
lua.lua_getfield(L, -2, to_luastring('passes'));
const passes = lua.lua_tonumber(L, -1);
process.exit(failures === 0 && passes > 0 ? 0 : 1);
