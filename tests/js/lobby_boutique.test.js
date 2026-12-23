'use strict';
// Onglet BOUTIQUE du lobby (gf_lobby/html/js/boutique.js). Un pack « bientôt » ou
// déjà possédé n'envoie jamais hubBuyPack ; le bouton se rallume sur la réponse du
// serveur comme sur une erreur ; le texte reçu reste du texte, jamais du HTML.
// Lancer depuis la racine : node --test tests/js/lobby_boutique.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chercher, creerLobby, charger } = require('./lib/faux_dom.js');

const BOUTIQUE_JS = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_lobby', 'html', 'js', 'boutique.js');

const CATALOGUE = [
  { id: 'scarh', kind: 'arme', label: 'SCAR-H', description: 'Arme custom.', price: 1500,
    owned: true, content: { name: 'WEAPON_SCARH' } },
  { id: 'rrc3_achromic', kind: 'arme', label: 'RRC3 <img src=x onerror=alert(1)>', description: 'Arme.',
    price: 800, owned: false, content: { name: 'WEAPON_RRC3' } },
  { id: 'keyhawk', kind: 'vehicule', label: 'Trackhawk', description: 'Voiture.', price: 3000,
    owned: false, content: { model: 'keyhawk' } },
  { id: 'astronmans', kind: 'vehicule', label: 'Astron Mansory', description: 'Voiture à venir.', price: 1200,
    soon: true, content: { model: 'astronmans' } },
];

// Horloge simulée : window.setTimeout / clearTimeout sans aucune attente réelle.
// avancer(ms) déclenche les minuteries échues, dans l'ordre de leur échéance.
function horloge() {
  let maintenant = 0;
  let prochain = 1;
  let minuteries = [];
  return {
    setTimeout(fn, ms) {
      const id = prochain;
      prochain += 1;
      minuteries.push({ id, fn, echeance: maintenant + ms });
      return id;
    },
    clearTimeout(id) {
      minuteries = minuteries.filter((m) => m.id !== id);
    },
    avancer(ms) {
      maintenant += ms;
      for (;;) {
        const echue = minuteries
          .filter((m) => m.echeance <= maintenant)
          .sort((a, b) => a.echeance - b.echeance || a.id - b.id)[0];
        if (!echue) break;
        minuteries = minuteries.filter((m) => m !== echue);
        echue.fn();
      }
    },
    actives: () => minuteries.length,
  };
}

// Ouvre l'onglet comme Hub.register le ferait, avec le catalogue et le solde reçus.
// premier : message « hubBoutique » de remplacement (par ex. une lecture en panne).
function ouvrir({ solde = 5000, temps = horloge(), premier = null } = {}) {
  const lobby = creerLobby();
  const hub = {
    courant: 'boutique',
    vues: {},
    register(id, titre, fn) { this.vues[id] = fn; },
    current() { return this.courant; },
    open() {},
  };
  const window = {
    Lobby: lobby,
    Hub: hub,
    GfCoin: { icon: () => lobby.el('span', 'coin-logo'), format: (n) => String(n) },
    setTimeout: temps.setTimeout,
    clearTimeout: temps.clearTimeout,
  };
  charger(BOUTIQUE_JS, { window });
  const corps = lobby.el('div', 'hub-body');
  hub.vues.boutique(corps);
  lobby.emettre('hubBoutique', premier || { packs: CATALOGUE, balance: solde });
  return { lobby, corps, temps };
}

const envoyes = (lobby, nom) => lobby.envois.filter((e) => e.nom === nom);
const onglet = (corps, libelle) => chercher(corps, '.hub-tab').find((b) => b.textContent === libelle);
const carte = (corps, texte) => chercher(corps, '.shop-card').find((c) => c.textContent.includes(texte));
const bouton = (corps, texte) => chercher(carte(corps, texte), '.shop-buy')[0];

test('la vue ne fabrique jamais de HTML à partir de données reçues', () => {
  const source = fs.readFileSync(BOUTIQUE_JS, 'utf8');
  assert.doesNotMatch(source, /innerHTML|outerHTML|insertAdjacentHTML|document\.write/);
});

test('un texte du serveur reste du texte affiché tel quel', () => {
  const { corps } = ouvrir();
  const rrc3 = carte(corps, 'RRC3');
  assert.ok(rrc3, 'carte RRC3 absente');
  assert.ok(rrc3.textContent.includes('RRC3 <img src=x onerror=alert(1)>'));
});

test('un pack bientôt n\'a pas de bouton d\'achat et n\'envoie rien', () => {
  const { lobby, corps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  const bientot = carte(corps, 'Astron Mansory');
  assert.ok(bientot, 'carte du pack bientôt absente');
  assert.equal(chercher(bientot, '.shop-buy').length, 0, 'bouton d\'achat sur un pack bientôt');
  assert.equal(chercher(bientot, '.shop-soon').length, 1);
  assert.equal(envoyes(lobby, 'hubBuyPack').length, 0);
});

test('un pack déjà possédé est désactivé et n\'envoie rien au clic', () => {
  const { lobby, corps } = ouvrir();
  const possede = bouton(corps, 'SCAR-H');
  assert.equal(possede.disabled, true, 'bouton d\'un pack possédé actif');
  possede.click();
  assert.equal(envoyes(lobby, 'hubBuyPack').length, 0);
});

test('un pack disponible envoie hubBuyPack une seule fois pendant l\'achat', () => {
  const { lobby, corps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  const achat = bouton(corps, 'Trackhawk');
  achat.click();
  assert.deepEqual(envoyes(lobby, 'hubBuyPack').map((e) => e.charge.id), ['keyhawk']);
  achat.click(); // ancien bouton encore branché : l'achat en cours bloque le second envoi
  assert.equal(envoyes(lobby, 'hubBuyPack').length, 1, 'second envoi pendant l\'achat');
});

test('le bouton se rallume sur la réponse du serveur (hubBoutiqueResult)', () => {
  const { lobby, corps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  lobby.emettre('hubBoutiqueResult', { ok: false, id: 'keyhawk', reason: 'funds', balance: 5000 });
  bouton(corps, 'Trackhawk').click();
  assert.equal(envoyes(lobby, 'hubBuyPack').length, 2, 'bouton bloqué après la réponse');
});

test('le bouton se rallume sur une erreur serveur (hubError)', () => {
  const { lobby, corps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  lobby.emettre('hubError', { code: 'internal_error' });
  bouton(corps, 'Trackhawk').click();
  assert.equal(envoyes(lobby, 'hubBuyPack').length, 2, 'bouton bloqué après hubError');
});

test('les refus « error » et « refund » ont leur propre message', () => {
  const { lobby, corps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  lobby.emettre('hubBoutiqueResult', { ok: false, id: 'keyhawk', reason: 'error', balance: 5000 });
  const erreur = lobby.toasts[lobby.toasts.length - 1];
  assert.equal(erreur.type, 'error');
  assert.notEqual(erreur.message, 'Achat refusé par le serveur.', 'message générique pour « error »');
  assert.match(erreur.message, /erreur/);
  bouton(corps, 'Trackhawk').click();
  lobby.emettre('hubBoutiqueResult', { ok: false, id: 'keyhawk', reason: 'refund', balance: 2000 });
  const remboursement = lobby.toasts[lobby.toasts.length - 1];
  assert.equal(remboursement.type, 'error');
  assert.notEqual(remboursement.message, 'Achat refusé par le serveur.', 'message générique pour « refund »');
  assert.match(remboursement.message, /administrateur/);
});

test('sans réponse du serveur, le bouton se rallume après 12 s avec un message et un nouveau catalogue', () => {
  const { lobby, corps, temps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  temps.avancer(11999);
  assert.equal(bouton(corps, 'Trackhawk').disabled, true, 'bouton rallumé avant 12 s');
  temps.avancer(1);
  const relance = bouton(corps, 'Trackhawk');
  assert.equal(relance.disabled, false, 'bouton toujours bloqué après 12 s sans réponse');
  const message = lobby.toasts[lobby.toasts.length - 1];
  assert.ok(message, 'aucun message après le délai');
  assert.equal(message.message, 'Pas de réponse, réessaie.');
  assert.equal(message.type, 'error');
  assert.equal(envoyes(lobby, 'hubBoutique').length, 2, 'catalogue non redemandé après le délai');
  relance.click();
  assert.equal(envoyes(lobby, 'hubBuyPack').length, 2, 'achat impossible après le délai');
});

test('une réponse du serveur avant le délai annule la garde', () => {
  const { lobby, corps, temps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  lobby.emettre('hubBoutiqueResult', { ok: false, id: 'keyhawk', reason: 'funds', balance: 5000 });
  temps.avancer(12000);
  assert.equal(lobby.toasts.filter((t) => t.message === 'Pas de réponse, réessaie.').length, 0,
    'garde déclenchée après une réponse');
  assert.equal(envoyes(lobby, 'hubBoutique').length, 1, 'catalogue redemandé après une réponse');
});

test('une erreur serveur (hubError) annule la garde', () => {
  const { lobby, corps, temps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  lobby.emettre('hubError', { code: 'internal_error' });
  temps.avancer(12000);
  assert.equal(lobby.toasts.filter((t) => t.message === 'Pas de réponse, réessaie.').length, 0,
    'garde déclenchée après hubError');
  assert.equal(temps.actives(), 0, 'minuterie restée armée après hubError');
});

test('un catalogue sans solde (lecture en panne) n\'affiche pas de faux 0 et le dit', () => {
  const { lobby, corps } = ouvrir({ premier: { packs: CATALOGUE, error: 'error' } });
  assert.equal(chercher(corps, '.shop-balance-value')[0].textContent, '—', 'faux solde affiché');
  const message = lobby.toasts[lobby.toasts.length - 1];
  assert.ok(message, 'aucun message pour un solde indisponible');
  assert.equal(message.type, 'error');
  assert.match(message.message, /Solde indisponible/);
});

test('une réponse du serveur (hubBoutiqueResult) efface la minuterie de garde', () => {
  const { lobby, corps, temps } = ouvrir();
  onglet(corps, 'VOITURES').click();
  bouton(corps, 'Trackhawk').click();
  assert.equal(temps.actives(), 1, 'garde non armée pendant l\'achat');
  lobby.emettre('hubBoutiqueResult', { ok: false, id: 'keyhawk', reason: 'funds', balance: 5000 });
  assert.equal(temps.actives(), 0, 'minuterie de garde restée armée après la réponse');
});

test('Tout rassemble les deux types de packs et les filtres restent réversibles', () => {
  const { corps } = ouvrir();
  assert.equal(chercher(corps, '.shop-card').length, 4);
  onglet(corps, 'VOITURES').click();
  assert.equal(chercher(corps, '.shop-card').length, 2);
  assert.ok(carte(corps, 'Trackhawk'));
  onglet(corps, 'TOUT').click();
  assert.ok(carte(corps, 'SCAR-H'));
  assert.ok(carte(corps, 'Trackhawk'));
});

test('un reçu retrouvé ou un refus de livraison ne simule aucun nouveau mouvement', () => {
  const { lobby } = ouvrir();
  lobby.emettre('hubBoutiqueResult', { ok: false, id: 'keyhawk', reason: 'grant', balance: 5000 });
  assert.doesNotMatch(lobby.toasts.at(-1).message, /rembours/i);
  assert.match(lobby.toasts.at(-1).message, /aucun débit/i);
  lobby.emettre('hubBoutiqueResult', { ok: true, id: 'keyhawk', reprise: true, receipt: 88, balance: 5000 });
  assert.match(lobby.toasts.at(-1).message, /précédent/i);
  assert.doesNotMatch(lobby.toasts.at(-1).message, /−/);
  assert.deepEqual(lobby.envois.filter(e => e.nom === 'hubReceipt').map(e => e.charge.id), [88]);
});
