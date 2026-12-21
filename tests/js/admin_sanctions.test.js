'use strict';
// Panneau admin : règles de saisie, pagination, visibilité par droits et mise en
// forme des bans (gf_admin/html/sanctions.js), plus contrôles de sécurité de
// l'interface (pas d'innerHTML, callbacks NUI déclarés côté client).
// Lancer depuis la racine : node --test tests/js/admin_sanctions.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const racine = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]', 'gf_admin');
const sanctions = require(path.join(racine, 'html', 'sanctions.js'));

test('durée : unités m, h, j, définitif ; nombre entier de 1 à 99999', () => {
  assert.deepEqual(sanctions.valeurDuree(30, 'm'), { ok: true, nombre: 30, unite: 'm' });
  assert.deepEqual(sanctions.valeurDuree('2', 'h'), { ok: true, nombre: 2, unite: 'h' });
  assert.deepEqual(sanctions.valeurDuree(7, 'j'), { ok: true, nombre: 7, unite: 'j' });
  assert.deepEqual(sanctions.valeurDuree(undefined, 'perm'), { ok: true, nombre: null, unite: 'perm' });
  assert.equal(sanctions.valeurDuree(99999, 'j').ok, true);
});

test('durée : refus de 0, de 100000, de décimales, de texte et d’unité inconnue', () => {
  for (const [nombre, unite] of [[0, 'm'], [100000, 'h'], [1.5, 'j'], ['abc', 'h'], [5, 's'], [5, undefined]]) {
    assert.equal(sanctions.valeurDuree(nombre, unite).ok, false, `${nombre}/${unite}`);
  }
});

test('nom exact : espaces permis entre les mots, 64 caractères au plus, sans contrôle', () => {
  assert.deepEqual(sanctions.nomExact('  Jean Dupont '), { ok: true, texte: 'Jean Dupont' });
  assert.equal(sanctions.nomExact('   ').ok, false);
  assert.equal(sanctions.nomExact('a'.repeat(65)).ok, false);
  assert.equal(sanctions.nomExact('a\u0007b').ok, false);
  assert.equal(sanctions.nomExact('a'.repeat(64)).ok, true);
});

test('raison : 80 caractères au plus, sans caractère de contrôle ; facultative', () => {
  assert.deepEqual(sanctions.raisonSaisie(''), { ok: true, texte: '' });
  assert.equal(sanctions.raisonSaisie('a'.repeat(81)).ok, false);
  assert.equal(sanctions.raisonSaisie('triche\u0007').ok, false);
});

test('message privé : non vide, 160 caractères au plus', () => {
  assert.equal(sanctions.texteMp('   ').ok, false);
  assert.equal(sanctions.texteMp('a'.repeat(161)).ok, false);
  assert.deepEqual(sanctions.texteMp(' Bonjour '), { ok: true, texte: 'Bonjour' });
});

test('date : JJ/MM/AAAA HH:MM en heure locale ; absente = vide', () => {
  const secondes = new Date(2026, 11, 3, 14, 5).getTime() / 1000;
  assert.equal(sanctions.formaterDate(secondes), '03/12/2026 14:05');
  assert.equal(sanctions.formaterDate(null), '');
});

test('pagination : pages au moins 1, page demandée ramenée dans l’intervalle', () => {
  assert.deepEqual(sanctions.pagination(1, 0, 15), { page: 1, pages: 1, precedent: false, suivant: false });
  assert.deepEqual(sanctions.pagination(2, 31, 15), { page: 2, pages: 3, precedent: true, suivant: true });
  assert.deepEqual(sanctions.pagination(3, 31, 15), { page: 3, pages: 3, precedent: true, suivant: false });
  assert.equal(sanctions.pagination(99, 31, 15).page, 3);
  assert.equal(sanctions.pagination(0, 31, 15).page, 1);
});

test('ban : état, fin, levée et droit de levée sans aucun identifiant', () => {
  const maintenant = 1000000;
  const enCours = sanctions.ligneBan({ id: 4, nom_joueur: 'Jean', raison: 'triche', auteur_nom: 'Fond',
    auteur_role: 'fondateur', cree_ts: 900000, expire_ts: null, levee_ts: null, peutLever: true }, maintenant);
  assert.equal(enCours.fin, 'définitif');
  assert.equal(enCours.etat, 'en cours');
  assert.equal(enCours.peutLever, true);
  assert.equal(enCours.auteur, 'Fond (Fondateur)');

  const levee = sanctions.ligneBan({ id: 5, cree_ts: 1, expire_ts: 9999999, levee_ts: 500000,
    levee_par_nom: 'Modo', levee_par_role: 'moderateur', peutLever: true }, maintenant);
  assert.equal(levee.etat, 'levé');
  assert.equal(levee.peutLever, false);
  assert.equal(levee.levePar, 'Modo (Modérateur)');

  const expire = sanctions.ligneBan({ id: 6, cree_ts: 1, expire_ts: 999000, levee_ts: null, peutLever: false }, maintenant);
  assert.equal(expire.etat, 'expiré');

  const cles = Object.keys(enCours).sort();
  assert.deepEqual(cles, ['auteur', 'debut', 'etat', 'fin', 'id', 'joueur', 'levePar', 'peutLever', 'raison']);
  assert.ok(!cles.some((c) => /license|discord|steam|fivem|identifiant|ip/i.test(c)));
});

test('journal : date lisible à partir de created_ts (secondes Unix) ; sans date, un tiret', () => {
  const ts = new Date(2026, 11, 2, 22, 40).getTime() / 1000;
  const lignes = sanctions.ligneJournal({ id: 1, created_ts: ts, admin_name: 'Fond', action: 'ban',
    target_name: 'Jo', details: 'duree=1h' });
  assert.equal(lignes[0], '02/12/2026 22:40 · Fond · ban');
  assert.equal(lignes[1], 'Joueur : Jo');
  assert.equal(lignes[2], 'duree=1h');
  assert.equal(sanctions.ligneJournal({ admin_name: 'Fond', action: 'ban' })[0], '— · Fond · ban');
});

test('rôles : libellés français, badge vide pour un simple joueur', () => {
  assert.equal(sanctions.libelleRole('moderateur'), 'Modérateur');
  assert.equal(sanctions.libelleRole('inconnu'), 'Joueur');
  assert.equal(sanctions.badgeRole('joueur'), '');
  assert.equal(sanctions.badgeRole('admin'), 'Admin');
});

test('visibilité : les boutons existants du panneau suivent aussi leur droit', () => {
  const sans = sanctions.visibilite({});
  for (const id of ['btn-kick', 'btn-goto', 'btn-bring', 'btn-freeze', 'btn-screen',
    'btn-resetchar', 'btn-give', 'btn-give-vehicle', 'btn-trefle-joueur', 'btn-trefle-tous', 'btn-announce',
    'tab-tools', 'tab-matches']) {
    assert.equal(sans[id], false, `${id} caché sans droit`);
  }
  const avec = sanctions.visibilite({ kick: true, goto: true, bring: true, soin: true, freeze: true,
    spectate: true, screen: true, resetchar: true, donArme: true, donVoiture: true, donTrefles: true,
    annonce: true, outils: true, partie: true });
  for (const id of ['btn-kick', 'btn-goto', 'btn-give', 'btn-trefle-tous', 'btn-announce',
    'tab-tools', 'tab-matches']) {
    assert.equal(avec[id], true, `${id} visible avec le droit`);
  }
});

test('visibilité : chaque élément suit son droit ; sans droits, tout est caché', () => {
  const v = sanctions.visibilite({ bansVoir: true, journalVoir: false, ban: true, mp: false,
    role: true, journalEffacer: false });
  assert.equal(v['tab-sanctions'], undefined);
  assert.equal(v['tab-journal'], false);
  assert.equal(v['form-ban'], true);
  assert.equal(v['form-mp'], false);
  assert.equal(v['form-role'], true);
  assert.equal(v['sheet-sanctions'], true);
  assert.equal(v['btn-journal-effacer'], false);
  for (const valeur of Object.values(sanctions.visibilite(null))) {
    assert.equal(valeur, false);
  }
});

test('interface : aucun innerHTML, chaque callback NUI envoyé est déclaré côté client', () => {
  const ui = fs.readFileSync(path.join(racine, 'html', 'sanctions_ui.js'), 'utf8');
  assert.ok(!/innerHTML|outerHTML|insertAdjacentHTML/.test(ui), 'aucune insertion de HTML');
  const client = fs.readFileSync(path.join(racine, 'client.lua'), 'utf8');
  const envoyes = [...ui.matchAll(/post\('([A-Za-z]+)'/g)].map((m) => m[1]);
  assert.ok(envoyes.length >= 8, 'les actions du panneau appellent le client');
  for (const nom of new Set(envoyes)) {
    assert.ok(client.includes(`RegisterNUICallback('${nom}'`), `callback ${nom} déclaré dans client.lua`);
  }
});

test('rechargements : une action réussie rafraîchit ce qu’elle change', () => {
  assert.deepEqual(sanctions.rechargements('unban', true), ['panelBans']);
  assert.deepEqual(sanctions.rechargements('banHors', true), ['panelBans']);
  assert.deepEqual(sanctions.rechargements('ban', true), ['refresh']);
  assert.deepEqual(sanctions.rechargements('role', true), ['refresh']);
  assert.deepEqual(sanctions.rechargements('journalErase', true), ['panelJournal']);
  for (const action of ['mp', 'bansVoir', 'journalVoir', 'inconnue', 'toString', undefined]) {
    assert.deepEqual(sanctions.rechargements(action, true), [], String(action));
  }
  for (const action of ['unban', 'banHors', 'ban', 'role', 'journalErase']) {
    assert.deepEqual(sanctions.rechargements(action, false), [], action + ' refusé');
  }
});
