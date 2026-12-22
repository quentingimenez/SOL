'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { Noeud, chercher, creerLobby, charger } = require('./lib/faux_dom');

const script = path.join(__dirname, '../../server-data/resources/[sol]/gf_lobby/html/js/hub.js');
const arme = (i) => ({
  id: 'a' + i, name: 'W' + i, label: ['Écarlate', 'Azur'][i] || 'Arme ' + i,
  category: i < 50 ? 'Pistolet' : "Fusil d'assaut",
});
const casier = () => ({
  weapons: Array.from({ length: 100 }, (_, i) => arme(i)), slot1: 'a0', slot2: 'a77',
  vehicles: [
    { model: 'one', label: 'Une', marque: 'Française', rarete: 'rare', equipped: true },
    { model: 'two', label: 'Deux', marque: 'Allemande', rarete: 'epique' },
    { model: 'ten', label: 'Dix', marque: 'Anglaise', rarete: 'rare' },
  ],
});

function ouvrir(locker = casier()) {
  const lobby = creerLobby();
  const compte = { cartes: 0, familles: 0, grilles: 0 };
  class Element extends Noeud {
    get children() { return this.enfants; }
    get lastChild() { return this.enfants.at(-1); }
    get classList() {
      const classes = super.classList;
      classes.remove = (c) => { this.className = this.className.split(' ').filter((x) => x !== c).join(' '); };
      classes.toggle = (c, on) => on ? classes.add(c) : classes.remove(c);
      return classes;
    }
    replaceChildren(...nodes) {
      if (this.classList.contains('hub-grid')) compte.grilles++;
      super.replaceChildren();
      nodes.forEach((n) => this.appendChild(n));
    }
    replaceChild(node, old) { this.insertBefore(node, old); this.retirer(old); }
    removeChild(node) { this.retirer(node); }
    removeAttribute(k) { delete this.attributs[k]; }
    focus(options) {
      if (options && !options.preventScroll) this.parentNode.parentNode.scrollTop = 0;
      document.activeElement = this;
    }
    setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; }
  }
  lobby.el = (tag, cls, txt) => {
    const n = new Element(tag, cls, txt);
    if (n.classList.contains('hub-card')) compte.cartes++;
    return n;
  };
  const document = {
    body: lobby.el('body'), querySelector: () => null, querySelectorAll: () => [], addEventListener() {},
  };
  const window = { Lobby: lobby, SolProfile: { close() {} }, SolCard() {} };
  window.SolCard.customizable = (w) => w.id === 'a1';
  const timers = new Map();
  charger(script, { window, document, setTimeout(fn, ms) { timers.set(fn, ms); return fn; }, clearTimeout(fn) { timers.delete(fn); } });
  window.Hub.open('inventory');
  const coloris = new Proxy({
    W0: { famille: 'couleurs', couleur: '#ff0000' }, W1: { famille: 'couleurs', couleur: '#0000ff' },
  }, { get(obj, key) { compte.familles++; return obj[key]; } });
  if (locker) lobby.emettre('hubLocker', {
    locker, coloris, photos: { W0: 'rouge', W1: 'bleue' }, vehiclePhotos: { two: 'photo2' },
  });
  const body = document.body.querySelector('.hub-body');
  const liste = (classe) => chercher(document.body, '.' + classe);
  const input = () => body.querySelector('.hub-search');
  function chercherTexte(texte) {
    const n = input();
    n.focus();
    n.value = texte;
    n.setSelectionRange(texte.length, texte.length);
    n.ecouteurs.input.forEach((fn) => fn());
  }
  return {
    lobby, document, hub: window.Hub, timers, body, compte, input, chercherTexte,
    cartes: () => liste('hub-card'), filtres: () => liste('hub-chip'), onglets: () => liste('hub-tab'),
    noms: () => liste('hub-card-name').map((n) => n.textContent),
  };
}

test('armes, le filtre et la recherche par nom normalisé réutilisent les familles et les cartes', () => {
  const p = ouvrir();
  assert.equal(p.cartes().length, 99);
  assert.deepEqual(p.filtres().map((n) => n.textContent), ['Toutes (99)', "Fusil d'assaut (50)", 'Pistolet (49)']);
  assert.ok(p.filtres()[0].classList.contains('is-active'));
  const premier = p.cartes()[0], recherche = p.input();
  p.body.scrollTop = 320;
  p.compte.cartes = p.compte.familles = 0;
  for (let i = 0; i < 10; i++) {
    p.chercherTexte('arme');
    assert.equal(p.cartes().length, 98);
    p.chercherTexte(' ecarla ');
    assert.deepEqual(p.noms(), ['Écarlate']);
    p.chercherTexte('');
  }
  assert.equal(p.compte.cartes, 0, '30 recherches sans création de carte');
  assert.equal(p.compte.familles, 0, 'pas de nouvelle consultation des familles');
  assert.equal(p.input(), recherche);
  assert.equal(p.document.activeElement, recherche);
  p.filtres()[1].click();
  assert.equal(p.cartes().length, 50);
  assert.equal(p.noms()[0], 'Arme 50');
  assert.ok(p.filtres()[1].classList.contains('is-active'));
  p.filtres()[0].click();
  assert.equal(p.cartes()[0], premier);
  assert.equal(p.compte.cartes, 0);
  assert.equal(p.body.scrollTop, 320);
  p.chercherTexte('introuvable');
  assert.match(p.body.textContent, /Aucune arme ne correspond/);
  p.chercherTexte('azur');
  assert.deepEqual(p.noms(), ['Azur']);
  p.chercherTexte('');
  assert.equal(p.noms()[0], 'Écarlate');
  p.chercherTexte('arme');
  p.input().setSelectionRange(1, 3);
  p.lobby.emettre('hubLocker', { locker: casier() });
  assert.equal(p.input(), p.document.activeElement);
  assert.equal(p.body.scrollTop, 320, 'rendu du serveur sans défilement à la prise de focus');
  assert.equal(p.input().selectionStart, 1);
  assert.equal(p.input().selectionEnd, 3);
});

test('changements de couleur et d’emplacement, états et actions des seules cartes concernées', () => {
  const p = ouvrir();
  const premiere = () => p.cartes()[0];
  const boutons = (carte) => carte.querySelector('.hub-card-actions').children;
  p.compte.cartes = p.compte.grilles = 0;
  chercher(premiere(), '.hub-swatch')[1].click();
  assert.equal(p.compte.cartes, 1, 'une couleur ne recrée qu’une carte');
  assert.equal(premiere().querySelector('.hub-photo').src, 'bleue');
  assert.equal(boutons(premiere())[1].textContent, 'DÉJÀ EN 1');
  assert.equal(boutons(premiere())[1].disabled, true);
  chercher(premiere(), '.btn').at(-1).click();
  assert.equal(p.lobby.envois.at(-1).nom, 'hubAccessories');
  assert.equal(p.lobby.envois.at(-1).charge.id, 'a1');
  boutons(premiere())[0].click();
  assert.equal(p.compte.cartes, 2);
  assert.equal(p.lobby.envois.at(-1).nom, 'hubEquip');
  assert.equal(p.lobby.envois.at(-1).charge.slot, 1);
  assert.equal(p.lobby.envois.at(-1).charge.id, 'a1');
  assert.equal(premiere().querySelector('.hub-card-slot').textContent, 'ARME 1');
  assert.equal(p.compte.grilles, 0, 'les autres cartes ne quittent pas la grille');
  assert.equal(p.timers.size, 1);
  p.filtres()[1].click();
  boutons(p.cartes()[27])[0].click(); // déplacer a77 en 1, a1 passe en 2
  assert.equal(p.cartes()[27].querySelector('.hub-card-slot').textContent, 'ARME 1');
  p.filtres()[0].click();
  assert.equal(premiere().querySelector('.hub-card-slot').textContent, 'ARME 2');
  assert.equal(p.compte.cartes, 4, 'seules les deux cartes de l’échange sont reprises');
  p.lobby.emettre('hubLocker', { locker: { ...casier(), slot1: 'a77', slot2: 'a1' }, photos: { W1: 'récente' } });
  assert.equal(p.timers.size, 0);
  assert.equal(premiere().querySelector('.hub-photo').src, 'récente');
  p.chercherTexte('Écarlate');
  assert.equal(premiere().querySelector('.hub-photo').src, 'rouge');
  p.chercherTexte('');
  assert.equal(p.noms()[0], 'Azur', 'couleur choisie restaurée après recherche');
});

test('garage, recherche par marque, rareté, actions et remplacement du catalogue', () => {
  const p = ouvrir();
  p.onglets()[1].click();
  p.compte.cartes = 0;
  assert.deepEqual(p.filtres().map((n) => n.textContent), ['Toutes', 'RARE', 'ÉPIQUE']);
  assert.match(p.body.textContent, /3 voitures/);
  p.chercherTexte('Deux');
  assert.deepEqual(p.noms(), ['Deux']);
  p.chercherTexte('francaise');
  assert.deepEqual(p.noms(), ['Une']);
  assert.equal(chercher(p.cartes()[0], '.btn')[0].disabled, true);
  p.chercherTexte('');
  p.filtres()[2].click();
  assert.deepEqual(p.noms(), ['Deux']);
  assert.equal(p.cartes()[0].querySelector('.hub-photo').src, 'photo2');
  assert.equal(p.compte.cartes, 0, 'garage filtré sans reconstruction');
  const actions = chercher(p.cartes()[0], '.btn');
  actions[0].click();
  actions[1].click();
  assert.deepEqual(p.lobby.envois.slice(-2).map((e) => [e.nom, e.charge.model]), [
    ['hubEquipVehicle', 'two'], ['hubCustomVehicle', 'two'],
  ]);
  p.chercherTexte('francaise');
  assert.match(p.body.textContent, /Aucune voiture ne correspond/);
  p.chercherTexte('');
  p.lobby.emettre('hubLocker', { locker: { vehicles: [{ model: 'neuf', rarete: 'rare' }] } });
  assert.deepEqual(p.noms(), ['neuf'], 'filtre retiré avec la disparition de sa rareté');
  assert.doesNotMatch(p.body.textContent, /1 voitures/);
  p.chercherTexte('neuf');
  assert.deepEqual(p.noms(), ['neuf']);
  p.lobby.emettre('hubLocker', { locker: {} });
  assert.match(p.body.textContent, /Garage indisponible/);
  p.onglets()[0].click();
  assert.match(p.body.textContent, /encore aucune arme/);
  p.hub.close();
  p.lobby.emettre('hubLocker', { locker: casier() });
  assert.equal(p.cartes().length, 0, 'pas de rendu en arrière-plan');
  p.hub.open('inventory');
  assert.equal(p.cartes().length, 99);
});

test('priorité au coloris équipé dans les deux emplacements et choix conservé si la recherche le permet', () => {
  const p = ouvrir({ ...casier(), slot1: 'a77', slot2: 'a1' });
  assert.equal(p.noms()[0], 'Azur');
  assert.equal(p.cartes()[0].querySelector('.hub-card-slot').textContent, 'ARME 2');
  p.chercherTexte('a');
  assert.equal(p.noms()[0], 'Azur');
  p.chercherTexte('');
  p.lobby.emettre('hubLocker', { locker: { ...casier(), slot1: 'a1' } });
  assert.equal(p.noms()[0], 'Azur');
  assert.equal(p.cartes()[0].querySelector('.hub-card-slot').textContent, 'ARME 1');
});

test('chargement, changement de page et réponses de casier en retard', () => {
  const p = ouvrir(null);
  assert.match(p.body.textContent, /Chargement de tes armes/);
  p.onglets()[1].click();
  assert.match(p.body.textContent, /Chargement de tes voitures/);
  p.onglets()[2].click();
  p.lobby.emettre('hubLocker', { locker: casier() });
  assert.match(p.body.textContent, /Ton personnage/);
  p.onglets()[0].click();
  assert.equal(p.cartes().length, 100);
  p.lobby.emettre('hubLocker', { locker: casier() });
  assert.equal(p.document.activeElement, undefined, 'la mise à jour ne vole pas le focus');
});

test('catégories connues d’abord, puis les autres par ordre alphabétique', () => {
  const categories = ['Lanceur', 'Pistolet', 'Arc', 'Précision', '', 'Fusil à pompe', "Fusil d'assaut"];
  const attendu = ['Toutes (7)', "Fusil d'assaut (1)", 'Fusil à pompe (1)', 'Pistolet (1)', 'Précision (1)',
    'Arc (1)', 'Autre (1)', 'Lanceur (1)'];
  for (let n = 0; n < categories.length; n++) {
    const weapons = categories.map((category, i) => ({ ...arme(i + 10), category }));
    assert.deepEqual(ouvrir({ weapons }).filtres().map((c) => c.textContent), attendu);
    categories.push(categories.shift());
  }
});

test('deux recherches avec le même nombre de résultats peuvent déplacer une carte déjà affichée', () => {
  const vehicles = ['Alpha', 'Alpha Bêta', 'Bêta'].map((label, i) => ({ label, model: String(i) }));
  const p = ouvrir({ vehicles });
  p.onglets()[1].click();
  const milieu = p.cartes()[1];
  p.chercherTexte('alpha');
  assert.deepEqual(p.noms(), ['Alpha', 'Alpha Bêta']);
  p.chercherTexte('beta');
  assert.deepEqual(p.noms(), ['Alpha Bêta', 'Bêta']);
  assert.equal(p.cartes()[0], milieu);
});

test('une saisie en retard ne réaffiche pas un inventaire remplacé, fermé ou sans données', () => {
  for (const action of ['personnage', 'fermer', 'invalide']) {
    const p = ouvrir();
    const champ = p.input();
    if (action === 'personnage') p.onglets()[2].click();
    if (action === 'fermer') p.hub.close();
    if (action === 'invalide') p.lobby.emettre('hubLocker', null);
    const avant = p.body.textContent;
    champ.value = 'inconnu';
    champ.ecouteurs.input.forEach((fn) => fn());
    assert.equal(p.body.textContent === avant, true, action);
  }
});
