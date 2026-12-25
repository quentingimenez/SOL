'use strict';
// gf_killcam NUI : timecode UTC, duree de clip et signature de capture.
// Lancer depuis la racine : node --test tests/js/killcam_timecode.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const Timecode = require(path.join(HTML, 'timecode.js'));

function creerCtx(options = {}) {
  const ops = [];
  const ctx = {
    fillStyle: '#000000',
    strokeStyle: '#000000',
    lineWidth: 1,
    font: '10px sans-serif',
    textAlign: 'left',
    textBaseline: 'alphabetic',
    globalAlpha: 1,
    save() {
      ops.push({ op: 'save', args: [] });
    },
    restore() {
      ops.push({ op: 'restore', args: [] });
    },
    fillRect(x, y, w, h) {
      ops.push({ op: 'fillRect', args: [x, y, w, h], fillStyle: this.fillStyle });
      if (options.throwOn === 'fillRect') throw new Error('fillRect');
    },
    fillText(t, x, y) {
      ops.push({ op: 'fillText', args: [t, x, y], fillStyle: this.fillStyle, font: this.font });
      if (options.throwOn === 'fillText') throw new Error('fillText');
    },
    strokeRect(x, y, w, h) {
      ops.push({ op: 'strokeRect', args: [x, y, w, h], strokeStyle: this.strokeStyle });
    },
    beginPath() {
      ops.push({ op: 'beginPath', args: [] });
    },
    moveTo(x, y) {
      ops.push({ op: 'moveTo', args: [x, y] });
    },
    lineTo(x, y) {
      ops.push({ op: 'lineTo', args: [x, y] });
    },
    stroke() {
      ops.push({ op: 'stroke', args: [], strokeStyle: this.strokeStyle });
    },
    measureText(t) {
      ops.push({ op: 'measureText', args: [String(t)] });
      /* Option : largeur proportionnelle a la taille de police (0,56 fois), comme hud_dessin. */
      const taille = parseFloat(/([0-9.]+)px/.exec(this.font || '')?.[1] || '0');
      return { width: String(t).length * (options.mesureParTaille ? taille * 0.56 : 6) };
    }
  };
  return { ctx, ops };
}

function compte(ops, op) {
  return ops.filter(o => o.op === op).length;
}

function verifierCadre(ops, largeur, hauteur) {
  ops.forEach((o, index) => {
    if (o.op === 'fillRect' || o.op === 'strokeRect') {
      const [x, y, w, h] = o.args;
      o.args.forEach(n => assert.ok(Number.isFinite(n), o.op + ' ' + index + ' : nombre fini'));
      assert.ok(w >= 0 && h >= 0, o.op + ' ' + index + ' : taille positive');
      assert.ok(x >= 0 && x <= largeur && y >= 0 && y <= hauteur, o.op + ' ' + index + ' : origine');
      assert.ok(x + w <= largeur + 1e-9 && y + h <= hauteur + 1e-9, o.op + ' ' + index + ' : bords');
    } else if (o.op === 'fillText' || o.op === 'moveTo' || o.op === 'lineTo') {
      const x = o.op === 'fillText' ? o.args[1] : o.args[0];
      const y = o.op === 'fillText' ? o.args[2] : o.args[1];
      assert.ok(Number.isFinite(x) && Number.isFinite(y), o.op + ' ' + index + ' : coordonnees finies');
      assert.ok(x >= 0 && x <= largeur && y >= 0 && y <= hauteur, o.op + ' ' + index + ' : dans le cadre');
    }
  });
}

test('les trois lignes ont le format exact demande', () => {
  const lignes = Timecode.lignes({
    epochMs: Date.UTC(2024, 0, 2, 3, 4, 5, 123),
    ecouleMs: 3723250,
    image: 123,
    nom: 'Warden',
    id: 12
  });
  assert.equal(lignes.length, 3);
  assert.equal(lignes[0], '2024-01-02 03:04:05.123 UTC');
  assert.equal(lignes[1], 'T+01:02:03.250 #000123');
  assert.equal(lignes[2], 'Warden [12]');
});

test('epoch 0, negatif ou invalide : HEURE INCONNUE', () => {
  const valeurs = [0, -1, -1000, NaN, Infinity, -Infinity, undefined, null, 'abc', {}, Symbol('e')];
  for (const epochMs of valeurs) {
    const lignes = Timecode.lignes({ epochMs });
    assert.equal(lignes[0], 'HEURE INCONNUE');
  }
});

test('image sur six chiffres au moins, zero si non finie', () => {
  assert.match(Timecode.lignes({ image: 123 })[1], /#000123$/);
  assert.match(Timecode.lignes({ image: 1234567 })[1], /#1234567$/);
  for (const image of [NaN, Infinity, -Infinity, undefined, 'abc', Symbol('i')]) {
    assert.match(Timecode.lignes({ image })[1], /#000000$/);
  }
});

test('ecouleMs negatif ou non fini : T+00:00:00.000', () => {
  for (const ecouleMs of [-1, -1000, NaN, Infinity, undefined, 'abc']) {
    assert.equal(Timecode.lignes({ ecouleMs })[1].split(' ')[0], 'T+00:00:00.000');
  }
  assert.equal(Timecode.lignes({ ecouleMs: 12345 })[1].split(' ')[0], 'T+00:00:12.345');
  assert.equal(Timecode.lignes({ ecouleMs: 3600000 })[1].split(' ')[0], 'T+01:00:00.000');
});

test('nom : vide devient ?, 32 caracteres maximum, controles retires', () => {
  assert.equal(Timecode.lignes({ nom: '', id: 7 })[2], '? [7]');
  assert.equal(Timecode.lignes({ nom: null, id: 0 })[2], '?');
  assert.equal(Timecode.lignes({ nom: 'a'.repeat(50), id: 7 })[2], 'a'.repeat(32) + ' [7]');
  assert.equal(Timecode.lignes({ nom: 'A\u0000B\nC\u001f', id: 3 })[2], 'ABC [3]');
  assert.equal(Timecode.lignes({ nom: Symbol('n'), id: 1 })[2], 'Symbol(n) [1]');
});

test('la ligne 3 affiche le nom seul en attendant un UID public valide', () => {
  assert.equal(Timecode.lignes({ nom: 'N', id: 12 })[2], 'N [12]');
  assert.equal(Timecode.lignes({ nom: 'N', id: 1234567 })[2], 'N [1234567]');
  for (const id of [undefined, null, '', '0', 0, -1, 1.5, '1.0', '01', '1e2', 'fivem:85', Infinity, NaN, 4294967296]) {
    assert.equal(Timecode.lignes({ nom: 'N', id })[2], 'N');
  }
  assert.equal(Timecode.lignes({ nom: 'N', id: '4294967295' })[2], 'N [4294967295]');
});

test('entree nulle ou hostile : trois chaines, aucune exception', () => {
  for (const entree of [null, 42, 'x', Symbol('s'), [], {}]) {
    const lignes = Timecode.lignes(entree);
    assert.equal(lignes.length, 3);
    lignes.forEach(ligne => assert.equal(typeof ligne, 'string'));
  }
});

test('dessiner : trois fonds, police 11*k Consolas, texte blanc, cadre respecte', () => {
  const { ctx, ops } = creerCtx();
  const lignes = [
    '2024-01-02 03:04:05.123 UTC',
    'T+00:00:12.345 #000123',
    'Warden [12]'
  ];
  Timecode.dessiner(ctx, lignes, 854, 480);

  assert.equal(compte(ops, 'fillRect'), 3);
  assert.equal(compte(ops, 'fillText'), 3);
  assert.equal(compte(ops, 'save'), 1);
  assert.equal(compte(ops, 'restore'), 1);

  const fonds = ops.filter(o => o.op === 'fillRect');
  fonds.forEach(o => assert.equal(o.fillStyle, 'rgba(0,0,0,0.7)'));
  const textes = ops.filter(o => o.op === 'fillText');
  textes.forEach(o => {
    assert.equal(o.fillStyle, '#ffffff');
    assert.ok(o.font.includes('11') && o.font.includes('Consolas') && o.font.includes('monospace'));
  });
  assert.deepEqual(textes.map(o => o.args[0]), lignes);
  verifierCadre(ops, 854, 480);
});

test('dessiner : 11*k suit la hauteur (k = hauteur / 480)', () => {
  const { ctx, ops } = creerCtx();
  Timecode.dessiner(ctx, ['A', 'B', 'C'], 854, 240);
  const textes = ops.filter(o => o.op === 'fillText');
  textes.forEach(o => assert.ok(o.font.includes('5.5px'), o.font));
  verifierCadre(ops, 854, 240);
});

test('dessiner : restore appele meme si fillText leve', () => {
  const { ctx, ops } = creerCtx({ throwOn: 'fillText' });
  assert.throws(() => Timecode.dessiner(ctx, ['A', 'B', 'C'], 854, 480), /fillText/);
  assert.equal(compte(ops, 'save'), 1);
  assert.equal(compte(ops, 'restore'), 1);
  assert.equal(ops[ops.length - 1].op, 'restore');
});

test('dessiner : lignes absentes ou vides sans exception', () => {
  const { ctx, ops } = creerCtx();
  assert.doesNotThrow(() => Timecode.dessiner(ctx, null, 854, 480));
  assert.doesNotThrow(() => Timecode.dessiner(ctx, [], 854, 480));
  assert.doesNotThrow(() => Timecode.dessiner(ctx, ['A'], 0, 0));
  assert.doesNotThrow(() => Timecode.dessiner(null, ['A'], 854, 480));
  assert.equal(ops.length, 0);
});

test('dessiner : une ligne trop large est coupee avec trois points', () => {
  const { ctx, ops } = creerCtx();
  Timecode.dessiner(ctx, ['A'.repeat(500), 'B', 'C'], 854, 480);
  const textes = ops.filter(o => o.op === 'fillText').map(o => o.args[0]);
  assert.ok(textes[0].endsWith('...'));
  verifierCadre(ops, 854, 480);
  assert.equal(compte(ops, 'save'), 1);
  assert.equal(compte(ops, 'restore'), 1);
});

/* --- 720p : k = h / 480 vaut 1,5 : marge 9 px, police 16,5 px, interligne 22,5 px. --- */

test('720p : timecode a k = 1,5 : x 15, lignes en y 25,5, 48 et 70,5, police 16,5 px', () => {
  const { ctx, ops } = creerCtx({ mesureParTaille: true });
  Timecode.dessiner(ctx, ['A', 'B', 'C'], 1280, 720);
  const textes = ops.filter(o => o.op === 'fillText');
  assert.deepEqual(textes.map(o => o.args[1]), [15, 15, 15]);
  assert.deepEqual(textes.map(o => o.args[2]), [25.5, 48, 70.5]);
  textes.forEach(o => assert.ok(o.font.includes('16.5px'), o.font));
  verifierCadre(ops, 1280, 720);
});

test('720p : chaque operation vaut 1,5 fois celle de 854x480 (trois lignes, sans coupe)', () => {
  const lignes = ['2024-01-02 03:04:05.123 UTC', 'T+00:00:12.345 #000123', 'Warden [12]'];
  const petit = creerCtx({ mesureParTaille: true });
  const grand = creerCtx({ mesureParTaille: true });
  Timecode.dessiner(petit.ctx, lignes, 854, 480);
  Timecode.dessiner(grand.ctx, lignes, 1280, 720);
  assert.deepEqual(grand.ops.map(o => o.op), petit.ops.map(o => o.op));
  petit.ops.forEach((a, i) => {
    const b = grand.ops[i];
    if (a.op !== 'fillRect' && a.op !== 'fillText') return;
    const [ax, ay, aw, ah] = a.op === 'fillRect' ? a.args : [a.args[1], a.args[2], 0, 0];
    const [bx, by, bw, bh] = b.op === 'fillRect' ? b.args : [b.args[1], b.args[2], 0, 0];
    assert.ok(Math.abs(bx - ax * 1.5) < 0.01, i + ' x : ' + bx);
    assert.ok(Math.abs(by - ay * 1.5) < 0.01, i + ' y : ' + by);
    if (a.op === 'fillRect') {
      assert.ok(Math.abs(bw - aw * 1.5) < 0.01, i + ' largeur : ' + bw);
      assert.ok(Math.abs(bh - ah * 1.5) < 0.01, i + ' hauteur : ' + bh);
    }
  });
  verifierCadre(grand.ops, 1280, 720);
});

test('720p : une ligne trop longue reste coupee dans le cadre 1280x720', () => {
  const { ctx, ops } = creerCtx({ mesureParTaille: true });
  Timecode.dessiner(ctx, ['A'.repeat(500), 'B', 'C'], 1280, 720);
  const textes = ops.filter(o => o.op === 'fillText').map(o => o.args[0]);
  assert.ok(textes[0].endsWith('...'));
  verifierCadre(ops, 1280, 720);
  assert.equal(compte(ops, 'save'), 1);
  assert.equal(compte(ops, 'restore'), 1);
});
