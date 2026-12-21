/* Constantes et aides pures de la page de capture : module sans DOM, sans
   WebGL et sans etat, testable sous Node comme dans le navigateur. */
(function (root, factory) {
  'use strict';
  var api = factory(root);
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    root.GFKillcamSupport = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (root) {
  'use strict';

  var DEFAUTS = {
    width: 854,
    height: 480,
    fps: 30,
    bitrate: 1000000,
    ringMs: 30000,
    maxClipBytes: 0
  };

  /* Meme paire de shaders que gf_screen : la CfxTexture est retournee en Y. */
  var VERTEX_SHADER = [
    'varying vec2 vUv;',
    'void main() {',
    '  vUv = vec2(uv.x, 1.0 - uv.y);',
    '  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);',
    '}'
  ].join('\n');

  /* Rendu direct dans un canvas WebGL : la texture n est plus retournee. */
  var VERTEX_SHADER_DIRECT = VERTEX_SHADER.replace(
    'vUv = vec2(uv.x, 1.0 - uv.y)',
    'vUv = vec2(uv.x, uv.y)'
  );

  var FRAGMENT_SHADER = [
    'uniform sampler2D tDiffuse;',
    'varying vec2 vUv;',
    'void main() {',
    '  gl_FragColor = texture2D(tDiffuse, vUv);',
    '}'
  ].join('\n');

  function entier(valeur, minimum, maximum, defaut) {
    var nombre = Math.round(Number(valeur));
    if (!isFinite(nombre) || nombre < minimum) return defaut;
    return nombre > maximum ? maximum : nombre;
  }

  function normaliserConfig(brut) {
    var source = brut && typeof brut === 'object' ? brut : {};
    return {
      width: entier(source.width, 16, 1920, DEFAUTS.width),
      height: entier(source.height, 16, 1080, DEFAUTS.height),
      fps: entier(source.fps, 1, 60, DEFAUTS.fps),
      bitrate: entier(source.bitrate, 64000, 50000000, DEFAUTS.bitrate),
      ringMs: entier(source.ringMs, 1000, 300000, DEFAUTS.ringMs),
      maxClipBytes: entier(source.maxClipBytes, 0, 64 * 1024 * 1024, DEFAUTS.maxClipBytes)
    };
  }

  function raisonDe(erreur) {
    if (!erreur) return 'erreur inconnue';
    if (typeof erreur === 'string') return erreur;
    if (erreur.message) return String(erreur.message);
    return String(erreur);
  }

  function maintenantUs() {
    return Math.round(Date.now() * 1000);
  }

  /* Instant de fin d une fenetre de clip : le chunk le plus recent de l anneau (-1 si vide).
     L horloge n y sert pas : le tueur peut etre mort depuis longtemps quand on lit l anneau. */
  function instantFinUs(anneau) {
    var fin = -1;
    var nombre = anneau.size();
    for (var i = 0; i < nombre; i += 1) {
      var chunk = anneau.at(i);
      if (chunk && chunk.timestampUs > fin) fin = chunk.timestampUs;
    }
    return fin;
  }

  return {
    DEFAUTS: DEFAUTS,
    VERTEX_SHADER: VERTEX_SHADER,
    VERTEX_SHADER_DIRECT: VERTEX_SHADER_DIRECT,
    FRAGMENT_SHADER: FRAGMENT_SHADER,
    entier: entier,
    normaliserConfig: normaliserConfig,
    raisonDe: raisonDe,
    maintenantUs: maintenantUs,
    instantFinUs: instantFinUs
  };
});
