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

  function octets(texte) {
    if (typeof Uint8Array.fromBase64 === 'function') return Uint8Array.fromBase64(texte);
    const binaire = atob(texte);
    const data = new Uint8Array(binaire.length);
    for (let i = 0; i < binaire.length; i++) data[i] = binaire.charCodeAt(i);
    return data;
  }

  function creer(canvas, session, affichee, demanderCle) {
    const ctx = canvas.getContext('2d', { alpha: false });
    const lots = new Map(), infos = new Map(), file = [];
    let actif = true, revision = 0, suivant = 1;
    let decodeur = null, raf = null, origine = null;
    let affiche = false, recharger = false, marge = MARGE_MS, prochaineDemande = 0;

    function signalerPerte() {
      const now = performance.now();
      if (!actif || !demanderCle || now < prochaineDemande) return;
      prochaineDemande = now + 1000;
      demanderCle(revision);
    }

    function liberer() {
      if (raf !== null) cancelAnimationFrame(raf);
      raf = null;
      origine = null;
      marge = MARGE_MS;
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
          affiche = true;
          affichee(info);
        } finally { image.close(); }
      }
      if (file.length) raf = requestAnimationFrame(presenter);
      else if (lots.size) reprendre();
    }

    function sortie(image, instance) {
      const info = infos.get(image.timestamp);
      if (!actif || instance !== decodeur || !info) return image.close();
      infos.delete(image.timestamp);
      const ms = image.timestamp / 1000;
      const now = performance.now();
      if (origine === null) {
        recharger = affiche;
        origine = now + (affiche ? 0 : MARGE_MS) - ms;
      }
      const avance = origine + ms - now;
      // Après un retard, reprendre dès que possible puis retrouver la
      // cadence sans purger les images déjà décodées. Résorber doucement
      // l'avance accumulée, avec une borne en cas de saut d'horloge.
      if (avance < 0) {
        // Conserver la marge gagnée après une retransmission. La résorber
        // en une seconde ferait geler le direct à la prochaine grande clé.
        marge = Math.min(MAX_AVANCE_MS, marge - avance + 70);
        origine = now - ms;
      } else if (avance > MAX_AVANCE_MS) {
        // Déplacer toute la file. En écrêtant chaque date séparément,
        // les images du lot retardé auraient la même échéance.
        const exces = avance - MAX_AVANCE_MS;
        origine -= exces;
        for (const f of file) f.date -= exces;
      } else {
        // Les dernières images du lot sont naturellement plus en avance
        // que la première. Elles ne justifient pas d'accélérer la lecture.
        const surplus = avance - info.decalage - marge;
        if (surplus > 0) {
          origine -= Math.min(4, surplus);
          recharger = false;
        } else if (recharger && file.length) {
          // Après une perte, rétablir progressivement la marge de lecture
          // sans retarder la première image de reprise.
          origine += Math.min(2, -surplus);
        }
      }
      marge = Math.max(MARGE_MS, marge - 0.2);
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
          signalerPerte();
        }
      });
      decodeur = instance;
      decodeur.configure({ codec: 'vp8', optimizeForLatency: true });
    }

    function decoder(lot) {
      for (const f of lot.frames) {
        if (infos.size >= MAX_DECODAGE) liberer();
        if (!decodeur && !f.key) {
          signalerPerte();
          continue;
        }
        try {
          const data = octets(f.data);
          if (!valide(data, f.key)) {
            liberer();
            signalerPerte();
            continue;
          }
          if (!decodeur) ouvrir();
          const timestamp = f.ts * 1000;
          infos.set(timestamp, {
            meta: lot.meta, preset: lot.preset, bytes: data.length, decalage: f.ts - lot.frames[0].ts
          });
          decodeur.decode(new EncodedVideoChunk({ type: f.key ? 'key' : 'delta', timestamp, data }));
        } catch (e) {
          console.warn('gf_screen : image refusée', e);
          liberer();
          signalerPerte();
        }
      }
    }

    function viderLotsContigus() {
      while (lots.has(suivant)) {
        const courant = lots.get(suivant);
        lots.delete(suivant++);
        decoder(courant);
      }
    }

    // Un lot antérieur peut encore arriver pendant que le lecteur affiche
    // les images déjà prêtes. Une fois la file épuisée, la plus proche clé
    // permet de reprendre sans attendre de nouveau le délai de démarrage.
    function reprendre(limite) {
      let numero = limite;
      for (const [seq, lot] of lots) {
        if ((numero === undefined || seq < numero) && lot.frames.some(f => f.key)) numero = seq;
      }
      if (numero === undefined) {
        // Tant qu'il reste des images, tolérer une inversion isolée.
        // Si la lecture a calé, demander une clé dès le premier trou.
        // Un lot retardataire reste utilisable pendant l'aller-retour.
        const seuil = affiche && !file.length ? 1 : 2;
        const finProche = !file.length || (affiche && file[file.length - 1].date - performance.now() < 200);
        if (finProche && !infos.size && lots.size >= seuil) signalerPerte();
        return;
      }
      if (limite === undefined && affiche && file.length) return;
      liberer();
      for (const seq of lots.keys()) if (seq < numero) lots.delete(seq);
      suivant = numero;
      viderLotsContigus();
    }

    function attentePleine() {
      if (lots.size <= MAX_LOTS) return false;
      // Avant la première clé, garder aussi 36 images si les lots en
      // contiennent deux. Le décodeur pourra encore vider le tout d'un coup.
      if (decodeur || lots.size > 18) return true;
      let images = 0;
      for (const lot of lots.values()) images += lot.frames.length;
      return images > MAX_DECODAGE - 3;
    }

    function recevoir(lot) {
      if (!actif || lot.session !== session || lot.revision < revision) return;
      if (lot.revision !== revision) {
        liberer();
        lots.clear();
        suivant = 1;
        affiche = false;
        prochaineDemande = 0;
        revision = lot.revision;
      }
      if (lot.seq < suivant || lots.has(lot.seq)) return;
      lots.set(lot.seq, lot);
      if (lot.seq === suivant) viderLotsContigus();
      else if (attentePleine()) reprendre(lot.seq);
      else reprendre();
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
