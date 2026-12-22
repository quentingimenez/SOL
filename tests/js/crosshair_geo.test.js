'use strict';
// Crosshair du menu pause : réglages bornés et formes à dessiner.
// Lancer depuis la racine : node --test tests/js/crosshair_geo.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const GEO_JS = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_menu', 'html', 'js', 'crosshair_geo.js');
const geo = require(GEO_JS);

test('réglages absents : valeurs par défaut complètes', () => {
  const c = geo.normaliser(null);
  assert.deepEqual(c, geo.normaliser(geo.DEFAUT));
  assert.match(c.couleur, /^#[0-9a-f]{6}$/);
  assert.equal(c.interieur.actif, true);
});

test('valeurs hors bornes ramenées dans les bornes', () => {
  const c = geo.normaliser({
    couleur: 'rouge',
    interieur: { actif: true, longueur: 999, epaisseur: -4, ecart: 2.6, opacite: 7 },
    point: { actif: 'oui', taille: 0 },
    contour: { actif: true, epaisseur: 50, opacite: -1 },
  });
  assert.equal(c.couleur, geo.DEFAUT.couleur);
  assert.equal(c.interieur.longueur, geo.BORNES.longueur[1]);
  assert.equal(c.interieur.epaisseur, geo.BORNES.epaisseur[0]);
  assert.equal(c.interieur.ecart, 3);
  assert.equal(c.interieur.opacite, 1);
  assert.equal(c.point.actif, false, 'seul true active');
  assert.equal(c.point.taille, geo.BORNES.taille[0]);
  assert.equal(c.contour.epaisseur, geo.BORNES.contour[1]);
  assert.equal(c.contour.opacite, 0);
});

test('lignes intérieures : quatre branches symétriques autour du centre', () => {
  const r = geo.rectangles({
    couleur: '#ff0000',
    contour: { actif: false }, point: { actif: false }, exterieur: { actif: false },
    interieur: { actif: true, longueur: 6, epaisseur: 2, ecart: 3, opacite: 1 },
  });
  assert.equal(r.length, 4);
  const droite = r.find((x) => x.x > 0);
  assert.deepEqual([droite.x, droite.y, droite.w, droite.h], [6, 0, 6, 2]);
  const haut = r.find((x) => x.y < 0);
  assert.deepEqual([haut.x, haut.y, haut.w, haut.h], [0, -6, 2, 6]);
  r.forEach((x) => assert.deepEqual([x.r, x.g, x.b, x.a], [255, 0, 0, 255]));
});

test('contour : dessiné sous chaque forme, plus large de deux fois son épaisseur', () => {
  const r = geo.rectangles({
    couleur: '#ffffff', exterieur: { actif: false }, interieur: { actif: false },
    point: { actif: true, taille: 2, opacite: 1 },
    contour: { actif: true, epaisseur: 1, opacite: 0.5 },
  });
  assert.equal(r.length, 2);
  assert.deepEqual([r[0].w, r[0].h, r[0].r, r[0].g, r[0].b, r[0].a], [4, 4, 0, 0, 0, 128]);
  assert.deepEqual([r[1].w, r[1].h, r[1].a], [2, 2, 255]);
});

test('rien d\'actif ou longueur nulle : aucune forme', () => {
  const r = geo.rectangles({
    point: { actif: false }, exterieur: { actif: false },
    interieur: { actif: true, longueur: 0 }, contour: { actif: true },
  });
  assert.equal(r.length, 0);
});

test('maximum : jamais plus de formes que la limite acceptée par le client Lua', () => {
  const r = geo.rectangles({
    point: { actif: true }, interieur: { actif: true, longueur: 5 },
    exterieur: { actif: true, longueur: 5 }, contour: { actif: true },
  });
  assert.equal(r.length, 18);
  assert.ok(r.length <= geo.MAX_RECTS);
});

test('viseur au premier plan, réglages et résolution conservés', () => {
  const handlers = {}, rects = [];
  const ctx = {fillRect: (...args) => rects.push(args)};
  const canvas = {style: {}, getContext: () => ctx};
  const window = {innerHeight: 1080, addEventListener: (k, f) => { handlers[k] = f; }};
  const document = {createElement: () => canvas, body: {appendChild() {}}};
  const source = require('node:fs').readFileSync(path.join(path.dirname(GEO_JS), 'crosshair.js'), 'utf8');
  require('node:vm').runInNewContext(source, {window, document});
  const formes = [{x: 0, y: 0, w: 4, h: 4, r: 0, g: 255, b: 0, a: 255}];
  handlers.message({data: {type: 'reticuleJeu', formes}});
  assert.match(canvas.style.cssText, /pointer-events:none/);
  assert.deepEqual(rects.pop(), [90, 90, 4, 4]);
  handlers.message({data: {type: 'close'}});
  assert.equal(canvas.hidden, false);
  window.innerHeight = 2160;
  handlers.resize();
  assert.deepEqual(rects.pop(), [180, 180, 8, 8]);
  handlers.message({data: {type: 'reticuleJeu', formes: false}});
  assert.equal(canvas.hidden, true);
});
