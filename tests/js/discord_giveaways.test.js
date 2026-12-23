'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const G = require('../../discord-bot/src/lib/giveaway');
const stockage = require('../../discord-bot/src/lib/stockage');
const { ID, AUTRE, MESSAGE, charger, rien, attendre } = require('./discord_faux');

function concours(t, finA = Date.now() - 1) {
  const dossier = fs.mkdtempSync(path.join(os.tmpdir(), 'sol-giveaway-'));
  t.after(() => fs.rmSync(dossier, { recursive: true, force: true }));
  const fichier = path.join(dossier, 'etat.json');
  const g = G.creer({ id: MESSAGE, salonId: AUTRE, hoteId: ID, prix: 'Lot', gagnants: 1, finA });
  g.participants = [ID, AUTRE];
  const etat = {
    donnees: { compteur: 7, giveaways: [g] },
    sauver() { stockage.ecrire(fichier, this.donnees); },
  };
  etat.sauver();
  const suivi = { annonces: [], tentatives: [], editions: [], reponses: [], journal: [] };
  const lire = () => stockage.lire(fichier, { compteur: 0, giveaways: [] });
  const message = {
    id: MESSAGE, edit: async (charge) => {
      if (suivi.refusEdition) throw new Error('édition refusée');
      suivi.editions.push(charge);
    },
  };
  const historique = new Map([[MESSAGE, message]]);
  const salon = {
    id: AUTRE, lastMessageId: MESSAGE,
    permissionsFor: () => ({ has: () => true }),
    messages: { fetch: async (id) => typeof id === 'string' ? message : historique },
    send: async (charge) => {
      suivi.tentatives.push(charge);
      if (suivi.refusEnvoi) throw new Error('envoi refusé');
      suivi.annonces.push({ charge, etat: lire() });
      const id = String(423456789012345678n + BigInt(suivi.annonces.length));
      historique.set(id, { id, author: { id: ID }, content: charge.content });
      if (suivi.reponsePerdue) throw new Error('délai après réception');
      return { id };
    },
  };
  const client = {
    user: { id: ID },
    channels: { fetch: async () => {
      if (suivi.refusSalon) throw new Error('salon indisponible');
      return salon;
    } },
  };
  const reponse = async (m) => { suivi.reponses.push(m.content || m); };
  const interaction = {
    id: '523456789012345678', client, user: { id: ID, tag: 'Hôte' }, message,
    options: { getString: () => MESSAGE, getInteger: () => 1 },
    reply: reponse, editReply: reponse, deferReply: rien, followUp: reponse, update: message.edit,
  };
  const journal = (s) => suivi.journal.push(s);
  let bot = charger('giveaways');
  const terminer = () => bot.terminer(interaction, etat, {}, journal);
  const surveiller = () => bot.surveiller(client, etat, {}, journal);
  const reroll = () => bot.reroll(interaction, etat, {}, journal);
  const relancer = async () => {
    bot = charger('giveaways');
    etat.donnees = lire();
    const verifier = surveiller();
    await attendre();
    await verifier();
  };
  return { suivi, g, etat, bot, interaction, salon, historique, terminer, surveiller, reroll, relancer, lire };
}

test('giveaway : deux commandes et le minuteur simultanés ne publient qu’un tirage, déjà sur disque', async (t) => {
  const c = concours(t);
  const alea = t.mock.method(Math, 'random', () => 0.1);
  const commandes = [c.terminer(), c.terminer()];
  const verifier = c.surveiller();
  await Promise.all([...commandes, verifier()]);
  assert.equal(alea.mock.callCount(), 1);
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(c.suivi.editions.length, 1);
  const premiere = c.suivi.annonces[0];
  assert.deepEqual(premiere.etat.giveaways[0].gagnantsTires, [ID]);
  assert.deepEqual(premiere.charge.allowedMentions.users, [ID]);
  assert.ok(c.suivi.editions[0].components[0].components[0].disabled);
  await c.relancer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(alea.mock.callCount(), 1);
});

test('giveaway : 180 gagnants en neuf tirages, message limité et publication terminée après reprise', async (t) => {
  const c = concours(t);
  c.g.gagnants = 20;
  c.g.participants = Array.from({ length: 180 }, (_, i) => String(600000000000000000n + BigInt(i)));
  c.interaction.options.getInteger = () => 20;
  const editer = c.interaction.message.edit;
  c.interaction.message.edit = async (charge) => {
    if (charge.embeds[0].description.length > 4096) throw new Error('description trop longue');
    return editer(charge);
  };
  await c.terminer();
  for (let i = 0; i < 8; i++) {
    c.interaction.id = String(700000000000000000n + BigInt(i));
    await c.reroll();
  }
  await c.relancer();
  const fini = c.lire().giveaways[0];
  assert.equal(fini.gagnantsTires.length, 180);
  assert.equal(c.suivi.annonces.length, 9);
  assert.deepEqual(c.suivi.annonces.flatMap((a) => a.charge.allowedMentions.users), fini.gagnantsTires);
  assert.equal(c.suivi.editions.length, 9);
  assert.equal(G.echus([fini], Date.now()).length, 0);
  const description = c.suivi.editions.at(-1).embeds[0].description;
  assert.ok(description.length <= 4096);
  const ligne = description.split('\n')[0];
  const visibles = Array.from(ligne.matchAll(/<@(\d+)>/g), (m) => m[1]);
  assert.ok(visibles.length >= 20, 'le dernier tirage doit rester visible');
  assert.deepEqual(visibles, fini.gagnantsTires.slice(-visibles.length));
  assert.equal(Number(ligne.match(/et (\d+) autres?/)[1]) + visibles.length, 180);
  assert.ok(description.endsWith('Organisé par <@' + ID + '>'));
});

test('giveaway : un bouton périmé ne change ni les participants ni le message', async (t) => {
  const c = concours(t);
  await c.bot.participer(c.interaction, c.etat, {});
  assert.deepEqual(c.g.participants, [ID, AUTRE]);
  assert.deepEqual(c.lire().giveaways[0].participants, [ID, AUTRE]);
  assert.equal(c.suivi.editions.length, 0);
  assert.match(c.suivi.reponses[0], /terminé/);
});

test('giveaway : une dernière participation en transit ne réactive pas le bouton après clôture', async (t) => {
  const c = concours(t, Date.now() + 60000);
  let livrer;
  c.interaction.update = (charge) => new Promise((resolve) => {
    livrer = () => { c.suivi.editions.push(charge); resolve(); };
  });
  const clic = c.bot.participer(c.interaction, c.etat, {});
  const fin = c.terminer();
  await attendre();
  livrer();
  await Promise.all([clic, fin]);
  assert.equal(c.suivi.editions.at(-1).components[0].components[0].disabled, true);
  assert.deepEqual(c.lire().giveaways[0].gagnantsTires, [AUTRE]);
});

for (const panne of ['refusSalon', 'refusEnvoi', 'refusEdition']) {
  test('giveaway : ' + panne + ', reprise après redémarrage sans doublon ni nouveau tirage', async (t) => {
    const c = concours(t);
    const alea = t.mock.method(Math, 'random', () => 0.9);
    c.suivi[panne] = true;
    await c.terminer();
    const g = c.lire().giveaways[0];
    assert.deepEqual(g.gagnantsTires, [AUTRE]);
    assert.equal(G.echus([g], Date.now()).length, 1);
    assert.match(c.suivi.reponses.at(-1), /en attente/);
    assert.match(c.suivi.journal.join(' '), /refusée?|indisponible/);
    await c.reroll();
    assert.deepEqual(c.lire().giveaways[0].gagnantsTires, [AUTRE], 'aucun reroll avant publication');
    assert.equal(c.suivi.annonces.length, panne === 'refusEdition' ? 1 : 0);
    assert.equal(c.suivi.editions.length, panne === 'refusEnvoi' ? 1 : 0);
    c.suivi[panne] = false;
    await c.relancer();
    assert.equal(c.suivi.annonces.length, 1);
    assert.equal(c.suivi.editions.length, 1);
    assert.deepEqual(c.suivi.annonces[0].charge.allowedMentions.users, [AUTRE]);
    assert.equal(alea.mock.callCount(), 1);
    assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 0);
    await c.relancer();
    assert.equal(c.suivi.annonces.length, 1);
  });
}

test('giveaway : le nettoyage à 30 jours préserve une annonce en attente', async (t) => {
  const c = concours(t, Date.now() - 31 * 86400000);
  c.suivi.refusEnvoi = true;
  await c.relancer();
  assert.equal(c.lire().giveaways.length, 1);
  c.suivi.refusEnvoi = false;
  await c.relancer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(c.lire().giveaways.length, 0);
});

test('giveaway : acquittement perdu, retrouve la publication du bot après redémarrage', async (t) => {
  const c = concours(t);
  c.suivi.reponsePerdue = true;
  await c.terminer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(c.suivi.annonces[0].charge.enforceNonce, true);
  assert.match(c.suivi.reponses[0], /en attente/);
  c.suivi.reponsePerdue = false;
  await c.relancer();
  assert.equal(c.suivi.tentatives.length, 1, 'aucune nouvelle requête si l’annonce est déjà présente');
  assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 0);
});

test('giveaway : une copie publiée par un tiers ne vaut pas confirmation du bot', async (t) => {
  const c = concours(t);
  c.suivi.refusEnvoi = true;
  await c.terminer();
  const id = '423456789012345678';
  c.historique.set(id, { id, author: { id: AUTRE }, content: c.suivi.tentatives[0].content });
  c.suivi.refusEnvoi = false;
  await c.relancer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(c.suivi.annonces[0].charge.nonce, c.suivi.tentatives[0].nonce);
});

test('giveaway : historique inaccessible après coupure, aucune répétition aveugle de l’annonce', async (t) => {
  const c = concours(t);
  c.suivi.reponsePerdue = true;
  await c.terminer();
  c.suivi.reponsePerdue = false;
  const lire = c.salon.messages.fetch;
  c.salon.permissionsFor = () => ({ has: () => false });
  c.salon.messages.fetch = async () => new Map();
  await c.relancer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 1);
  c.salon.permissionsFor = () => ({ has: () => true });
  c.salon.messages.fetch = lire;
  await c.relancer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 0);
});

test('giveaway : une panne de sauvegarde après livraison ne redéclenche jamais l’annonce', async (t) => {
  const c = concours(t);
  const sauver = c.etat.sauver;
  c.etat.sauver = function() {
    if (c.suivi.annonces.length) throw new Error('volume saturé');
    sauver.call(this);
  };
  await c.terminer();
  assert.equal(c.suivi.annonces.length, 1);
  assert.match(c.suivi.reponses[0], /en attente/);
  c.etat.sauver = sauver;
  await c.relancer();
  assert.equal(c.suivi.tentatives.length, 1);
  assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 0);
});

test('giveaway : sans participant et sans message initial, une seule annonce factuelle', async (t) => {
  const c = concours(t);
  c.g.participants = [];
  c.salon.messages.fetch = async () => { throw Object.assign(new Error('message supprimé'), { code: 10008 }); };
  await c.terminer();
  await c.relancer();
  assert.match(c.suivi.annonces[0].charge.content, /sans participant/);
  assert.deepEqual(c.suivi.annonces[0].charge.allowedMentions.users, []);
  assert.equal(c.suivi.annonces.length, 1);
  assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 0);
});

test('giveaway : la reprise d’un reroll ne mentionne que ses propres gagnants', async (t) => {
  const c = concours(t);
  await c.terminer();
  const premier = c.g.gagnantsTires[0];
  const second = c.g.participants.find((id) => id !== premier);
  c.suivi.refusEnvoi = true;
  await c.reroll();
  assert.match(c.suivi.reponses.at(-1), /en attente/);
  c.suivi.refusEnvoi = false;
  await c.relancer();
  assert.equal(c.suivi.annonces.length, 2);
  const annonce = c.suivi.annonces[1].charge;
  assert.match(annonce.content, /Nouveau tirage/);
  assert.deepEqual(annonce.allowedMentions.users, [second]);
  assert.ok(!annonce.content.includes(premier));
  assert.deepEqual(c.lire().giveaways[0].gagnantsTires, [premier, second]);
});

test('giveaway : stockage en panne avant tirage, aucun envoi avant sauvegarde et reprise du même résultat', async (t) => {
  const c = concours(t);
  const sauver = c.etat.sauver;
  c.etat.sauver = () => { throw new Error('volume saturé'); };
  const verifier = c.surveiller();
  await attendre();
  assert.equal(c.suivi.annonces.length, 0);
  assert.match(c.suivi.journal.join(' '), /volume saturé/);
  const tires = c.g.gagnantsTires.slice();
  c.etat.sauver = sauver;
  await verifier();
  assert.equal(c.suivi.annonces.length, 1);
  assert.deepEqual(c.suivi.annonces[0].charge.allowedMentions.users, tires);
});

test('giveaway : une participation non enregistrée ne modifie pas la liste en mémoire', async (t) => {
  const c = concours(t, Date.now() + 60000);
  c.etat.sauver = () => { throw new Error('volume saturé'); };
  await assert.rejects(() => c.bot.participer(c.interaction, c.etat, {}), /volume saturé/);
  assert.deepEqual(c.g.participants, [ID, AUTRE]);
  assert.deepEqual(c.suivi.editions, []);
});

test('giveaway : séquences de reprises, pannes et commandes concurrentes, graine 20261222', async (t) => {
  let graine = 20261222;
  const tirer = () => {
    graine = (Math.imul(graine, 1664525) + 1013904223) >>> 0;
    return graine / 2 ** 32;
  };
  t.mock.method(Math, 'random', tirer);
  for (let serie = 0; serie < 12; serie++) {
    const c = concours(t);
    let resultat;
    for (let etape = 0; etape < 6; etape++) {
      for (const panne of ['refusSalon', 'refusEnvoi', 'refusEdition', 'reponsePerdue']) {
        c.suivi[panne] = etape < 5 && tirer() < 0.45;
      }
      if (etape === 5 || tirer() < 0.5) await c.relancer();
      else await Promise.all([c.terminer(), c.terminer()]);
      const g = c.lire().giveaways[0];
      resultat ??= g.gagnantsTires.slice();
      assert.equal(resultat.length, 1);
      assert.deepEqual(g.gagnantsTires, resultat);
      assert.ok(c.suivi.annonces.length <= 1);
    }
    assert.equal(c.suivi.annonces.length, 1);
    assert.deepEqual(c.suivi.annonces[0].charge.allowedMentions.users, resultat);
    assert.equal(G.echus(c.lire().giveaways, Date.now()).length, 0);
  }
});
