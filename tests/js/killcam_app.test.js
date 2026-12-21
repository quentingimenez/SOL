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
const META_VICTIME = {
  admin: false, killerName: 'Alpha', killerId: 3, victimName: 'Beta', victimId: 7,
  killedAt: 0, weapon: 'pistol', mode: 'attack',
};
const PLAY_VICTIME = {
  action: 'play', session: 7, durationMs: 3000, killerName: 'Alpha', meta: META_VICTIME,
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
    weapon: 'pistol', mode: 'attack', durationMs: 8000, bytes: 3072,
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
  const transferts = [];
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
      const endpoint = url.split('/').pop();
      if (endpoint.startsWith('killcamVideo?') || endpoint.startsWith('killcamUpload?')) {
        transferts.push({ endpoint, requete });
        if (opts.transfert) return opts.transfert(endpoint, requete);
        return Promise.resolve({ ok: true, arrayBuffer: async () => Uint8Array.from(OCTETS).buffer });
      }
      posts.push({ endpoint, corps: JSON.parse(requete.body) });
      return Promise.resolve({});
    },
    Uint8Array,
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
      formaterTemps: (ms) => String(ms) + ' ms',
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
    transferts,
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
  assert.equal(page.transferts[0].endpoint, 'killcamVideo?session=7');
  assert.equal(page.transferts[0].requete.method, 'POST');
  assert.equal(page.transferts[0].requete.cache, 'no-store');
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
  assert.equal(page.posts.at(-1).corps.session, 7);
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
  assert.equal(page.posts.at(-1).corps.session, 7);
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
  assert.equal(page.posts.at(-1).corps.session, 7);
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
  page.envoyer({ action: 'adminList', session: 31, clips: [uneKillcam('k1-a')] });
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
  assert.equal(page.posts.at(-1).corps.session, 7);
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
  assert.equal(page.posts.at(-1).corps.session, 7);
  assert.equal(cachee(page.elements.replay), true);
});

test('bouton Passer : killcamSkip', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.elements.passer.ecouteurs.click[0]();
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamSkip']);
  assert.equal(page.posts.at(-1).corps.session, 7);
});

test('erreur du lecteur victime : killcamError avec la raison, page fermee', () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  page.lecteurs[0].deps.onErreur('decodage impossible');
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamError', corps: { session: 7, reason: 'decodage impossible' },
  });
  assert.equal(cachee(page.elements.replay), true);
});

test('play sans segment lisible : killcamError, aucun lecteur cree', () => {
  const page = ouvrirPage();
  page.envoyer(Object.assign({}, PLAY_VICTIME, { session: 0 }));
  assert.equal(page.lecteurs.length, 0);
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamError', corps: { session: 0, reason: 'aucun segment lisible' },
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
    action: 'adminList', session: 31,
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
  page.envoyer({ action: 'adminList', session: 31, clips: [] });
  assert.equal(page.elements.lignes.children.length, 0);
  assert.equal(cachee(page.elements.listeVide), false);
  assert.equal(cachee(page.elements.tableau), true);
});

test('clic sur une killcam : killcamAdminWatch avec son id, puis message apres 20 s sans clip', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', session: 31, clips: [uneKillcam('k1-a')] });
  const ligne = page.elements.lignes.children[0];
  ligne.ecouteurs.click[0]();
  assert.deepEqual(page.posts.at(-1), { endpoint: 'killcamAdminWatch', corps: { id: 'k1-a', session: 31 } });
  assert.equal(page.elements.statut.textContent, 'chargement…');
  assert.equal(ligne.classes.has('en-attente'), true);
  page.declencher(DELAI_CHARGEMENT_MS);
  assert.match(page.elements.statut.textContent, /^Killcam indisponible/);
  assert.equal(ligne.classes.has('en-attente'), false);
});

test('lecture admin : pas de fermeture automatique, Echap revient a la liste sans callback', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', session: 31, clips: [uneKillcam('k1-a')] });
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
  assert.deepEqual(page.posts.at(-1), { endpoint: 'killcamAdminClose', corps: { session: 31 } });
  assert.equal(cachee(page.elements.liste), true);
});

test('bouton Fermer de la liste : killcamAdminClose, liste masquee', () => {
  const page = ouvrirPage();
  page.envoyer({ action: 'adminList', session: 31, clips: [uneKillcam('k1-a')] });
  page.elements.fermerListe.ecouteurs.click[0]();
  assert.deepEqual(page.posts.at(-1), { endpoint: 'killcamAdminClose', corps: { session: 31 } });
  assert.equal(cachee(page.elements.liste), true);
});

test('clip binaire de plus de 64 Kio intact, y compris les octets nuls et non UTF-8', async () => {
  const octets = Uint8Array.from({ length: 70001 }, (_, i) => i % 256);
  const page = ouvrirPage({ capture: capturePresente({ ok: true, octets }) });
  page.envoyer({ action: 'clip', ticket: 't-1', durationMs: 8000 });
  await attendre();
  assert.equal(page.transferts.length, 1);
  const { endpoint, requete } = page.transferts[0];
  assert.equal(endpoint, 'killcamUpload?ticket=t-1');
  assert.equal(requete.method, 'POST');
  assert.equal(requete.body, octets, 'envoi direct de la vue du muxeur');
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('une capture vide ou de type incorrect est refusée avant le transfert', async () => {
  for (const octets of [new Uint8Array(0), [1, 2, 3], null]) {
    const page = ouvrirPage({ capture: capturePresente({ ok: true, octets }) });
    page.envoyer({ action: 'clip', ticket: 'vide', durationMs: 8000 });
    await attendre();
    assert.equal(page.transferts.length, 0);
    assert.deepEqual(endpoints(page), ['killcamReady', 'killcamClip']);
    assert.equal(page.posts.at(-1).corps.ok, false);
  }
});

test('échec du pont binaire, un seul signal de refus par ticket', async () => {
  for (const transfert of [async () => ({ ok: false }), async () => { throw Error('réseau'); }]) {
    const page = ouvrirPage({ capture: capturePresente({ ok: true, octets: Uint8Array.from(OCTETS) }), transfert });
    page.envoyer({ action: 'clip', ticket: 't-2', durationMs: 8000 });
    await attendre();
    assert.deepEqual(endpoints(page), ['killcamReady', 'killcamClip']);
    assert.equal(page.posts[1].corps.ok, false);
    assert.equal(page.posts[1].corps.ticket, 't-2');
  }
});

test('chargement binaire en retard après fermeture ou changement de clip', async () => {
  let resoudre;
  const page = ouvrirPage({ transfert: (nom) => nom.endsWith('=7')
    ? new Promise((ok) => { resoudre = ok; })
    : Promise.resolve({ ok: true, arrayBuffer: async () => Uint8Array.from(OCTETS).buffer }) });
  page.envoyer(PLAY_VICTIME);
  page.envoyer({ action: 'close' });
  page.envoyer({ ...PLAY_VICTIME, session: 8 });
  await attendre();
  resoudre({ ok: true, arrayBuffer: async () => Uint8Array.from([0]).buffer });
  await attendre();
  assert.equal(page.lecteurs[0].octets, null);
  assert.equal(page.lecteurs[1].lu, true);
  assert.equal(page.lecteurs[0].detruit, true);
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('une erreur binaire tardive ne ferme pas la nouvelle vue', async () => {
  let refuser;
  const page = ouvrirPage({ transfert: () => new Promise((_, ko) => { refuser = ko; }) });
  page.envoyer(PLAY_VICTIME);
  page.envoyer({ action: 'close' });
  refuser(Error('expiré'));
  await attendre();
  assert.deepEqual(endpoints(page), ['killcamReady']);
});

test('transfert vide, rejet HTTP ou erreur réseau, le focus est libéré', async () => {
  for (const transfert of [
    async () => ({ ok: false }),
    async () => ({ ok: true, arrayBuffer: async () => new ArrayBuffer(0) }),
    async () => { throw Error('réseau'); },
  ]) {
    const page = ouvrirPage({ transfert });
    page.envoyer(PLAY_VICTIME);
    await attendre();
    assert.equal(cachee(page.elements.replay), true);
    assert.deepEqual(endpoints(page), ['killcamReady', 'killcamError']);
  }
});

test('le bandeau ne réécrit pas les mêmes textes à chaque rafraîchissement', async () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  await attendre();
  let changements = 0;
  for (const element of [page.elements.lecture, page.elements.temps]) {
    const texte = element.textContent;
    Object.defineProperty(element, 'textContent', {
      get: () => texte, set: () => { changements++; },
    });
  }
  for (let i = 0; i < 10; i++) page.lecteurs[0].deps.onTemps();
  assert.equal(changements, 0);
});

test('progression, temps et vitesse ne changent que lorsque la valeur affichée change', async () => {
  const page = ouvrirPage();
  const { remplissage, progression, temps } = page.elements;
  let largeur, ecritures = 0, attributs = 0, vitesses = 0;
  Object.defineProperty(remplissage.style, 'width', {
    get: () => largeur,
    set: (valeur) => {
      // CSSStyleDeclaration normalise les décimales inutiles.
      largeur = parseFloat(valeur) + '%';
      ecritures++;
    },
  });
  const attribut = progression.setAttribute;
  progression.setAttribute = (nom, valeur) => {
    if (nom === 'aria-valuenow') attributs++;
    attribut(nom, valeur);
  };
  for (const bouton of page.boutonsVitesse) {
    const toggle = bouton.classList.toggle;
    bouton.classList.toggle = (nom, actif) => {
      if (nom === 'actif') vitesses++;
      return toggle(nom, actif);
    };
  }
  page.envoyer(PLAY_VICTIME);
  await attendre();
  const lecteur = page.lecteurs[0];
  const etat = { ...lecteur.etat(), tempsMs: 1500, vitesse: 0.5 };
  lecteur.etat = () => etat;
  for (let i = 0; i < 10; i++) lecteur.deps.onTemps();
  assert.equal(largeur, '50%');
  assert.equal(progression.getAttribute('aria-valuenow'), '50');
  assert.equal(temps.textContent, '1500 ms / 3000 ms');
  assert.deepEqual(page.boutonsVitesse.map(b => b.classList.contains('actif')), [false, true, false]);
  assert.equal(ecritures, 2, 'deux valeurs de progression');
  assert.equal(attributs, 2, 'deux valeurs pour le lecteur d’écran');
  assert.equal(vitesses, 6, 'deux vitesses pour trois boutons');
});

test('message clip : echec de la capture relaye avec sa raison', async () => {
  const page = ouvrirPage({ capture: capturePresente({ ok: false, reason: 'anneau vide' }) });
  page.envoyer({ action: 'clip', ticket: 't-3', durationMs: 8000 });
  await attendre();
  assert.deepEqual(page.posts.at(-1), {
    endpoint: 'killcamClip', corps: { ticket: 't-3', ok: false, reason: 'anneau vide' },
  });
});

test('une exception au moment du clip rend immédiatement son ticket', async () => {
  for (const clip of [() => { throw Error('interrompu'); }, async () => { throw Error('interrompu'); }]) {
    const page = ouvrirPage({ capture: { createCapture: () => ({ clip }) } });
    page.envoyer({ action: 'clip', ticket: 't-4' });
    await attendre();
    assert.deepEqual(page.posts.at(-1), {
      endpoint: 'killcamClip', corps: { ticket: 't-4', ok: false, reason: 'interrompu' },
    });
    assert.equal(page.transferts.length, 0);
  }
});

test('sans encodeur le HUD reste inoffensif et une demande de clip échoue proprement', () => {
  for (const capture of [null, { createCapture: () => ({}) }]) {
    const page = ouvrirPage({ capture });
    page.envoyer({ action: 'init', config: { width: 1280, height: 720 } });
    page.envoyer({ action: 'hud', message: { type: 'vitals' } });
    page.envoyer({ action: 'identite', nom: 'Alpha', id: 33 });
    page.envoyer({ action: 'clip', ticket: 't-4' });
    assert.deepEqual(endpoints(page), ['killcamReady', 'killcamClip']);
    assert.equal(page.posts.at(-1).corps.ok, false);
  }
});

test('la page initialise une seule capture et lui transmet le HUD, le nom et l’heure', async () => {
  const etapes = [];
  const page = ouvrirPage({ capture: { createCapture(opts) {
    etapes.push(opts.config.width);
    return {
      setConfig: config => etapes.push(config.height),
      hud: message => etapes.push(message.type),
      hudEtat: etat => etapes.push(etat.vie),
      horloge: ms => etapes.push(ms),
      identite: joueur => etapes.push(joueur.nom, joueur.id),
      start: () => etapes.push('début'),
      stop: () => etapes.push('fin'),
      clip: duree => { etapes.push(duree); return { ok: false }; },
    };
  } } });
  page.envoyer({ action: 'init', config: { width: 1280, height: 720 } });
  page.envoyer({ action: 'hud', message: { type: 'vitals' } });
  page.envoyer({ action: 'hudEtat', etat: { vie: 84 } });
  page.envoyer({ action: 'horloge', epochMs: 135000 });
  page.envoyer({ action: 'identite', nom: 'Alpha', id: 33 });
  page.envoyer({ action: 'start' });
  for (const durationMs of [5000, undefined, -30]) {
    page.envoyer({ action: 'clip', ticket: 't-5', durationMs });
  }
  page.envoyer({ action: 'stop' });
  await attendre();
  assert.deepEqual(etapes, [1280, 720, 'vitals', 84, 135000, 'Alpha', 33, 'début', 5000, 8000, 8000, 'fin']);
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

test('la garde de la victime ne ferme jamais la liste admin qui a pris la suite', async () => {
  const page = ouvrirPage();
  page.envoyer(PLAY_VICTIME);
  await attendre();
  page.envoyer({ action: 'adminList', session: 31, clips: [uneKillcam('k1-a')] });
  page.declencher(GARDE_VICTIME_MS);
  assert.equal(cachee(page.elements.liste), false);
  assert.equal(page.lecteurs[0].detruit, true);
  assert.deepEqual(endpoints(page), ['killcamReady']);
  page.touche('Escape');
  assert.deepEqual(endpoints(page), ['killcamReady', 'killcamAdminClose']);
});

test('la dernière image du clip précédent reste masquée pendant le chargement', async () => {
  let resoudre;
  const page = ouvrirPage({ transfert: async (nom) => ({
    ok: true, arrayBuffer: () => nom.endsWith('=8')
      ? new Promise((ok) => { resoudre = ok; }) : Uint8Array.from(OCTETS).buffer,
  }) });
  page.envoyer(PLAY_ADMIN);
  await attendre();
  assert.notEqual(page.elements.ecran.style.visibility, 'hidden');
  page.envoyer({ ...PLAY_VICTIME, session: 8, killerName: 'Nouveau' });
  await attendre();
  assert.equal(page.elements.ecran.style.visibility, 'hidden');
  assert.equal(cachee(page.elements.passer), false);
  resoudre(Uint8Array.from(OCTETS).buffer);
  await attendre();
  assert.notEqual(page.elements.ecran.style.visibility, 'hidden');
  assert.equal(page.lecteurs[1].lu, true);
});
