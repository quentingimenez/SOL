'use strict';
// gf_killcam NUI : vue liste admin (liste_admin.js) contre un DOM factice.
// Lancer depuis la racine :
//   node --test tests/js/killcam_liste_admin.test.js
// Aucun vrai DOM ni vrai timer : les minuteries sont injectees.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const liste = require(path.join(HTML, 'liste_admin.js'));
const SOURCE_INDEX = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
const { formater } = liste;

function uneKillcam(id, extra) {
  return Object.assign({
    id, killedAt: 0, killerName: 'Alpha', killerId: 3, victimName: 'Beta', victimId: 7,
    weapon: 'pistol', mode: 'attack', durationMs: 8000, bytes: 3072,
  }, extra || {});
}

/* Element factice : classes, enfants et ecouteurs suffisent au module. */
function faux(etiquette, classesDepart) {
  const classes = new Set(classesDepart || []);
  const enfants = [];
  const ecouteurs = {};
  return {
    etiquette,
    classes,
    ecouteurs,
    textContent: '',
    tabIndex: undefined,
    get children() { return enfants; },
    get firstChild() { return enfants[0] || null; },
    classList: {
      toggle(nom, force) {
        const actif = force === undefined ? !classes.has(nom) : Boolean(force);
        if (actif) classes.add(nom);
        else classes.delete(nom);
        return actif;
      },
    },
    appendChild(enfant) { enfants.push(enfant); return enfant; },
    removeChild(enfant) {
      const i = enfants.indexOf(enfant);
      if (i >= 0) enfants.splice(i, 1);
      return enfant;
    },
    addEventListener(type, fn) { (ecouteurs[type] = ecouteurs[type] || []).push(fn); },
  };
}

/* Vue de test : elements DOM, minuteries injectees, demandes enregistrees. */
function vueDeTest(delaiMs) {
  const listeVide = faux('p', ['vide', 'hidden']);
  const tableau = faux('table', ['hidden']);
  const lignes = faux('tbody', []);
  const statut = faux('p', []);
  const demandes = [];
  const minuteries = new Map();
  let prochainId = 1;
  const vue = liste.creer({
    document: { createElement: (etiquette) => faux(etiquette, []) },
    listeVide,
    tableau,
    lignes,
    statut,
    delaiMs,
    surDemande: (id) => demandes.push(id),
    setTimeout: (fn, ms) => {
      const id = prochainId;
      prochainId += 1;
      minuteries.set(id, { fn, ms });
      return id;
    },
    clearTimeout: (id) => { minuteries.delete(id); },
  });
  return {
    vue,
    listeVide,
    tableau,
    lignes,
    statut,
    demandes,
    minuteries,
    declencher(ms) {
      for (const [id, minuterie] of minuteries) {
        if (minuterie.ms !== ms) continue;
        minuteries.delete(id);
        minuterie.fn();
      }
    },
  };
}

test('formater : heure locale au format hh:mm:ss, tirets si la date est invalide', () => {
  assert.match(formater.heureLocale(0), /^\d{2}:\d{2}:\d{2}$/);
  assert.equal(formater.heureLocale(undefined), '--:--:--');
  assert.equal(formater.heureLocale('pas une date'), '--:--:--');
});

test('formater : mode, joueur, taille et duree', () => {
  assert.equal(formater.libelleMode('attack'), 'Attaque');
  assert.equal(formater.libelleMode('redzone'), 'Zone rouge');
  assert.equal(formater.libelleMode('autre'), 'autre');
  assert.equal(formater.libelleMode(undefined), '-');
  assert.equal(formater.libelleJoueur('Alpha', 3), 'Alpha #3');
  assert.equal(formater.libelleJoueur('Alpha'), 'Alpha');
  assert.equal(formater.libelleJoueur(undefined, 7), '? #7');
  assert.equal(formater.libelleJoueur('', null), '?');
  assert.equal(formater.tailleKo(4096), '4 Ko');
  assert.equal(formater.tailleKo(0), '-');
  assert.equal(formater.tailleKo(undefined), '-');
  assert.equal(formater.dureeSecondes(8000), '8,0 s');
  assert.equal(formater.dureeSecondes(1500), '1,5 s');
  assert.equal(formater.dureeSecondes(0), '-');
});

test('afficher : une ligne par killcam, avec six cellules', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a'), uneKillcam('k2-b', { killerName: 'Gamma', killerId: 9 })]);
  assert.equal(v.lignes.children.length, 2);
  const cellules = v.lignes.children[0].children.map((td) => td.textContent);
  assert.equal(cellules.length, 6);
  assert.match(cellules[0], /^\d{2}:\d{2}:\d{2}$/);
  assert.deepEqual(cellules.slice(1), ['Alpha #3', 'Beta #7', 'Attaque', '8,0 s', '3 Ko']);
  assert.equal(v.lignes.children[1].children[1].textContent, 'Gamma #9');
  assert.equal(v.tableau.classes.has('hidden'), false);
  assert.equal(v.listeVide.classes.has('hidden'), true);
});

test('afficher : liste vide, message dedie et pas de tableau', () => {
  const v = vueDeTest();
  v.vue.afficher([]);
  assert.equal(v.lignes.children.length, 0);
  assert.equal(v.listeVide.classes.has('hidden'), false);
  assert.equal(v.tableau.classes.has('hidden'), true);
});

test('afficher : ignore les entrees qui ne sont pas des objets', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a'), null, 'texte']);
  assert.equal(v.lignes.children.length, 1);
  assert.equal(v.tableau.classes.has('hidden'), false);
});

test('clic sur une ligne : demande du clip, ligne surlignee, statut chargement', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a')]);
  const ligne = v.lignes.children[0];
  ligne.ecouteurs.click[0]();
  assert.deepEqual(v.demandes, ['k1-a']);
  assert.equal(ligne.classes.has('en-attente'), true);
  assert.equal(v.statut.textContent, 'chargement…');
});

test('Entree sur une ligne : meme demande ; les autres touches ne demandent rien', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a')]);
  const ligne = v.lignes.children[0];
  let annulations = 0;
  ligne.ecouteurs.keydown[0]({ key: 'a', preventDefault() { annulations += 1; } });
  assert.deepEqual(v.demandes, []);
  ligne.ecouteurs.keydown[0]({ key: 'Enter', preventDefault() { annulations += 1; } });
  assert.deepEqual(v.demandes, ['k1-a']);
  assert.equal(annulations, 1);
});

test('sans reponse au bout de 20 s : message d echec, ligne non surlignee', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a')]);
  const ligne = v.lignes.children[0];
  ligne.ecouteurs.click[0]();
  assert.equal(liste.DELAI_CHARGEMENT_MS, 20000);
  v.declencher(liste.DELAI_CHARGEMENT_MS);
  assert.equal(v.statut.textContent, 'Killcam indisponible : clip expiré ou non reçu.');
  assert.equal(ligne.classes.has('en-attente'), false);
});

test('annulerAttente : retire le delai et le surlignage, sans toucher au statut', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a')]);
  const ligne = v.lignes.children[0];
  ligne.ecouteurs.click[0]();
  v.vue.annulerAttente();
  assert.equal(v.minuteries.size, 0);
  assert.equal(ligne.classes.has('en-attente'), false);
  assert.equal(v.statut.textContent, 'chargement…');
});

test('afficher : annule une attente en cours et vide le statut', () => {
  const v = vueDeTest();
  v.vue.afficher([uneKillcam('k1-a')]);
  v.lignes.children[0].ecouteurs.click[0]();
  v.vue.afficher([uneKillcam('k2-b')]);
  assert.equal(v.minuteries.size, 0);
  assert.equal(v.statut.textContent, '');
});

test('definirStatut : pose le texte, puis le vide sans argument', () => {
  const v = vueDeTest();
  v.vue.definirStatut('Lecture impossible : test');
  assert.equal(v.statut.textContent, 'Lecture impossible : test');
  v.vue.definirStatut();
  assert.equal(v.statut.textContent, '');
});

test('clip sans identifiant : aucune demande', () => {
  const v = vueDeTest();
  v.vue.afficher([{ killerName: 'Alpha' }]);
  v.lignes.children[0].ecouteurs.click[0]();
  assert.deepEqual(v.demandes, []);
  assert.equal(v.minuteries.size, 0);
});

test('creer sans elements DOM : aucune erreur', () => {
  const vue = liste.creer({ surDemande: () => {} });
  vue.definirStatut('x');
  vue.afficher([uneKillcam('k1-a')]);
  vue.annulerAttente();
});

test('index.html charge liste_admin.js juste avant app.js', () => {
  const scripts = [...SOURCE_INDEX.matchAll(/<script src="([^"]+)"><\/script>/g)]
    .map((m) => m[1]);
  const position = scripts.indexOf('liste_admin.js');
  assert.ok(position >= 0, 'liste_admin.js absent de index.html');
  assert.equal(scripts[position + 1], 'app.js');
});
