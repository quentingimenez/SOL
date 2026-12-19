'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { chercher, creerLobby, charger } = require('./lib/faux_dom.js');

test('Ouverture ×5 sans double achat, gains conservés après actualisation du solde', () => {
  const lobby = creerLobby();
  const body = lobby.el('div');
  const timers = new Map();
  let ouvrir;
  const window = {
    Lobby: lobby,
    Hub: { register(id, titre, fn) { ouvrir = fn; }, current: () => 'crates' },
    GfTrefle: { icon: () => lobby.el('span') },
    setTimeout(fn, ms) { timers.set(fn, ms); return fn; },
    clearTimeout(fn) { timers.delete(fn); },
  };
  charger(path.join(__dirname, '../../server-data/resources/[sol]/gf_lobby/html/js/crates.js'), { window });
  ouvrir(body);
  const item = { name: 'scar', label: 'SCAR', rarity: 'rare', weight: 1 };
  lobby.emettre('hubCrates', { crates: [{ id: 'armes', label: 'Armes', price: 100, items: [item] }] });
  const bouton = chercher(body, '.is-multi')[0];
  bouton.click();
  bouton.click();
  assert.equal(lobby.envois.filter(e => e.nom === 'hubOpenCrate').length, 1);
  assert.equal(chercher(body, '.unlock').length, 5);
  lobby.emettre('hubCrateResult', { crate: 'armes', items: Array(5).fill(item) });
  for (const [fn, ms] of timers) if (ms < 3000) fn();
  lobby.emettre('hubEconomy', {});
  assert.equal(chercher(body, '.crate-win').length, 5);
  chercher(body, '.is-ghost')[0].click();
  assert.equal(chercher(body, '.crate-win').length, 0);
});
