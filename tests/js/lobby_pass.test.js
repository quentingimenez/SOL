'use strict';
// Vue Pass de combat du lobby (gf_lobby/html/js/pass.js). Chaque demande envoyée au
// serveur (réclamation, achat premium, chargement) a une garde de 12 s : sans
// réponse, le joueur voit « Pas de réponse, réessaie. », la demande est abandonnée
// et l'état est redemandé ; une réponse à temps annule la garde. Le texte reçu reste
// du texte : aucun HTML n'est construit à partir des données du serveur.
// Lancer depuis la racine : node --test tests/js/lobby_pass.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { Noeud, chercher, creerLobby, charger } = require('./lib/faux_dom.js');

const PASS_JS = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_lobby', 'html', 'js', 'pass.js');

const MESSAGE_SANS_REPONSE = 'Pas de réponse, réessaie.';

// Horloge simulée : setTimeout / clearTimeout pour le script ; avancer(ms) déclenche
// les délais échus, dans l'ordre de leur échéance.
function horloge() {
  let t = 0;
  let suivant = 1;
  let taches = [];
  return {
    setTimeout(fn, ms) {
      const id = suivant;
      suivant += 1;
      taches.push({ id, due: t + (ms || 0), fn });
      return id;
    },
    clearTimeout(id) {
      taches = taches.filter((tache) => tache.id !== id);
    },
    avancer(ms) {
      const cible = t + ms;
      for (;;) {
        const echues = taches.filter((tache) => tache.due <= cible)
          .sort((a, b) => (a.due - b.due) || (a.id - b.id));
        if (echues.length === 0) break;
        const tache = echues[0];
        taches = taches.filter((autre) => autre !== tache);
        t = tache.due;
        tache.fn();
      }
      t = cible;
    },
  };
}

// Le faux DOM ne connaît pas les styles : pass.js règle la largeur de la jauge.
function creerLobbyPass() {
  const lobby = creerLobby();
  const el = lobby.el;
  lobby.el = (balise, classes, texte) => {
    const noeud = el(balise, classes, texte);
    noeud.style = {};
    return noeud;
  };
  return lobby;
}

// Récompenses fraîches à chaque appel : pass.js marque les récompenses prises.
function recompenses() {
  return [
    { niveau: 1, piste: 'free', kind: 'trefles', id: 'trefles', qty: 100, label: '100 trèfles',
      pris: false, recuperable: true },
    { niveau: 1, piste: 'premium', kind: 'trefles', id: 'trefles', qty: 200, label: '200 trèfles',
      pris: false, recuperable: false },
    { niveau: 2, piste: 'free', kind: 'arme', id: 'scarh', gta: 'WEAPON_SCARH', qty: 1, label: 'SCAR-H',
      pris: false, recuperable: false },
  ];
}

function passRecu(rewards) {
  return {
    season: { id: '2026-12', fin: 1798761600 },
    xp: 95,
    premium: false,
    prix: 5000,
    etat: { niveau: 1, prochainSeuil: 200, reste: 105, progression: 0.5 },
    rewards: rewards || recompenses(),
  };
}

// Ouvre l'onglet comme Hub.register / Hub.open : la vue reçoit un corps neuf.
// Sans options.sansDonnees, l'état arrive tout de suite (hubPass).
function monter(options = {}) {
  const lobby = creerLobbyPass();
  const h = horloge();
  const hub = {
    courant: 'pass',
    vues: {},
    ouvertures: [],
    corps: null,
    register(id, titre, fn) { this.vues[id] = fn; },
    current() { return this.courant; },
    open(id) {
      this.ouvertures.push(id);
      this.corps = lobby.el('div', 'hub-body');
      this.vues[id](this.corps);
    },
  };
  const window = { Lobby: lobby, Hub: hub };
  const document = { createTextNode: (texte) => new Noeud('#text', '', texte) };
  charger(PASS_JS, { window, document, setTimeout: h.setTimeout, clearTimeout: h.clearTimeout });
  hub.corps = lobby.el('div', 'hub-body');
  hub.vues.pass(hub.corps);
  if (!options.sansDonnees) lobby.emettre('hubPass', { pass: passRecu(options.rewards) });
  return { lobby, hub, h, corps: hub.corps };
}

const envoyes = (lobby, nom) => lobby.envois.filter((e) => e.nom === nom);
const messages = (lobby) => lobby.toasts.map((t) => t.message);
const carte = (corps, texte) => chercher(corps, '.pass-card').find((c) => c.textContent.includes(texte));
const boutonPremium = (corps) => chercher(corps, '.btn').find((b) => b.textContent === 'DÉBLOQUER LA PISTE PREMIUM');

test('la piste annonce exactement le nombre de récompenses premium du catalogue reçu', () => {
  const rewards = [];
  for (let niveau = 1; niveau <= 30; niveau++) {
    if (niveau !== 8) rewards.push({ ...recompenses()[0], niveau });
    if (niveau !== 13) rewards.push({ ...recompenses()[1], niveau });
  }
  const texte = (liste) => chercher(monter({ rewards: liste }).corps, '.pass-premium-texte')[0].textContent;
  assert.match(texte(rewards), /29 récompenses premium/);
  assert.match(texte(recompenses()), /1 récompense premium/);
  assert.match(texte([]), /0 récompense/);
});

test('la vue ne fabrique jamais de HTML à partir de données reçues', () => {
  const source = fs.readFileSync(PASS_JS, 'utf8');
  assert.doesNotMatch(source, /innerHTML|outerHTML|insertAdjacentHTML|document\.write/);
});

test('la garde de réponse est une constante nommée de 12 s', () => {
  const source = fs.readFileSync(PASS_JS, 'utf8');
  assert.match(source, /DELAI_REPONSE_MS = 12000\b/);
});

test('un texte du serveur reste du texte affiché tel quel', () => {
  const { corps } = monter({
    rewards: [{ niveau: 1, piste: 'free', kind: 'arme', id: 'rrc3', qty: 1,
      label: 'RRC3 <img src=x onerror=alert(1)>', pris: false, recuperable: false }],
  });
  const noms = chercher(corps, '.hub-card-name').map((n) => n.textContent);
  assert.deepEqual(noms, ['RRC3 <img src=x onerror=alert(1)>']);
});

test('une réclamation sans réponse est abandonnée à 12 s : message, carte rendue, état redemandé', () => {
  const { lobby, h, corps } = monter();
  carte(corps, '100 trèfles').click();
  assert.equal(envoyes(lobby, 'hubClaim').length, 1);
  h.avancer(11999);
  assert.deepEqual(messages(lobby), [], 'message avant 12 s');
  h.avancer(1);
  assert.deepEqual(messages(lobby), [MESSAGE_SANS_REPONSE], 'pas de message à 12 s');
  assert.equal(lobby.toasts[0].type, 'error');
  assert.equal(envoyes(lobby, 'hubPass').length, 2, 'état non redemandé');
  const reprise = carte(corps, '100 trèfles');
  assert.equal(reprise.disabled, false, 'carte toujours bloquée après l\'abandon');
  reprise.click();
  assert.equal(envoyes(lobby, 'hubClaim').length, 2, 'nouvelle réclamation impossible');
});

test('une réclamation acceptée avant 12 s n\'affiche aucun message d\'absence de réponse', () => {
  const { lobby, h, corps } = monter();
  carte(corps, '100 trèfles').click();
  lobby.emettre('hubClaim', { ok: true, level: 1, track: 'free', kind: 'trefles', label: '100 trèfles' });
  h.avancer(60000);
  assert.equal(messages(lobby).includes(MESSAGE_SANS_REPONSE), false);
  assert.equal(messages(lobby).length, 1, 'seul le toast de succès');
});

test('une erreur serveur termine la réclamation en vol : message du serveur, aucun second message', () => {
  const { lobby, h, corps } = monter();
  carte(corps, '100 trèfles').click();
  lobby.emettre('hubError', { message: 'Récompense indisponible.' });
  h.avancer(60000);
  assert.deepEqual(messages(lobby), ['Récompense indisponible.']);
  assert.equal(carte(corps, '100 trèfles').disabled, false, 'carte bloquée après l\'erreur');
});

test('une seule réclamation à la fois : un second clic pendant l\'attente n\'envoie rien', () => {
  const { lobby, corps } = monter();
  carte(corps, '100 trèfles').click();
  carte(corps, '100 trèfles').click();
  assert.equal(envoyes(lobby, 'hubClaim').length, 1);
});

test('l\'achat premium sans réponse rend le bouton à 12 s et redemande l\'état', () => {
  const { lobby, h, corps } = monter();
  const bouton = boutonPremium(corps);
  bouton.click();
  assert.equal(envoyes(lobby, 'hubBuyPremium').length, 1);
  assert.equal(bouton.disabled, true);
  h.avancer(11999);
  assert.deepEqual(messages(lobby), [], 'message avant 12 s');
  h.avancer(1);
  assert.deepEqual(messages(lobby), [MESSAGE_SANS_REPONSE], 'pas de message à 12 s');
  assert.equal(envoyes(lobby, 'hubPass').length, 2, 'état non redemandé');
  const reprise = boutonPremium(corps);
  assert.equal(reprise.disabled, false, 'bouton toujours bloqué après l\'abandon');
  reprise.click();
  assert.equal(envoyes(lobby, 'hubBuyPremium').length, 2, 'nouvel achat impossible');
});

test('un achat accepté avant 12 s n\'affiche aucun message d\'absence de réponse', () => {
  const { lobby, h, corps } = monter();
  boutonPremium(corps).click();
  lobby.emettre('hubPremium', { ok: true });
  h.avancer(60000);
  assert.equal(messages(lobby).includes(MESSAGE_SANS_REPONSE), false);
});

test('le chargement sans réponse affiche une erreur ; RÉESSAYER rouvre l\'onglet', () => {
  const { lobby, hub, h, corps } = monter({ sansDonnees: true });
  assert.match(corps.textContent, /Chargement du pass de combat/);
  h.avancer(11999);
  assert.doesNotMatch(corps.textContent, /Pas de réponse/, 'erreur avant 12 s');
  h.avancer(1);
  assert.match(corps.textContent, /Pas de réponse, réessaie\./, 'erreur absente à 12 s');
  const reessayer = chercher(corps, '.btn').find((b) => b.textContent === 'RÉESSAYER');
  assert.ok(reessayer, 'bouton RÉESSAYER absent');
  reessayer.click();
  assert.deepEqual(hub.ouvertures, ['pass'], 'onglet non rouvert');
  assert.equal(envoyes(lobby, 'hubPass').length, 2, 'état non redemandé');
  assert.match(hub.corps.textContent, /Chargement du pass de combat/);
});

test('une réponse tardive remplace le message d\'erreur de chargement', () => {
  const { lobby, h, corps } = monter({ sansDonnees: true });
  h.avancer(12000);
  assert.match(corps.textContent, /Pas de réponse, réessaie\./, 'erreur absente à 12 s');
  lobby.emettre('hubPass', { pass: passRecu() });
  assert.doesNotMatch(corps.textContent, /Pas de réponse/);
  assert.match(corps.textContent, /NIVEAU 1 \/ 30/);
});

test('une erreur de consultation ne relance pas la consultation (pas de boucle)', () => {
  const { lobby, corps } = monter();
  lobby.emettre('hubError', { message: 'Pass indisponible.' });
  assert.equal(envoyes(lobby, 'hubPass').length, 1, 'consultation relancée par une erreur');
  assert.deepEqual(messages(lobby), ['Pass indisponible.']);
  assert.match(corps.textContent, /NIVEAU 1 \/ 30/, 'état déjà reçu effacé');
});

test('un premier état en erreur affiche le message du serveur sans attendre 12 s, avec RÉESSAYER', () => {
  const { lobby, h, corps } = monter({ sansDonnees: true });
  lobby.emettre('hubError', { message: 'Pass indisponible.' });
  assert.match(corps.textContent, /Pass indisponible\./, 'message du serveur absent');
  assert.doesNotMatch(corps.textContent, /Chargement du pass de combat/);
  assert.ok(chercher(corps, '.btn').find((b) => b.textContent === 'RÉESSAYER'), 'RÉESSAYER absent');
  assert.equal(envoyes(lobby, 'hubPass').length, 1, 'consultation relancée par une erreur');
  h.avancer(12000);
  assert.match(corps.textContent, /Pass indisponible\./, 'le délai remplace le message du serveur');
  assert.doesNotMatch(corps.textContent, /Pas de réponse/);
});

test('Le pass aligne le gratuit et le premium du même palier malgré un envoi désordonné', () => {
  const { corps } = monter({ rewards: recompenses().reverse() });
  const paliers = chercher(corps, '.pass-tier');
  assert.equal(paliers.length, 2);
  const premier = chercher(paliers[0], '.pass-card');
  assert.equal(premier.length, 2);
  assert.match(premier[0].textContent, /100 trèfles/);
  assert.match(premier[1].textContent, /200 trèfles/);
  assert.equal(chercher(paliers[1], '.pass-card').length, 1);
  assert.match(paliers[1].textContent, /SCAR-H/);
});

test('les reçus de la saison passée sont signalés sans modifier la saison affichée', () => {
  const { lobby, corps } = monter();
  const ancien = { ok: true, reprise: true, season: '2026-11' };
  lobby.emettre('hubClaim', { ...ancien, level: 1, track: 'free', label: '100 trèfles', receipt: 7 });
  assert.equal(carte(corps, '100 trèfles').disabled, false);
  lobby.emettre('hubPremium', { ...ancien, receipt: 8 });
  assert.equal(boutonPremium(corps).disabled, false);
  assert.equal(messages(lobby).filter(m => m.includes('2026-11')).length, 2);
  assert.deepEqual(envoyes(lobby, 'hubReceipt').map(e => e.charge.id), [7, 8]);
  lobby.emettre('hubClaim', { ok: false, receipt: 9 });
  assert.equal(envoyes(lobby, 'hubReceipt').length, 2);
});
