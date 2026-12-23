'use strict';
// Bot Discord du serveur SOL PVP : bienvenue, tickets, giveaways.
// Configuration : variables d'environnement (docs/discord.md).

const fs = require('node:fs');
const path = require('node:path');
const { Client, Events, GatewayIntentBits, MessageFlags, Partials } = require('discord.js');
const config = require('./lib/config');
const stockage = require('./lib/stockage');
const { DEFINITIONS } = require('./commandes');
const bienvenue = require('./bienvenue');
const tickets = require('./tickets');
const giveaways = require('./giveaways');
const moderation = require('./moderation');

function journal(texte) {
  console.log(`[${new Date().toISOString()}] ${texte}`);
}

// Production : le jeton est un secret Docker (fichier), jamais une variable.
const env = { ...process.env };
if (env.DISCORD_BOT_TOKEN_FILE && !env.DISCORD_BOT_TOKEN) {
  try {
    env.DISCORD_BOT_TOKEN = fs.readFileSync(env.DISCORD_BOT_TOKEN_FILE, 'utf8').trim();
  } catch {
    journal(`secret illisible : ${env.DISCORD_BOT_TOKEN_FILE}`);
  }
}
delete process.env.DISCORD_BOT_TOKEN;

const { reglages, erreurs } = config.lire(env);
if (erreurs.length) {
  for (const e of erreurs) journal(`configuration : ${e}`);
  journal('arrêt : complète la configuration (docs/discord.md § Configuration)');
  process.exit(1);
}

const FICHIER_ETAT = path.join(env.DATA_DIR || path.join(__dirname, '..', 'data'), 'etat.json');
let etat;
try {
  etat = stockage.ouvrir(FICHIER_ETAT);
} catch (e) {
  journal(`arrêt : ${FICHIER_ETAT} non chargé (${e.message}). Vérifier la sauvegarde, voir docs/discord.md.`);
  process.exit(1);
}

const client = new Client({
  intents: [
    GatewayIntentBits.Guilds,
    GatewayIntentBits.GuildMembers,     // privilégié : arrivées (bienvenue)
    GatewayIntentBits.GuildMessages,
    GatewayIntentBits.MessageContent,   // privilégié : texte des transcripts
    GatewayIntentBits.GuildMessageReactions,  // coche du règlement
  ],
  // Le message du règlement n'est plus en cache après un redémarrage.
  partials: [Partials.Message, Partials.Channel, Partials.Reaction],
});

async function demarrer(c) {
  journal(`connecté en tant que ${c.user.tag}`);
  const guilde = await c.guilds.fetch(reglages.guilde).catch(() => null);
  if (!guilde) {
    journal(`le bot n'est pas sur le serveur Discord ${reglages.guilde} : invite-le (docs/discord.md)`);
    return;
  }
  giveaways.surveiller(c, etat, reglages, journal);
  await guilde.channels.fetch();
  await guilde.commands.set(DEFINITIONS);
  journal(`${DEFINITIONS.length} commandes enregistrées sur ${guilde.name}`);
}

client.once(Events.ClientReady, (c) => {
  demarrer(c).catch((e) => journal(`démarrage incomplet (scope applications.commands ?) : ${e.message}`));
});

for (const [evenement, ajout] of [[Events.MessageReactionAdd, true], [Events.MessageReactionRemove, false]]) {
  client.on(evenement, (reac, utilisateur) => {
    moderation.reaction(reac, utilisateur, ajout, etat, reglages, journal).catch((e) => journal(`règlement : ${e.message}`));
  });
}

client.on(Events.GuildMemberAdd, (membre) => {
  bienvenue.accueillir(membre, reglages, journal).catch((e) => journal(`bienvenue : ${e.message}`));
});

async function router(interaction) {
  if (interaction.guildId !== reglages.guilde) return null;
  if (interaction.isChatInputCommand()) {
    switch (interaction.commandName) {
      case 'tickets-panneau': return tickets.publierPanneau(interaction, reglages);
      case 'ticket': return tickets.commande(interaction, reglages, journal);
      case 'tempmute': return moderation.tempmute(interaction, reglages, journal);
      case 'unmute': return moderation.unmute(interaction, reglages, journal);
      case 'clear': return moderation.clear(interaction, reglages, journal);
      case 'reglement-publier': return moderation.publierReglement(interaction, etat, reglages, journal);
      case 'bienvenue-test': {
        await interaction.deferReply({ flags: MessageFlags.Ephemeral });
        const envoye = await bienvenue.publier(interaction.member, reglages, journal);
        return interaction.editReply(envoye
          ? `Message envoyé dans <#${reglages.salonBienvenue}>.`
          : 'Salon de bienvenue indisponible. Consulte les journaux du bot.');
      }
      case 'giveaway': {
        const sous = interaction.options.getSubcommand();
        if (sous === 'lancer') return giveaways.lancer(interaction, etat, reglages, journal);
        if (sous === 'terminer') return giveaways.terminer(interaction, etat, reglages, journal);
        return giveaways.reroll(interaction, etat, reglages, journal);
      }
      default: return null;
    }
  }
  if (interaction.isStringSelectMenu() && interaction.customId === 'ticket:ouvrir') {
    return tickets.ouvrir(interaction, etat, reglages, journal);
  }
  if (interaction.isButton()) {
    switch (interaction.customId) {
      case 'ticket:prendre': return tickets.prendre(interaction, reglages);
      case 'ticket:fermer': return tickets.demanderFermeture(interaction, reglages);
      case 'ticket:fermer:oui': return tickets.fermer(interaction, reglages, journal);
      case 'ticket:fermer:non': return tickets.annulerFermeture(interaction, reglages);
      case 'giveaway:participer': return giveaways.participer(interaction, etat, reglages);
      default: return null;
    }
  }
  return null;
}

client.on(Events.InteractionCreate, (interaction) => {
  router(interaction).catch(async (e) => {
    journal(`interaction ${interaction.customId || interaction.commandName} : ${e.stack || e.message}`);
    const reponse = { content: 'Une erreur est survenue, réessaie ou préviens le staff.', flags: MessageFlags.Ephemeral };
    if (interaction.deferred || interaction.replied) await interaction.followUp(reponse).catch(() => {});
    else if (interaction.isRepliable()) await interaction.reply(reponse).catch(() => {});
  });
});

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    journal('arrêt demandé');
    client.destroy().finally(() => process.exit(0));
  });
}

client.login(reglages.jeton).catch((e) => {
  journal(`connexion impossible : ${e.message}`);
  process.exit(1);
});
