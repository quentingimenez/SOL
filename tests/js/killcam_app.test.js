'use strict';
// gf_killcam NUI : glue de la page (app.js) contre un DOM factice.
// Lancer depuis la racine :
//   node --test tests/js/killcam_app.test.js
// app.js s'execute dans un contexte vm isole : aucun vrai DOM, reseau ni timer.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const SOURCE_LISTE = fs.readFileSync(path.join(HTML, 'liste_admin.js'), 'utf8');
const SOURCE_APP = fs.readFileSync(path.join(HTML, 'app.js'), 'utf8');
const SOURCE_INDEX = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
const SOURCE_CSS = fs.readFileSync(path.join(HTML, 'style.css'), 'utf8');

const DELAI_CHARGEMENT_MS = 20000;
/* Garde-fou victime : 30 s de visionnage (Config.Video.MaxWatchMs) plus 1 s. */
const GARDE_VICTIME_MS = 31000;
const OCTETS = [0x1a, 0x45, 0xdf, 0xa3, 1, 2, 3];
const SEGMENT = Buffer.from(OCTETS).toString('base64');
const META_VICTIME = {
  admin: false, killerName: 'Alpha', killerId: 3, victimName: 'Beta', victimId: 7,
  killedAt: 0, weapon: 'pistol', mode: 'attack',
};
const PLAY_VICTIME = {
  action: 'play', segments: [SEGMENT], durationMs: 3000, killerName: 'Alpha', meta: META_VICTIME,
};
const PLAY_ADMIN = Object.assign({}, PLAY_VICTIME, {
  meta: Object.assign({}, META_VICTIME, { admin: true }),
});

const attendre = () => new Promise((resolve) => setImmediate(resolve));
const endpoints = (page) => page.posts.map((post) => post.endpoint);
const cachee = (element) => element.classes.has('hidden');

function uneKillcam(id, extra) {
  return Object.assign({
    id, killedAt: 0, killerName: 'Alpha', killerId: 3, victimName: 'Beta', victimId: 7,
    weapon: 'pistol', mode: 'attack', durationMs: 8000, chars: 4096,
  }, extra || {});
}

/* Classes initiales de chaque element, lues dans index.html (#replay est masque au depart). */
function classesInitiales() {
  const classes = {};
  const balise = /<[a-z]+\b([^>]*)>/g;
  let m = balise.exec(SOURCE_INDEX);
  while (m !== null) {
    const id = /\bid="([^"]+)"/.exec(m[1]);
    if (id) {
      const classe = /\bclass="([^"]*)"/.exec(m[1]);
      classes[id[1]] = classe ? classe[1].split(/\s+/).filter(Boolean) : [];
    }
    m = balise.exec(SOURCE_INDEX);
  }
  return classes;
}

/* Element factice : classes, attributs, enfants et ecouteurs suffisent a app.js. */
function faux(etiquette, classesDepart) {
  const classes = new Set(classesDepart || []);
  const enfants = [];
  const ecouteurs = {};
  const attributs = {};
  return {
    etiquette,
    classes,
    ecouteurs,
    style: {},
    textContent: '',
    get children() { return enfants; },
    get firstChild() { return enfants[0] || null; },
    classList: {
      toggle(nom, force) {
        const actif = force === undefined ? !classes.has(nom) : Boolean(force);
        if (actif) classes.add(nom);
        else classes.delete(nom);
        return actif;
      },
      contains(nom) { return classes.has(nom); },
    },
    setAttribute(nom, valeur) { attributs[nom] = String(valeur); },
    getAttribute(nom) { return nom in attributs ? attributs[nom] : null; },
    addEventListener(type, fn) { (ecouteurs[type] = ecouteurs[type] || []).push(fn); },
    appendChild(enfant) { enfants.push(enfant); return enfant; },
    removeChild(enfant) {
      const i = enfants.indexOf(enfant);
      if (i >= 0) enfants.splice(i, 1);
      return enfant;
    },
    getBoundingClientRect() { return { left: 0, width: 100 }; },
    setPointerCapture() {},
    blur() {},
  };
}

/* Lecteur factice : enregistre ce que app.js lui demande, sans decoder. */
function fauxLecteur(deps) {
  return {
    deps,
    octets: null,
    lu: false,
    detruit: false,
    charger(octets) { this.octets = octets; return Promise.resolve(); },
    lire() { this.lu = true; },
    basculer() { this.lu = !this.lu; },
    aller() {},
    reculer() {},
    avancer() {},
    imagePrecedente() {},
    imageSuivante() {},
    vitesse() {},
    etat() { return { tempsMs: 0, dureeMs: 3000, enLecture: this.lu, vitesse: 1, image: 0, images: 90 }; },
    detruire() { this.detruit = true; },
  };
}

/* Capture factice : createCapture renvoie un objet dont clip() donne `resultat`. */
function capturePresente(resultat) {
  return {
    createCapture: () => ({
      setConfig() {},
      start() { return Promise.resolve(); },
      stop() {},
      clip: () => resultat,
    }),
  };
}

/* Ouvre la page dans un contexte isole. `capture` remplace la globale GFKillcamCapture. */
function ouvrirPage(options) {
  const opts = options || {};
  const initiales = classesInitiales();
  const elements = {};
  for (const id of Object.keys(initiales)) elements[id] = faux(id, initiales[id]);
  const boutonsVitesse = ['0.25', '0.5', '1'].map((valeur) => {
    const bouton = faux('button', ['bouton']);
    bouton.setAttribute('data-vitesse', valeur);
    return bouton;
  });
  const ecouteurs = {};
  const posts = [];
  const lecteurs = [];
  const minuteries = new Map();
  let prochainId = 1;

  const contexte = {
    GetParentResourceName: () => 'gf_killcam',
    document: {
      getElementById: (id) => elements[id] || null,
      querySelectorAll: (selecteur) => (selecteur === '[data-vitesse]' ? boutonsVitesse : []),
      createElement: (etiquette) => faux(etiquette, []),
    },
    addEventListener: (type, fn) => { (ecouteurs[type] = ecouteurs[type] || []).push(fn); },
    fetch: (url, requete) => {
      posts.push({ endpoint: url.split('/').pop(), corps: JSON.parse(requete.body) });
      return Promise.resolve({});
    },
    atob: (texte) => Buffer.from(texte, 'base64').toString('binary'),
    setTimeout: (fn, delai) => {
      const id = prochainId;
      prochainId += 1;
      minuteries.set(id, { fn, delai });
      return id;
    },
    clearTimeout: (id) => { minuteries.delete(id); },
    performance: { now: () => 0 },
    GFKillcamDemux: { lireWebm: () => null },
    GFKillcamLecteur: {
      creer(deps) {
        const lecteur = fauxLecteur(deps);
        lecteurs.push(lecteur);
        return lecteur;
      },
      formaterTemps: () => '0:00.00',
    },
  };
  if (opts.capture) contexte.GFKillcamCapture = opts.capture;
  vm.createContext(contexte);
  vm.runInContext(SOURCE_LISTE, contexte, { filename: 'liste_admin.js' });
  vm.runInContext(SOURCE_APP, contexte, { filename: 'app.js' });

  return {
    elements,
    boutonsVitesse,
    posts,
    lecteurs,
    minuteries,
    envoyer(data) {
      for (const fn of ecouteurs.message || []) fn({ data });
    },
    touche(key) {
      for (const fn of ecouteurs.keydown || []) fn({ key, code: key, preventDefault() {} });
    },
    /* Declenche la minuterie de ce delai (garde-fou, delai de chargement). */
    declencher(delai) {
      for (const [id, minuterie] of minuteries) {
        if (minuterie.delai !== delai) continue;
        minuteries.delete(id);
        minuterie.fn();
      }
    },
  };
}

test('annonce la page prete au chargement', () => {
  const page = ouvrirPage();
  assert.deepEqual(page.posts, [{ endpoint: 'killcamReady', corps: {} }]);
});

test('play victime : lance le lecteur avec le segment, bandeau et bouton Passer', async () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  const lecteur = page.lecteurs[0];
  assert.equal(page.lecteurs.length, 1);
  assert.equal(lecteur.deps.canvas, page.elements.ecran);
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(cachee(page.elements.liste), true);
  assert.equal(page.elements.tueur.textContent, 'Alpha');
  assert.equal(cachee(page.elements.detail), true);
  assert.equal(cachee(page.elements.passer), false);
  assert.equal(cachee(page.elements.retourListe), true);
  await attendre();
  assert.equal(lecteur.lu, true);
  assert.deepEqual(Array.from(lecteur.octets), OCTETS);
});

test('fin de lecture victime : dernière image, relecture puis Échap', async () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  await attendre();
  const lecteur = page.lecteurs[0];
  lecteur.lu = false;
  lecteur.etat = () => ({ tempsMs: 3000, dureeMs: 3000, enLecture: lecteur.lu, vitesse: 1, image: 89, images: 90 });
  lecteur.deps.onFin();
  assert.deepEqual(endpoints(page), ['killcamReady']);
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(lecteur.detruit, false);
  assert.equal(page.elements.lecture.textContent, 'Revoir');
  page.touche(' ');
  assert.equal(lecteur.lu, true);
  page.touche('Escape');
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamSkip']);
  assert.equal(cachee(page.elements.replay), true);
});

test('garde-fou victime : killcamEnded a 31 s, seulement, et pas avant', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  assert.deepEqual([...page.minuteries.values()].map((m) => m.delai), [GARDE_VICTIME_MS]);
  page.declencher(PLAY_VICTIME.durationMs + 5000);
  assert.deepEqual(endpoints(page), ['killcamReady']);
  assert.equal(cachee(page.elements.replay), false);
  page.declencher(GARDE_VICTIME_MS);
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamEnded']);
  assert.equal(cachee(page.elements.replay), true);
});

test('pause et retour en arriere victime : rien ne ferme la lecture avant le garde-fou', () => {
  const page = ouvrirPage();
  page.envoyer(Object.assign({}, PLAY_VICTIME, { durationMs: 8000 }));
  page.elements.lecture.ecouteurs.click[0]();   /* pause */
  page.elements.moins2.ecouteurs.click[0]();    /* -2 s */
  page.touche(' ');                             /* reprise */
  page.touche(' ');                             /* pause */
  page.touche('ArrowLeft');                     /* -2 s */
  page.declencher(8000 + 5000);                 /* ancien garde-fou : sans effet */
  assert.deepEqual(endpoints(page), ['killcamReady']);
  assert.equal(cachee(page.elements.replay), false);
  page.declencher(GARDE_VICTIME_MS);
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamEnded']);
  assert.equal(cachee(page.elements.replay), true);
});

/* --- Attente victime (message « pending ») : calque noir, sans commandes ni focus. */

test('pending : calque noir avec le tueur et le chargement, sans commandes, sans message', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'pending', id: 't-9', killerName: 'Alpha' });
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(cachee(page.elements.attente), false);
  assert.equal(cachee(page.elements.commandes), true);
  assert.equal(cachee(page.elements.ecran), true);
  assert.equal(cachee(page.elements.liste), true);
  assert.equal(page.elements.tueur.textContent, 'Alpha');
  assert.equal(cachee(page.elements.detail), true);
  assert.equal(page.lecteurs.length, 0);
  assert.equal(page.minuteries.size, 0);
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('pending sans nom de tueur : le nom est remplace par ?', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'pending', id: 't-9' });
  assert.equal(page.elements.tueur.textContent, '?');
});

test('pending : Echap ne fait rien, aucun message', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'pending', id: 't-9', killerName: 'Alpha' });
  page.touche('Escape');
  page.touche(' ');
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(cachee(page.elements.attente), false);
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('pending pendant une lecture : ignore, la lecture continue', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.envoyer({ action: 'pending', id: 't-9', killerName: 'Gamma' });
  assert.equal(page.elements.tueur.textContent, 'Alpha');
  assert.equal(cachee(page.elements.attente), true);
  assert.equal(cachee(page.elements.commandes), false);
  assert.equal(page.lecteurs[0].detruit, false);
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('pending pendant la liste admin : ignore, la liste garde le focus', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', clips: [uneKillcam('k1-a')] });
  page.envoyer({ action: 'pending', id: 't-9', killerName: 'Gamma' });
  assert.equal(cachee(page.elements.liste), false);
  assert.equal(cachee(page.elements.replay), true);
  assert.equal(cachee(page.elements.attente), true);
});

test('play remplace l attente par le lecteur, sur le meme calque', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'pending', id: 't-9', killerName: 'Alpha' });
  page.envoyer(PLAY_VICTIME);
  assert.equal(page.lecteurs.length, 1);
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(cachee(page.elements.attente), true);
  assert.equal(cachee(page.elements.commandes), false);
  assert.equal(cachee(page.elements.ecran), false);
  assert.equal(page.elements.tueur.textContent, 'Alpha');
});

test('close ferme l attente sans rien envoyer', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'pending', id: 't-9', killerName: 'Alpha' });
  page.envoyer({ action: 'close' });
  assert.equal(cachee(page.elements.replay), true);
  assert.equal(cachee(page.elements.attente), true);
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('pending apres une lecture terminee : nouvel ecran d attente', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.lecteurs[0].deps.onFin();
  page.touche('Escape');
  page.envoyer({ action: 'pending', id: 't-10', killerName: 'Beta' });
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(cachee(page.elements.attente), false);
  assert.equal(page.elements.tueur.textContent, 'Beta');
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamSkip']);
});

test('attente : texte « Chargement de la killcam… » et animation CSS sobre, figee si reduite', () => {
  assert.match(SOURCE_INDEX, /Chargement de la killcam…/);
  assert.match(SOURCE_CSS, /@keyframes attente-glisse/);
  assert.match(SOURCE_CSS, /prefers-reduced-motion/);
});

test('calque de lecture et d attente : noir opaque en plein ecran', () => {
  const bloc = /#replay\s*\{([^}]*)\}/.exec(SOURCE_CSS);
  assert.ok(bloc, '#replay absent de style.css');
  assert.match(bloc[1], /position:\s*fixed;/);
  assert.match(bloc[1], /top:\s*0;/);
  assert.match(bloc[1], /bottom:\s*0;/);
  assert.match(bloc[1], /background:\s*#000;/);
});

test('Echap pendant la lecture victime : killcamSkip une seule fois', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.touche('Escape');
  page.touche('Escape');
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamSkip']);
  assert.equal(cachee(page.elements.replay), true);
});

test('bouton Passer : killcamSkip', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.elements.passer.ecouteurs.click[0]();
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamSkip']);
});

test('erreur du lecteur victime : killcamError avec la raison, page fermee', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.lecteurs[0].deps.onErreur('decodage impossible');
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamError', corps: { reason: 'decodage impossible' },
  });
  assert.equal(cachee(page.elements.replay), true);
});

test('play sans segment lisible : killcamError, aucun lecteur cree', () => {
  const page = ouvrirPage();
  page.envoyer(Object.assign({}, PLAY_VICTIME, { segments: [] }));
  assert.equal(page.lecteurs.length, 0);
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamError', corps: { reason: 'aucun segment lisible' },
  });
});

test('close ferme tout sans rien envoyer, y compris une fin tardive du lecteur', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.envoyer({ action: 'close' });
  page.lecteurs[0].deps.onFin();
  assert.deepEqual(endpoints(page), ['killcamReady']);
  assert.equal(cachee(page.elements.replay), true);
  assert.equal(page.lecteurs[0].detruit, true);
});

test('adminList : une ligne par killcam, avec heure, tueur, victime, mode, duree et taille', () => {
  const page = ouvrirPage();
  page.envoyer({
    action: 'adminList',
    clips: [uneKillcam('k1-a'), uneKillcam('k2-b', { killerName: 'Gamma', killerId: 9 })],
  });
  const lignes = page.elements.lignes.children;
  assert.equal(lignes.length, 2);
  const cellules = lignes[0].children.map((td) => td.textContent);
  assert.equal(cellules.length, 6);
  assert.match(cellules[0], /^\d{2}:\d{2}:\d{2}$/);
  assert.deepEqual(cellules.slice(1), ['Alpha #3', 'Beta #7', 'Attaque', '8,0 s', '3 Ko']);
  assert.equal(lignes[1].children[1].textContent, 'Gamma #9');
  assert.equal(cachee(page.elements.tableau), false);
  assert.equal(cachee(page.elements.listeVide), true);
  assert.equal(cachee(page.elements.liste), false);
});

test('adminList vide : message dedie, pas de tableau', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', clips: [] });
  assert.equal(page.elements.lignes.children.length, 0);
  assert.equal(cachee(page.elements.listeVide), false);
  assert.equal(cachee(page.elements.tableau), true);
});

test('clic sur une killcam : killcamAdminWatch avec son id, puis message apres 20 s sans clip', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', clips: [uneKillcam('k1-a')] });
  const ligne = page.elements.lignes.children[0];
  ligne.ecouteurs.click[0]();
  assert.deepEqual(page.posts.at(-1), { endpoint: 'killcamAdminWatch', corps: { id: 'k1-a' } });
  assert.equal(page.elements.statut.textContent, 'chargement…');
  assert.equal(ligne.classes.has('en-attente'), true);
  page.declencher(DELAI_CHARGEMENT_MS);
  assert.match(page.elements.statut.textContent, /^Killcam indisponible/);
  assert.equal(ligne.classes.has('en-attente'), false);
});

test('lecture admin : pas de fermeture automatique, Echap revient a la liste sans callback', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', clips: [uneKillcam('k1-a')] });
  page.elements.lignes.children[0].ecouteurs.click[0]();
  page.envoyer(PLAY_ADMIN);
  assert.equal(page.minuteries.size, 0);
  assert.equal(cachee(page.elements.passer), true);
  assert.equal(cachee(page.elements.retourListe), false);
  page.lecteurs[0].deps.onFin();
  assert.equal(cachee(page.elements.replay), false);
  assert.equal(endpoints(page).includes('killcamEnded'), false);
  page.touche('Escape');
  assert.equal(cachee(page.elements.replay), true);
  assert.equal(cachee(page.elements.liste), false);
  assert.equal(endpoints(page).includes('killcamSkip'), false);
  assert.equal(endpoints(page).includes('killcamAdminClose'), false);
  page.touche('Escape');
  assert.deepEqual(page.posts.at(-1), { endpoint: 'killcamAdminClose', corps: {} });
  assert.equal(cachee(page.elements.liste), true);
});

test('bouton Fermer de la liste : killcamAdminClose, liste masquee', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', clips: [uneKillcam('k1-a')] });
  page.elements.fermerListe.ecouteurs.click[0]();
  assert.deepEqual(page.posts.at(-1), { endpoint: 'killcamAdminClose', corps: {} });
  assert.equal(cachee(page.elements.liste), true);
});

test('message clip : killcamClip renvoie le ticket et le segment produit par la capture', async () => {
  const page = ouvrirPage({ capture: capturePresente({ ok: true, segments: ['GkXfo'] }) });
  page.envoyer({ action: 'clip', ticket: 't-1', durationMs: 8000 });
  await attendre();
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamClip', corps: { ticket: 't-1', ok: true, segments: ['GkXfo'] },
  });
});

test('message clip : echec de la capture relaye avec sa raison', async () => {
  const page = ouvrirPage({ capture: capturePresente({ ok: false, reason: 'anneau vide' }) });
  page.envoyer({ action: 'clip', ticket: 't-3', durationMs: 8000 });
  await attendre();
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamClip', corps: { ticket: 't-3', ok: false, reason: 'anneau vide' },
  });
});

test('message clip sans capture : killcamClip en echec avec la raison', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'clip', ticket: 't-2', durationMs: 8000 });
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamClip', corps: { ticket: 't-2', ok: false, reason: 'capture indisponible' },
  });
});

test('chaque id lu par app.js existe dans index.html', () => {
  const lus = [...SOURCE_APP.matchAll(/\bel\('([^']+)'\)/g)].map((m) => m[1]);
  const presents = new Set([...SOURCE_INDEX.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
  assert.ok(lus.length >= 15, 'ids lus : ' + lus.length);
  assert.deepEqual(lus.filter((id) => !presents.has(id)), []);
});
