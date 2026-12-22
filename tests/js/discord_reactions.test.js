'use strict';
// Charger le gestionnaire réel sans démarrer le bot ni installer discord.js.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { createRequire } = require('node:module');

const fichier = path.join(__dirname, '..', '..', 'discord-bot', 'src', 'moderation.js');
const local = createRequire(fichier);
const contexte = {
  module: { exports: {} },
  require: nom => nom === 'discord.js' ? { MessageFlags: {} } : local(nom),
};
vm.runInNewContext(fs.readFileSync(fichier, 'utf8'), contexte, { filename: fichier });
const { reaction } = contexte.module.exports;
const reglement = '555555555555555555';

function simulation() {
  const etat = { donnees: { reglementMessage: reglement } };
  const reglages = { guilde: 'serveur', roleMembre: 'membre' };
  const utilisateur = { id: 'joueur', bot: false };
  const appels = { reactions: 0, membres: [], roles: [] };
  const guilde = {
    id: 'serveur',
    members: { async fetch(id) {
      appels.membres.push(id);
      return { roles: {
        async add(role, raison) { appels.roles.push(['ajout', role, raison]); },
        async remove(role, raison) { appels.roles.push(['retrait', role, raison]); },
      } };
    } },
  };
  function partielle(id, completer) {
    return {
      partial: true, message: { id }, emoji: {},
      async fetch() {
        appels.reactions++;
        if (completer) completer(this);
        return this;
      },
    };
  }
  const traiter = (reac, ajout) => reaction(reac, utilisateur, ajout, etat, reglages, assert.fail);
  return { appels, etat, reglages, utilisateur, guilde, partielle, traiter };
}

test('Discord ignore 1 000 réactions partielles sur d’autres messages sans aucune requête', async () => {
  const s = simulation();
  for (let i = 0; i < 1000; i++) {
    const autre = String(BigInt(reglement) + BigInt(i + 1));
    await s.traiter(s.partielle(autre), i % 2 === 0);
  }
  assert.deepEqual(s.appels, { reactions: 0, membres: [], roles: [] });
});

test('la coche du règlement récupérée à la demande ajoute puis retire le rôle au bon membre', async () => {
  const s = simulation();
  for (const ajout of [true, false]) {
    await s.traiter(s.partielle(reglement, reac => {
      reac.message.guild = s.guilde;
      reac.emoji.name = '✅';
    }), ajout);
  }
  assert.deepEqual(s.appels, {
    reactions: 2, membres: ['joueur', 'joueur'],
    roles: [['ajout', 'membre', 'Règlement accepté'], ['retrait', 'membre', 'Règlement retiré']],
  });
});

test('identifiant inconnu avant la requête et vérification des champs encore partiels après', async () => {
  const s = simulation();
  for (const [id, coche, guilde] of [
    [undefined, '✅', s.guilde], [reglement, undefined, s.guilde],
    [reglement, '❌', s.guilde], [reglement, '✅', undefined],
    [reglement, '✅', { ...s.guilde, id: 'autre' }], ['autre', '✅', s.guilde],
    [reglement, '✅', s.guilde],
  ]) {
    const reac = s.partielle(undefined, r => {
      r.message = { id, guild: guilde };
      r.emoji = { name: coche };
    });
    reac.message = undefined;
    reac.emoji = undefined;
    await s.traiter(reac, true);
  }
  assert.equal(s.appels.reactions, 7);
  assert.deepEqual(s.appels.membres, ['joueur']);
  assert.deepEqual(s.appels.roles, [['ajout', 'membre', 'Règlement accepté']]);
});

test('aucun rôle sans règlement publié même en présence de la coche', async () => {
  const s = simulation();
  s.etat.donnees = {};
  const reac = s.partielle(reglement);
  reac.message.guild = s.guilde;
  reac.emoji.name = '✅';
  await s.traiter(reac, true);
  assert.deepEqual(s.appels, { reactions: 1, membres: [], roles: [] });
});

test('un nouveau règlement publié pendant la requête invalide la réaction en vol', async () => {
  const s = simulation();
  const ancienne = s.partielle(reglement, () => { s.etat.donnees.reglementMessage = 'nouveau'; });
  ancienne.message.guild = s.guilde;
  ancienne.emoji.name = '✅';
  await s.traiter(ancienne, true);
  assert.deepEqual(s.appels, { reactions: 1, membres: [], roles: [] });
});

test('une coche connue reste retirable après un échec de récupération', async () => {
  const s = simulation();
  const reac = s.partielle(reglement, () => { throw new Error('réaction disparue'); });
  reac.message.guild = s.guilde;
  reac.emoji.name = '✅';
  await s.traiter(reac, false);
  assert.deepEqual(s.appels.roles, [['retrait', 'membre', 'Règlement retiré']]);
});

test('pas de récupération pour les bots, un rôle désactivé ou une réaction complète', async () => {
  const s = simulation();
  const reac = s.partielle(reglement);
  reac.message.guild = s.guilde;
  reac.emoji.name = '✅';
  s.utilisateur.bot = true;
  await s.traiter(reac, true);
  s.utilisateur.bot = false;
  s.reglages.roleMembre = null;
  await s.traiter(reac, true);
  s.reglages.roleMembre = 'membre';
  reac.partial = false;
  await s.traiter(reac, true);
  assert.deepEqual(s.appels, {
    reactions: 0, membres: ['joueur'], roles: [['ajout', 'membre', 'Règlement accepté']],
  });
});
