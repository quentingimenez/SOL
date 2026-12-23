'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { ID, AUTRE, MESSAGE, charger, rien, attendre } = require('./discord_faux');

test('clear : salon vide, incomplet et dates mélangées, seul le nombre supprimé est annoncé', async () => {
  const moderation = charger('moderation');
  for (const ages of [[], [1, 2], [1, 2, 4, 17, 18, 19]]) {
    const messages = [];
    const intervention = {
      user: { id: ID, tag: 'Admin' }, options: { getInteger: () => 6 }, deferReply: rien,
      channel: {
        id: MESSAGE, name: 'chat',
        bulkDelete: async (n, filtrer) => {
          assert.equal(n, 6);
          assert.equal(filtrer, true);
          return new Set(ages.filter((age) => age < 14));
        },
      },
      client: { channels: { fetch: async () => ({
        isTextBased: () => true, send: async (m) => { messages.push(m.embeds[0].description); },
      }) } },
      editReply: async (texte) => { messages.push(texte); },
    };
    await moderation.clear(intervention, {}, (s) => messages.push(s));
    assert.equal(messages.length, 3);
    for (const texte of messages) {
      assert.match(texte, new RegExp(ages.filter((age) => age < 14).length + ' message'));
      assert.doesNotMatch(texte, /ancien|14 jours|trop vieux/i);
    }
  }
});

function demarrage(t) {
  const dossier = fs.mkdtempSync(path.join(os.tmpdir(), 'sol-discord-'));
  t.after(() => fs.rmSync(dossier, { recursive: true, force: true }));
  const env = {
    DATA_DIR: dossier, DISCORD_BOT_TOKEN: 'fictif', DISCORD_GUILD_ID: ID,
    DISCORD_WELCOME_CHANNEL_ID: AUTRE, DISCORD_STAFF_ROLE_ID: ID,
    DISCORD_TICKET_CATEGORY_ID: ID, DISCORD_TICKET_LOG_CHANNEL_ID: ID,
    DISCORD_WELCOME_ROLE_ID: MESSAGE,
  };
  const evenements = {};
  const suivi = { roles: [], envois: [], retours: [], journal: [], connexions: 0 };
  const client = {
    once() {},
    on(nom, fn) { evenements[nom] = fn; },
    login: async () => { suivi.connexions++; },
  };
  const lancer = () => charger('index', { client, env, journal: (texte) => suivi.journal.push(texte) });
  return { dossier, suivi, evenements, lancer };
}

test('bienvenue-test : le vrai routeur publie le message sans donner de rôle, même si le salon manque', async (t) => {
  const { suivi, evenements, lancer } = demarrage(t);
  lancer();
  const membre = {
    id: AUTRE, displayName: 'Essai', user: { bot: false }, displayAvatarURL: () => '',
    roles: { add: async (id) => { suivi.roles.push(id); } },
    guild: {
      name: 'Serveur', id: ID, memberCount: 9, iconURL: () => '',
      channels: { fetch: async () => ({ isTextBased: () => true, send: async (m) => { suivi.envois.push(m); } }) },
    },
  };
  const apercu = async () => {
    evenements.commande({
      guildId: ID, isChatInputCommand: () => true, commandName: 'bienvenue-test', member: membre,
      deferReply: rien, editReply: async (m) => { suivi.retours.push(m); },
    });
    await attendre();
  };
  await apercu();
  assert.deepEqual(suivi.roles, []);
  assert.equal(suivi.envois.length, 1);
  assert.equal(suivi.envois[0].content, '<@' + AUTRE + '>');
  membre.guild.channels.fetch = async () => null;
  await apercu();
  assert.deepEqual(suivi.roles, []);
  assert.equal(suivi.envois.length, 1);
  assert.match(suivi.retours.at(-1), /introuvable|indisponible/);
  evenements.arrivee(membre);
  await attendre();
  assert.deepEqual(suivi.roles, [MESSAGE], 'seule une arrivée réelle attribue le rôle');
});

test('démarrage : arrêt avant connexion si le fichier est corrompu', (t) => {
  const { dossier, suivi, lancer } = demarrage(t);
  const fichier = path.join(dossier, 'etat.json');
  const contenu = '{"compteur":99,';
  fs.writeFileSync(fichier, contenu);
  assert.throws(lancer, /arrêt 1/);
  assert.equal(suivi.connexions, 0);
  assert.match(suivi.journal.join(' '), /etat\.json/);
  assert.equal(fs.readFileSync(fichier, 'utf8'), contenu);
});

test('règlement : une sauvegarde refusée conserve la référence précédente', async () => {
  const moderation = charger('moderation');
  const etat = { donnees: { reglementMessage: ID }, sauver() { throw new Error('volume saturé'); } };
  let supprime = false;
  const message = { id: AUTRE, react: rien, delete: async () => { supprime = true; } };
  const interaction = { channel: { send: async () => message }, reply: rien };
  await assert.rejects(() => moderation.publierReglement(interaction, etat, { roleMembre: MESSAGE }, rien), /volume saturé/);
  assert.equal(etat.donnees.reglementMessage, ID);
  assert.equal(supprime, true);
});

test('ouverture de ticket : le compteur et les salons restent intacts si la sauvegarde échoue', async () => {
  const tickets = charger('tickets');
  const etat = { donnees: { compteur: 99 }, sauver() { throw new Error('volume saturé'); } };
  let creations = 0;
  const interaction = {
    user: { id: ID }, values: ['support'], deferReply: rien, message: { edit: rien },
    guild: { channels: { cache: { find() {} }, create: async () => { creations++; } } },
  };
  await assert.rejects(() => tickets.ouvrir(interaction, etat, {}, rien), /volume saturé/);
  assert.equal(etat.donnees.compteur, 99);
  assert.equal(creations, 0);
});

test('lancement de concours : aucun message actif sans enregistrement sur disque', async () => {
  const bot = charger('giveaways');
  const etat = { donnees: { giveaways: [] }, sauver() { throw new Error('volume saturé'); } };
  let supprime = false;
  const interaction = {
    user: { id: ID }, channel: { id: AUTRE, send: async () => ({
      id: MESSAGE, delete: async () => { supprime = true; },
    }) },
    options: { getString: (cle) => cle === 'duree' ? '1h' : 'Lot', getInteger: () => 1, getChannel: () => null },
  };
  await assert.rejects(() => bot.lancer(interaction, etat, {}, rien), /volume saturé/);
  assert.deepEqual(etat.donnees.giveaways, []);
  assert.equal(supprime, true);
});
