/* Direct admin. La texture du jeu reste sur le GPU jusqu'à VideoFrame.
   Un arrêt invalide les rappels de cet encodeur, y compris les promesses NUI. */
(function (root) {
  'use strict';

  function base64(chunk) {
    const bytes = new Uint8Array(chunk.byteLength);
    chunk.copyTo(bytes);
    if (typeof bytes.toBase64 === 'function') return bytes.toBase64();
    let binaire = '';
    for (let i = 0; i < bytes.length; i += 0x8000) {
      binaire += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    }
    return btoa(binaire);
  }

  // En régime stable, éviter une pointe de plusieurs dizaines de ko chaque
  // seconde. Le lecteur peut réclamer une clé avant cette échéance de secours.
  const CLE_SECOURS_MS = 10000;

  // CfxTexture peut rester noire pendant quelques captures. Observer
  // cinq points sur le GPU. Un seul pixel mémorise le dernier résultat
  // et perd la moitié de son intensité à chaque image noire. Au bout
  // de trois images, laisser passer les vrais fondus et chargements.
  const vertex = 'varying vec2 vUv; void main(){ vUv=uv; gl_Position=vec4(position,1.0); }';
  const echantillons = `
    uniform sampler2D tDiffuse;
    bool visible() {
      vec3 couleur = texture2D(tDiffuse, vec2(.5, .5)).rgb
                   + texture2D(tDiffuse, vec2(.2, .2)).rgb
                   + texture2D(tDiffuse, vec2(.8, .2)).rgb
                   + texture2D(tDiffuse, vec2(.2, .8)).rgb
                   + texture2D(tDiffuse, vec2(.8, .8)).rgb;
      return dot(couleur, vec3(1.0)) > 0.001;
    }`;

  function demarrer(cfg, envoyer) {
    let w, h, clesLegeres = 0, debit = cfg.bitrate;
    const taille = Math.min(cfg.batch, Math.ceil(cfg.fps / 10)); // environ 100 ms
    let actif = true, occupe = false, raf = null;
    let texture, materiau, geometrie, rendu, scene, camera, encodeur;
    let temoin, mesure, plan;
    let lot = [], chars = 0, cleRequise = true, attenteCle = true;
    let prochain = 0, derniereCle = 0;
    const debut = performance.now();

    function arreter() {
      if (!actif) return;
      actif = false;
      if (raf !== null) cancelAnimationFrame(raf);
      lot = [];
      // Aucune vidange à l'arrêt : les images encore dans le codec sont obsolètes.
      if (encodeur && encodeur.state !== 'closed') encodeur.close();
      if (geometrie) geometrie.dispose();
      if (materiau) materiau.dispose();
      if (mesure) mesure.dispose();
      if (temoin) temoin.dispose();
      if (texture) texture.dispose();
      if (rendu) {
        rendu.dispose();
        if (rendu.forceContextLoss) rendu.forceContextLoss();
      }
    }

    function erreur(e) {
      if (!actif) return;
      console.warn('gf_screen : capture interrompue', e);
      arreter();
    }

    function reprendreSurCle() {
      lot = [];
      chars = 0;
      cleRequise = true;
      attenteCle = true;
    }

    // Le débit cible VP8 est une moyenne. Sur une scène très détaillée
    // une seule clé peut dépasser la fenêtre entière, même à débit réduit.
    function dimensionner(largeur) {
      reprendreSurCle();
      if (encodeur) encodeur.close();
      clesLegeres = 0;
      w = largeur;
      h = Math.min(4096, Math.max(2, 2 * Math.round(w * root.innerHeight / root.innerWidth / 2)));
      rendu.setSize(w, h, false);
      const instance = new VideoEncoder({
        output: chunk => { if (encodeur === instance) sortie(chunk); },
        error: e => { if (encodeur === instance) erreur(e); }
      });
      encodeur = instance;
      configurer();
    }

    function configurer() {
      encodeur.configure({
        codec: 'vp8', width: w, height: h, framerate: cfg.fps, bitrate: debit,
        bitrateMode: 'constant', latencyMode: 'realtime'
      });
    }

    function pret() {
      // Ne pas attendre la troisième image quand les deux premières
      // pèsent déjà 12 Kio en binaire (16 Kio en base64).
      return lot.length >= taille || chars >= 32768 || (lot.length >= 2 && chars >= 16384);
    }

    function perime(ts) {
      return performance.now() - debut - ts >= cfg.maxWaitMs;
    }

    function publier() {
      if (occupe || !actif || !lot.length) return;
      if (perime(lot[0].ts)) return reprendreSurCle();
      const frames = lot;
      lot = [];
      chars = 0;
      occupe = true;
      envoyer({ session: cfg.session, revision: cfg.revision, w, h, frames }).then(resultat => {
        if (!actif) return;
        occupe = false;
        if (!resultat || !resultat.ok) return reprendreSurCle();
        if (resultat.bitrate > 0 && resultat.bitrate <= cfg.bitrate && resultat.bitrate !== debit) {
          debit = resultat.bitrate;
          configurer();
        }
        if (lot.length && perime(lot[0].ts)) reprendreSurCle();
        else if (pret()) publier();
      }).catch(erreur);
    }

    function sortie(chunk) {
      if (!actif) return;
      // Le codec peut rendre une image entre deux rafraîchissements.
      // Si sa référence a expiré, attendre une nouvelle image clé.
      if (lot.length && perime(lot[0].ts)) reprendreSurCle();
      const ts = Math.round(chunk.timestamp / 1000);
      if (perime(ts)) return reprendreSurCle();
      const longueur = 4 * Math.ceil(chunk.byteLength / 3);
      if (longueur > cfg.maxChars) {
        if (chunk.type === 'key' && w > 320) dimensionner(w - 320);
        else reprendreSurCle();
        return;
      }
      if (chunk.type === 'key' && w < cfg.width) {
        clesLegeres = longueur < cfg.maxChars / 4 ? clesLegeres + 1 : 0;
      }
      if (chars + longueur > cfg.maxChars || lot.length >= taille) {
        if (occupe) return reprendreSurCle();
        publier();
      }
      if (attenteCle && chunk.type !== 'key') return;
      attenteCle = false;
      lot.push({ ts, key: chunk.type === 'key', data: base64(chunk) });
      chars += longueur;
      if (pret()) publier();
    }

    function boucle() {
      if (!actif) return;
      try {
        const ms = performance.now() - debut;
        // Après une suspension de la page, repartir sur une clé récente.
        if (!occupe && lot.length && perime(lot[0].ts)) reprendreSurCle();
        // Échéances absolues. Après un ralentissement, produire seulement l'image courante.
        const index = Math.floor(ms * cfg.fps / 1000 + 1e-9);
        if (index >= prochain && lot.length < taille && encodeur.encodeQueueSize < taille) {
          prochain = index + 1;
          if (clesLegeres >= 4 && ms - derniereCle >= 1000) dimensionner(cfg.width);
          rendu.render(scene, camera);
          plan.material = mesure;
          // La version r101 embarquée choisit la cible au troisième argument.
          rendu.render(scene, camera, temoin);
          rendu.setRenderTarget(null);
          plan.material = materiau;
          const image = new VideoFrame(rendu.domElement, { timestamp: Math.round(ms * 1000) });
          try {
            // Tant que la définition est réduite, garder les sondes à 1 s
            // pour remonter dès que les quatre clés légères le permettent.
            const intervalle = w < cfg.width ? 1000 : CLE_SECOURS_MS;
            const keyFrame = cleRequise || ms - derniereCle >= intervalle;
            if (keyFrame) derniereCle = ms;
            cleRequise = false;
            encodeur.encode(image, { keyFrame });
          } finally {
            image.close();
          }
        }
        raf = requestAnimationFrame(boucle);
      } catch (e) { erreur(e); }
    }

    try {
      texture = new THREE.CfxTexture();
      texture.needsUpdate = true;
      temoin = new THREE.WebGLRenderTarget(1, 1, { depthBuffer: false, stencilBuffer: false });
      mesure = new THREE.ShaderMaterial({
        uniforms: { tDiffuse: { value: texture } }, vertexShader: vertex,
        transparent: true,
        fragmentShader: echantillons + 'void main(){ gl_FragColor=visible() ? vec4(1.) : vec4(0.,0.,0.,.5); }'
      });
      materiau = new THREE.ShaderMaterial({
        uniforms: { tDiffuse: { value: texture }, precedent: { value: temoin.texture } },
        // Canvas direct, même orientation que la killcam (pièges FiveM § 3).
        vertexShader: vertex,
        fragmentShader: echantillons + `
          uniform sampler2D precedent;
          varying vec2 vUv;
          void main() {
            if (!visible() && texture2D(precedent, vec2(.5)).r > .16) discard;
            gl_FragColor = texture2D(tDiffuse, vUv);
          }`
      });
      geometrie = new THREE.PlaneBufferGeometry(2, 2);
      plan = new THREE.Mesh(geometrie, materiau);
      scene = new THREE.Scene();
      scene.add(plan);
      camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
      rendu = new THREE.WebGLRenderer({ antialias: false, alpha: false, preserveDrawingBuffer: true });
      rendu.autoClear = false;
      rendu.setRenderTarget(temoin);
      rendu.setRenderTarget(null);
      dimensionner(cfg.width);
      raf = requestAnimationFrame(boucle);
    } catch (e) { erreur(e); }
    return {
      arreter,
      demanderCle(d) {
        if (actif && d.session === cfg.session && d.revision === cfg.revision) reprendreSurCle();
      }
    };
  }

  root.GFScreenCapture = { demarrer };
})(window);
