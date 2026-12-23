'use strict';
// Messages du bot en objets JSON de l'API Discord (embeds et composants),
// sans discord.js : testables seuls. Types : 1 rangée, 2 bouton, 3 menu.
// Styles de bouton : 1 primaire, 2 secondaire, 3 vert, 4 rouge, 5 lien.

const { CATEGORIES } = require('./tickets');

function lienJeu(connexion) {
  if (!connexion) return null;
  const url = /^https?:\/\//.test(connexion) ? connexion : `https://${connexion}`;
  return /^https:\/\/[^\s]+$/.test(url) ? url : null;
}

function bienvenue({ membre, serveur, reglages }) {
  const lignes = [
    `Bienvenue sur **${serveur.nom}**, <@${membre.id}> !`,
    '',
    '🔫 Serveur FiveM **SOL PVP** : attaque de zone, redzone, koth...',
  ];
  if (reglages.salonRegles) lignes.push(`📜 Lis le règlement dans <#${reglages.salonRegles}> avant de jouer.`);
  lignes.push('🎫 Une question ? Ouvre un ticket, le staff te répond.');
  lignes.push('🎮 Pour jouer, garde Discord ouvert sur ton PC : ton compte Discord sert d\'accès au serveur.');

  const boutons = [];
  const jeu = lienJeu(reglages.connexion);
  if (jeu) boutons.push({ type: 2, style: 5, label: 'Rejoindre le serveur', emoji: { name: '🎮' }, url: jeu });

  return {
    content: `<@${membre.id}>`,
    allowedMentions: { users: [membre.id] },
    embeds: [{
      color: reglages.couleur,
      author: { name: serveur.nom, ...(serveur.icone ? { icon_url: serveur.icone } : {}) },
      title: `👋 Bienvenue ${membre.nom} !`,
      description: lignes.join('\n'),
      ...(membre.avatar ? { thumbnail: { url: membre.avatar } } : {}),
      footer: { text: `Tu es notre ${serveur.membres}ᵉ membre` },
      timestamp: new Date().toISOString(),
    }],
    components: boutons.length ? [{ type: 1, components: boutons }] : [],
  };
}

function panneauTickets(reglages) {
  return {
    embeds: [{
      color: reglages.couleur,
      title: '🎫 Support · Ouvrir un ticket',
      description: [
        'Choisis la catégorie qui correspond à ta demande dans le menu ci-dessous.',
        'Un salon privé s\'ouvre : seuls toi et le staff le voient.',
        '',
        ...CATEGORIES.map((c) => `${c.emoji} **${c.label}** · ${c.description}`),
        '',
        '📩 À la fermeture, le bot tente de t’envoyer le transcript en message privé.',
      ].join('\n'),
      footer: { text: `${reglages.nomServeur} · un ticket ouvert par catégorie` },
    }],
    components: [{
      type: 1,
      components: [{
        type: 3,
        custom_id: 'ticket:ouvrir',
        placeholder: 'Choisis une catégorie…',
        options: CATEGORIES.map((c) => ({
          label: c.label, value: c.id, description: c.description, emoji: { name: c.emoji },
        })),
      }],
    }],
  };
}

function accueilTicket({ categorie, proprietaire, numero, staffRole, reglages }) {
  return {
    content: `<@${proprietaire}>${staffRole ? ` <@&${staffRole}>` : ''}`,
    allowedMentions: { users: [proprietaire], roles: staffRole ? [staffRole] : [] },
    embeds: [{
      color: reglages.couleur,
      title: `${categorie.emoji} Ticket #${String(numero).padStart(4, '0')} · ${categorie.label}`,
      description: `${categorie.accueil}\n\nUn membre du staff va prendre ton ticket en charge.`,
      footer: { text: reglages.nomServeur },
      timestamp: new Date().toISOString(),
    }],
    components: [{
      type: 1,
      components: [
        { type: 2, style: 3, custom_id: 'ticket:prendre', label: 'Prendre en charge', emoji: { name: '🙋' } },
        { type: 2, style: 4, custom_id: 'ticket:fermer', label: 'Fermer', emoji: { name: '🔒' } },
      ],
    }],
  };
}

function confirmerFermeture() {
  return {
    content: 'Fermer ce ticket ? Le salon sera supprimé si le transcript arrive en privé ou au staff.',
    components: [{
      type: 1,
      components: [
        { type: 2, style: 4, custom_id: 'ticket:fermer:oui', label: 'Fermer le ticket' },
        { type: 2, style: 2, custom_id: 'ticket:fermer:non', label: 'Annuler' },
      ],
    }],
  };
}

function ticketFerme({ categorie, salon, numero, fermePar, messages, reglages }) {
  return {
    color: reglages.couleur,
    title: `🔒 Transcript du ticket #${String(numero).padStart(4, '0')}`,
    fields: [
      { name: 'Catégorie', value: `${categorie.emoji} ${categorie.label}`, inline: true },
      { name: 'Fermeture demandée par', value: fermePar, inline: true },
      { name: 'Messages', value: String(messages), inline: true },
    ],
    description: `Salon : \`${salon}\`\nLe transcript complet est joint à ce message.`,
    footer: { text: reglages.nomServeur },
    timestamp: new Date().toISOString(),
  };
}

// Les tirages successifs s'accumulent sur disque. Afficher en priorité les
// gagnants les plus récents, sans couper de mention ni dépasser la limite Discord.
function listeGagnants(gagnants, place) {
  if (!gagnants.length) return '😕 Aucun participant : pas de gagnant.';
  const debut = '🏆 Gagnant(s) : ';
  const autres = (n) => n ? ` et ${n} autre${n === 1 ? '' : 's'}` : '';
  const visibles = [];
  let taille = debut.length;
  for (let i = gagnants.length - 1; i >= 0; i--) {
    const mention = `<@${gagnants[i]}>`;
    taille += mention.length + (visibles.length ? 2 : 0);
    if (taille + autres(i).length > place) break;
    visibles.push(mention);
  }
  return debut + visibles.reverse().join(', ') + autres(gagnants.length - visibles.length);
}

function giveaway(g, reglages) {
  const fin = Math.floor(g.finA / 1000);
  const organisateur = `🎙️ Organisé par <@${g.hoteId}>`;
  const lignes = [];
  if (g.fini) {
    const date = `Terminé <t:${fin}:R>`;
    const place = 4096 - date.length - organisateur.length - 2; // Deux sauts de ligne.
    lignes.push(listeGagnants(g.gagnantsTires, place), date);
  } else {
    lignes.push('Clique sur le bouton pour participer (clique à nouveau pour te retirer).');
    lignes.push('');
    lignes.push(`⏰ Fin <t:${fin}:R> (<t:${fin}:f>)`);
    lignes.push(`🏆 ${g.gagnants} gagnant(s)`);
  }
  lignes.push(organisateur);
  return {
    embeds: [{
      color: g.fini ? 0x4f545c : reglages.couleur,
      title: `🎉 GIVEAWAY · ${g.prix}`,
      description: lignes.join('\n'),
      footer: { text: `${g.participants.length} participant(s)` },
      timestamp: new Date(g.finA).toISOString(),
    }],
    components: [{
      type: 1,
      components: [{
        type: 2, style: 1, custom_id: 'giveaway:participer',
        label: `Participer (${g.participants.length})`, emoji: { name: '🎉' }, disabled: g.fini,
      }],
    }],
  };
}

// Règlement : les règles de Discord, résumées (pas une copie des textes
// officiels, qui restent la référence par leurs liens), et la coche à cliquer.
function reglement(reglages) {
  return {
    embeds: [{
      color: reglages.couleur,
      title: '📜 Règlement du serveur',
      description: [
        "Ce serveur applique les **Conditions d'utilisation** et les **Règles de la communauté** de Discord.",
        "En restant ici, tu t'engages à les respecter. Voici l'essentiel :",
      ].join('\n'),
      fields: [
        { name: '🔞 Âge minimum', value: "Il faut avoir l'âge minimum fixé par Discord dans ton pays (13 ans au moins, parfois plus selon le pays)." },
        { name: '🤝 Respect', value: "Pas de harcèlement, de menaces, d'insultes ou de discours haineux visant une personne ou un groupe." },
        { name: '🚫 Contenus interdits', value: "Pas de contenu violent ou choquant, de contenu sexuel non consenti ou impliquant des mineurs, ni d'apologie d'activités illégales." },
        { name: '🛡️ Vie privée', value: "Ne partage jamais les informations personnelles de quelqu'un sans son accord (doxxing)." },
        { name: '📢 Spam et arnaques', value: "Pas de spam, de pub non autorisée, de liens malveillants, d'arnaques ou de faux comptes." },
        { name: '🎮 Triche', value: 'Pas de partage de cheats, de comptes volés ou de moyens de contourner un bannissement.' },
        { name: '📚 Textes officiels', value: "[Conditions d'utilisation](https://discord.com/terms) · [Règles de la communauté](https://discord.com/guidelines)" },
        { name: '✅ Accès au serveur', value: `Clique sur la réaction ✅ sous ce message pour accepter le règlement et obtenir le rôle ${reglages.roleMembre ? `<@&${reglages.roleMembre}>` : 'des membres'}.` },
      ],
      footer: { text: `${reglages.nomServeur} · le staff peut sanctionner tout manquement` },
    }],
  };
}

module.exports = { bienvenue, panneauTickets, accueilTicket, confirmerFermeture, ticketFerme, giveaway, reglement };
