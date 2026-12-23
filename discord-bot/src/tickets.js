'use strict';
// Tickets : ouverture par le menu du panneau, salon privé, prise en charge,
// fermeture avec transcript HTML envoyé en MP au joueur et au salon de logs.

const { ChannelType, PermissionFlagsBits: P, MessageFlags } = require('discord.js');
const T = require('./lib/tickets');
const embeds = require('./lib/embeds');
const transcript = require('./lib/transcript');
const stockage = require('./lib/stockage');

const MAX_MESSAGES = 5000;
// Verrous en mémoire : double clic ou double confirmation ne créent ni deux
// salons ni deux transcripts.
const ouvertures = new Set();   // 'utilisateur:catégorie'
const enCours = new Map();     // salon → action en attente

// Une autre commande peut finir d'écrire après la relecture du transcript.
// Prendre le verrou avant le premier await, quelle que soit l'action du staff.
function exclusive(action) {
  return async (interaction, ...args) => {
    const id = interaction.channel?.id;
    if (!id) return action(interaction, ...args);
    if (enCours.has(id)) {
      const content = enCours.get(id) === fermer
        ? 'Ce ticket est déjà en cours de fermeture.'
        : 'Une action est déjà en cours sur ce ticket. Réessaie dans un instant.';
      return interaction.reply({ content, flags: MessageFlags.Ephemeral });
    }
    enCours.set(id, action);
    try {
      return await action(interaction, ...args);
    } finally {
      enCours.delete(id);
    }
  };
}

const DROITS_JOUEUR = [P.ViewChannel, P.SendMessages, P.ReadMessageHistory, P.AttachFiles, P.EmbedLinks];

function estStaff(membre, reglages) {
  return membre.roles.cache.has(reglages.roleStaff) || membre.permissions.has(P.ManageGuild);
}

function ticketDe(salon) {
  return salon && salon.type === ChannelType.GuildText ? T.lireSujet(salon.topic) : null;
}

async function ouvrir(interaction, etat, reglages, journal) {
  const categorie = T.categorie(interaction.values[0]);
  await interaction.deferReply({ flags: MessageFlags.Ephemeral });
  // Remet le menu à zéro pour qu'on puisse rechoisir la même catégorie.
  await interaction.message.edit(embeds.panneauTickets(reglages)).catch(() => {});
  if (!categorie) return interaction.editReply('Catégorie inconnue.');

  const verrou = `${interaction.user.id}:${categorie.id}`;
  if (ouvertures.has(verrou)) return interaction.editReply('Ton ticket est en cours de création…');
  ouvertures.add(verrou);
  try {
    return await creerTicket(interaction, categorie, etat, reglages, journal);
  } finally {
    ouvertures.delete(verrou);
  }
}

async function creerTicket(interaction, categorie, etat, reglages, journal) {
  const guilde = interaction.guild;
  const existant = guilde.channels.cache.find((s) => {
    const t = ticketDe(s);
    return t && t.proprietaire === interaction.user.id && t.categorie === categorie.id;
  });
  if (existant) return interaction.editReply(`Tu as déjà un ticket ouvert ici : <#${existant.id}>`);

  const numero = etat.donnees.compteur + 1;
  stockage.modifier(etat, etat.donnees, 'compteur', numero);

  let salon;
  try {
    salon = await guilde.channels.create({
      name: T.nomSalon(numero, interaction.member.displayName),
      type: ChannelType.GuildText,
      parent: reglages.categorieTickets,
      topic: T.sujet({ proprietaire: interaction.user.id, categorie: categorie.id, numero }),
      permissionOverwrites: [
        { id: guilde.roles.everyone.id, deny: [P.ViewChannel] },
        { id: interaction.user.id, allow: DROITS_JOUEUR },
        { id: reglages.roleStaff, allow: [...DROITS_JOUEUR, P.ManageMessages] },
        { id: interaction.client.user.id, allow: [...DROITS_JOUEUR, P.ManageChannels, P.ManageMessages] },
      ],
    });
  } catch (e) {
    journal(`création du ticket impossible : ${e.message}`);
    return interaction.editReply('Impossible de créer le ticket. Préviens un membre du staff.');
  }
  await salon.send(embeds.accueilTicket({
    categorie, proprietaire: interaction.user.id, numero, staffRole: reglages.roleStaff, reglages,
  }));
  journal(`ticket #${numero} (${categorie.id}) ouvert par ${interaction.user.tag}`);
  return interaction.editReply(`Ton ticket est ouvert : <#${salon.id}>`);
}

async function prendre(interaction, reglages) {
  if (!estStaff(interaction.member, reglages)) {
    return interaction.reply({ content: 'Réservé au staff.', flags: MessageFlags.Ephemeral });
  }
  const composants = interaction.message.components.map((rangee) => ({
    type: 1,
    components: rangee.components.map((c) => ({
      ...c.toJSON(), ...(c.customId === 'ticket:prendre' ? { disabled: true, label: `Pris par ${interaction.member.displayName}`.slice(0, 80) } : {}),
    })),
  }));
  await interaction.update({ components: composants });
  return interaction.channel.send({
    embeds: [{ color: reglages.couleur, description: `🙋 Ticket pris en charge par <@${interaction.user.id}>.` }],
    allowedMentions: { parse: [] },
  });
}

async function demanderFermeture(interaction, reglages) {
  const t = ticketDe(interaction.channel);
  if (!t) return interaction.reply({ content: 'Ce salon n\'est pas un ticket.', flags: MessageFlags.Ephemeral });
  if (t.proprietaire !== interaction.user.id && !estStaff(interaction.member, reglages)) {
    return interaction.reply({ content: 'Seuls l\'auteur du ticket et le staff peuvent le fermer.', flags: MessageFlags.Ephemeral });
  }
  return interaction.reply(embeds.confirmerFermeture());
}

async function toutLire(salon) {
  const messages = [];
  let avant;
  for (;;) {
    // À la limite, demander encore un message pour distinguer 5 000 de 5 001.
    const limit = Math.min(100, MAX_MESSAGES + 1 - messages.length);
    const lot = await salon.messages.fetch({ limit, cache: false, ...(avant ? { before: avant } : {}) });
    messages.push(...lot.values());
    if (messages.length > MAX_MESSAGES) throw new Error('historique supérieur à 5 000 messages');
    if (lot.size < limit) break;
    avant = lot.last().id;
  }
  // Le ticket contient au moins le message de confirmation. Une liste vide
  // peut notamment indiquer que le bot ne peut plus lire l'historique.
  if (!messages.length) throw new Error('historique inaccessible');
  return messages.reverse();
}

async function verifierHistorique(salon, version) {
  const actuel = await toutLire(salon);
  if (actuel.length !== version.length || actuel.some((m, i) =>
    m.id !== version[i].id || m.editedTimestamp !== version[i].edition)) {
    throw new Error('historique modifié pendant la fermeture');
  }
  // La pagination peut être longue. Contrôler aussi les arrivées depuis sa première page.
  if (actuel.length >= 100) {
    const dernier = await salon.messages.fetch({ limit: 1, cache: false });
    if (!dernier.has(version.at(-1).id)) throw new Error('nouveau message pendant la relecture');
  }
}

function droits(salon) {
  return [...salon.permissionOverwrites.cache.values()].map(({ id, type, allow, deny }) => ({
    id, type, allow: allow.bitfield, deny: deny.bitfield,
  }));
}

async function verifierLivraison(copies, journal) {
  for (const copie of copies) {
    try {
      // Relire le message par son identifiant, sans utiliser le cache du bot.
      const message = await copie.envoi.fetch(true);
      const piece = message.attachments.get(copie.pieceId);
      if (message.id === copie.messageId && piece?.id === copie.pieceId
          && piece.name === copie.nom && piece.size === copie.taille) return;
      journal(`${copie.description} : pièce jointe retirée ou remplacée`);
    } catch (e) {
      journal(`${copie.description} : relecture impossible (${e.message})`);
    }
  }
  throw new Error('aucune copie du transcript encore disponible');
}

async function supprimer(interaction, sujet, { version, copies }, journal) {
  const salon = await interaction.channel.fetch(true);
  if (salon.topic !== sujet) throw new Error('sujet du ticket modifié');
  const avant = droits(salon);
  if (!avant.some((d) => d.id === salon.guild.id)) throw new Error('droits du ticket incomplets');
  const ecriture = P.SendMessages;
  const bot = interaction.client.user.id;
  const lectureSeule = avant.map((d) => d.id === bot ? d : {
    ...d, allow: d.allow & ~ecriture, deny: d.deny | ecriture,
  });
  try {
    await salon.permissionOverwrites.set(lectureSeule, 'Vérification finale du transcript');
    await verifierHistorique(salon, version);
    await verifierLivraison(copies, journal);
    await salon.delete(`Ticket fermé par ${interaction.user.tag}`);
  } catch (e) {
    try {
      // Relire pour ne pas annuler d'éventuels changements de visibilité du staff.
      const actuel = await salon.fetch(true);
      const initiaux = new Map(avant.map((d) => [d.id, d]));
      let retablir = false;
      const reprise = droits(actuel).map((d) => {
        const ancien = initiaux.get(d.id);
        if (d.id === bot || !ancien || (ancien.deny & ecriture) || !(d.deny & ecriture)) return d;
        retablir = true;
        return { ...d, allow: d.allow | (ancien.allow & ecriture), deny: d.deny & ~ecriture };
      });
      if (retablir) await actuel.permissionOverwrites.set(reprise, 'Reprise du ticket');
    } catch (err) {
      journal(`vérifier les droits d'écriture de #${salon.name} : ${err.message}`);
    }
    throw e;
  }
}

async function fermer(interaction, reglages, journal) {
  const salon = interaction.channel;
  const t = ticketDe(salon);
  if (!t) return interaction.reply({ content: 'Ce salon n\'est pas un ticket.', flags: MessageFlags.Ephemeral });
  if (t.proprietaire !== interaction.user.id && !estStaff(interaction.member, reglages)) {
    return interaction.reply({ content: 'Seuls l\'auteur du ticket et le staff peuvent le fermer.', flags: MessageFlags.Ephemeral });
  }
  try {
    const sujet = salon.topic;
    await interaction.update({
      content: '🔒 Génération du transcript… Le salon sera supprimé 5 s après livraison si son historique reste inchangé.',
      components: [],
    });
    const archive = await archiver(interaction, salon, t, reglages, journal);
    await new Promise((resolve) => setTimeout(resolve, 5000));
    await supprimer(interaction, sujet, archive, journal);
    journal(`ticket #${t.numero} fermé par ${interaction.user.tag} (${archive.version.length} messages)`);
  } catch (e) {
    journal(`fermeture du ticket #${t.numero} interrompue : ${e.message}`);
    await salon.send('⚠️ Salon conservé. Le staff peut vérifier les journaux puis réessayer avec le bouton Fermer.');
  }
  return null;
}

async function annulerFermeture(interaction, reglages) {
  const t = ticketDe(interaction.channel);
  if (t && t.proprietaire !== interaction.user.id && !estStaff(interaction.member, reglages)) {
    return interaction.reply({ content: 'Seuls l\'auteur du ticket et le staff peuvent annuler.', flags: MessageFlags.Ephemeral });
  }
  await interaction.deferUpdate();
  return interaction.message.delete().catch(() => {});
}

async function transmettre(cible, fichier, resume, description, journal, content) {
  try {
    if (!cible) throw new Error('destinataire inaccessible');
    const envoi = await cible.send({
      content, allowedMentions: { parse: [] }, embeds: [resume], files: [fichier],
    });
    const piece = envoi?.attachments && [...envoi.attachments.values()].find((p) =>
      p.name === fichier.name && p.size === fichier.attachment.length);
    if (!envoi?.id || !piece?.id) throw new Error('pièce jointe non confirmée');
    return { envoi, messageId: envoi.id, pieceId: piece.id, nom: piece.name, taille: piece.size, description };
  } catch (e) {
    journal(`${description} : ${e.message}`);
    return null;
  }
}

// Le journal doit survivre au ticket et ne doit pas être un autre ticket.
// Un fil peut dépendre de l'un ou l'autre. Relire le parent avant tout envoi.
async function destinationStaff(guilde, salon, id) {
  const cible = await guilde.channels.fetch(id, { force: true });
  if (!cible?.isTextBased() || cible.id !== id || cible.id === salon.id
      || cible.parentId === salon.id || ticketDe(cible)) return null;
  let canal = cible;
  if (cible.isThread?.()) {
    if (!cible.parentId) return null;
    canal = await guilde.channels.fetch(cible.parentId, { force: true });
    if (!canal || canal.id !== cible.parentId || ticketDe(canal)) return null;
  }
  // En cas de doute sur la visibilité, conserver la possibilité de livrer en MP.
  const droitsPublics = canal.permissionsFor(guilde.roles.everyone);
  return droitsPublics?.has(P.ViewChannel) === false ? cible : null;
}

async function archiver(interaction, salon, t, reglages, journal) {
  const categorie = T.categorie(t.categorie);
  const messages = await toutLire(salon);
  const version = messages.map((m) => ({ id: m.id, edition: m.editedTimestamp }));
  const proprietaire = await interaction.client.users.fetch(t.proprietaire).catch(() => null);
  const html = transcript.rendre({
    serveur: interaction.guild.name,
    salon: salon.name,
    categorie: categorie.label,
    proprietaire: proprietaire ? proprietaire.tag : t.proprietaire,
    fermePar: interaction.user.tag,
    ouvertLe: salon.createdAt,
    fermeLe: new Date(),
    messages: messages.map((m) => ({
      auteur: { nom: m.member?.displayName || m.author.username, avatar: m.author.displayAvatarURL({ extension: 'png', size: 64 }), bot: m.author.bot },
      contenu: m.content,
      date: m.createdAt,
      pieces: [...m.attachments.values()].map((a) => ({ nom: a.name, url: a.url })),
      embeds: m.embeds.map((e) => ({ titre: e.title || '', description: e.description || '' })),
    })),
  });
  const fichier = { attachment: Buffer.from(html, 'utf8'), name: `transcript-${salon.name}.html` };
  const resume = embeds.ticketFerme({
    categorie, salon: salon.name, numero: t.numero, fermePar: `<@${interaction.user.id}>`, messages: messages.length, reglages,
  });

  const mp = await transmettre(proprietaire, fichier, resume, `ticket #${t.numero} en MP`, journal);
  const logs = await destinationStaff(interaction.guild, salon, reglages.salonLogs).catch(() => null);
  const staff = await transmettre(logs, fichier, resume, `ticket #${t.numero} au staff`, journal,
    `Ticket de <@${t.proprietaire}>${mp ? '' : ' · ⚠️ MP non confirmé'}`);
  if (!mp && !staff) throw new Error('aucune livraison du transcript confirmée');
  journal(`transcript #${t.numero} confirmé en MP : ${Boolean(mp)}, au staff : ${Boolean(staff)}`);
  return { version, copies: [mp, staff].filter(Boolean) };
}

async function commande(interaction, reglages, journal) {
  const sous = interaction.options.getSubcommand();
  const t = ticketDe(interaction.channel);
  if (!t) return interaction.reply({ content: 'À utiliser dans un salon de ticket.', flags: MessageFlags.Ephemeral });
  if (sous === 'fermer') return demanderFermeture(interaction, reglages);
  const membre = interaction.options.getUser('membre', true);
  if (sous === 'ajouter') {
    await interaction.channel.permissionOverwrites.edit(membre.id, {
      ViewChannel: true, SendMessages: true, ReadMessageHistory: true, AttachFiles: true, EmbedLinks: true,
    });
    journal(`${membre.tag} ajouté au ticket #${t.numero}`);
    return interaction.reply(`✅ <@${membre.id}> a été ajouté au ticket.`);
  }
  if (membre.id === t.proprietaire) {
    return interaction.reply({ content: 'Impossible de retirer l\'auteur du ticket.', flags: MessageFlags.Ephemeral });
  }
  await interaction.channel.permissionOverwrites.delete(membre.id);
  return interaction.reply(`➖ <@${membre.id}> a été retiré du ticket.`);
}

async function publierPanneau(interaction, reglages) {
  await interaction.channel.send(embeds.panneauTickets(reglages));
  return interaction.reply({ content: 'Panneau publié.', flags: MessageFlags.Ephemeral });
}

module.exports = {
  ouvrir, publierPanneau,
  prendre: exclusive(prendre),
  demanderFermeture: exclusive(demanderFermeture),
  fermer: exclusive(fermer),
  annulerFermeture: exclusive(annulerFermeture),
  commande: exclusive(commande),
};
