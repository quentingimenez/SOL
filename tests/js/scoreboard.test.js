'use strict';
// Classement de gf_ui : la VRAIE page (scripts de index.html, dans l'ordre) est
// chargée dans un faux document qui compte les nœuds créés et les textes écrits.
// Lancer depuis la racine : node --test tests/js/scoreboard.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]', 'gf_ui', 'html');

// ------------------------------------------------------------- faux document
function page() {
  const stats = { created: 0, texts: 0, removed: 0, reads: 0 };

  class Node {
    constructor(tag) {
      this.tag = tag;
      this.children = [];
      this.parent = null;
      // Comme un vrai navigateur : une couleur invalide (undefined) est ignorée,
      // seule la chaîne vide efface la précédente.
      let border = '';
      this.style = {
        setProperty() {},
        get borderLeftColor() { return border; },
        set borderLeftColor(v) { if (v === '' || /^#/.test(v)) border = v; },
      };
      this.dataset = {};
      this.found = {};
      this.ownText = '';
      const classes = new Set();
      this.classes = classes;
      this.classList = {
        add: (...c) => c.forEach(x => classes.add(x)),
        remove: (...c) => c.forEach(x => classes.delete(x)),
        contains: c => classes.has(c),
        toggle: (c, on) => {
          const wanted = on === undefined ? !classes.has(c) : on;
          if (wanted) classes.add(c); else classes.delete(c);
          return wanted;
        },
      };
    }
    set className(v) { this.classes.clear(); v.split(' ').filter(Boolean).forEach(c => this.classes.add(c)); }
    get textContent() { stats.reads += 1; return this.ownText + this.children.map(c => c.textContent).join(''); }
    set textContent(v) { stats.texts += 1; this.children = []; this.ownText = String(v); }
    set innerHTML(v) { throw new Error('innerHTML interdit : ' + v); }
    set outerHTML(v) { throw new Error('outerHTML interdit : ' + v); }
    insertAdjacentHTML() { throw new Error('insertAdjacentHTML interdit'); }
    get firstChild() { return this.children[0] || null; }
    get lastChild() { return this.children[this.children.length - 1] || null; }
    get offsetWidth() { return 0; }
    appendChild(c) { this.children.push(c); c.parent = this; return c; }
    prepend(c) { this.children.unshift(c); c.parent = this; }
    remove() {
      stats.removed += 1;
      this.parent.children.splice(this.parent.children.indexOf(this), 1);
    }
    replaceChildren(...list) {
      stats.removed += this.children.length;
      this.children = [];
      this.ownText = '';
      list.forEach(c => this.appendChild(c));
    }
    setAttribute() {}
    querySelector(sel) {
      if (!this.found[sel]) this.found[sel] = new Node(sel);
      return this.found[sel];
    }
  }

  const document = new Node('document');
  document.createElement = tag => { stats.created += 1; return new Node(tag); };
  document.createElementNS = (_, tag) => document.createElement(tag);
  document.createTextNode = text => { const n = new Node('#text'); n.ownText = String(text); return n; };
  const sb = document.querySelector('#scoreboard');
  sb.classList.add('hidden'); // comme dans index.html

  let receive = null;
  const timers = [];
  const context = vm.createContext({
    document,
    window: { addEventListener: (_, fn) => { receive = fn; } },
    Image: class extends Node { constructor() { super('img'); } },
    setTimeout: fn => timers.push(fn), clearTimeout() {}, setInterval() {}, clearInterval() {},
    fetch: () => Promise.resolve(),
  });
  const index = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
  for (const [, src] of index.matchAll(/<script src="([^"]+)"/g)) {
    vm.runInContext(fs.readFileSync(path.join(HTML, src), 'utf8'), context, { filename: src });
  }
  const body = sb.querySelector('tbody');
  const head = sb.querySelector('thead');
  return {
    stats, sb, body, head, radio: document.querySelector('#team-radio'), hint: document.querySelector('#radio-hint'),
    send: (type, extra) => receive({ data: { type, ...extra } }),
    board: data => receive({ data: { type: 'scoreboard', data } }),
    visible: on => receive({ data: { type: 'scoreboard_visible', visible: on } }),
    cells: () => body.children.map(tr => tr.children.map(td => td.textContent)),
    title: () => sb.querySelector('.sb-title').textContent,
    emptyShown: () => !sb.querySelector('.sb-empty').classList.contains('hidden'),
    cost() { const c = { ...stats }; stats.created = stats.texts = stats.removed = stats.reads = 0; return c; },
  };
}

const COLUMNS = ['Rang', 'Joueur', 'Kills', 'Morts', 'K/D', 'Meilleure série'];
function redzone(n, kills = 0) {
  return {
    title: 'Redzone · Test', columns: COLUMNS,
    rows: Array.from({ length: n }, (_, i) => ({ cells: ['#' + (i + 1), 'Joueur ' + i, kills, 0, 0, kills] })),
  };
}

// ------------------------------------------------------------------- tests
test('builds nothing while the scoreboard is hidden', () => {
  const p = page();
  p.cost();
  for (let i = 0; i < 60; i += 1) p.board(redzone(300, i));
  assert.deepEqual(p.cost(), { created: 0, texts: 0, removed: 0, reads: 0 });
});

test('opening before any scoreboard leaves the page as it is', () => {
  const p = page();
  p.visible(true);
  assert.equal(p.sb.classList.contains('hidden'), false);
  assert.equal(p.title(), '');
  assert.equal(p.emptyShown(), true);
});

test('draws the latest scoreboard when it opens', () => {
  const p = page();
  p.board(redzone(3, 1));
  p.board(redzone(2, 9));
  p.visible(true);
  assert.equal(p.sb.classList.contains('hidden'), false);
  assert.equal(p.title(), 'Redzone · Test');
  assert.deepEqual(p.head.children.map(tr => tr.children.map(c => c.textContent)), [COLUMNS]);
  assert.deepEqual(p.head.children[0].children.map(c => c.tag), COLUMNS.map(() => 'th'));
  assert.deepEqual(p.cells(), [['#1', 'Joueur 0', '9', '0', '0', '9'], ['#2', 'Joueur 1', '9', '0', '0', '9']]);
  assert.deepEqual(p.body.children[0].children.map(c => c.tag), COLUMNS.map(() => 'td'));
  assert.equal(p.emptyShown(), false);
  p.visible(false);
  assert.equal(p.sb.classList.contains('hidden'), true);
});

test('reopening without news redraws nothing', () => {
  const p = page();
  p.board(redzone(100));
  p.visible(true);
  p.visible(false);
  p.cost();
  p.visible(true);
  assert.deepEqual(p.cost(), { created: 0, texts: 0, removed: 0, reads: 0 });
});

test('updates rows in place while visible', () => {
  const p = page();
  p.visible(true);
  p.board(redzone(100));
  const nodes = [...p.body.children];
  p.cost();
  const next = redzone(100);
  next.rows[4].cells[2] = 7;
  p.board(next);
  const { reads: _, ...first } = p.cost();
  assert.deepEqual(first, { created: 0, texts: 1, removed: 0 });
  assert.equal(p.cells()[4][2], '7');
  p.body.children.forEach((tr, i) => assert.equal(tr, nodes[i]));
  // Le même tableau une deuxième fois : aucune écriture.
  p.cost();
  p.board(next);
  const { reads: __, ...again } = p.cost();
  assert.deepEqual(again, { created: 0, texts: 0, removed: 0 });
});

test('adds and removes only the rows that come and go', () => {
  const p = page();
  p.visible(true);
  p.board(redzone(11));
  p.cost();
  p.board(redzone(100)); // ouverture : la version légère devient le tableau complet
  assert.equal(p.cells().length, 100);
  assert.equal(p.cost().created, 89 * (1 + COLUMNS.length));
  p.board(redzone(40));
  assert.equal(p.cells().length, 40);
  assert.equal(p.cost().removed, 60);
  assert.deepEqual(p.cells()[39], ['#40', 'Joueur 39', '0', '0', '0', '0']);
});

test('follows a change of columns (redzone to attack and back)', () => {
  const p = page();
  p.visible(true);
  p.board(redzone(2));
  p.board({ title: 'Attaque', columns: ['Joueur', 'Kills'], rows: [{ cells: ['Moi', 3], color: '#ff5a5f' }] });
  assert.deepEqual(p.head.children[0].children.map(c => c.textContent), ['Joueur', 'Kills']);
  assert.deepEqual(p.cells(), [['Moi', '3']]);
  assert.equal(p.body.children[0].children[0].style.borderLeftColor, '#ff5a5f');
  p.board(redzone(1));
  assert.deepEqual(p.cells(), [['#1', 'Joueur 0', '0', '0', '0', '0']]);
  assert.equal(p.body.children[0].children[0].style.borderLeftColor, '', 'la couleur d’équipe ne reste pas');
});

test('attack table : same cells, team colour on the first cell only', () => {
  const p = page();
  p.board({
    title: 'Attaque de zone · 2 - 1', columns: ['Joueur', 'Équipe', 'Kills', 'Morts', 'État'],
    rows: [
      { cells: ['Léa', 'Rouge', 4, 1, 'En vie'], color: '#ff5a5f' },
      { cells: ['Max', 'Bleu', 2, 3, '—'], color: '#4ea8ff' },
    ],
  });
  p.visible(true);
  assert.equal(p.title(), 'Attaque de zone · 2 - 1');
  assert.deepEqual(p.cells(), [['Léa', 'Rouge', '4', '1', 'En vie'], ['Max', 'Bleu', '2', '3', '—']]);
  assert.deepEqual(p.body.children.map(tr => tr.children.map(td => td.style.borderLeftColor)), [
    ['#ff5a5f', '', '', '', ''],
    ['#4ea8ff', '', '', '', ''],
  ]);
  // Les équipes changent de camp : la couleur suit la ligne.
  p.board({ title: 'x', columns: ['Joueur'], rows: [{ cells: ['Max'], color: '#4ea8ff' }] });
  assert.equal(p.body.children[0].children[0].style.borderLeftColor, '#4ea8ff');
});

test('end of match : shown, then filled while visible', () => {
  const p = page();
  p.board(redzone(11));
  p.visible(true);
  p.board(redzone(60, 2));
  assert.equal(p.cells().length, 60);
  p.visible(false);
  assert.equal(p.sb.classList.contains('hidden'), true);
});

test('leaving a mode clears the table', () => {
  const p = page();
  p.board(redzone(5));
  p.visible(true);
  p.visible(false);
  p.board(undefined);
  p.visible(true);
  assert.equal(p.title(), 'Classement');
  assert.equal(p.head.children.length, 0);
  assert.equal(p.body.children.length, 0);
  assert.equal(p.emptyShown(), true);
  // Aussi quand il est visible, et avec un tableau sans ligne.
  p.board(redzone(5));
  assert.equal(p.emptyShown(), false);
  p.board(null);
  assert.equal(p.body.children.length, 0);
  p.board({ columns: COLUMNS });
  assert.equal(p.title(), 'Classement', 'titre par défaut');
  assert.equal(p.head.children.length, 1);
  assert.equal(p.emptyShown(), true);
});

test('player names are text, never HTML', () => {
  const p = page();
  const evil = '<img src=x onerror=alert(1)>';
  const data = redzone(1);
  data.title = evil;
  data.columns = [evil];
  data.rows[0].cells = [evil, null, undefined, 0];
  p.board(data);
  p.visible(true); // innerHTML lèverait une erreur dans ce faux document
  assert.equal(p.title(), evil);
  assert.deepEqual(p.cells(), [[evil, '', '', '0']]);
  assert.equal(p.body.children[0].children[0].children.length, 0);
  // Même chose pour une mise à jour sur place.
  const next = redzone(1);
  next.rows[0].cells = ['a', evil, evil, null];
  p.board(next);
  assert.deepEqual(p.cells(), [['a', evil, evil, '']]);
});

test('malformed rows do not break the page', () => {
  const p = page();
  p.visible(true);
  p.board({ title: 't', rows: [{}, { cells: ['a'] }] });
  assert.deepEqual(p.cells(), [[], ['a']]);
  p.board({ title: 't', rows: [{ color: '#fff' }] });
  assert.deepEqual(p.cells(), [[]]);
});

test('every script of the page is shipped to players', () => {
  const manifest = fs.readFileSync(path.join(HTML, '..', 'fxmanifest.lua'), 'utf8');
  const index = fs.readFileSync(path.join(HTML, 'index.html'), 'utf8');
  const scripts = [...index.matchAll(/<script src="([^"]+)"/g)].map(m => m[1]);
  assert.ok(scripts.includes('scoreboard.js'));
  scripts.forEach(src => assert.ok(manifest.includes(`'html/${src}'`), src));
});

test('Redzone podium preserves personal rank and switches back to generic boards', () => {
  const p = page();
  p.visible(true);
  p.board({ ...redzone(8), total: 40, myRank: 4 });
  const podium = p.sb.querySelector('.sb-podium');
  assert.equal(podium.children.length, 3);
  assert.equal(p.cells()[0][0], '#4');
  assert.ok(p.body.children[0].classList.contains('self'));
  assert.equal(p.sb.querySelector('.sb-foot b').textContent, '4 / 40');
  p.board({ ...redzone(1), total: 1, myRank: 1 });
  assert.equal(podium.children.length, 1);
  assert.ok(podium.children[0].classList.contains('self'));
  assert.equal(p.cells().length, 0);
  p.board(redzone(2));
  assert.equal(podium.children.length, 0);
  assert.equal(p.cells().length, 2);
});

test('radio prioritizes the local speaker, limits rows and hides on release', () => {
  const p = page();
  const speakers = Array.from({ length: 8 }, (_, id) => ({ id, name: 'Joueur' + id }));
  p.send('radio', { data: { team: 'A', speakers: [], self: 7 } });
  assert.equal(p.hint.classList.contains('hidden'), false);
  assert.ok(p.radio.classList.contains('hidden'));
  p.send('radio', { data: { team: 'A', speakers, self: 7 } });
  assert.ok(p.hint.classList.contains('transmitting'));
  const list = p.radio.querySelector('.radio-names');
  assert.equal(list.children.length, 4);
  assert.match(list.firstChild.textContent, /Joueur7/);
  assert.equal(p.radio.querySelector('.radio-more').textContent, '+ 4 autres');
  p.send('radio', { data: { team: 'B', speakers: speakers.slice(0, 5), self: 7 } });
  assert.equal(p.radio.querySelector('.radio-more').textContent, '+ 1 autre');
  p.send('radio', { data: { speakers: [] } });
  assert.ok(p.radio.classList.contains('hidden'));
  assert.equal(list.children.length, 0);
  assert.ok(p.hint.classList.contains('hidden'));
  assert.equal(p.hint.classList.contains('transmitting'), false);
});
