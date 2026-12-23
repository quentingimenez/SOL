'use strict';
// Giveaways : lancement, participation par bouton, fin automatique, reroll.

const { MessageFlags, PermissionFlagsBits } = require('discord.js');
const G = require('./lib/giveaway');
const duree = require('./lib/duree');
const embeds = require('./lib/embeds');
const stockage = require('./lib/stockage');

const GARDE_MS = 30 * 86_400_000; // après publication uniquement
const enCours = new WeakMap(); // une seule publication par concours, commande et minuteur confondus
const actualisations = new WeakMap(); // compteurs dont la mise à jour est encore en transit

async function lancer(interaction, etat, reglages, journal) {
  const ms = duree.lire(interaction.options.getString('duree', true));
  if (!ms) {
    return interaction.reply({ content: 'Durée invalide : 30m, 2h, 1j, 1h30m… (10 s à 30 jours).', flags: MessageFlags.Ephemeral });
  }
  const salon = interaction.options.getChannel('salon') || interaction.channel;
  let g;
  try {
    g = G.creer({
      id: 'en-attente',
      salonId: salon.id,
      hoteId: interaction.user.id,
      prix: interaction.options.getString('prix', true),
      gagnants: interaction.options.getInteger('gagnants') || 1,
      finA: Date.now() + ms,
    });
  } catch (e) {
    return interaction.reply({ content: `Giveaway refusé : ${e.message}.`, flags: MessageFlags.Ephemeral });
  }
  const message = await salon.send(embeds.giveaway(g, reglages));
  g.id = message.id;
  try {
    stockage.modifier(etat, etat.donnees, 'giveaways', [...etat.donnees.giveaways, g]);
  } catch (e) {
    await message.delete().catch((err) => journal(`giveaway inactif à retirer (${message.id}) : ${err.message}`));
    throw e;
  }
  journal(`giveaway « ${g.prix} » lancé par ${interaction.user.tag} pour ${duree.afficher(ms)}`);
  return interaction.reply({ content: `🎉 Giveaway lancé dans <#${salon.id}> pour ${duree.afficher(ms)}.`, flags: MessageFlags.Ephemeral });
}

async function participer(interaction, etat, reglages) {
  const g = etat.donnees.giveaways.find((x) => x.id === interaction.message.id);
  if (!g) return interaction.reply({ content: 'Ce giveaway n\'existe plus.', flags: MessageFlags.Ephemeral });
  const candidature = { ...g, participants: [...g.participants] };
  const inscrit = G.basculer(candidature, interaction.user.id);
  if (inscrit === null) return interaction.reply({ content: 'Ce giveaway est terminé.', flags: MessageFlags.Ephemeral });
  stockage.modifier(etat, g, 'participants', candidature.participants);
  if (!actualisations.has(g)) actualisations.set(g, new Set());
  const compteur = interaction.update(embeds.giveaway(g, reglages));
  actualisations.get(g).add(compteur);
  try {
    await compteur;
  } finally {
    actualisations.get(g).delete(compteur);
  }
  return interaction.followUp({
    content: inscrit ? '🎉 Tu participes au giveaway, bonne chance !' : 'Tu ne participes plus à ce giveaway.',
    flags: MessageFlags.Ephemeral,
  });
}

function texteAnnonce(g, p) {
  const noms = p.mentions.map((id) => `<@${id}>`).join(', ');
  if (p.reroll) return `🔁 Nouveau tirage : ${noms} gagne(nt) **${g.prix}** !`;
  if (!noms) return `Le giveaway **${g.prix}** est terminé sans participant.`;
  return `🎉 Félicitations ${noms} ! Vous gagnez **${g.prix}**. Ouvrez un ticket pour récupérer votre lot.`;
}

// Discord peut avoir reçu le message avant une coupure ou un arrêt du bot.
// Au-delà de la courte déduplication par nonce, retrouver la référence du
// tirage dans les messages du bot depuis le début de la tentative précédente.
async function dejaAnnonce(salon, botId, apres, reference) {
  let before;
  for (;;) {
    const lot = await salon.messages.fetch({ limit: 100, cache: false, before });
    const messages = [...lot.values()];
    if (messages.some((m) => m.author?.id === botId && m.content?.endsWith(reference))) return true;
    if (messages.length < 100) return false;
    const dernier = messages.at(-1).id;
    if (BigInt(dernier) <= BigInt(apres)) return false;
    if (dernier === before) throw new Error('lecture des annonces incomplète');
    before = dernier;
  }
}

async function annoncer(client, salon, g, p, etat) {
  const reference = `\n-# Tirage ${p.nonce}`;
  if (p.apres) {
    // Sans ce droit Discord peut rendre une liste vide, y compris si l'envoi a abouti.
    if (!salon.permissionsFor(client.user)?.has(PermissionFlagsBits.ReadMessageHistory)) {
      throw new Error('impossible de relire les annonces, vérifier le droit de lecture de l’historique');
    }
    if (await dejaAnnonce(salon, client.user.id, p.apres, reference)) return;
  }
  p.apres = salon.lastMessageId || g.id;
  etat.sauver();
  const envoi = await salon.send({
    content: texteAnnonce(g, p) + reference,
    nonce: p.nonce, enforceNonce: true,
    allowedMentions: { users: p.mentions },
    reply: { messageReference: g.id, failIfNotExists: false },
  });
  if (!envoi?.id) throw new Error('envoi non confirmé');
}

async function publier(client, g, etat, reglages, journal) {
  const p = g.publication;
  // Aucun effet Discord avant sauvegarde du tirage. Une panne disque conserve
  // le même tirage en mémoire pour que le prochain passage le sauvegarde.
  etat.sauver();
  const salon = await client.channels.fetch(g.salonId);
  if (!salon) throw new Error('salon indisponible');
  if (p.edition) {
    try {
      // Une mise à jour du compteur déjà partie ne doit pas réactiver le bouton.
      if (actualisations.has(g)) await Promise.allSettled(actualisations.get(g));
      const message = await salon.messages.fetch(g.id);
      if (message) await message.edit(embeds.giveaway(g, reglages));
      else journal(`giveaway ${g.id} : message initial supprimé`);
      p.edition = false;
    } catch (e) {
      if (e.code === 10008) p.edition = false; // Discord « Unknown Message »
      journal(`mise à jour du giveaway ${g.id} : ${e.message}`);
    }
  }
  if (p.annonce) {
    try {
      await annoncer(client, salon, g, p, etat);
      p.annonce = false;
    } catch (e) {
      journal(`annonce du giveaway ${g.id} en attente : ${e.message}`);
    }
  }
  if (!p.annonce && !p.edition) delete g.publication;
  try {
    etat.sauver();
  } catch (e) {
    g.publication = p;
    throw e;
  }
  return !g.publication;
}

function finir(client, g, etat, reglages, journal) {
  if (enCours.has(g)) return enCours.get(g);
  if (!g.fini) {
    g.fini = true;
    g.finA = Math.min(g.finA, Date.now());
    g.gagnantsTires = G.tirer(g.participants, g.gagnants);
    g.publication = { nonce: g.id, reroll: false, mentions: g.gagnantsTires, annonce: true, edition: true };
    journal(`giveaway ${g.id} : ${g.gagnantsTires.length} gagnant(s) sur ${g.participants.length}`);
  }
  if (!g.publication) return Promise.resolve(true);
  const action = publier(client, g, etat, reglages, journal)
    .catch((e) => {
      journal(`publication du giveaway ${g.id} en attente : ${e.message}`);
      return false;
    })
    .finally(() => enCours.delete(g));
  enCours.set(g, action);
  return action;
}

async function terminer(interaction, etat, reglages, journal) {
  const g = etat.donnees.giveaways.find((x) => x.id === interaction.options.getString('message', true).trim());
  if (!g || (g.fini && !g.publication)) {
    return interaction.reply({ content: 'Giveaway introuvable ou déjà terminé.', flags: MessageFlags.Ephemeral });
  }
  await interaction.deferReply({ flags: MessageFlags.Ephemeral });
  const publie = await finir(interaction.client, g, etat, reglages, journal);
  return interaction.editReply(publie ? 'Giveaway terminé.' : 'Publication en attente. Le bot réessaiera automatiquement.');
}

async function reroll(interaction, etat, reglages, journal) {
  await interaction.deferReply({ flags: MessageFlags.Ephemeral });
  const g = etat.donnees.giveaways.find((x) => x.id === interaction.options.getString('message', true).trim());
  if (!g || !g.fini) return interaction.editReply('Giveaway introuvable ou encore en cours.');
  if (g.publication || enCours.has(g)) return interaction.editReply('Publication du tirage précédent en attente.');
  const restants = g.participants.filter((id) => !g.gagnantsTires.includes(id));
  const nouveaux = G.tirer(restants, interaction.options.getInteger('gagnants') || 1);
  if (!nouveaux.length) return interaction.editReply('Plus aucun participant à tirer.');
  g.gagnantsTires = [...g.gagnantsTires, ...nouveaux];
  g.publication = { nonce: interaction.id, reroll: true, mentions: nouveaux, annonce: true, edition: true };
  journal(`reroll du giveaway « ${g.prix} » par ${interaction.user.tag}`);
  const publie = await finir(interaction.client, g, etat, reglages, journal);
  return interaction.editReply(publie ? 'Nouveau tirage publié.' : 'Publication en attente. Le bot réessaiera automatiquement.');
}

function surveiller(client, etat, reglages, journal) {
  const verifier = async () => {
    const maintenant = Date.now();
    for (const g of G.echus(etat.donnees.giveaways, maintenant)) {
      await finir(client, g, etat, reglages, journal);
    }
    const liste = etat.donnees.giveaways;
    const aGarder = liste.filter((g) => !g.fini || g.publication || maintenant - g.finA < GARDE_MS);
    if (liste.length !== aGarder.length) {
      stockage.modifier(etat, etat.donnees, 'giveaways', aGarder);
    }
  };
  const proteger = () => verifier().catch((e) => journal(`suivi des giveaways : ${e.message}`));
  proteger();
  return setInterval(proteger, 10_000);
}

module.exports = { lancer, participer, terminer, reroll, surveiller };
