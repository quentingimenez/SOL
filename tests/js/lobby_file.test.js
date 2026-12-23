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
    this.ecritures = 0;
    this.style = { setProperty(k, v) { this[k] = v; } };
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
  setAttribute(k, v) { this.ecritures++; this.attributs[k] = String(v); }
  getAttribute(k) { return this.attributs[k] ?? null; }
  querySelector(s) { return this.trouver(s.slice(1)); }
  querySelectorAll(s) {
    return this.children.flatMap((c) => (c.classes.has(s.slice(1)) ? [c] : []).concat(c.querySelectorAll(s)));
  }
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

// Charge la page comme index.html le ferait, jusqu'à votes.js et les panneaux demandés.
function page(panneaux = [], horloge = Date) {
  const ids = {};
  for (const id of ['app', 'scene-fx', 'boot', 'lobby-chrome', 'creator-root', 'topbar-status',
    'profile-panel', 'build-badge', 'transition-overlay', 'transition-title', 'transition-subtitle',
    'toasts', 'modes-bar', 'map-vote', 'boot-status', 'squad-panel', 'invite-root', 'hub-topicons']) ids[id] = new Noeud('div');
  ids.app.appendChild(ids['modes-bar']);
  const recus = [];
  const envois = [];
  const requetes = [];
  const ecouteurs = {};
  let creations = 0;
  const document = {
    documentElement: new Noeud('html'),
    body: new Noeud('body'),
    createElement: (tag) => { creations++; return new Noeud(tag); },
    getElementById: (id) => ids[id] || null,
    querySelector: (s) => ids[s.slice(1)] || null,
    addEventListener() {},
  };
  const minuteries = [];
  const intervalles = [];
  const window = {
    document,
    fetch(url) { requetes.push(url); return new Promise(() => {}); },
    setTimeout: (fn, ms) => minuteries.push({ fn, ms }),
    clearTimeout: (id) => { if (minuteries[id - 1]) minuteries[id - 1].fn = null; },
    setInterval: (fn, ms) => intervalles.push({ fn, ms }),
    clearInterval(id) { if (intervalles[id - 1]) intervalles[id - 1].fn = null; },
    addEventListener: (nom, fn) => { ecouteurs[nom] = fn; },
    NUI: { post: (nom, data) => { envois.push({ nom, data }); return new Promise(() => {}); } },
    GFAvatar: { creer: () => new Noeud('div') },
    GfTrefle: { icon: () => new Noeud('span') },
  };
  const contexte = vm.createContext({ window, document, Date: horloge, console: { error: (...a) => { throw a[1]; }, warn() {} }, Promise });
  contexte.globalThis = window;
  const index = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
  const scripts = [...index.matchAll(/<script src="(js\/[^"]+)"/g)].map((m) => m[1]);
  const jusque = scripts.slice(0, scripts.indexOf('js/votes.js') + 1).filter((s) => !/nui|avatar/.test(s));
  for (const s of jusque.concat(panneaux)) {
    // Le module UMD de file.js s'attache à window : pas de module CommonJS ici.
    vm.runInContext(`(function () { var globalThis = window; ${fs.readFileSync(path.join(HTML, s), 'utf8')}\n}).call(window);`,
      contexte, { filename: s });
  }
  window.Lobby.on('state', () => recus.push('state'));
  window.Lobby.on('queue', () => recus.push('queue'));
  return {
    ids, recus, envois, requetes, window, minuteries, intervalles, creations: () => creations,
    message: (type, data) => ecouteurs.message({ data: { type, data } }),
    bouton: () => ids['modes-bar'].trouver('mode-play'),
    texteBouton: () => ids['modes-bar'].trouver('mode-play-label').textContent,
    indication: () => ids['modes-bar'].trouver('modes-hint').textContent,
    attente: () => ids['modes-bar'].trouver('mode-card-waiting').textContent,
    cartes: () => ids['modes-bar'].trouver('modes-grid').children,
    votes: () => ids['map-vote'].trouver('map-vote-row').children,
    cliquer(n) { n.ecouteurs.click.forEach((fn) => fn({ target: n })); },
  };
}

test('deux invitations du même groupe restent distinctes malgré des clics et réponses en retard', async () => {
  const p = page(['js/squad.js']);
  const reponses = [], envois = [];
  p.window.NUI.post = (nom, data) => {
    envois.push({ nom, ...data });
    return new Promise((resolve) => reponses.push(resolve));
  };
  p.message('state', etat());
  const racine = p.ids['invite-root'];
  const inviter = (inviteId) => p.message('invite', { partyId: 7, inviteId, expiresIn: 2000 });
  inviter('offre-1');
  const ancien = racine.trouver('invite-join');
  const seconde = p.intervalles.at(-1).fn;
  p.cliquer(ancien);
  assert.deepEqual(envois.at(-1), { nom: 'respondInvite', partyId: 7, inviteId: 'offre-1', accept: true });
  inviter('offre-2');
  seconde();
  p.cliquer(ancien);
  assert.equal(envois.length, 1, 'ancien bouton ignoré');
  const refus = racine.trouver('invite-decline');
  assert.match(racine.trouver('invite-countdown').textContent, /2 s/);
  p.cliquer(refus);
  assert.deepEqual(envois.at(-1), { nom: 'respondInvite', partyId: 7, inviteId: 'offre-2', accept: false });
  reponses[0]({ ok: true });
  await Promise.resolve();
  p.cliquer(refus);
  assert.equal(envois.length, 2, 'ancienne réponse sans effet sur la nouvelle carte');
  reponses[1]({ ok: true });
  await Promise.resolve();
  assert.equal(racine.trouver('invite-card'), null);
  inviter(undefined);
  assert.equal(racine.trouver('invite-card'), null, 'offre sans référence ignorée');
});

test('la date limite reste effective si le relais de la réponse tarde ou échoue', async () => {
  const p = page(['js/squad.js']);
  p.message('state', etat());
  let confirmer;
  p.window.NUI.post = () => new Promise((resolve) => { confirmer = resolve; });
  const racine = p.ids['invite-root'];
  p.message('invite', { partyId: 1, inviteId: 'a', expiresIn: 1000 });
  p.cliquer(racine.trouver('invite-join'));
  const timer = p.intervalles.at(-1);
  assert.equal(typeof timer.fn, 'function');
  timer.fn();
  confirmer({ ok: false });
  await Promise.resolve();
  assert.equal(racine.trouver('invite-card'), null);
});

test('pas de construction du créateur ni de chargement des tatouages avant sa première ouverture', () => {
  const p = page(['js/creator.js']);
  const reference = page();
  for (let i = 0; i < 30; i++) {
    p.message('state', etat());
    reference.message('state', etat());
  }
  const racine = p.ids['creator-root'];
  assert.equal(p.creations() - reference.creations(), 0, 'aucun contrôle pour un personnage déjà créé');
  assert.equal(racine.firstChild, null);
  assert.deepEqual(p.requetes, []);
  p.window.Creator.openEdit();
  assert.equal(p.envois.at(-1).nom, 'editCharacter');
  assert.deepEqual(p.requetes, ['data/tattoos.json']);
  assert.equal(racine.trouver('creator-title').textContent, 'Modifie ton personnage');
  const layout = racine.firstChild;
  p.message('creatorCatalog', {});
  p.message('creator', { character: etat().me.character, mode: 'edit' });
  p.message('state', etat());
  assert.equal(racine.firstChild, layout, 'le formulaire reste en place');
  assert.equal(racine.classes.has('hidden'), false);
  p.window.Creator.close();
  p.window.Creator.openEdit();
  assert.deepEqual(p.requetes, ['data/tattoos.json'], 'chargement unique');
});

test('première connexion avec ou sans aperçu avant l’état, sans reconstruction sur les états suivants', () => {
  for (const apercu of [true, false]) {
    const p = page(['js/creator.js']);
    const s = etat();
    delete s.me.character;
    if (apercu) {
      p.message('creatorCatalog', {});
      p.message('creator', { character: { gender: 'female', seed: 2 }, mode: 'create' });
    }
    p.message('state', s);
    const racine = p.ids['creator-root'];
    assert.equal(racine.trouver('creator-title').textContent, 'Crée ton personnage');
    assert.equal(racine.classes.has('hidden'), false);
    const controle = racine.trouver('creator-angle');
    const choix = racine.querySelectorAll('.editor-choice');
    const genre = choix[apercu ? 1 : 0];
    assert.equal(genre.getAttribute('aria-pressed'), 'true');
    assert.equal(genre.disabled, false, 'choix du genre disponible à l’ouverture');
    const ecritures = genre.ecritures;
    const creations = p.creations();
    for (let i = 0; i < 30; i++) p.message('state', s);
    assert.equal(p.creations(), creations);
    assert.equal(genre.ecritures, ecritures, 'aucune réécriture du genre choisi');
    assert.equal(racine.trouver('creator-angle'), controle);
    assert.deepEqual(p.requetes, ['data/tattoos.json']);
  }
});

test('les limites du serveur sont appliquées avant de lire les tatouages de la première édition', () => {
  const p = page(['js/creator.js']);
  const s = etat();
  s.limits = { maxTattoos: 8, maxTattoosPerZone: 6 };
  s.me.character.appearance = {
    tattoos: Array.from({ length: 5 }, (_, i) => ({ zone: 'ZONE_TORSO', collection: 'OUT', overlay: 'DESSIN' + i })),
  };
  p.message('state', s);
  p.window.Creator.openEdit();
  assert.equal(p.ids['creator-root'].trouver('editor-tattoo-count').textContent, '5 / 8 sélectionnés');
});

test('aucun aperçu retardé après annulation, enregistrement réussi ou fermeture du lobby', () => {
  for (const sortie of ['cancelEdit', 'appearanceResult', 'close', 'createResult']) {
    const p = page(['js/creator.js']);
    const s = etat();
    if (sortie === 'createResult') delete s.me.character;
    p.message('state', s);
    if (s.me.character) p.window.Creator.openEdit();
    p.cliquer(p.ids['creator-root'].querySelectorAll('.editor-choice')[1]);
    const attente = p.minuteries.find((t) => t.ms === 120);
    assert.ok(attente && attente.fn, 'aperçu programmé à 120 ms');
    if (sortie === 'cancelEdit') p.window.Creator.close();
    else p.message(sortie, { ok: true });
    assert.equal(attente.fn, null, 'arrêt de la minuterie après ' + sortie);
    assert.equal(p.envois.some((e) => e.nom === 'previewCharacter'), false);
  }
});

test('une annulation ne force pas les valeurs par défaut de la prochaine tenue', () => {
  const p = page(['js/creator.js']);
  p.message('state', etat());
  p.window.Creator.openEdit();
  const racine = p.ids['creator-root'];
  p.cliquer(racine.querySelectorAll('.editor-choice')[1]);
  p.window.Creator.close();
  p.window.Creator.openEdit();
  p.cliquer(racine.trouver('editor-action')); // tenue aléatoire
  p.minuteries.find((t) => t.ms === 120 && t.fn).fn();
  const message = p.envois.find((e) => e.nom === 'previewCharacter');
  assert.ok(message.data.appearance, 'la tenue aléatoire est transmise');
});

test('seul le dernier aperçu part et reçoit sa normalisation', async () => {
  const p = page(['js/creator.js']);
  p.message('state', etat());
  p.window.Creator.openEdit();
  const choix = p.ids['creator-root'].querySelectorAll('.editor-choice');
  const envois = [];
  p.window.NUI.post = (nom, data) => {
    envois.push({ nom, data });
    return Promise.resolve({ ok: true, gender: 'female', seed: 33, skin: 1 });
  };
  p.cliquer(choix[1]);
  const ancien = p.minuteries.find((t) => t.ms === 120).fn;
  p.cliquer(choix[0]);
  ancien();
  assert.equal(envois.length, 0, 'un ancien rappel déjà en attente ne part plus');
  p.minuteries.find((t) => t.ms === 120 && t.fn).fn();
  assert.equal(envois.length, 1);
  assert.equal(envois[0].nom, 'previewCharacter');
  assert.equal(envois[0].data.gender, 'male');
  assert.equal(envois[0].data.appearance, null);
  await Promise.resolve();
  assert.equal(choix[1].getAttribute('aria-pressed'), 'true', 'normalisation du dernier aperçu reçue');
});

test('une réponse tardive ne change ni un nouveau clic ni le genre d’une édition rouverte', async () => {
  for (const rouvrir of [true, false]) {
    const p = page(['js/creator.js']);
    p.message('state', etat());
    p.window.Creator.openEdit();
    const racine = p.ids['creator-root'];
    const choix = racine.querySelectorAll('.editor-choice');
    let repondre;
    p.window.NUI.post = () => new Promise((resolve) => { repondre = resolve; });
    p.cliquer(choix[1]);
    p.minuteries.find((t) => t.ms === 120).fn();
    const reponseAncienne = repondre;
    if (rouvrir) {
      p.window.Creator.close();
      p.window.Creator.openEdit();
    } else {
      p.cliquer(choix[0]);
    }
    reponseAncienne({ ok: true, gender: 'female', seed: 33, skin: 1 });
    await Promise.resolve();
    assert.equal(choix[0].getAttribute('aria-pressed'), 'true', 'le dernier choix reste sélectionné');
  }
});

function escouade() {
  const s = etat();
  s.party.members = [
    { id: 1, slot: 1, name: 'Moi', isSelf: true, isLeader: true },
    { id: 2, slot: 2, name: 'Allié', displayName: 'Pseudo' },
  ];
  s.party.leaderId = 1;
  return s;
}

test('30 états et 30 changements de file sans reconstruire le profil, le statut ou la liste', () => {
  const p = page(['js/squad.js']);
  p.message('state', escouade());
  const squad = p.ids['squad-panel'];
  const liste = squad.trouver('squad-list');
  const bouton = liste.children[1].trouver('squad-member-name-text');
  const statut = p.ids['topbar-status'].lastChild;
  const initial = p.creations();
  for (let i = 0; i < 30; i++) {
    const s = escouade();
    s.party.members[1].character = { seed: i }; // 3D seulement
    p.message('state', s);
    p.message('queue', { online: 20 + i, queue: file({ size: i, joined: false }) });
  }
  assert.equal(p.creations() - initial, 0, 'aucun nouveau nœud');
  assert.equal(squad.trouver('squad-list'), liste, 'liste et défilement conservés');
  assert.equal(liste.children[1].trouver('squad-member-name-text'), bouton);
  assert.equal(p.ids['topbar-status'].lastChild, statut);
  assert.match(statut.textContent, /49/);
  assert.equal(p.attente(), '29 en file');
  assert.equal(p.recus.length, 61);
});

test('un changement de chef, de profil, de place ou de droits met à jour les bonnes actions', () => {
  const p = page(['js/squad.js']);
  const squad = p.ids['squad-panel'];
  const membre = (n) => squad.trouver('squad-list').children[n];
  const s = escouade();
  p.message('state', structuredClone(s));
  assert.ok(membre(1).trouver('squad-kick'));
  s.party.members[1].displayName = 'Renommé';
  p.message('state', structuredClone(s));
  assert.equal(membre(1).trouver('squad-member-name-text').textContent, 'Renommé');
  const nom = membre(1).trouver('squad-member-name-text');
  s.party.members[1].avatar = 'nouvelle-photo';
  let fiche;
  p.window.SolProfile = { open: (personne) => { fiche = personne; } };
  p.message('state', structuredClone(s));
  assert.notEqual(membre(1).trouver('squad-member-name-text'), nom);
  p.cliquer(membre(1).trouver('squad-member-name-text'));
  assert.equal(fiche.avatar, 'nouvelle-photo');
  s.me.isLeader = false;
  s.party.leaderId = 2;
  s.party.members[0].isLeader = false;
  s.party.members[0].slot = 3;
  p.message('state', structuredClone(s));
  assert.ok(membre(0).trouver('squad-badge-leader'));
  assert.ok(membre(1).trouver('squad-badge-self'));
  assert.equal(squad.trouver('squad-kick'), null);
  assert.equal(p.bouton().disabled, true);
  s.party.maxSize = 2;
  p.message('state', s);
  assert.ok(squad.trouver('squad-invite-btn').disabled);
  p.message('close', {});
  p.message('state', escouade());
  assert.equal(membre(1).trouver('squad-member-name-text').textContent, 'Pseudo');
});

test('cartes et bouton sans mutation répétée, un seul battement jusqu’à la fermeture', () => {
  const p = page();
  p.ids.app.classList.add('hidden');
  p.message('state', etat());
  assert.equal(p.ids.app.classes.has('hidden'), false);
  const boutons = [...p.cartes(), p.bouton(), p.ids['build-badge'], p.window.document.documentElement];
  const ecritures = () => boutons.reduce((total, b) => total + b.ecritures, 0);
  const avant = ecritures();
  for (let i = 0; i < 30; i++) p.message('state', etat());
  assert.equal(ecritures() - avant, 0, 'pas de réécriture des attributs des cartes');
  assert.equal(p.intervalles.length, 1, 'intervalle de battement unique');
  p.intervalles[0].fn();
  assert.equal(p.envois.at(-1).nom, 'heartbeat');
  const s = etat();
  s.build = 'changement';
  s.party.selectedMode = 'redzone';
  p.message('state', s);
  assert.match(p.ids['build-badge'].textContent, /changement/);
  assert.equal(p.cartes()[1].attributs['aria-pressed'], 'true');
  assert.equal(p.cartes()[0].attributs['aria-pressed'], 'false');
  assert.equal(p.cartes()[1].classes.has('is-selected'), true);
  assert.equal(p.bouton().attributs.title, '');
  s.me.isLeader = false;
  p.message('state', s);
  assert.equal(p.cartes()[1].title, 'Le chef choisit le mode');
  assert.equal(p.bouton().attributs.title, 'Le chef choisit le mode');
  p.message('close', {});
  assert.equal(p.ids.app.classes.has('hidden'), true);
  assert.equal(p.intervalles[0].fn, null);
  p.message('state', s);
  assert.equal(p.ids.app.classes.has('hidden'), false);
  assert.equal(p.intervalles.length, 2);
  assert.match(p.ids['build-badge'].textContent, /OK/);
});

test('multiplicateur sans minuterie ou demande lorsque la page est fermée', () => {
  const p = page(['js/economy.js']);
  const minuteurs = () => p.intervalles.filter((t) => t.fn && t.ms === 1000).length;
  const demandes = () => p.envois.filter((e) => e.nom === 'hubEconomy').length;
  assert.equal(minuteurs(), 0);
  p.message('state', etat());
  p.message('state', etat());
  assert.equal(minuteurs(), 1);
  assert.equal(demandes(), 1);
  p.intervalles.find((t) => t.ms === 1000).fn();
  assert.equal(demandes(), 1, 'le premier relevé est encore en cours');
  p.message('hubEconomy', { active: 3, nextAt: 60, balance: 12345 });
  const solde = p.ids['hub-topicons'].trouver('trefle-balance');
  assert.equal(solde.textContent, '12 345');
  p.message('close', {});
  assert.equal(minuteurs(), 0);
  p.message('hubEconomy', { active: 61, nextAt: 60, balance: 99 });
  assert.equal(demandes(), 1);
  assert.equal(solde.textContent, '12 345', 'pas de rendu caché');
  assert.equal(p.window.Trefles.balance(), 99, 'données conservées');
  p.message('state', etat());
  assert.equal(minuteurs(), 1);
  assert.equal(demandes(), 2, 'nouveau relevé au retour, sans doubler la demande du palier');
  assert.equal(solde.textContent, '99');
  p.message('hubEconomy', { active: 10, nextAt: 10, balance: 95 });
  assert.equal(demandes(), 3, 'confirmation du palier en vue');
});

test('multiplicateur reçu avant ouverture, confirmation du prochain palier même si le serveur ignore le doublon', () => {
  for (const retour of [false, true]) {
    let ms = 100000;
    const p = page(['js/economy.js'], { now: () => ms });
    const demandes = () => p.envois.filter((e) => e.nom === 'hubEconomy').length;
    if (retour) {
      p.message('state', etat());
      p.message('close', {});
    }
    // gf_core:modeChanged a déjà demandé le solde. gf_stats ignore tout
    // deuxième appel pendant 400 ms, y compris le relevé de l'ouverture.
    p.message('hubEconomy', { active: 59, nextAt: 60, balance: 123 });
    const avant = demandes();
    p.message('state', etat());
    const tic = p.intervalles.find((t) => t.fn && t.ms === 1000).fn;
    assert.equal(demandes(), avant + 1);
    ms += 2000;
    tic();
    assert.equal(demandes(), avant + 2, 'palier franchi après ouverture');
    for (let i = 0; i < 30; i++) { ms += 1000; tic(); }
    assert.equal(demandes(), avant + 2, 'une seule confirmation en attente');
    p.message('hubEconomy', { active: 90, nextAt: 120, mult: 2 });
    ms += 30000;
    tic();
    assert.equal(demandes(), avant + 3, 'confirmation réarmée pour le palier suivant');
  }
});

test('page : le petit message met à jour les compteurs, sans état complet', () => {
  const p = page();
  p.message('state', etat());
  assert.deepEqual(p.recus, ['state']);
  assert.equal(p.attente(), '3 en file');
  assert.equal(p.indication(), '');
  assert.equal(p.texteBouton(), 'JOUER');
  assert.equal(p.ids['map-vote'].classes.has('hidden'), true);

  p.message('queue', { online: 57, modes: { attack: 30, redzone: false }, queue: file({ size: 9, myVote: 'b' }) });
  assert.deepEqual(p.recus, ['state', 'queue'], 'aucun second état rejoué');
  assert.match(p.ids['topbar-status'].textContent, /57/, 'nombre en ligne');
  assert.equal(p.texteBouton(), 'QUITTER LA FILE');
  assert.equal(p.bouton().classes.has('in-queue'), true);
  assert.equal(p.bouton().disabled, false);
  assert.equal(p.attente(), '9 en file');
  assert.equal(p.indication(), '');
  assert.equal(p.cartes()[0].trouver('mode-card-players').textContent, '30 joueurs');
  assert.equal(p.cartes()[1].disabled, true, 'mode arrêté');
  assert.equal(p.ids['map-vote'].classes.has('hidden'), false, 'panneau de vote visible');
  assert.equal(p.votes().length, 2);
  assert.equal(p.votes()[1].attributs['aria-pressed'], 'true', 'mon vote');
  assert.equal(p.votes()[1].lastChild.textContent, '1');

  p.message('queue', { online: 57, modes: { attack: 30, redzone: 1 }, queue: file({ joined: false, size: 8 }) });
  assert.equal(p.texteBouton(), 'JOUER');
  assert.equal(p.bouton().classes.has('in-queue'), false);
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

test('Domination et Attaque distinguent la taille de file et la capacité de partie', () => {
  const p = page();
  const s = etat();
  Object.assign(s.modes[0], { queueMin: 20, queueMax: 30 });
  s.modes.push({ id: 'domination', label: 'Domination', players: 0, available: true, queueMin: 12, queueMax: 20 });
  p.message('state', s);
  const [attack, , dom] = p.cartes();
  for (const n of [0, 11, 12, 13, 19, 20, 21, 100]) {
    const queue = file({ mode: 'attack', size: 4, attackSize: 4, dominationSize: n });
    p.message('queue', { modes: {}, queue });
    assert.equal(dom.trouver('mode-card-waiting').textContent, n + ' en file');
    assert.equal(dom.trouver('mode-kind').textContent, '12–20 JOUEURS');
    assert.equal(attack.trouver('mode-card-waiting').textContent, '4 en file');
    assert.equal(attack.trouver('mode-kind').textContent, '20–30 JOUEURS');
    assert.match(dom.attributs['aria-label'], /de 12 à 20 joueurs/);
    assert.ok(dom.attributs['aria-label'].includes(n + ' en file'));
  }
  Object.assign(s.modes[2], { queueMin: 14, queueMax: 18 });
  s.queue = file({ mode: 'attack', size: 2 });
  p.message('state', s);
  assert.equal(p.cartes()[2].trouver('mode-kind').textContent, '14–18 JOUEURS');
  assert.equal(p.cartes()[2].trouver('mode-card-waiting').textContent, '0 en file');
});

test('la confirmation expirée explique le retour en file de toute l’escouade', () => {
  const match = new Noeud('div');
  const handlers = {};
  let fermer;
  vm.runInNewContext(fs.readFileSync(path.join(HTML, 'js', 'match.js'), 'utf8'), {
    document: { getElementById: () => match, createElement: (tag) => new Noeud(tag) },
    window: { addEventListener: (nom, fn) => { handlers[nom] = fn; } },
    performance: { now: () => 0 },
    clearInterval() {}, clearTimeout() {}, setTimeout(fn) { fermer = fn; },
  });
  handlers.message({ data: { type: 'matchPrompt', data: { phase: 'afk', mode: 'domination' } } });
  assert.match(match.trouver('mm-hint').textContent, /escouade.*chef/i);
  fermer();
  assert.ok(match.classList.contains('hidden'));
});
