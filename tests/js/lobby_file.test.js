'use strict';
// Petit message de file du lobby (audit PC-04) : fusion pure (file.js), puis la
// vraie page (app.js, modes.js, votes.js) dans un faux DOM. Le message met à
// jour la file, les votes, les joueurs par mode et le nombre en ligne, sans
// rejouer tout l'état.
// Lancer depuis la racine : node --test tests/js/lobby_file.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const LOBBY = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]', 'gf_lobby');
const HTML = path.join(LOBBY, 'html');

function etat() {
  return {
    online: 12,
    build: 'abc',
    modeCooldownMs: 1000,
    me: { id: 1, name: 'Moi', isLeader: true, inLobby: true, character: { gender: 'male' } },
    party: { id: 3, selectedMode: 'attack', launching: false, members: [] },
    modes: [
      { id: 'attack', label: 'Attaque', short: 'Attaque', players: 0, available: true, placeholder: false },
      { id: 'redzone', label: 'Redzone', short: 'Redzone', players: 4, available: true, placeholder: false },
    ],
    queue: file({ joined: false }),
  };
}

function file(champs) {
  return Object.assign({
    mode: 'attack', size: 3, min: 20, max: 30, parties: 2, joined: true,
    maps: [{ id: 'a', name: 'Alpha', votes: 0 }, { id: 'b', name: 'Bravo', votes: 1 }],
  }, champs);
}

// --- Fusion pure ------------------------------------------------------------

function fusion() {
  return require(path.join(HTML, 'js', 'file.js')).appliquer;
}

test('fusion : nombre en ligne, joueurs par mode, file', () => {
  const s = etat();
  s.queue.myVote = 'a';
  assert.equal(fusion()(s, { online: 40, modes: { attack: 30, redzone: false }, queue: file({ size: 9 }) }), true);
  assert.equal(s.online, 40);
  assert.equal(s.modes[0].players, 30);
  assert.equal(s.modes[0].available, true);
  assert.equal(s.modes[1].players, 0);
  assert.equal(s.modes[1].available, false);
  assert.equal(s.queue.size, 9);
  assert.equal(s.queue.myVote, undefined, 'ancien vote effacé');
  assert.equal(s.modes[0].label, 'Attaque');
  assert.equal(s.me.id, 1);
});

test('fusion : mode absent inchangé, mode revenu, file retirée', () => {
  const s = etat();
  s.modes[1].available = false;
  fusion()(s, { modes: { redzone: 2 }, queue: false });
  assert.equal(s.modes[0].players, 0);
  assert.equal(s.modes[0].available, true);
  assert.equal(s.modes[1].available, true);
  assert.equal(s.modes[1].players, 2);
  assert.equal(s.queue, null);
});

test('fusion : un mode absent du message garde ses valeurs', () => {
  const s = etat();
  s.modes[0].players = 7;
  s.modes[0].available = false;
  fusion()(s, { modes: { redzone: 2 }, queue: false });
  assert.equal(s.modes[0].players, 7, 'joueurs gardés');
  assert.equal(s.modes[0].available, false, 'disponibilité gardée');
});

test('fusion : messages inutilisables', () => {
  assert.equal(fusion()(null, {}), false);
  assert.equal(fusion()(etat(), null), false);
  assert.equal(fusion()(etat(), 'x'), false);
  const s = etat();
  assert.equal(fusion()(s, {}), true);
  assert.deepEqual(s, etat(), 'message vide : rien ne change');
  assert.equal(fusion()(s, { online: 'x', modes: 'y' }), true);
  assert.deepEqual(s, etat(), 'champs invalides : rien ne change');
  assert.equal(fusion()({}, { modes: { attack: 1 } }), true);
});

// --- Vraie page dans un faux DOM ---------------------------------------------

class Noeud {
  constructor(tag) {
    this.tag = tag;
    this.children = [];
    this.parentNode = null;
    this.attributs = {};
    this.dataset = {};
    this.ecouteurs = {};
    this.classes = new Set();
    this.disabled = false;
    this.texte = '';
    const classes = this.classes;
    this.classList = {
      add: (c) => classes.add(c),
      remove: (c) => classes.delete(c),
      contains: (c) => classes.has(c),
      toggle: (c, on) => (on ? classes.add(c) : classes.delete(c)),
    };
  }
  set className(v) { this.classes.clear(); String(v).split(/\s+/).filter(Boolean).forEach((c) => this.classes.add(c)); }
  get className() { return [...this.classes].join(' '); }
  set textContent(v) { this.texte = String(v); this.children = []; }
  get textContent() { return this.texte + this.children.map((c) => c.textContent).join(''); }
  set innerHTML(_) {}
  get firstChild() { return this.children[0] || null; }
  get lastChild() { return this.children[this.children.length - 1] || null; }
  setAttribute(k, v) { this.attributs[k] = String(v); }
  addEventListener(nom, fn) { (this.ecouteurs[nom] = this.ecouteurs[nom] || []).push(fn); }
  appendChild(n) { return this.insertBefore(n, null); }
  insertBefore(n, ref) {
    if (n.parentNode) n.parentNode.removeChild(n);
    const i = ref ? this.children.indexOf(ref) : this.children.length;
    this.children.splice(i, 0, n);
    n.parentNode = this;
    return n;
  }
  removeChild(n) {
    this.children = this.children.filter((c) => c !== n);
    n.parentNode = null;
    return n;
  }
  replaceChildren(...liste) {
    this.texte = '';
    this.children.forEach((c) => { c.parentNode = null; });
    this.children = [];
    liste.forEach((n) => this.appendChild(n));
  }
  trouver(classe) {
    for (const c of this.children) {
      if (c.classes.has(classe)) return c;
      const t = c.trouver(classe);
      if (t) return t;
    }
    return null;
  }
}

// Charge la page comme index.html le ferait, jusqu'à votes.js.
function page() {
  const ids = {};
  for (const id of ['app', 'scene-fx', 'boot', 'lobby-chrome', 'creator-root', 'topbar-status',
    'profile-panel', 'build-badge', 'transition-overlay', 'transition-title', 'transition-subtitle',
    'toasts', 'modes-bar', 'map-vote', 'boot-status']) ids[id] = new Noeud('div');
  const recus = [];
  const envois = [];
  const ecouteurs = {};
  const document = {
    documentElement: new Noeud('html'),
    body: new Noeud('body'),
    createElement: (tag) => new Noeud(tag),
    getElementById: (id) => ids[id] || null,
    querySelector: (s) => ids[s.slice(1)] || null,
    addEventListener() {},
  };
  const minuteries = [];
  const window = {
    document,
    setTimeout: (fn, ms) => minuteries.push({ fn, ms }),
    clearTimeout: (id) => { if (minuteries[id - 1]) minuteries[id - 1].fn = null; },
    setInterval: () => 1,
    clearInterval() {},
    addEventListener: (nom, fn) => { ecouteurs[nom] = fn; },
    NUI: { post: (nom, data) => { envois.push({ nom, data }); return new Promise(() => {}); } },
    GFAvatar: { creer: () => new Noeud('div') },
  };
  const contexte = vm.createContext(Object.assign({ window, document, console: { error: (...a) => { throw a[1]; }, warn() {} }, Promise }, {}));
  contexte.globalThis = window;
  const index = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
  const scripts = [...index.matchAll(/<script src="(js\/[^"]+)"/g)].map((m) => m[1]);
  const jusque = scripts.slice(0, scripts.indexOf('js/votes.js') + 1).filter((s) => !/nui|avatar/.test(s));
  for (const s of jusque) {
    // Le module UMD de file.js s'attache à window : pas de module CommonJS ici.
    vm.runInContext(`(function () { var globalThis = window; ${fs.readFileSync(path.join(HTML, s), 'utf8')}\n}).call(window);`,
      contexte, { filename: s });
  }
  window.Lobby.on('state', () => recus.push('state'));
  window.Lobby.on('queue', () => recus.push('queue'));
  return {
    ids, recus, envois, window, minuteries,
    message: (type, data) => ecouteurs.message({ data: { type, data } }),
    bouton: () => ids['modes-bar'].trouver('mode-play'),
    texteBouton: () => ids['modes-bar'].trouver('mode-play-label').textContent,
    indication: () => ids['modes-bar'].trouver('modes-hint').textContent,
    statut: () => ids['modes-bar'].trouver('modes-status').textContent,
    cartes: () => ids['modes-bar'].trouver('modes-grid').children,
    votes: () => ids['map-vote'].trouver('map-vote-row').children,
    cliquer(n) { n.ecouteurs.click.forEach((fn) => fn({ target: n })); },
  };
}

test('page : le petit message met à jour les compteurs, sans état complet', () => {
  const p = page();
  p.message('state', etat());
  assert.deepEqual(p.recus, ['state']);
  assert.equal(p.statut(), 'File Attaque · 3/20 joueurs');
  assert.equal(p.indication(), '');
  assert.equal(p.texteBouton(), 'JOUER');
  assert.equal(p.ids['map-vote'].classes.has('hidden'), true);

  p.message('queue', { online: 57, modes: { attack: 30, redzone: false }, queue: file({ size: 9, myVote: 'b' }) });
  assert.deepEqual(p.recus, ['state', 'queue'], 'aucun second état rejoué');
  assert.match(p.ids['topbar-status'].textContent, /57/, 'nombre en ligne');
  assert.equal(p.texteBouton(), 'QUITTER LA FILE');
  assert.equal(p.bouton().disabled, false);
  assert.equal(p.statut(), 'En file · 9/20 joueurs');
  assert.equal(p.indication(), '');
  assert.equal(p.cartes()[0].trouver('mode-card-players').textContent, '30 joueurs');
  assert.equal(p.cartes()[1].disabled, true, 'mode arrêté');
  assert.equal(p.ids['map-vote'].classes.has('hidden'), false, 'panneau de vote visible');
  assert.equal(p.votes().length, 2);
  assert.equal(p.votes()[1].attributs['aria-pressed'], 'true', 'mon vote');
  assert.equal(p.votes()[1].lastChild.textContent, '1');

  p.message('queue', { online: 57, modes: { attack: 30, redzone: 1 }, queue: file({ joined: false, size: 8 }) });
  assert.equal(p.texteBouton(), 'JOUER');
  assert.equal(p.ids['map-vote'].classes.has('hidden'), true);
  assert.equal(p.cartes()[1].disabled, false, 'mode revenu');
});

test('page : le bouton JOUER est libéré dès que l inscription est confirmée', () => {
  const p = page();
  p.message('state', etat());
  p.cliquer(p.bouton());
  assert.equal(p.envois.filter((e) => e.nom === 'play').length, 1);
  assert.equal(p.bouton().disabled, true, 'demande en vol');

  // Un changement chez les autres ne confirme rien.
  p.message('queue', { online: 5, modes: {}, queue: file({ joined: false, size: 4 }) });
  assert.equal(p.bouton().disabled, true, 'toujours en vol');

  p.message('queue', { online: 5, modes: {}, queue: file({ joined: true, size: 5 }) });
  assert.equal(p.texteBouton(), 'QUITTER LA FILE');
  assert.equal(p.bouton().disabled, false, 'on peut quitter la file');

  // Retrait en vol : le petit message ne rend pas le bouton trop tôt.
  p.cliquer(p.bouton());
  assert.equal(p.envois[p.envois.length - 1].data.cancel, true);
  p.message('queue', { online: 5, modes: {}, queue: file({ joined: true, size: 6 }) });
  assert.equal(p.bouton().disabled, true, 'retrait toujours en vol');
});

test('page : un état complet confirme aussi l inscription, un lancement reste affiché', () => {
  const p = page();
  p.message('state', etat());
  p.cliquer(p.bouton());
  const inscrit = etat();
  inscrit.queue = file({ joined: true });
  p.message('state', inscrit);
  assert.equal(p.bouton().disabled, false);

  p.message('launching', { mode: 'attack', label: 'Attaque' });
  assert.equal(p.bouton().disabled, true, 'lancement en cours');
  p.message('queue', { online: 5, modes: {}, queue: file({ joined: true }) });
  assert.equal(p.bouton().disabled, true, 'le petit message n annule pas le lancement');
});

test('page : choix de mode en attente gardé, message ignoré hors lobby', () => {
  const p = page();
  p.message('state', etat());
  p.cliquer(Object.assign(p.cartes()[1], { ecouteurs: { click: p.ids['modes-bar'].trouver('modes-grid').ecouteurs.click } }));
  assert.equal(p.envois.filter((e) => e.nom === 'selectMode').length, 1);
  assert.equal(p.cartes()[1].attributs['aria-pressed'], 'true', 'choix affiché tout de suite');
  p.message('queue', { online: 5, modes: { attack: 2 }, queue: file({ joined: false }) });
  assert.equal(p.cartes()[1].attributs['aria-pressed'], 'true', 'choix toujours affiché');

  p.message('close', {});
  const avant = p.recus.length;
  p.message('queue', { online: 5, modes: {}, queue: file() });
  assert.equal(p.recus.length, avant, 'page fermée : message ignoré');
});

test('page : un petit message ne relâche pas JOUER à cause d un lancement périmé', () => {
  const p = page();
  p.message('state', etat());
  const lancement = etat();
  lancement.party.launching = true;
  p.message('state', lancement);
  // Le serveur ne confirme pas : le chien de garde (10 s) libère le lancement, l'état gardé reste périmé.
  p.minuteries.find((t) => t.ms === 10000 && t.fn).fn();
  p.cliquer(p.bouton());
  assert.equal(p.envois.filter((e) => e.nom === 'play').length, 1, 'demande envoyée');
  assert.equal(p.bouton().disabled, true, 'demande en vol');
  p.message('queue', { online: 5, modes: {}, queue: file({ joined: false, size: 4 }) });
  assert.equal(p.bouton().disabled, true, 'le petit message ne relâche pas JOUER');
});

test('page : message invalide ignoré', () => {
  const p = page();
  p.message('state', etat());
  p.message('queue', 'x');
  assert.deepEqual(p.recus, ['state']);
});

test('file.js est livré et chargé avant app.js', () => {
  const index = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
  const manifeste = fs.readFileSync(path.join(LOBBY, 'fxmanifest.lua'), 'utf8');
  assert.ok(index.indexOf('js/file.js') > 0);
  assert.ok(index.indexOf('js/file.js') < index.indexOf('js/app.js'));
  assert.ok(manifeste.includes("'html/js/file.js'"));
});
