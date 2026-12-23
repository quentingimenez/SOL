'use strict';
// Message de bienvenue (et rôle d'arrivée facultatif).

const embeds = require('./lib/embeds');

async function accueillir(membre, reglages, journal) {
  if (membre.guild.id !== reglages.guilde || membre.user.bot) return;
  if (reglages.roleBienvenue) {
    await membre.roles.add(reglages.roleBienvenue, 'Rôle d\'arrivée').catch((e) => {
      journal(`rôle d'arrivée non donné à ${membre.user.tag} : ${e.message}`);
    });
  }
  return publier(membre, reglages, journal);
}

async function publier(membre, reglages, journal) {
  const salon = await membre.guild.channels.fetch(reglages.salonBienvenue).catch(() => null);
  if (!salon || !salon.isTextBased()) {
    journal('salon de bienvenue introuvable (DISCORD_WELCOME_CHANNEL_ID)');
    return false;
  }
  await salon.send(embeds.bienvenue({
    membre: {
      id: membre.id,
      nom: membre.displayName,
      avatar: membre.displayAvatarURL({ extension: 'png', size: 256 }),
    },
    serveur: {
      nom: membre.guild.name,
      membres: membre.guild.memberCount,
      icone: membre.guild.iconURL({ extension: 'png', size: 128 }),
    },
    reglages,
  }));
  return true;
}

module.exports = { accueillir, publier };
