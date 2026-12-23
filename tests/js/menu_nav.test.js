'use strict';
// Rail du menu pause : déplacement, bouclage et entrées invalides.
// Lancer depuis la racine : node --test tests/js/menu_nav.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const NAV_JS = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_menu', 'html', 'js', 'nav.js');
const nav = require(NAV_JS);

test('expose nextIndex', () => {
  assert.equal(typeof nav.nextIndex, 'function');
  assert.equal(nav.nextIndex(3, 1, 1), 2);
});

test('moves one step down and up', () => {
  assert.equal(nav.nextIndex(12, 0, 1), 1);
  assert.equal(nav.nextIndex(12, 5, 1), 6);
  assert.equal(nav.nextIndex(12, 5, -1), 4);
  assert.equal(nav.nextIndex(12, 1, -1), 0);
});

test('wraps at the bottom and at the top', () => {
  assert.equal(nav.nextIndex(12, 11, 1), 0);
  assert.equal(nav.nextIndex(12, 0, -1), 11);
  assert.equal(nav.nextIndex(1, 0, 1), 0);
  assert.equal(nav.nextIndex(1, 0, -1), 0);
});

test('handles empty or invalid counts', () => {
  for (const count of [0, -1, 2.5, NaN, undefined, null, '12']) {
    assert.equal(nav.nextIndex(count, 0, 1), -1, String(count));
  }
});

test('recovers from an invalid current index', () => {
  for (const current of [-1, 12, 99, 1.5, NaN, undefined, null, '3']) {
    assert.equal(nav.nextIndex(12, current, 1), 0, `down from ${String(current)}`);
    assert.equal(nav.nextIndex(12, current, -1), 11, `up from ${String(current)}`);
  }
});

test('invalid delta keeps a valid current index', () => {
  for (const delta of [NaN, undefined, null, '1', 1.5]) {
    assert.equal(nav.nextIndex(12, 7, delta), 7, String(delta));
  }
  assert.equal(nav.nextIndex(12, -1, NaN), -1);
});

test('zero and large deltas wrap inside the range', () => {
  assert.equal(nav.nextIndex(12, 4, 0), 4);
  assert.equal(nav.nextIndex(12, 4, 12), 4);
  assert.equal(nav.nextIndex(12, 4, -13), 3);
});

// Ouverture directe sur un onglet (Paramètres du lobby -> CROSSHAIR).
test('indexParCle finds a rail item by its key', () => {
  assert.equal(typeof nav.indexParCle, 'function');
  const cles = ['resume', 'loadout', 'crosshair', 'quit'];
  assert.equal(nav.indexParCle(cles, 'crosshair'), 2);
  assert.equal(nav.indexParCle(cles, 'resume'), 0);
});

// ouvrir : ce que la page fait à la réception du message « open ».
function rail(cles) {
  return cles.map((cle) => ({ cle, getAttribute: (nom) => (nom === 'data-key' ? cle : null) }));
}

test('ouvrir focuses the first item, then activates the requested tab', () => {
  const items = rail(['resume', 'loadout', 'crosshair']);
  const journal = [];
  const vise = nav.ouvrir(items, 'crosshair',
    (index, sansSon) => journal.push(['focus', index, sansSon]),
    (item) => journal.push(['activer', item.cle]));
  assert.equal(vise, 2);
  assert.deepEqual(journal, [['focus', 0, true], ['focus', 2, true], ['activer', 'crosshair']]);
});

test('ouvrir stays on the first item without a tab, or with an unknown one', () => {
  for (const cle of [undefined, '', 'inconnu', 3]) {
    const journal = [];
    const vise = nav.ouvrir(rail(['resume', 'loadout']), cle,
      (index) => journal.push(['focus', index]),
      (item) => journal.push(['activer', item.cle]));
    assert.equal(vise, -1);
    assert.deepEqual(journal, [['focus', 0]]);
  }
  const journal = [];
  assert.equal(nav.ouvrir(null, 'crosshair', (index) => journal.push(index), () => journal.push('activer')), -1);
  assert.deepEqual(journal, [0]);
});

test('indexParCle answers -1 for an unknown key or a bad input', () => {
  const cles = ['resume', 'loadout'];
  assert.equal(nav.indexParCle(cles, 'crosshair'), -1);
  assert.equal(nav.indexParCle(cles, ''), -1);
  assert.equal(nav.indexParCle(cles, undefined), -1);
  assert.equal(nav.indexParCle(cles, 1), -1);
  assert.equal(nav.indexParCle(null, 'resume'), -1);
  assert.equal(nav.indexParCle('resume', 'resume'), -1);
});

test('La pastille du menu reprend le libellé reçu avant et après ouverture', () => {
  const box = {};
  const listeners = {};
  const app = require('node:fs').readFileSync(path.join(path.dirname(NAV_JS), 'app.js'), 'utf8');
  require('node:vm').runInNewContext(app, {
    document: {
      querySelectorAll: () => [],
      getElementById: (id) => id === 'mode-pill' ? box : null,
    },
    window: { GFMenuNav: nav, addEventListener: (name, fn) => { listeners[name] = fn; } },
  });
  const state = (modeLabel) => listeners.message({
    data: { type: 'state', data: { me: { mode: 'domination', modeLabel } } },
  });
  state('DOMINATION');
  listeners.message({ data: { type: 'open' } });
  assert.equal(box.textContent, 'DOMINATION');
  state('DOMINATION EN COURS');
  assert.equal(box.textContent, 'DOMINATION EN COURS');
  state(undefined);
  assert.equal(box.textContent, 'DOMINATION');
});
