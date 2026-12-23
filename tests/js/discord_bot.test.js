'use strict';
// Bot Discord (discord-bot/src/lib) : modules purs, sans discord.js.
// Lancer depuis la racine : node --test tests/js/discord_bot.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const lib = path.join(__dirname, '..', '..', 'discord-bot', 'src', 'lib');
const duree = require(path.join(lib, 'duree.js'));
const giveaway = require(path.join(lib, 'giveaway.js'));
const tickets = require(path.join(lib, 'tickets.js'));
const transcript = require(path.join(lib, 'transcript.js'));
const embeds = require(path.join(lib, 'embeds.js'));
const config = require(path.join(lib, 'config.js'));
const stockage = require(path.join(lib, 'stockage.js'));

const ID = '123456789012345678';
const ID2 = '223456789012345678';

test('la commande de test du bot inclut toutes les suites Discord', () => {
  const manifeste = JSON.parse(fs.readFileSync(path.join(lib, '..', '..', 'package.json'), 'utf8'));
  const suites = fs.readdirSync(__dirname).filter(nom => /^discord_.*\.test\.js$/.test(nom));
  const commande = manifeste.scripts.test.split(/\s+/);
  for (const nom of suites) {
    assert.ok(commande.includes('../tests/js/' + nom), nom + ' absent de npm test');
  }
});

// --- Durées -------------------------------------------------------------------
test('durée : formats courts lus, mélanges acceptés', () => {
  assert.equal(duree.lire('30s'), 30_000);
  assert.equal(duree.lire('10m'), 600_000);
  assert.equal(duree.lire('2h'), 7_200_000);
  assert.equal(duree.lire('1j'), 86_400_000);
  assert.equal(duree.lire('1d'), 86_400_000);
  assert.equal(duree.lire('1h30m'), 5_400_000);
  assert.equal(duree.lire(' 1H 30M '), 5_400_000);
});

test('durée : valeurs invalides ou hors bornes refusées', () => {
  for (const mauvais of ['', 'abc', '10', '5s', '-1h', '31j', '1h abc', null, undefined]) {
    assert.equal(duree.lire(mauvais), null, String(mauvais));
  }
});

test('durée : affichage lisible', () => {
  assert.equal(duree.afficher(5_400_000), '1 h 30 min');
  assert.equal(duree.afficher(90_061_000), '1 j 1 h 1 min');
  assert.equal(duree.afficher(30_000), '30 s');
});

// --- Giveaway -----------------------------------------------------------------
test('giveaway : inscription puis désinscription au second clic', () => {
  const g = giveaway.creer({ id: 'm1', salonId: ID, hoteId: ID, prix: 'Skin', gagnants: 1, finA: 1000 });
  assert.equal(giveaway.basculer(g, ID2, 998), true);
  assert.deepEqual(g.participants, [ID2]);
  assert.equal(giveaway.basculer(g, ID2, 999), false);
  assert.deepEqual(g.participants, []);
});

test('giveaway : fermé une fois terminé', () => {
  const g = giveaway.creer({ id: 'm1', salonId: ID, hoteId: ID, prix: 'Skin', gagnants: 1, finA: 1000 });
  g.fini = true;
  assert.equal(giveaway.basculer(g, ID2, 999), null);
  assert.deepEqual(g.participants, []);
});

test('giveaway : ni inscription ni retrait à partir de la date de fin, même avant le minuteur', () => {
  const g = giveaway.creer({ id: 'm1', salonId: ID, hoteId: ID, prix: 'Skin', gagnants: 1, finA: 1000 });
  assert.equal(giveaway.basculer(g, ID, 999), true);
  for (const date of [1000, 1001, 11000]) {
    assert.equal(giveaway.basculer(g, ID2, date), null);
    assert.equal(giveaway.basculer(g, ID, date), null);
    assert.deepEqual(g.participants, [ID]);
  }
});

test('giveaway : tirage sans doublon, borné au nombre de participants', () => {
  const participants = ['a', 'b', 'c', 'd'];
  const g1 = giveaway.tirer(participants, 2, () => 0);
  assert.equal(g1.length, 2);
  assert.equal(new Set(g1).size, 2);
  assert.deepEqual(giveaway.tirer(participants, 10, () => 0.5).sort(), ['a', 'b', 'c', 'd']);
  assert.deepEqual(giveaway.tirer([], 3), []);
  assert.deepEqual(participants, ['a', 'b', 'c', 'd'], 'liste source intacte');
});

test('giveaway : seuls les giveaways échus et ouverts sont rendus', () => {
  const a = giveaway.creer({ id: 'a', salonId: ID, hoteId: ID, prix: 'x', gagnants: 1, finA: 100 });
  const b = giveaway.creer({ id: 'b', salonId: ID, hoteId: ID, prix: 'x', gagnants: 1, finA: 500 });
  const c = giveaway.creer({ id: 'c', salonId: ID, hoteId: ID, prix: 'x', gagnants: 1, finA: 50 });
  c.fini = true;
  assert.deepEqual(giveaway.echus([a, b, c], 200).map((g) => g.id), ['a']);
});

test('giveaway : paramètres contrôlés à la création', () => {
  assert.throws(() => giveaway.creer({ id: 'm', salonId: ID, hoteId: ID, prix: '', gagnants: 1, finA: 1 }));
  assert.throws(() => giveaway.creer({ id: 'm', salonId: ID, hoteId: ID, prix: 'x', gagnants: 0, finA: 1 }));
  assert.throws(() => giveaway.creer({ id: 'm', salonId: ID, hoteId: ID, prix: 'x', gagnants: 21, finA: 1 }));
});

// --- Tickets ------------------------------------------------------------------
test('tickets : quatre catégories, identifiants uniques', () => {
  const ids = tickets.CATEGORIES.map((c) => c.id);
  assert.deepEqual(ids, ['support', 'signalement', 'remboursement', 'candidature']);
  assert.equal(tickets.categorie('support').label, 'Support');
  assert.equal(tickets.categorie('inconnue'), null);
});

test('tickets : nom de salon propre et borné', () => {
  assert.equal(tickets.nomSalon(42, 'Jean Dupont'), 'ticket-0042-jean-dupont');
  assert.equal(tickets.nomSalon(7, 'Éloïse_ÉTÉ!!'), 'ticket-0007-eloise-ete');
  assert.equal(tickets.nomSalon(1, '☠☠☠'), 'ticket-0001-joueur');
  assert.ok(tickets.nomSalon(12345, 'x'.repeat(200)).length <= 100);
});

test('tickets : sujet du salon écrit puis relu', () => {
  const sujet = tickets.sujet({ proprietaire: ID, categorie: 'support', numero: 12 });
  assert.deepEqual(tickets.lireSujet(sujet), { proprietaire: ID, categorie: 'support', numero: 12 });
  assert.equal(tickets.lireSujet('salon normal'), null);
  assert.equal(tickets.lireSujet(null), null);
  assert.equal(tickets.lireSujet('gf-ticket|pasunid|support|1'), null);
});

// --- Transcript ---------------------------------------------------------------
test('transcript : HTML échappé, photos limitées au CDN Discord', () => {
  const html = transcript.rendre({
    serveur: 'SOL PVP',
    salon: 'ticket-0001-jean',
    categorie: 'Support',
    proprietaire: 'Jean',
    fermePar: 'Staff',
    ouvertLe: new Date('2026-12-01T10:00:00Z'),
    fermeLe: new Date('2026-12-01T11:00:00Z'),
    messages: [
      {
        auteur: { nom: '<b>Jean</b>', avatar: 'https://cdn.discordapp.com/avatars/1/a.png', bot: false },
        contenu: '<script>alert(1)</script>\nligne 2',
        date: new Date('2026-12-01T10:01:00Z'),
        pieces: [{ nom: 'preuve.png', url: 'https://cdn.discordapp.com/attachments/1/2/preuve.png' }],
        embeds: [{ titre: 'Titre', description: 'Desc' }],
      },
      {
        auteur: { nom: 'Pirate', avatar: 'https://evil.example/a.png', bot: true },
        contenu: 'ok',
        date: new Date('2026-12-01T10:02:00Z'),
        pieces: [{ nom: 'x', url: 'javascript:alert(1)' }],
        embeds: [],
      },
    ],
  });
  assert.match(html, /^<!doctype html>/i);
  assert.ok(!html.includes('<script>alert'), 'script échappé');
  assert.ok(html.includes('&lt;script&gt;'));
  assert.ok(html.includes('&lt;b&gt;Jean&lt;/b&gt;'));
  assert.ok(html.includes('ligne 2'));
  assert.ok(html.includes('https://cdn.discordapp.com/avatars/1/a.png'));
  assert.ok(!html.includes('evil.example'), 'photo étrangère retirée');
  assert.ok(!html.includes('javascript:'), 'lien dangereux retiré');
  assert.ok(html.includes('preuve.png'));
  assert.ok(html.includes('2 message(s)'));
});

// --- Embeds -------------------------------------------------------------------
const reglages = {
  couleur: 0xe63946,
  nomServeur: 'SOL PVP',
  connexion: 'cfx.re/join/abc123',
  salonRegles: ID2,
  invitation: 'https://discord.gg/sol',
};

test('embed de bienvenue : mention, compteur, photo et bouton de connexion', () => {
  const msg = embeds.bienvenue({
    membre: { id: ID, nom: 'Jean', avatar: 'https://cdn.discordapp.com/avatars/1/a.png' },
    serveur: { nom: 'SOL PVP', membres: 128, icone: null },
    reglages,
  });
  assert.equal(msg.content, `<@${ID}>`);
  assert.ok(msg.embeds[0].description.includes('attaque de zone, redzone, koth'), 'modes du serveur');
  const e = msg.embeds[0];
  assert.equal(e.color, reglages.couleur);
  assert.ok(e.description.includes(`<#${ID2}>`), 'lien vers le règlement');
  assert.ok(e.footer.text.includes('128'), 'compteur de membres');
  assert.equal(e.thumbnail.url, 'https://cdn.discordapp.com/avatars/1/a.png');
  const bouton = msg.components[0].components[0];
  assert.equal(bouton.style, 5, 'bouton lien');
  assert.equal(bouton.url, 'https://cfx.re/join/abc123');
  assert.equal(msg.allowedMentions.users[0], ID);
});

test('panneau de tickets : un menu avec les quatre catégories', () => {
  const msg = embeds.panneauTickets(reglages);
  const menu = msg.components[0].components[0];
  assert.equal(menu.type, 3);
  assert.equal(menu.custom_id, 'ticket:ouvrir');
  assert.equal(menu.options.length, 4);
});

test('embed de giveaway : ouvert puis terminé avec gagnants', () => {
  const g = giveaway.creer({ id: 'm', salonId: ID, hoteId: ID, prix: 'Skin doré', gagnants: 2, finA: 1_800_000_000_000 });
  giveaway.basculer(g, ID2, g.finA - 1);
  const ouvert = embeds.giveaway(g, reglages);
  assert.ok(ouvert.embeds[0].title.includes('Skin doré'));
  assert.ok(ouvert.embeds[0].description.includes('<t:1800000000:R>'));
  assert.equal(ouvert.components[0].components[0].custom_id, 'giveaway:participer');
  assert.ok(ouvert.components[0].components[0].label.includes('1'));
  g.fini = true;
  g.gagnantsTires = [ID2];
  const fini = embeds.giveaway(g, reglages);
  assert.ok(fini.embeds[0].description.includes(`<@${ID2}>`));
  assert.equal(fini.components[0].components[0].disabled, true);
});

// --- Configuration ------------------------------------------------------------
test('configuration : identifiants obligatoires contrôlés', () => {
  const { erreurs } = config.lire({});
  assert.ok(erreurs.some((e) => e.includes('DISCORD_BOT_TOKEN')));
  assert.ok(erreurs.some((e) => e.includes('DISCORD_GUILD_ID')));
  const bon = config.lire({
    DISCORD_BOT_TOKEN: 'jeton',
    DISCORD_GUILD_ID: ID,
    DISCORD_WELCOME_CHANNEL_ID: ID,
    DISCORD_TICKET_CATEGORY_ID: ID,
    DISCORD_TICKET_LOG_CHANNEL_ID: ID,
    DISCORD_STAFF_ROLE_ID: ID,
    DISCORD_COLOR: '#E63946',
  });
  assert.deepEqual(bon.erreurs, []);
  assert.equal(bon.reglages.couleur, 0xe63946);
  assert.equal(config.lire({}).reglages.couleur, 0x3dff57, 'vert trèfle par défaut');
  const mauvais = config.lire({ DISCORD_BOT_TOKEN: 'x', DISCORD_GUILD_ID: 'abc' });
  assert.ok(mauvais.erreurs.some((e) => e.includes('DISCORD_GUILD_ID')));
});

// --- Stockage -----------------------------------------------------------------
test('stockage : état neuf si absent, relecture et refus de réinitialiser un fichier tronqué', () => {
  const dossier = fs.mkdtempSync(path.join(os.tmpdir(), 'gf-bot-'));
  try {
    const fichier = path.join(dossier, 'etat.json');
    const neuf = { compteur: 0, giveaways: [] };
    const etat = { compteur: 3, giveaways: [], reglementMessage: ID };
    assert.deepEqual(stockage.lire(fichier, neuf), neuf);
    stockage.ecrire(fichier, etat);
    assert.deepEqual(stockage.lire(fichier, neuf), etat);
    fs.writeFileSync(fichier, '{cassé');
    assert.throws(() => stockage.lire(fichier, neuf), /illisible|invalide/);
    assert.throws(() => stockage.ecrire(fichier, neuf), /illisible|invalide/);
    assert.equal(fs.readFileSync(fichier, 'utf8'), '{cassé');
  } finally {
    fs.rmSync(dossier, { recursive: true, force: true });
  }
});

// --- Modération ---------------------------------------------------------------
const moderation = require(path.join(lib, 'moderation.js'));

test('tempmute : durée de 10 s à 28 jours (limite Discord)', () => {
  assert.equal(moderation.dureeMute('10m'), 600_000);
  assert.equal(moderation.dureeMute('28j'), 28 * 86_400_000);
  assert.equal(moderation.dureeMute('29j'), null, 'au-delà du maximum Discord');
  assert.equal(moderation.dureeMute('abc'), null);
});

test('clear : de 1 à 100 messages', () => {
  assert.equal(moderation.nombreClear(1), 1);
  assert.equal(moderation.nombreClear(100), 100);
  for (const mauvais of [0, 101, -3, 2.5, null, '10']) {
    assert.equal(moderation.nombreClear(mauvais), null, String(mauvais));
  }
});

// --- Règlement ----------------------------------------------------------------
test('règlement : la coche sur le message du règlement donne le rôle', () => {
  const etat = { reglementMessage: '555555555555555555' };
  assert.equal(moderation.valideReglement(etat, '555555555555555555', '✅'), true);
  assert.equal(moderation.valideReglement(etat, '555555555555555555', '❌'), false, 'autre emoji');
  assert.equal(moderation.valideReglement(etat, '666666666666666666', '✅'), false, 'autre message');
  assert.equal(moderation.valideReglement({}, '555555555555555555', '✅'), false, 'pas encore publié');
});

test('règlement : embed vert, liens officiels Discord, consigne de la coche', () => {
  const msg = embeds.reglement(reglages);
  const e = msg.embeds[0];
  assert.equal(e.color, reglages.couleur);
  const texte = JSON.stringify(msg);
  assert.ok(texte.includes('https://discord.com/terms'), 'Conditions d\'utilisation');
  assert.ok(texte.includes('https://discord.com/guidelines'), 'Règles de la communauté');
  assert.ok(texte.includes('✅'), 'consigne de la coche');
  assert.ok(e.fields.length >= 4, 'règles présentées en sections');
  const avecRole = JSON.stringify(embeds.reglement({ ...reglages, roleMembre: ID2 }));
  assert.ok(avecRole.includes(`<@&${ID2}>`), 'cite le rôle configuré');
  assert.ok(!avecRole.includes('**Membre**'), 'plus de nom de rôle en dur');
});

test('tempmute : seulement un membre de rang inférieur (pas un fondateur par un modo)', () => {
  assert.equal(moderation.peutModerer({ position: 11, proprietaire: false }, { position: 6 }), true, 'modo sur joueur');
  assert.equal(moderation.peutModerer({ position: 11, proprietaire: false }, { position: 15 }), false, 'modo sur fondateur');
  assert.equal(moderation.peutModerer({ position: 11, proprietaire: false }, { position: 11 }), false, 'même rang');
  assert.equal(moderation.peutModerer({ position: 0, proprietaire: true }, { position: 15 }), true, 'propriétaire');
});
