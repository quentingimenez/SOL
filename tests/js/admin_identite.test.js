const test = require('node:test');
const assert = require('node:assert/strict');
const tools = require('../../server-data/resources/[sol]/gf_admin/html/identite.js');
test('numéro permanent et session sont distincts',()=>{
  const joueur={id:7,uid:103,name:'Louis'};
  assert.ok(tools.filtrer(joueur,'#103'));
  assert.ok(tools.filtrer(joueur,'loui'));
  assert.ok(!tools.filtrer(joueur,'7'));
  assert.ok(!tools.filtrer(joueur,'10'));
});
test('les raccourcis excluent F10 et les doublons',()=>{
  assert.equal(tools.touche('F10',{}),null);
  assert.equal(tools.touche('F4',{names:115}),null);
  assert.equal(tools.touche('F4',{}),115);
});
