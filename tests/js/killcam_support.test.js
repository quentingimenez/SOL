'use strict';
// gf_killcam NUI : aides pures de la page de capture, sans DOM.
// Lancer depuis la racine : node --test tests/js/killcam_support.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const support = require(path.join(HTML, 'support.js'));

test('sans objet de config, les valeurs par defaut sont 854x480 a 30 i/s', () => {
  const cfg = support.normaliserConfig(null);
  assert.equal(cfg.width, 854);
  assert.equal(cfg.height, 480);
  assert.equal(cfg.fps, 30);
  assert.equal(cfg.bitrate, 1000000);
  assert.equal(cfg.ringMs, 30000);
  assert.equal(cfg.maxClipBytes, 0);
});

test('la config 720p (1280x720, 2 Mbit/s) passe la normalisation sans changement', () => {
  const cfg = support.normaliserConfig({ width: 1280, height: 720, bitrate: 2000000, fps: 30 });
  assert.equal(cfg.width, 1280);
  assert.equal(cfg.height, 720);
  assert.equal(cfg.bitrate, 2000000);
  assert.equal(cfg.fps, 30);
});

test('segmentMs a disparu des defauts et de la normalisation', () => {
  const cfg = support.normaliserConfig({ segmentMs: 1000 });
  assert.equal('segmentMs' in support.DEFAUTS, false);
  assert.equal('segmentMs' in cfg, false);

  const source = fs.readFileSync(path.join(HTML, 'support.js'), 'utf8');
  assert.equal(source.includes('segmentMs'), false, 'plus aucune occurrence de segmentMs');
});

test('les valeurs hors bornes retombent sur le defaut ou le maximum', () => {
  assert.equal(support.normaliserConfig({ fps: 0 }).fps, 30);
  assert.equal(support.normaliserConfig({ fps: 120 }).fps, 60);
  assert.equal(support.normaliserConfig({ width: 99999 }).width, 1920);
  assert.equal(support.normaliserConfig({ height: '480' }).height, 480);
});

test('une valeur non numerique ne fait pas lever', () => {
  const cfg = support.normaliserConfig({ width: 'abc', bitrate: NaN });
  assert.equal(cfg.width, 854);
  assert.equal(cfg.bitrate, 1000000);
});

test('entier arrondit et borne', () => {
  assert.equal(support.entier(23.6, 1, 60, 24), 24);
  assert.equal(support.entier(-5, 1, 60, 24), 24);
  assert.equal(support.entier(1000, 1, 60, 24), 60);
});

test('raisonDe extrait un message exploitable', () => {
  assert.equal(support.raisonDe(null), 'erreur inconnue');
  assert.equal(support.raisonDe('simple'), 'simple');
  assert.equal(support.raisonDe(new Error('boum')), 'boum');
});

test('le plafond du fichier reçu de Lua est exprimé en octets', () => {
  const maxClipBytes = 4718592;
  assert.equal(support.normaliserConfig({ maxClipBytes }).maxClipBytes, maxClipBytes);
  assert.equal(support.normaliserConfig({ maxClipBytes: -15 }).maxClipBytes, 0);
});

test('les shaders retournent la texture en Y', () => {
  assert.match(support.VERTEX_SHADER, /vUv = vec2\(uv\.x, 1\.0 - uv\.y\)/);
  assert.match(support.FRAGMENT_SHADER, /texture2D\(tDiffuse, vUv\)/);
});

test('VERTEX_SHADER_DIRECT ne retourne pas la texture et differe du shader historique', () => {
  assert.match(support.VERTEX_SHADER_DIRECT, /vUv = vec2\(uv\.x, uv\.y\)/);
  assert.notEqual(support.VERTEX_SHADER_DIRECT, support.VERTEX_SHADER);
  assert.equal(
    support.VERTEX_SHADER_DIRECT,
    support.VERTEX_SHADER.replace('vUv = vec2(uv.x, 1.0 - uv.y)', 'vUv = vec2(uv.x, uv.y)')
  );
});

test('instantFinUs : chunk le plus recent de l anneau, -1 si l anneau est vide', () => {
  const chunks = [{ timestampUs: 1000 }, { timestampUs: 3000 }, { timestampUs: 2000 }];
  const anneau = { size: () => chunks.length, at: (i) => chunks[i] };
  assert.equal(support.instantFinUs(anneau), 3000);
  assert.equal(support.instantFinUs({ size: () => 0, at: () => null }), -1);
});

test('instantFinUs ignore les entrees absentes', () => {
  const anneau = { size: () => 2, at: (i) => (i === 0 ? null : { timestampUs: 500 }) };
  assert.equal(support.instantFinUs(anneau), 500);
});
