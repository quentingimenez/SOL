/* Visionneuse VP8. Un lot réseau n'est pas une image affichée : conserver
   l'ordre de décodage, puis présenter chaque image à sa propre échéance. */
(function (root) {
  'use strict';

  // Un lot peut attendre une retransmission, puis plusieurs lots arrivent
  // ensemble. Le délai initial absorbe la plupart de ces écarts.
  const MARGE_MS = 210;
  const MAX_AVANCE_MS = 560;
  const MAX_LOTS = 12;
  // Le décodeur asynchrone peut recevoir toute la file et le lot attendu
  // avant son premier retour. Les images déjà décodées coûtent plus cher.
  const MAX_DECODAGE = 3 * (MAX_LOTS + 1);
  const MAX_IMAGES = 20;

  // En-tête non compressé VP8, RFC 6386 § 9.1. La taille annoncée par
  // la cible dans le HUD ne garantit pas celle que le décodeur allouera.
  function valide(data, cle) {
    if (data.length < 3 || ((data[0] & 1) === 0) !== cle) return false;
    if (!cle) return true;
    if (data.length < 10 || data[3] !== 0x9d || data[4] !== 1 || data[5] !== 0x2a) return false;
    const w = data[6] | (data[7] << 8), h = data[8] | (data[9] << 8);
    return w > 0 && w <= 1280 && h > 0 && h <= 4096;
  }

  function creer(canvas, session, affichee) {
    const ctx = canvas.getContext('2d', { alpha: false });
    const lots = new Map(), infos = new Map(), file = [];
    let actif = true, revision = 0, suivant = 1;
    let decodeur = null, raf = null, origine = null;

    function liberer() {
      if (raf !== null) cancelAnimationFrame(raf);
      raf = null;
      origine = null;
      const ancien = decodeur;
      decodeur = null;
      if (ancien && ancien.state !== 'closed') ancien.close();
      infos.clear();
      for (const f of file) f.image.close();
      file.length = 0;
    }

    function presenter() {
      raf = null;
      const now = performance.now();
      // Si le jeu s'est figé, sauter les images déjà dépassées.
      while (file.length > 1 && file[1].date <= now) file.shift().image.close();
      if (file.length && file[0].date <= now) {
        const { image, info } = file.shift();
        try {
          if (canvas.width !== image.displayWidth) canvas.width = image.displayWidth;
          if (canvas.height !== image.displayHeight) canvas.height = image.displayHeight;
          ctx.drawImage(image, 0, 0);
          affichee(info);
        } finally { image.close(); }
      }
      if (file.length) raf = requestAnimationFrame(presenter);
    }

    function sortie(image, instance) {
      const info = infos.get(image.timestamp);
      if (!actif || instance !== decodeur || !info) return image.close();
      infos.delete(image.timestamp);
      const ms = image.timestamp / 1000;
      const now = performance.now();
      if (origine === null) origine = now + MARGE_MS - ms;
      const avance = origine + ms - now;
      // Après un retard, reprendre dès que possible puis retrouver la
      // cadence sans purger les images déjà décodées. Résorber doucement
      // l'avance accumulée, avec une borne en cas de saut d'horloge.
      if (avance < 0) origine = now - ms;
      else if (avance > MAX_AVANCE_MS) {
        // Déplacer toute la file. En écrêtant chaque date séparément,
        // les images du lot retardé auraient la même échéance.
        const exces = avance - MAX_AVANCE_MS;
        origine -= exces;
        for (const f of file) f.date -= exces;
      } else if (avance > MARGE_MS) origine -= 4;
      if (file.length >= MAX_IMAGES) file.shift().image.close();
      file.push({ image, info, date: origine + ms });
      if (raf === null) raf = requestAnimationFrame(presenter);
    }

    function ouvrir() {
      const instance = new VideoDecoder({
        output: image => sortie(image, instance),
        error: e => {
          if (decodeur !== instance) return;
          console.warn('gf_screen : erreur de décodage', e);
          liberer();
        }
      });
      decodeur = instance;
      decodeur.configure({ codec: 'vp8', optimizeForLatency: true });
    }

    function decoder(lot) {
      for (const f of lot.frames) {
        if (infos.size >= MAX_DECODAGE) liberer();
        if (!decodeur && !f.key) continue;
        try {
          const binaire = atob(f.data);
          const data = new Uint8Array(binaire.length);
          for (let i = 0; i < binaire.length; i++) data[i] = binaire.charCodeAt(i);
          if (!valide(data, f.key)) {
            liberer();
            continue;
          }
          if (!decodeur) ouvrir();
          const timestamp = f.ts * 1000;
          infos.set(timestamp, { meta: lot.meta, preset: lot.preset, bytes: data.length });
          decodeur.decode(new EncodedVideoChunk({ type: f.key ? 'key' : 'delta', timestamp, data }));
        } catch (e) {
          console.warn('gf_screen : image refusée', e);
          liberer();
        }
      }
    }

    function recevoir(lot) {
      if (!actif || lot.session !== session || lot.revision < revision) return;
      if (lot.revision !== revision) {
        liberer();
        lots.clear();
        suivant = 1;
        revision = lot.revision;
      }
      if (lot.seq < suivant || lots.has(lot.seq)) return;
      // Les gros lots peuvent arriver après les petits. Attendre la pièce
      // absente au plus douze lots ou jusqu'à une nouvelle image clé.
      if (lot.seq > suivant && (lots.size >= MAX_LOTS || lot.frames.some(f => f.key))) {
        liberer();
        // Un lot plus petit, postérieur à la clé, peut déjà être là.
        for (const n of lots.keys()) if (n < lot.seq) lots.delete(n);
        suivant = lot.seq;
      }
      lots.set(lot.seq, lot);
      while (lots.has(suivant)) {
        const courant = lots.get(suivant);
        lots.delete(suivant++);
        decoder(courant);
      }
    }

    function fermer() {
      actif = false;
      lots.clear();
      liberer();
      ctx.clearRect(0, 0, canvas.width, canvas.height);
    }

    return { recevoir, fermer };
  }

  root.GFScreenLecteur = { creer };
})(window);
