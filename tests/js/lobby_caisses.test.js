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

test('une caisse récupérée après reconnexion attend son affichage et conserve le résultat', () => {
  const lobby = creerLobby();
  const body = lobby.el('div');
  let ouvrir;
  let onglet = 'pass';
  const window = {
    Lobby: lobby,
    Hub: { register(id, titre, fn) { ouvrir = fn; }, current: () => onglet },
    GfTrefle: { icon: () => lobby.el('span') },
    setTimeout() {}, clearTimeout() {},
  };
  charger(path.join(__dirname, '../../server-data/resources/[sol]/gf_lobby/html/js/crates.js'), { window });
  const acus = () => lobby.envois.filter(e => e.nom === 'hubReceipt').map(e => e.charge.id);
  const item = { name: 'scar', label: 'SCAR', rarity: 'rare', weight: 1 };
  const doc = { crate: 'armes', items: [item], receipt: 39, reprise: true };
  lobby.emettre('hubCrateResult', doc);
  assert.match(lobby.toasts.at(-1).message, /caisse/i);
  lobby.emettre('hubCrateResult', doc);
  assert.equal(lobby.toasts.length, 1, 'pas de deuxième annonce avant affichage');
  assert.deepEqual(acus(), [], 'pas encore montré');
  onglet = 'crates';
  ouvrir(body);
  assert.equal(chercher(body, '.crate-win').length, 1);
  assert.deepEqual(acus(), [39]);
  assert.equal(chercher(body, '.crate-open').length, 0, 'pas de prix inventé avant le catalogue');
  lobby.emettre('hubCrates', { crates: [{ id: 'armes', label: 'Armes', price: 100, items: [item] }] });
  lobby.emettre('hubEconomy', {});
  assert.equal(chercher(body, '.crate-open').length, 1, 'prix du catalogue disponible');
  assert.deepEqual(acus(), [39], 'le rafraîchissement ne réacquitte pas');
  assert.equal(lobby.envois.filter(e => e.nom === 'hubOpenCrate').length, 0, 'aucun achat implicite');
  chercher(body, '.is-ghost')[0].click();
  lobby.emettre('hubCrateResult', { ...doc, items: [], receipt: 40 });
  assert.deepEqual(acus(), [39], 'un résultat incomplet reste à reprendre');
  const nouveau = { ...doc, receipt: 41 };
  lobby.emettre('hubCrateResult', nouveau);
  const gain = chercher(body, '.crate-win')[0];
  assert.ok(gain);
  assert.deepEqual(acus(), [39, 41]);
  lobby.emettre('hubCrateResult', nouveau);
  assert.deepEqual(acus(), [39, 41, 41], 'confirmation répétée quand le serveur renvoie le reçu affiché');
  assert.equal(chercher(body, '.crate-win')[0], gain, 'le gain déjà visible reste en place');
  chercher(body, '.is-ghost')[0].click();
  lobby.emettre('hubCrateResult', nouveau);
  assert.deepEqual(acus(), [39, 41, 41, 41]);
  assert.equal(chercher(body, '.crate-win').length, 0, 'le bilan fermé ne se rouvre pas au retour du reçu');
  assert.equal(lobby.envois.filter(e => e.nom === 'hubOpenCrate').length, 0);
});
