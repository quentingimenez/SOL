'use strict';
// État réel du bot dans un dossier jetable. Aucun accès à Discord.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const stockage = require('../../discord-bot/src/lib/stockage');
const G = require('../../discord-bot/src/lib/giveaway');

const ID = '123456789012345678';
const AUTRE = '223456789012345678';
const NEUF = { compteur: 0, giveaways: [] };
const g = G.creer({ id: ID, salonId: ID, hoteId: ID, prix: 'Lot', gagnants: 1, finA: 1000 });
const VALIDE = { compteur: 99, giveaways: [g], reglementMessage: AUTRE };

function fichierTemporaire(t) {
  const dossier = fs.mkdtempSync(path.join(os.tmpdir(), 'sol-discord-'));
  t.after(() => fs.rmSync(dossier, { recursive: true, force: true }));
  return path.join(dossier, 'etat.json');
}

test('état : ancien format conservé et copie précédente intacte, même en cas de panne du renommage', (t) => {
  const fichier = fichierTemporaire(t);
  const ancien = JSON.stringify(VALIDE);
  fs.writeFileSync(fichier, ancien);
  assert.deepEqual(stockage.lire(fichier, NEUF), VALIDE);
  const nouveau = { ...VALIDE, compteur: 100 };
  stockage.ecrire(fichier, nouveau);
  assert.deepEqual(stockage.lire(fichier, NEUF), nouveau);
  assert.equal(fs.readFileSync(fichier + '.bak', 'utf8'), ancien);

  const renommer = fs.renameSync;
  t.mock.method(fs, 'renameSync', (origine, destination) => {
    if (destination === fichier) throw new Error('volume saturé');
    renommer(origine, destination);
  });
  assert.throws(() => stockage.ecrire(fichier, { ...nouveau, compteur: 101 }), /volume saturé/);
  assert.deepEqual(stockage.lire(fichier, NEUF), nouveau);
  assert.deepEqual(JSON.parse(fs.readFileSync(fichier + '.bak', 'utf8')), nouveau);
  assert.deepEqual(fs.readdirSync(path.dirname(fichier)).sort(), ['etat.json', 'etat.json.bak']);
});

test('état : le premier renommage refusé ne laisse aucun faux secours et permet de réessayer', (t) => {
  const fichier = fichierTemporaire(t);
  const etat = stockage.ouvrir(fichier);
  const renommer = fs.renameSync;
  let panne;
  t.mock.method(fs, 'renameSync', (origine, destination) => {
    if (panne && destination === fichier) throw Object.assign(new Error('renommage refusé'), { code: panne });
    renommer(origine, destination);
  });
  for (panne of ['ENOSPC', 'EEXIST']) {
    assert.throws(() => stockage.modifier(etat, etat.donnees, 'compteur', 1), /renommage refusé/);
    assert.deepEqual(etat.donnees, NEUF);
    assert.deepEqual(fs.readdirSync(path.dirname(fichier)), [], panne);
    assert.deepEqual(stockage.ouvrir(fichier).donnees, NEUF);
  }
  panne = null;
  stockage.modifier(etat, etat.donnees, 'compteur', 2);
  assert.deepEqual(stockage.lire(fichier), { ...NEUF, compteur: 2 });
  assert.equal(fs.existsSync(fichier + '.bak'), false);
  stockage.modifier(etat, etat.donnees, 'compteur', 3);
  assert.deepEqual(stockage.lire(fichier + '.bak'), { ...NEUF, compteur: 2 });
});

test('état : le bot laisse intact un fichier temporaire qui ne lui appartient pas', (t) => {
  const fichier = fichierTemporaire(t);
  const ecrire = fs.writeFileSync;
  let autre;
  t.mock.method(fs, 'writeFileSync', (chemin, contenu, options) => {
    autre = chemin;
    ecrire(autre, 'écriture concurrente');
    ecrire(chemin, contenu, options);
  });
  assert.throws(() => stockage.ecrire(fichier, NEUF), { code: 'EEXIST' });
  assert.equal(fs.readFileSync(autre, 'utf8'), 'écriture concurrente');
  assert.equal(fs.existsSync(fichier), false);
});

test('état : fichier inaccessible ou copie de secours sans original, aucune création', (t) => {
  const fichier = fichierTemporaire(t);
  fs.mkdirSync(fichier);
  assert.throws(() => stockage.lire(fichier, NEUF));
  assert.throws(() => stockage.ecrire(fichier, NEUF));
  fs.rmdirSync(fichier);
  for (const suffixe of ['.bak', '.23.tmp']) {
    const reste = fichier + suffixe;
    fs.writeFileSync(reste, JSON.stringify(VALIDE));
    assert.throws(() => stockage.lire(fichier, NEUF));
    assert.throws(() => stockage.ecrire(fichier, NEUF));
    assert.equal(fs.existsSync(fichier), false);
    assert.deepEqual(JSON.parse(fs.readFileSync(reste, 'utf8')), VALIDE);
    fs.unlinkSync(reste);
  }
});

test('état : une autre écriture valide pendant le fonctionnement ne peut pas être écrasée', (t) => {
  const fichier = fichierTemporaire(t);
  const etat = stockage.ouvrir(fichier);
  etat.sauver();
  etat.donnees.compteur = 1;
  etat.sauver();
  const avant = fs.readFileSync(fichier + '.bak', 'utf8');
  assert.deepEqual(JSON.parse(avant), NEUF);
  fs.writeFileSync(fichier, JSON.stringify(VALIDE));
  etat.donnees.compteur = 2;
  assert.throws(() => etat.sauver(), /modifié/);
  assert.deepEqual(stockage.lire(fichier, NEUF), VALIDE);
  assert.equal(fs.readFileSync(fichier + '.bak', 'utf8'), avant);
});

test('état : aucun remplacement silencieux d’octets UTF-8 invalides', (t) => {
  const fichier = fichierTemporaire(t);
  const contenu = Buffer.from(JSON.stringify(VALIDE));
  contenu[contenu.indexOf('Lot')] = 255;
  fs.writeFileSync(fichier, contenu);
  assert.throws(() => stockage.ouvrir(fichier), /illisible|invalide/);
  assert.throws(() => stockage.ecrire(fichier, VALIDE), /illisible|invalide/);
  assert.deepEqual(fs.readFileSync(fichier), contenu);
});

test('état : les mentions et l’identifiant d’une publication doivent correspondre au tirage', (t) => {
  const fichier = fichierTemporaire(t);
  const fini = { ...g, fini: true, participants: [ID, AUTRE], gagnantsTires: [ID] };
  const publication = { nonce: ID, annonce: true, edition: true, reroll: false, mentions: [ID] };
  const ecrire = (p) => stockage.ecrire(fichier, { ...NEUF, giveaways: [{ ...fini, publication: p }] });
  ecrire(publication);
  assert.deepEqual(stockage.lire(fichier).giveaways[0].publication, publication);
  for (const mauvais of [
    { nonce: AUTRE }, { nonce: 0 }, { apres: 2 }, { mentions: [] }, { mentions: [AUTRE] },
    { reroll: true }, { reroll: null }, { edition: 0 }, { annonce: undefined },
  ]) {
    assert.throws(() => ecrire({ ...publication, ...mauvais }), /invalide/);
  }
});

test('état : rejette les structures incompatibles en lecture et en écriture sans écraser les données', (t) => {
  const fichier = fichierTemporaire(t);
  const erreurs = [
    null, [], {}, { compteur: 0 }, { ...NEUF, compteur: -1 }, { ...NEUF, compteur: 1.5 },
    { ...NEUF, compteur: '99' }, { ...NEUF, reglementMessage: 123 }, { ...NEUF, giveaways: {} },
    { ...VALIDE, giveaways: [g, g] },
    ...[
      { id: 'mauvais' }, { salonId: null }, { hoteId: 3 }, { finA: null }, { finA: -1 },
      { finA: 9e15 }, { fini: 'oui' }, { prix: ' ' }, { gagnants: 0 }, { gagnants: 21 },
      { participants: {} }, { participants: [ID, ID] }, { participants: ['texte'] },
      { fini: true, gagnantsTires: [AUTRE] }, { participants: [ID], gagnantsTires: [ID] },
      { fini: true, participants: [ID], gagnantsTires: [ID, ID] },
      { publication: {} }, { fini: true, publication: 'en cours' },
    ].map((erreur) => ({ ...VALIDE, giveaways: [{ ...g, ...erreur }] })),
  ];
  for (const invalide of erreurs) {
    const brut = JSON.stringify(invalide);
    fs.writeFileSync(fichier, brut);
    assert.throws(() => stockage.lire(fichier, NEUF), /invalide/, brut);
    assert.throws(() => stockage.ecrire(fichier, NEUF), /invalide/, brut);
    assert.equal(fs.readFileSync(fichier, 'utf8'), brut);
    fs.writeFileSync(fichier, JSON.stringify(VALIDE));
    assert.throws(() => stockage.ecrire(fichier, invalide), /invalide/, brut);
    assert.deepEqual(stockage.lire(fichier, NEUF), VALIDE);
  }
});
