'use strict';
// gf_killcam NUI : état pur du HUD de la killcam (sans DOM, sans ctx).
// Lancer depuis la racine : node --test tests/js/killcam_hud_etat.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const Etat = require(path.join(HTML, 'hud_etat.js'));

function creer() {
  return Etat.creer();
}

test('creer expose les quatre operations et une vue vide coherente', () => {
  const etat = creer();
  for (const nom of ['appliquer', 'charger', 'vue', 'version']) {
    assert.equal(typeof etat[nom], 'function', nom);
  }
  const vue = etat.vue(0);
  assert.deepEqual(Object.keys(vue).sort(), [
    'annonce', 'classement', 'hits', 'hud', 'items', 'killfeed',
    'marqueur', 'medaille', 'notifs', 'vitals', 'weapons'
  ].sort());
  assert.equal(vue.marqueur, null);
  assert.equal(vue.hud, null);
  assert.equal(vue.vitals, null);
  assert.equal(vue.items, null);
  assert.equal(vue.weapons, null);
  assert.deepEqual(vue.killfeed, []);
  assert.deepEqual(vue.hits, []);
  assert.equal(vue.medaille, null);
  assert.equal(vue.annonce, null);
  assert.deepEqual(vue.notifs, []);
  assert.equal(vue.classement, null);
  assert.ok(Number.isInteger(etat.version(0)));
});

test('hud : champs nettoyes, timer, badge, cotes, puis data null masque', () => {
  const etat = creer();
  assert.equal(etat.appliquer({
    type: 'hud',
    data: {
      title: '  Titre\u0000 ',
      subtitle: 'Sous-titre',
      timer: 65,
      badge: { text: 'Badge', color: '#abc' },
      left: { label: 'Gauche', sub: '2 vivants', value: '10', color: '#ff5a5f' },
      right: { label: 'Droite', sub: '1', value: '4', color: 'rouge' }
    }
  }, 100), true);

  const hud = etat.vue(100).hud;
  assert.equal(hud.title, '  Titre ');
  assert.equal(hud.subtitle, 'Sous-titre');
  assert.equal(hud.timer, 65);
  assert.equal(hud.badge.text, 'Badge');
  assert.equal(hud.badge.color, '#abc');
  assert.equal(hud.left.label, 'Gauche');
  assert.equal(hud.left.sub, '2 vivants');
  assert.equal(hud.left.value, '10');
  assert.equal(hud.left.color, '#ff5a5f');
  assert.equal(hud.right.label, 'Droite');
  assert.equal(hud.right.color, null);

  assert.equal(etat.appliquer({
    type: 'hud',
    data: { timer: Infinity, badge: { color: 'red' } }
  }, 100), true);
  const second = etat.vue(100).hud;
  assert.equal(second.timer, null);
  assert.equal(second.badge.color, null);
  assert.equal(second.left, null);
  assert.equal(second.right, null);

  assert.equal(etat.appliquer({ type: 'hud', data: null }, 100), true);
  assert.equal(etat.vue(100).hud, null);

  assert.equal(etat.appliquer({ type: 'hud', data: 42 }, 100), false);
  assert.equal(etat.appliquer({ type: 'hud', data: [] }, 100), false);
  assert.equal(etat.vue(100).hud, null);
});

test('vitals, items et weapons : bornes, textes et nombres nettoyes', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'vitals', data: { health: 73, armour: 'x' } }, 0), true);
  assert.deepEqual(etat.vue(0).vitals, { health: 73, armour: 0 });
  assert.equal(etat.appliquer({ type: 'vitals', data: null }, 0), true);
  assert.equal(etat.vue(0).vitals, null);
  assert.equal(etat.appliquer({ type: 'vitals', data: [] }, 0), false);

  const items = Array.from({ length: 10 }, (_, i) => ({
    id: 'id' + i,
    key: 'k' + i,
    label: 'l'.repeat(80) + i,
    count: i === 0 ? Infinity : i
  }));
  assert.equal(etat.appliquer({ type: 'items', data: items }, 0), true);
  const vueItems = etat.vue(0).items;
  assert.equal(vueItems.length, 6);
  assert.equal(vueItems[0].label.length, 64);
  assert.equal(vueItems[0].count, 0);
  assert.equal(vueItems[1].count, 1);
  assert.equal(vueItems[0].id, 'id0');
  assert.equal(etat.appliquer({ type: 'items', data: null }, 0), true);
  assert.equal(etat.vue(0).items, null);
  assert.equal(etat.appliquer({ type: 'items', data: {} }, 0), false);

  const weapons = Array.from({ length: 12 }, (_, i) => ({
    key: 'k' + i,
    name: 'n' + i,
    label: 'l' + i,
    clip: i === 4 ? Infinity : i,
    clipMax: 30,
    active: i === 2
  }));
  assert.equal(etat.appliquer({ type: 'weapons', data: weapons }, 0), true);
  const vueArmes = etat.vue(0).weapons;
  assert.equal(vueArmes.length, 8);
  assert.equal(vueArmes[2].active, true);
  assert.equal(vueArmes[3].active, false);
  assert.equal(vueArmes[4].clip, 0);
  assert.equal(etat.appliquer({ type: 'weapons', data: null }, 0), true);
  assert.equal(etat.vue(0).weapons, null);
  assert.equal(etat.appliquer({ type: 'weapons', data: 'x' }, 0), false);
});

test('killfeed : 6 entrees, plus recent en tete, expiration a 6500 ms', () => {
  const etat = creer();
  for (let i = 1; i <= 8; i += 1) {
    assert.equal(etat.appliquer({
      type: 'killfeed',
      data: {
        killer: 'K' + i,
        killerTeam: i % 2 ? 'A' : 'B',
        victim: 'V' + i,
        victimTeam: 'B',
        weaponLabel: 'W' + i,
        involvesMe: i === 8
      }
    }, 1000), true);
  }
  const vue = etat.vue(1000);
  assert.equal(vue.killfeed.length, 6);
  assert.equal(vue.killfeed[0].killer, 'K8');
  assert.equal(vue.killfeed[0].weaponLabel, 'W8');
  assert.equal(vue.killfeed[0].involvesMe, true);
  assert.equal(vue.killfeed[5].killer, 'K3');
  assert.equal(vue.killfeed[1].involvesMe, false);

  assert.equal(etat.vue(1000 + 6499).killfeed.length, 6);
  assert.equal(etat.vue(1000 + 6500).killfeed.length, 0);

  assert.equal(etat.appliquer({ type: 'killfeed', data: { killer: 'A', victim: 'B' } }, 0), true);
  assert.equal(etat.appliquer({ type: 'killfeed_clear' }, 0), true);
  assert.deepEqual(etat.vue(0).killfeed, []);
  assert.equal(etat.appliquer({ type: 'killfeed', data: 42 }, 0), false);
});

test('hits : 8 maximum, fatal booleen et expiration a 850 ms', () => {
  const etat = creer();
  for (let i = 1; i <= 10; i += 1) {
    assert.equal(etat.appliquer({
      type: 'hit', data: { damage: i, fatal: i === 10 }
    }, 0), true);
  }
  const vue = etat.vue(0);
  assert.equal(vue.hits.length, 8);
  assert.equal(vue.hits[0].damage, 10);
  assert.equal(vue.hits[0].fatal, true);
  assert.equal(vue.hits[7].damage, 3);

  assert.equal(etat.vue(849).hits.length, 8);
  assert.equal(etat.vue(850).hits.length, 0);

  assert.equal(etat.appliquer({
    type: 'hit', data: { damage: Infinity, fatal: 1 }
  }, NaN), true);
  const dernier = etat.vue(0).hits[0];
  assert.equal(dernier.damage, 0);
  assert.equal(dernier.fatal, true);
  assert.equal(etat.appliquer({ type: 'hit', data: null }, 0), false);
});

test('kill : duree 2600 ms des deux eliminations, 1600 ms sinon, remplace', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'kill', data: { count: 2, victim: 'Bob' } }, 100), true);
  assert.equal(etat.vue(100).medaille.count, 2);
  assert.equal(etat.vue(100).medaille.victim, 'Bob');
  assert.equal(etat.vue(2699).medaille.count, 2);
  assert.equal(etat.vue(2700).medaille, null);

  assert.equal(etat.appliquer({ type: 'kill', data: { count: 1, victim: 'X' } }, 0), true);
  assert.equal(etat.vue(1599).medaille.victim, 'X');
  assert.equal(etat.vue(1600).medaille, null);

  assert.equal(etat.appliquer({ type: 'kill', data: { count: 3, victim: 'A' } }, 0), true);
  assert.equal(etat.appliquer({ type: 'kill', data: { count: 4, victim: 'B' } }, 0), true);
  assert.equal(etat.vue(0).medaille.victim, 'B');
  assert.equal(etat.vue(0).medaille.count, 4);
});

test('announce : duree par defaut 3000 ms, bornee 500..15000 ms', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'announce', data: { title: 'T', subtitle: 'S' } }, 0), true);
  assert.equal(etat.vue(0).annonce.duration, 3000);
  assert.equal(etat.vue(2999).annonce.title, 'T');
  assert.equal(etat.vue(3000).annonce, null);

  assert.equal(etat.appliquer({ type: 'announce', data: { title: 'T', duration: 100 } }, 0), true);
  assert.equal(etat.vue(0).annonce.duration, 500);
  assert.equal(etat.appliquer({ type: 'announce', data: { title: 'T', duration: 99999 } }, 0), true);
  assert.equal(etat.vue(0).annonce.duration, 15000);
  assert.equal(etat.appliquer({ type: 'announce', data: null }, 0), false);
});

test('notify : 5 maximum, textes bornes, duree bornee et clovers', () => {
  const etat = creer();
  assert.equal(etat.appliquer({
    type: 'notify', data: { text: 'Court', title: 'Titre' }
  }, 0), true);
  assert.equal(etat.vue(0).notifs[0].duration, 5000);
  assert.equal(etat.vue(0).notifs[0].level, 'info');

  assert.equal(etat.appliquer({
    type: 'notify', data: { text: 'Bas', duration: 100, level: 'error' }
  }, 0), true);
  assert.equal(etat.vue(0).notifs[1].duration, 1500);
  assert.equal(etat.vue(0).notifs[1].level, 'error');

  assert.equal(etat.appliquer({
    type: 'notify', data: { text: 'Haut', duration: 99999, level: 'bizarre' }
  }, 0), true);
  assert.equal(etat.vue(0).notifs[2].duration, 15000);
  assert.equal(etat.vue(0).notifs[2].level, 'info');

  const long = ('a\u0000b\u001fc').repeat(100);
  assert.equal(etat.appliquer({
    type: 'notify', data: { text: long, title: 't'.repeat(100), clovers: 25 }
  }, 0), true);
  const notif = etat.vue(0).notifs[3];
  assert.equal(notif.text.length, 160);
  assert.equal(notif.title.length, 64);
  assert.ok(!/[\u0000-\u001f]/.test(notif.text));
  assert.equal(notif.clovers, 25);

  for (let i = 1; i <= 7; i += 1) {
    assert.equal(etat.appliquer({ type: 'notify', data: { text: 'n' + i } }, 0), true);
  }
  /* Les trefles comptent a part : trois cartes, cinq notifications. */
  assert.deepEqual(etat.vue(0).notifs.map(n => n.text).slice(1), ['n3', 'n4', 'n5', 'n6', 'n7']);
  assert.equal(etat.vue(0).notifs[0].clovers, 25);
  for (let i = 1; i <= 4; i += 1) {
    etat.appliquer({ type: 'notify', data: { text: 'g', clovers: i } }, 0);
  }
  const gains = etat.vue(0).notifs.filter(n => n.clovers > 0).map(n => n.clovers);
  assert.deepEqual(gains, [2, 3, 4]);
  assert.equal(etat.vue(0).notifs.length, 8);

  assert.equal(etat.vue(4999).notifs.length, 8);
  assert.equal(etat.vue(5000).notifs.length, 0);
});

test('scoreboard : bornes, couleurs, visibilite et classement', () => {
  const etat = creer();
  assert.equal(etat.appliquer({
    type: 'scoreboard',
    data: {
      title: 'Classement',
      columns: Array.from({ length: 12 }, (_, i) => 'C' + i),
      rows: Array.from({ length: 70 }, (_, i) => ({
        cells: ['J' + i, '12', '3'],
        color: i === 0 ? '#abc' : 'rouge'
      }))
    }
  }, 0), true);

  assert.equal(etat.vue(0).classement, null);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0), true);
  const classement = etat.vue(0).classement;
  assert.ok(classement);
  assert.equal(classement.title, 'Classement');
  assert.equal(classement.columns.length, 10);
  assert.equal(classement.rows.length, 64);
  assert.equal(classement.rows[0].color, '#abc');
  assert.equal(classement.rows[1].color, null);
  assert.equal(classement.rows[0].cells[1], '12');

  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: false }, 0), true);
  assert.equal(etat.vue(0).classement, null);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', data: { visible: true } }, 0), true);
  assert.ok(etat.vue(0).classement);
  assert.equal(etat.appliquer({ type: 'scoreboard', data: null }, 0), true);
  assert.equal(etat.vue(0).classement, null);
});

test('version stable sans changement, change a chaque mise a jour et expiration', () => {
  const etat = creer();
  const initiale = etat.version(0);
  assert.equal(etat.version(0), initiale);
  assert.equal(etat.version(1234), initiale);

  assert.equal(etat.appliquer({ type: 'hud', data: { title: 'T' } }, 0), true);
  const apresHud = etat.version(0);
  assert.notEqual(apresHud, initiale);
  assert.equal(etat.version(0), apresHud);

  assert.equal(etat.appliquer({ type: 'inconnu', data: {} }, 0), false);
  assert.equal(etat.version(0), apresHud);

  assert.equal(etat.appliquer({ type: 'hit', data: { damage: 5 } }, 0), true);
  const apresHit = etat.version(0);
  assert.notEqual(apresHit, apresHud);
  assert.equal(etat.version(219), apresHit);
  const sansMarqueur = etat.version(220);
  assert.notEqual(sansMarqueur, apresHit, 'le marqueur disparait');
  assert.equal(etat.version(849), sansMarqueur);
  const apresExpiration = etat.version(850);
  assert.notEqual(apresExpiration, sansMarqueur);
  assert.equal(etat.version(850), apresExpiration);
});

test('version stable en reappliquant un hud, vitals, items ou weapons identique', () => {
  const etat = creer();

  assert.equal(etat.appliquer({ type: 'hud', data: {
    title: 'A',
    subtitle: 'S',
    timer: 12,
    badge: { text: 'B', color: '#abc' },
    left: { label: 'L', sub: '2', value: '10', color: '#ff5a5f' },
    right: { label: 'R', sub: '1', value: '4', color: '#4ea8ff' }
  } }, 0), true);
  const apresHud = etat.version(0);
  assert.equal(etat.appliquer({ type: 'hud', data: {
    title: 'A',
    subtitle: 'S',
    timer: 12,
    badge: { text: 'B', color: '#abc' },
    left: { label: 'L', sub: '2', value: '10', color: '#ff5a5f' },
    right: { label: 'R', sub: '1', value: '4', color: '#4ea8ff' }
  } }, 0), true);
  assert.equal(etat.version(0), apresHud);

  assert.equal(etat.appliquer({ type: 'vitals', data: { health: 73, armour: 50 } }, 0), true);
  const apresVitals = etat.version(0);
  assert.notEqual(apresVitals, apresHud);
  assert.equal(etat.appliquer({ type: 'vitals', data: { health: 73, armour: 50 } }, 0), true);
  assert.equal(etat.version(0), apresVitals);

  assert.equal(etat.appliquer({ type: 'items', data: [
    { id: 'bandage', key: '4', label: 'BANDAGE', count: 2 }
  ] }, 0), true);
  const apresItems = etat.version(0);
  assert.notEqual(apresItems, apresVitals);
  assert.equal(etat.appliquer({ type: 'items', data: [
    { id: 'bandage', key: '4', label: 'BANDAGE', count: 2 }
  ] }, 0), true);
  assert.equal(etat.version(0), apresItems);

  assert.equal(etat.appliquer({ type: 'weapons', data: [
    { key: '1', name: 'pistol', label: 'PISTOLET', clip: 12, clipMax: 12, active: true }
  ] }, 0), true);
  const apresWeapons = etat.version(0);
  assert.notEqual(apresWeapons, apresItems);
  assert.equal(etat.appliquer({ type: 'weapons', data: [
    { key: '1', name: 'pistol', label: 'PISTOLET', clip: 12, clipMax: 12, active: true }
  ] }, 0), true);
  assert.equal(etat.version(0), apresWeapons);
});

test('version stable pour un scoreboard cache, identique ou modifie', () => {
  const etat = creer();
  const initiale = etat.version(0);

  assert.equal(etat.appliquer({ type: 'scoreboard', data: {
    title: 'S1', columns: ['J', 'K'], rows: [{ cells: ['A', '1'], color: '#abc' }]
  } }, 0), true);
  assert.equal(etat.version(0), initiale);

  assert.equal(etat.appliquer({ type: 'scoreboard', data: {
    title: 'S1', columns: ['J', 'K'], rows: [{ cells: ['A', '1'], color: '#abc' }]
  } }, 0), true);
  assert.equal(etat.version(0), initiale);

  assert.equal(etat.appliquer({ type: 'scoreboard', data: {
    title: 'S2', columns: ['J', 'K'], rows: [{ cells: ['B', '2'], color: null }]
  } }, 0), true);
  assert.equal(etat.version(0), initiale);

  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0), true);
  const visible = etat.version(0);
  assert.notEqual(visible, initiale);
  assert.equal(etat.vue(0).classement.title, 'S2');
});

test('version stable pour scoreboard_visible repete et killfeed_clear vide', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'scoreboard', data: {
    title: 'S', columns: [], rows: []
  } }, 0), true);

  const cache = etat.version(0);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0), true);
  const visible = etat.version(0);
  assert.notEqual(visible, cache);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0), true);
  assert.equal(etat.version(0), visible);

  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: false }, 0), true);
  const masque = etat.version(0);
  assert.notEqual(masque, visible);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: false }, 0), true);
  assert.equal(etat.version(0), masque);

  assert.equal(etat.appliquer({ type: 'killfeed_clear' }, 0), true);
  assert.equal(etat.version(0), masque);

  assert.equal(etat.appliquer({ type: 'killfeed', data: { killer: 'A', victim: 'B' } }, 0), true);
  const feed = etat.version(0);
  assert.notEqual(feed, masque);
  assert.equal(etat.appliquer({ type: 'killfeed_clear' }, 0), true);
  const vide = etat.version(0);
  assert.notEqual(vide, feed);
  assert.equal(etat.vue(0).killfeed.length, 0);
});

test('scoreboard_visible true sans scoreboard ne change pas le rendu', () => {
  const etat = creer();
  const initiale = etat.version(0);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0), true);
  assert.equal(etat.version(0), initiale);
  assert.equal(etat.vue(0).classement, null);
});

test('version stable pour hud data null repete', () => {
  const etat = creer();
  const initiale = etat.version(0);

  assert.equal(etat.appliquer({ type: 'hud', data: null }, 0), true);
  assert.equal(etat.version(0), initiale);
  assert.equal(etat.appliquer({ type: 'hud', data: null }, 0), true);
  assert.equal(etat.version(0), initiale);

  assert.equal(etat.appliquer({ type: 'hud', data: { title: 'A' } }, 0), true);
  const change = etat.version(0);
  assert.notEqual(change, initiale);

  assert.equal(etat.appliquer({ type: 'hud', data: null }, 0), true);
  const masque = etat.version(0);
  assert.notEqual(masque, change);
  assert.equal(etat.appliquer({ type: 'hud', data: null }, 0), true);
  assert.equal(etat.version(0), masque);
});

test('charger un etat identique ne change pas la version, un etat different oui', () => {
  const etat = creer();
  const base = {
    hud: {
      title: 'A', subtitle: '', timer: null,
      badge: { text: '', color: null }, left: null, right: null
    },
    vitals: { health: 73, armour: 50 },
    items: [{ id: 'bandage', key: '4', label: 'BANDAGE', count: 2 }],
    weapons: [{ key: '1', name: 'pistol', label: 'PISTOLET', clip: 12, clipMax: 12, active: true }],
    scoreboard: { title: 'S', columns: ['J'], rows: [{ cells: ['A'], color: '#abc' }] }
  };

  assert.equal(etat.charger(base, 0), true);
  const charge = etat.version(0);
  assert.equal(etat.charger({
    hud: {
      title: 'A', subtitle: '', timer: null,
      badge: { text: '', color: null }, left: null, right: null
    },
    vitals: { health: 73, armour: 50 },
    items: [{ id: 'bandage', key: '4', label: 'BANDAGE', count: 2 }],
    weapons: [{ key: '1', name: 'pistol', label: 'PISTOLET', clip: 12, clipMax: 12, active: true }],
    scoreboard: { title: 'S', columns: ['J'], rows: [{ cells: ['A'], color: '#abc' }] }
  }, 0), true);
  assert.equal(etat.version(0), charge);

  assert.equal(etat.charger({
    hud: {
      title: 'B', subtitle: '', timer: null,
      badge: { text: '', color: null }, left: null, right: null
    },
    vitals: { health: 73, armour: 50 },
    items: [{ id: 'bandage', key: '4', label: 'BANDAGE', count: 2 }],
    weapons: [{ key: '1', name: 'pistol', label: 'PISTOLET', clip: 12, clipMax: 12, active: true }],
    scoreboard: { title: 'S', columns: ['J'], rows: [{ cells: ['A'], color: '#abc' }] }
  }, 0), true);
  const change = etat.version(0);
  assert.notEqual(change, charge);
  assert.equal(etat.vue(0).hud.title, 'B');
});

test('un vrai changement de hud change la version, un message invalide non', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'hud', data: { title: 'A' } }, 0), true);
  const a = etat.version(0);

  assert.equal(etat.appliquer({ type: 'hud', data: { title: 'B' } }, 0), true);
  const b = etat.version(0);
  assert.notEqual(b, a);

  assert.equal(etat.appliquer({ type: 'inconnu', data: {} }, 0), false);
  assert.equal(etat.appliquer({ type: 'hud', data: 42 }, 0), false);
  assert.equal(etat.version(0), b);
});

test('charger ne rend jamais le classement visible ; scoreboard_visible seul l affiche', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'hud', data: { title: 'ancien' } }, 0), true);

  assert.equal(etat.charger({
    hud: { title: 'Nouveau' },
    vitals: { health: 10, armour: 20 },
    items: [{ id: 'bandage', key: '4', label: 'BANDAGE', count: 2 }],
    weapons: [{ key: '1', name: 'pistol', label: 'PISTOLET', clip: 12, clipMax: 12, active: true }],
    scoreboard: {
      title: 'S',
      columns: ['A'],
      rows: [{ cells: ['x'], color: '#fff' }]
    }
  }, 5000), true);

  const vue = etat.vue(5000);
  assert.equal(vue.hud.title, 'Nouveau');
  assert.deepEqual(vue.vitals, { health: 10, armour: 20 });
  assert.equal(vue.items.length, 1);
  assert.equal(vue.items[0].label, 'BANDAGE');
  assert.equal(vue.weapons.length, 1);
  assert.equal(vue.weapons[0].clip, 12);
  assert.equal(vue.classement, null, 'charger ne montre pas le classement');

  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 5000), true);
  assert.ok(etat.vue(5000).classement);
  assert.equal(etat.vue(5000).classement.title, 'S');

  assert.equal(etat.charger({
    hud: null, vitals: null, items: null, weapons: null, scoreboard: null
  }, 6000), true);
  const vide = etat.vue(6000);
  assert.equal(vide.hud, null);
  assert.equal(vide.vitals, null);
  assert.equal(vide.items, null);
  assert.equal(vide.weapons, null);
  assert.equal(vide.classement, null);
});

test('data absente masque hud, vitals, items, weapons et scoreboard comme null', () => {
  const etat = creer();
  assert.equal(etat.appliquer({ type: 'hud', data: { title: 'H' } }, 0), true);
  assert.equal(etat.appliquer({ type: 'vitals', data: { health: 50, armour: 20 } }, 0), true);
  assert.equal(etat.appliquer({
    type: 'items', data: [{ id: 'a', key: '1', label: 'A', count: 1 }]
  }, 0), true);
  assert.equal(etat.appliquer({
    type: 'weapons', data: [{ key: '1', label: 'A', clip: 1, clipMax: 2, active: true }]
  }, 0), true);
  assert.equal(etat.appliquer({
    type: 'scoreboard', data: { title: 'S', columns: ['A'], rows: [{ cells: ['x'] }] }
  }, 0), true);
  assert.equal(etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0), true);
  assert.ok(etat.vue(0).hud);
  assert.ok(etat.vue(0).vitals);
  assert.equal(etat.vue(0).items.length, 1);
  assert.equal(etat.vue(0).weapons.length, 1);
  assert.ok(etat.vue(0).classement);

  for (const type of ['hud', 'vitals', 'items', 'weapons', 'scoreboard']) {
    assert.equal(etat.appliquer({ type }, 0), true, type);
  }
  const vue = etat.vue(0);
  assert.equal(vue.hud, null);
  assert.equal(vue.vitals, null);
  assert.equal(vue.items, null);
  assert.equal(vue.weapons, null);
  assert.equal(vue.classement, null);
});

test('charger([]) et charger({}) masquent les etats, gardent les evenements', () => {
  for (const vide of [[], {}]) {
    const etat = creer();
    etat.appliquer({ type: 'hud', data: { title: 'H' } }, 0);
    etat.appliquer({ type: 'vitals', data: { health: 50, armour: 20 } }, 0);
    etat.appliquer({ type: 'items', data: [{ id: 'a', key: '1', label: 'A', count: 1 }] }, 0);
    etat.appliquer({ type: 'weapons', data: [{ key: '1', label: 'A', active: true }] }, 0);
    etat.appliquer({ type: 'killfeed', data: { killer: 'K', victim: 'V' } }, 0);
    etat.appliquer({ type: 'announce', data: { title: 'A' } }, 0);
    etat.appliquer({ type: 'notify', data: { text: 'N' } }, 0);

    assert.equal(etat.charger(vide, 100), true, JSON.stringify(vide));
    const vue = etat.vue(100);
    assert.equal(vue.hud, null);
    assert.equal(vue.vitals, null);
    assert.equal(vue.items, null);
    assert.equal(vue.weapons, null);
    assert.equal(vue.killfeed.length, 1, 'le joueur voit encore sa mort');
    assert.equal(vue.annonce.title, 'A');
    assert.equal(vue.notifs.length, 1);
    assert.equal(etat.vue(7000).killfeed.length, 0, 'et elle expire seule');
  }
  assert.equal(creer().charger([1], 0), false);
});

test('charger garde le classement ouvert par le joueur, sans l ouvrir lui-meme', () => {
  const tableau = { title: 'S', columns: ['A'], rows: [{ cells: ['x'] }] };
  const ouvert = creer();
  ouvert.appliquer({ type: 'scoreboard_visible', visible: true }, 0);
  ouvert.charger({ scoreboard: tableau }, 10);
  assert.equal(ouvert.vue(10).classement.title, 'S');
  const ferme = creer();
  ferme.charger({ scoreboard: tableau }, 10);
  assert.equal(ferme.vue(10).classement, null);
});

test('marqueur de touche : 220 ms, 450 ms si fatal ou kill, version a jour', () => {
  const etat = creer();
  etat.appliquer({ type: 'hit', data: { damage: 10 } }, 0);
  assert.deepEqual(etat.vue(219).marqueur, { fatal: false });
  const avant = etat.version(219);
  assert.equal(etat.vue(220).marqueur, null);
  assert.notEqual(etat.version(220), avant);
  assert.equal(etat.vue(220).hits.length, 1, 'le chiffre reste 850 ms');
  etat.appliquer({ type: 'hit', data: { damage: 10, fatal: true } }, 1000);
  assert.deepEqual(etat.vue(1449).marqueur, { fatal: true });
  assert.equal(etat.vue(1450).marqueur, null);
  etat.appliquer({ type: 'kill', data: { count: 1, victim: 'V' } }, 2000);
  assert.deepEqual(etat.vue(2449).marqueur, { fatal: true });
});

test('notifications : la plus recente en bas, la sixieme chasse la premiere', () => {
  const etat = creer();
  for (let i = 1; i <= 6; i += 1) etat.appliquer({ type: 'notify', data: { text: 'n' + i } }, 0);
  assert.deepEqual(etat.vue(0).notifs.map(n => n.text), ['n2', 'n3', 'n4', 'n5', 'n6']);
});

test('sous-titres longs gardes : 120 caracteres d annonce admin', () => {
  const etat = creer();
  const long = 'x'.repeat(120);
  etat.appliquer({ type: 'announce', data: { title: 'A', subtitle: long } }, 0);
  etat.appliquer({ type: 'hud', data: { title: 'H', subtitle: long } }, 0);
  assert.equal(etat.vue(0).annonce.subtitle, long);
  assert.equal(etat.vue(0).hud.subtitle, long);
});

test('entrees hostiles : aucune exception, false si invalide, true si valide', () => {
  const etat = creer();
  const circulaire = { type: 'hud', data: { title: 'Cercle' } };
  circulaire.data.self = circulaire;
  assert.equal(etat.appliquer(circulaire, 0), true);
  assert.equal(etat.vue(0).hud.title, 'Cercle');

  const proxy = new Proxy({}, {
    get() { throw new Error('boom'); }
  });
  const entrees = [
    null, undefined, 42, 'x', Symbol('s'), [], {}, new Date(),
    proxy, { type: 'inconnu' }, { type: 'hud', data: proxy }
  ];
  entrees.forEach((entree, index) => {
    assert.doesNotThrow(() => etat.appliquer(entree, 0), 'entree ' + index);
    assert.equal(etat.appliquer(entree, 0), false, 'entree ' + index);
  });

  assert.doesNotThrow(() => etat.charger(null));
  assert.equal(etat.charger(null), false);
  assert.doesNotThrow(() => etat.charger(proxy));
  assert.equal(etat.charger(proxy), false);
  assert.doesNotThrow(() => etat.charger({ hud: proxy, items: proxy }, NaN));
});

test('les donnees sont copiees : muter l entree ou la vue ne change pas l etat', () => {
  const etat = creer();
  const hud = {
    title: 'A',
    badge: { text: 'B', color: '#fff' },
    left: { label: 'L', sub: 'S', value: 'V', color: '#abc' }
  };
  etat.appliquer({ type: 'hud', data: hud }, 0);
  hud.title = 'B';
  hud.badge.text = 'X';
  hud.left.label = 'Y';

  const vue = etat.vue(0);
  assert.equal(vue.hud.title, 'A');
  assert.equal(vue.hud.badge.text, 'B');
  assert.equal(vue.hud.left.label, 'L');
  vue.hud.title = 'Z';
  vue.hud.badge.text = 'Z';
  assert.equal(etat.vue(0).hud.title, 'A');
  assert.equal(etat.vue(0).hud.badge.text, 'B');

  const items = [{ id: 'a', key: 'b', label: 'c', count: 1 }];
  etat.appliquer({ type: 'items', data: items }, 0);
  items[0].label = 'modifie';
  const vueItems = etat.vue(0).items;
  assert.equal(vueItems[0].label, 'c');
  vueItems[0].label = 'vue modifiee';
  assert.equal(etat.vue(0).items[0].label, 'c');
});

test('un classement de 300 joueurs ne change pas sur un battement de HUD identique', () => {
  const etat = creer();
  const data = { title: 'Classement', columns: ['Nom', 'Total'],
    rows: Array.from({ length: 300 }, (_, i) => ({ cells: ['J' + i, String(i)] })) };
  const vitaux = { type: 'vitals', data: { health: 50, armour: 15 } };
  etat.appliquer({ type: 'scoreboard', data }, 0);
  assert.equal(etat.version(0), 0);
  etat.appliquer({ type: 'scoreboard_visible', visible: true }, 0);
  etat.appliquer(vitaux, 0);
  const version = etat.version(0);
  const avant = etat.vue(0);
  for (let i = 1; i <= 500; i++) {
    etat.appliquer(vitaux, i);
    assert.equal(etat.version(i), version);
  }
  assert.deepEqual(etat.vue(501), avant);
  etat.appliquer({ type: 'vitals', data: { health: 19, armour: 0 } }, 502);
  assert.equal(etat.version(502), version + 1);
  etat.appliquer({ type: 'scoreboard_visible', visible: false }, 503);
  assert.equal(etat.version(503), version + 2);
  assert.equal(etat.vue(503).classement, null);
});

test('un changement de vie seule ou de gilet seul invalide le HUD enregistré', () => {
  const etat = creer();
  function vitaux(health, armour) {
    etat.appliquer({ type: 'vitals', data: { health, armour } }, 0);
    return etat.version(0);
  }
  const depart = vitaux(100, 50);
  const gilet = vitaux(100, 49);
  const vie = vitaux(99, 49);
  assert.notEqual(gilet, depart);
  assert.notEqual(vie, gilet);
  assert.equal(vitaux(99, 49), vie);
});
