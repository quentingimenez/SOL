'use strict';
// Modération : /tempmute, /unmute, /clear, et règlement validé par la coche ✅
// (rôle Membre donné à la coche, retiré quand on l'enlève).

const { MessageFlags } = require('discord.js');
const M = require('./lib/moderation');
const duree = require('./lib/duree');
const embeds = require('./lib/embeds');
const stockage = require('./lib/stockage');

async function journaliser(client, reglages, texte) {
  const logs = await client.channels.fetch(reglages.salonLogs).catch(() => null);
  if (logs && logs.isTextBased()) {
    await logs.send({ embeds: [{ color: reglages.couleur, description: texte }], allowedMentions: { parse: [] } }).catch(() => {});
  }
}

function rangSuffisant(interaction, membre) {
  return M.peutModerer(
    { position: interaction.member.roles.highest.position, proprietaire: interaction.guild.ownerId === interaction.user.id },
    { position: membre.roles.highest.position },
  );
}

async function tempmute(interaction, reglages, journal) {
  const membre = interaction.options.getMember('membre');
  const ms = M.dureeMute(interaction.options.getString('duree', true));
  const raison = interaction.options.getString('raison') || 'Aucune raison donnée';
  if (!membre) return interaction.reply({ content: 'Membre introuvable sur le serveur.', flags: MessageFlags.Ephemeral });
  if (!ms) return interaction.reply({ content: 'Durée invalide : 10m, 2h, 1j… (28 jours au plus).', flags: MessageFlags.Ephemeral });
  if (membre.id === interaction.user.id) return interaction.reply({ content: 'Tu ne peux pas te mute toi-même.', flags: MessageFlags.Ephemeral });
  if (!rangSuffisant(interaction, membre)) {
    return interaction.reply({ content: 'Tu ne peux mute que des membres dont le rôle est en dessous du tien.', flags: MessageFlags.Ephemeral });
  }
  if (!membre.moderatable) {
    return interaction.reply({ content: 'Je ne peux pas mute ce membre (rôle au-dessus du mien ou administrateur).', flags: MessageFlags.Ephemeral });
  }
  await membre.timeout(ms, `${raison} (par ${interaction.user.tag})`);
  journal(`tempmute de ${membre.user.tag} pour ${duree.afficher(ms)} par ${interaction.user.tag}`);
  await journaliser(interaction.client, reglages,
    `🔇 <@${membre.id}> mute **${duree.afficher(ms)}** par <@${interaction.user.id}>\nRaison : ${raison}`);
  return interaction.reply({ content: `🔇 <@${membre.id}> est mute pour **${duree.afficher(ms)}**. Raison : ${raison}`, allowedMentions: { parse: [] } });
}

async function unmute(interaction, reglages, journal) {
  const membre = interaction.options.getMember('membre');
  if (!membre) return interaction.reply({ content: 'Membre introuvable sur le serveur.', flags: MessageFlags.Ephemeral });
  if (!membre.isCommunicationDisabled()) return interaction.reply({ content: 'Ce membre n\'est pas mute.', flags: MessageFlags.Ephemeral });
  if (!rangSuffisant(interaction, membre)) {
    return interaction.reply({ content: 'Tu ne peux unmute que des membres dont le rôle est en dessous du tien.', flags: MessageFlags.Ephemeral });
  }
  if (!membre.moderatable) return interaction.reply({ content: 'Je ne peux pas modifier ce membre.', flags: MessageFlags.Ephemeral });
  await membre.timeout(null, `Unmute par ${interaction.user.tag}`);
  journal(`unmute de ${membre.user.tag} par ${interaction.user.tag}`);
  await journaliser(interaction.client, reglages, `🔊 <@${membre.id}> unmute par <@${interaction.user.id}>`);
  return interaction.reply({ content: `🔊 <@${membre.id}> n'est plus mute.`, allowedMentions: { parse: [] } });
}

async function clear(interaction, reglages, journal) {
  const n = M.nombreClear(interaction.options.getInteger('nombre', true));
  if (!n) return interaction.reply({ content: 'Nombre entre 1 et 100.', flags: MessageFlags.Ephemeral });
  await interaction.deferReply({ flags: MessageFlags.Ephemeral });
  // true : ignore les messages de plus de 14 jours (refusés par Discord en masse).
  const supprimes = await interaction.channel.bulkDelete(n, true);
  journal(`clear de ${supprimes.size} message(s) dans #${interaction.channel.name} par ${interaction.user.tag}`);
  await journaliser(interaction.client, reglages,
    `🧹 ${supprimes.size} message(s) supprimé(s) dans <#${interaction.channel.id}> par <@${interaction.user.id}>`);
  return interaction.editReply(`🧹 ${supprimes.size} message(s) supprimé(s).`);
}

async function publierReglement(interaction, etat, reglages, journal) {
  if (!reglages.roleMembre) {
    return interaction.reply({ content: 'DISCORD_MEMBER_ROLE_ID n\'est pas configuré.', flags: MessageFlags.Ephemeral });
  }
  const message = await interaction.channel.send(embeds.reglement(reglages));
  try {
    await message.react(M.COCHE);
    stockage.modifier(etat, etat.donnees, 'reglementMessage', message.id);
  } catch (e) {
    await message.delete().catch((err) => journal(`règlement inactif à retirer (${message.id}) : ${err.message}`));
    throw e;
  }
  journal(`règlement publié dans #${interaction.channel.name} (message ${message.id})`);
  return interaction.reply({ content: 'Règlement publié. La coche ✅ donne le rôle Membre.', flags: MessageFlags.Ephemeral });
}

// Réaction ajoutée ou retirée : `ajout` vaut true pour donner le rôle.
async function reaction(reac, utilisateur, ajout, etat, reglages, journal) {
  if (utilisateur.bot || !reglages.roleMembre) return;
  if (reac.partial) {
    // L’identifiant suffit à écarter les autres messages avant la requête.
    const id = reac.message?.id;
    const reglement = etat.donnees?.reglementMessage;
    if (id && reglement && id !== reglement) return;
    await reac.fetch().catch(() => null);
  }
  if (!M.valideReglement(etat.donnees, reac.message.id, reac.emoji.name)) return;
  const guilde = reac.message.guild;
  if (!guilde || guilde.id !== reglages.guilde) return;
  const membre = await guilde.members.fetch(utilisateur.id).catch(() => null);
  if (!membre) return;
  try {
    if (ajout) await membre.roles.add(reglages.roleMembre, 'Règlement accepté');
    else await membre.roles.remove(reglages.roleMembre, 'Règlement retiré');
  } catch (e) {
    journal(`rôle Membre non ${ajout ? 'donné' : 'retiré'} à ${utilisateur.tag} : ${e.message}`);
  }
}

module.exports = { tempmute, unmute, clear, publierReglement, reaction };
