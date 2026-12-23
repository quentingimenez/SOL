'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { ID, AUTRE, MESSAGE, charger, rien, erreur } = require('./discord_faux');
const BOT = '423456789012345678';

function message(numero) {
  return {
    id: String(numero), author: { username: 'Client', displayAvatarURL: () => '', bot: false },
    content: 'Demande témoin ' + numero + '.', createdAt: new Date(), embeds: [], attachments: new Map(),
  };
}

function ticket({ mp = true, logs = true, nombre = 1 } = {}) {
  const suivi = { mp, logs, suppressions: 0, journal: [], copies: [], textes: [], disponibles: {}, relectures: [] };
  const tickets = charger('tickets', { setTimeout: (fn, ms) => { suivi.attente?.(ms); fn(); } });
  const historique = Array.from({ length: nombre }, (_, i) => message(nombre - i));
  const transmettre = (destinataire) => async (charge) => {
    const fichier = charge.files[0];
    suivi.copies.push({ destinataire, html: fichier.attachment.toString('utf8') });
    if (!suivi[destinataire]) return erreur();
    const pieces = new Map();
    if (suivi[destinataire] !== 'sans fichier') {
      pieces.set(AUTRE, { id: AUTRE, name: fichier.name, size: fichier.attachment.length });
    }
    const recu = { id: destinataire === 'mp' ? MESSAGE : BOT, attachments: pieces };
    suivi.disponibles[destinataire] = structuredClone(recu);
    return { ...recu, fetch: async (force) => {
      suivi.relectures.push(destinataire);
      if (!force) return recu;
      const actuel = suivi.disponibles[destinataire];
      if (!actuel) throw new Error('message supprimé');
      return actuel;
    } };
  };
  const permissions = {
    cache: new Map(),
    set: async (liste) => {
      permissions.cache = new Map(liste.map(({ id, type, allow, deny }) => [
        id, { id, type, allow: { bitfield: allow }, deny: { bitfield: deny } },
      ]));
    },
  };
  permissions.set([
    { id: MESSAGE, type: 0, allow: 0n, deny: 1024n },
    { id: AUTRE, type: 0, allow: 3072n, deny: 0n },
    { id: ID, type: 1, allow: 3072n, deny: 0n },
    { id: BOT, type: 1, allow: 3072n, deny: 0n },
  ]);
  const salon = {
    id: 'ticket', type: 0, name: 'ticket-7', createdAt: new Date(), topic: 'gf-ticket|' + ID + '|support|7',
    guild: { id: MESSAGE }, permissionOverwrites: permissions, fetch: async () => salon,
    messages: { fetch: async ({ limit, before }) => {
      const debut = before ? historique.findIndex((m) => m.id === before) + 1 : 0;
      const page = historique.slice(debut, debut + limit);
      const lot = new Map(page.map((m) => [m.id, m]));
      lot.last = () => page.at(-1);
      return lot;
    } },
    send: async (texte) => {
      suivi.textes.push(texte.content || texte);
      const statut = message(historique.length + 1);
      historique.unshift(statut);
      return statut;
    },
    delete: async () => { suivi.suppressions++; },
  };
  const canal = {
    id: AUTRE, type: 0, isTextBased: () => true, send: transmettre('logs'),
    permissionsFor: (role) => ({ has: (droit) => role !== MESSAGE || droit !== 1024n }),
  };
  const interaction = {
    user: { id: ID, tag: 'Client' }, channel: salon, update: rien,
    guild: { id: MESSAGE, roles: { everyone: MESSAGE }, name: 'Serveur', channels: { fetch: async () => canal } },
    client: { user: { id: BOT }, users: { fetch: async () => ({ tag: 'Client', send: transmettre('mp') }) } },
  };
  const fermer = () => tickets.fermer(interaction, { salonLogs: AUTRE }, (s) => suivi.journal.push(s));
  return { suivi, historique, salon, canal, fermer, interaction, tickets };
}

for (const mp of [true, false]) {
  for (const logs of [true, false]) {
    test('ticket : livraison en MP ' + mp + ', au staff ' + logs, async () => {
      const { suivi, fermer } = ticket({ mp, logs });
      await fermer();
      assert.deepEqual(suivi.copies.map((c) => c.destinataire).sort(), ['logs', 'mp']);
      for (const copie of suivi.copies) assert.match(copie.html, /Demande témoin 1\./);
      assert.equal(suivi.suppressions, mp || logs ? 1 : 0);
      if (!logs) assert.doesNotMatch(suivi.textes.join(' '), /reste au staff/);
      if (!mp && !logs) {
        assert.match(suivi.textes.join(' '), /conservé.*réessayer/i);
        assert.match(suivi.journal.join(' '), /refusé/);
        suivi.logs = true;
        await fermer();
        assert.equal(suivi.suppressions, 1, 'la fermeture reste possible après résolution');
      }
    });
  }
}

test('ticket : copie unique retirée pendant les cinq secondes, droits restaurés et fermeture réessayable', async () => {
  const { suivi, fermer, salon } = ticket({ mp: false });
  const initiaux = structuredClone(salon.permissionOverwrites.cache);
  let delai;
  suivi.attente = (ms) => {
    delai = ms;
    delete suivi.disponibles.logs;
  };
  await fermer();
  assert.equal(delai, 5000);
  assert.equal(suivi.suppressions, 0);
  assert.deepEqual(suivi.relectures, ['logs']);
  assert.deepEqual(salon.permissionOverwrites.cache, initiaux);
  assert.match(suivi.textes.join(' '), /conservé.*réessayer/i);
  suivi.attente = null;
  await fermer();
  assert.equal(suivi.suppressions, 1);
});

test('ticket : une pièce remplacée à nom et taille identiques ne confirme pas la livraison', async () => {
  const { suivi, fermer } = ticket({ mp: false });
  suivi.attente = () => {
    const pieces = suivi.disponibles.logs.attachments;
    const ancienne = pieces.get(AUTRE);
    pieces.clear();
    pieces.set(ID, { ...ancienne, id: ID });
  };
  await fermer();
  assert.equal(suivi.suppressions, 0);
  suivi.attente = () => { suivi.disponibles.logs.id = ID; };
  await fermer();
  assert.equal(suivi.suppressions, 0);
});

test('ticket : si le MP a disparu mais que le staff a toujours la pièce, la fermeture aboutit', async () => {
  const { suivi, fermer } = ticket();
  suivi.attente = () => { suivi.disponibles.mp.attachments.clear(); };
  await fermer();
  assert.equal(suivi.suppressions, 1);
  assert.ok(suivi.relectures.includes('logs'));
});

test('ticket : envoi sans pièce jointe, mauvais salon de logs ou accès impossible', async () => {
  const { suivi, fermer, canal, salon, interaction } = ticket({ mp: 'sans fichier', logs: false });
  await fermer();
  assert.equal(suivi.suppressions, 0, 'le texte seul ne vaut pas une copie');
  suivi.logs = true;
  canal.id = salon.id;
  await fermer();
  assert.equal(suivi.suppressions, 0, 'un fichier dans le ticket ne survit pas à sa suppression');
  interaction.client.users.fetch = erreur;
  interaction.guild.channels.fetch = erreur;
  await fermer();
  assert.equal(suivi.suppressions, 0);
});

test('ticket : aucune suppression si un message est arrivé pendant la livraison', async () => {
  const { suivi, historique, fermer, canal } = ticket();
  const envoyer = canal.send;
  canal.send = async (charge) => {
    historique.unshift(message(2));
    return envoyer(charge);
  };
  await fermer();
  assert.equal(suivi.suppressions, 0);
  assert.match(suivi.textes.join(' '), /conservé/);
  canal.send = envoyer;
  await fermer();
  assert.equal(suivi.suppressions, 1);
  assert.match(suivi.copies.at(-1).html, /Demande témoin 2\./);
});

test('ticket : gel des écritures de tous les participants pendant la dernière lecture, restauration sur échec', async () => {
  const { salon, fermer } = ticket();
  const permissions = salon.permissionOverwrites;
  const initiaux = structuredClone(permissions.cache);
  let pendant;
  salon.delete = async () => { pendant = structuredClone(permissions.cache); return erreur(); };
  await fermer();
  assert.equal(pendant.get(MESSAGE).deny.bitfield, 3072n, 'le rôle par défaut ne doit rien pouvoir écrire');
  for (const id of [AUTRE, ID]) {
    assert.equal(pendant.get(id).allow.bitfield, 1024n, 'accès en lecture préservé');
    assert.equal(pendant.get(id).deny.bitfield, 2048n, 'écriture interdite');
  }
  assert.deepEqual(pendant.get(BOT), initiaux.get(BOT));
  assert.deepEqual(permissions.cache, initiaux);
});

test('ticket : aucun effacement si le verrouillage est refusé ou si un ancien message est édité', async () => {
  const { salon, fermer, suivi, historique } = ticket({ nombre: 130 });
  const changer = salon.permissionOverwrites.set;
  salon.permissionOverwrites.set = erreur;
  await fermer();
  assert.equal(suivi.suppressions, 0);
  salon.permissionOverwrites.set = async (liste) => {
    historique.at(-1).editedTimestamp = Date.now();
    return changer(liste);
  };
  await fermer();
  assert.equal(suivi.suppressions, 0);
});

test('ticket : à 5 000 messages le plus ancien est inclus, à 5 001 le salon est conservé', async () => {
  const ok = ticket({ nombre: 5000 });
  await ok.fermer();
  assert.equal(ok.suivi.suppressions, 1);
  assert.match(ok.suivi.copies[0].html, /Demande témoin 1\.[\s\S]*Demande témoin 5000\./);
  for (const nombre of [0, 5001]) {
    const incomplet = ticket({ nombre });
    await incomplet.fermer();
    assert.equal(incomplet.suivi.suppressions, 0);
    assert.equal(incomplet.suivi.copies.length, 0);
    assert.match(incomplet.suivi.textes.join(' '), /conservé/);
  }
});

test('ticket : double clic, lecture ou suppression refusée, verrou libéré pour réessayer', async () => {
  const { suivi, fermer, salon, interaction } = ticket();
  const lire = salon.messages.fetch;
  salon.messages.fetch = erreur;
  await fermer();
  assert.equal(suivi.suppressions, 0);
  assert.equal(suivi.copies.length, 0);
  salon.messages.fetch = lire;
  const supprimer = salon.delete;
  salon.delete = erreur;
  await fermer();
  assert.match(suivi.journal.join(' '), /refusé/);
  salon.delete = supprimer;
  interaction.reply = async (m) => { suivi.textes.push(m.content); };
  await Promise.all([fermer(), fermer()]);
  assert.equal(suivi.suppressions, 1);
  assert.match(suivi.textes.join(' '), /déjà en cours/);
});

function staffTicket(t, action) {
  const reponses = [];
  const membre = { displayName: 'Staff', roles: { cache: new Set([AUTRE]) } };
  const i = {
    ...t.interaction, user: { id: AUTRE, tag: 'Staff' }, member: membre,
    message: { components: [], delete: async () => { t.suivi.annule = true; } },
    update: async () => { t.suivi.bouton = true; },
    deferUpdate: rien,
    reply: async (r) => { reponses.push(r); },
    options: { getSubcommand: () => 'ajouter', getUser: () => ({ id: BOT }) },
  };
  t.salon.permissionOverwrites.edit = async () => { t.suivi.modifie = true; };
  return { i, reponses, agir: () => t.tickets[action](i, { roleStaff: AUTRE }, rien) };
}

for (const action of ['prendre', 'demanderFermeture', 'annulerFermeture', 'commande']) {
  test('ticket : aucune écriture de ' + action + ' entre la relecture et la suppression', async () => {
    const t = ticket(), acteur = staffTicket(t, action);
    const supprimer = t.salon.delete;
    t.salon.delete = async () => {
      await acteur.agir();
      return supprimer();
    };
    await t.fermer();
    assert.equal(t.suivi.suppressions, 1);
    assert.deepEqual(t.suivi.textes, []);
    assert.equal(t.suivi.bouton, undefined);
    assert.equal(t.suivi.annule, undefined);
    assert.equal(t.suivi.modifie, undefined);
    assert.equal(acteur.reponses.length, 1);
    assert.equal(acteur.reponses[0].flags, 64);
    assert.match(acteur.reponses[0].content, /fermeture/i);
  });
}

test('ticket : une prise en cours bloque uniquement son salon, puis la fermeture copie son annonce', async () => {
  const t = ticket(), staff = staffTicket(t, 'prendre');
  const autre = { ...t.salon, id: 'ticket-2', send: rien };
  let reprendre;
  staff.i.update = () => new Promise((ok) => { reprendre = ok; });
  t.interaction.reply = async (reponse) => { t.suivi.refus = reponse; };
  const prise = staff.agir();
  await t.fermer();
  await t.tickets.prendre({ ...staff.i, channel: autre, update: rien }, { roleStaff: AUTRE });
  reprendre();
  await prise;
  assert.equal(t.suivi.suppressions, 0);
  assert.equal(t.suivi.copies.length, 0);
  assert.equal(t.suivi.refus.flags, 64);
  assert.deepEqual(staff.reponses, []);
  await t.fermer();
  assert.equal(t.suivi.suppressions, 1);
  assert.match(t.suivi.copies[0].html, /Demande témoin 2\./);
});

test('ticket : une prise refusée libère le salon pour la fermeture', async () => {
  const t = ticket(), staff = staffTicket(t, 'prendre');
  staff.i.update = erreur;
  await assert.rejects(staff.agir(), /refusé/);
  await t.fermer();
  assert.equal(t.suivi.suppressions, 1);
});

for (const mp of [false, true]) {
  for (const destination of ['ticket', 'fil du ticket', 'fil du même ticket', 'parent inaccessible', 'public']) {
    test('ticket : aucun envoi au salon ' + destination + ', MP ' + mp, async () => {
      const t = ticket({ mp });
      const parent = { ...t.canal, id: 'canal-parent', type: 0, topic: 'gf-ticket|623456789012345678|support|8' };
      if (destination === 'ticket') {
        Object.assign(t.canal, { type: 0, topic: parent.topic });
      } else if (destination === 'public') {
        t.canal.permissionsFor = () => ({ has: () => true });
      } else {
        t.canal.isThread = () => true;
        t.canal.parentId = destination === 'fil du même ticket' ? t.salon.id : parent.id;
        t.interaction.guild.channels.fetch = async (id) => {
          if (id === AUTRE) return t.canal;
          if (destination === 'parent inaccessible') throw new Error('inaccessible');
          return id === parent.id ? parent : t.salon;
        };
      }
      await t.fermer();
      assert.deepEqual(t.suivi.copies.map((s) => s.destinataire), ['mp']);
      assert.equal(t.suivi.suppressions, mp ? 1 : 0);
    });
  }
}

test('ticket : le fil du journal privé du staff reste une destination valide', async () => {
  const t = ticket({ mp: false });
  const parent = { ...t.canal, id: 'canal-parent', type: 0, topic: 'Archives du staff' };
  t.canal.isThread = () => true;
  t.canal.parentId = parent.id;
  t.interaction.guild.channels.fetch = async (id) => id === parent.id ? parent : t.canal;
  await t.fermer();
  assert.equal(t.suivi.suppressions, 1);
  assert.deepEqual(t.suivi.relectures, ['logs']);
});
