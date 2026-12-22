'use strict';
// Écran de chargement : barre reliée aux événements de chargement de FiveM,
// musique avec ESPACE pour couper et curseur de volume, particules du fond.
(function () {
  const C = window.Chargement;
  const $ = (id) => document.getElementById(id);
  const corps = document.body;

  // ---------- progression ----------
  let etat = C.etatInitial();
  let affiche = 0;
  window.addEventListener('message', (e) => { etat = C.recevoir(etat, e.data); });

  // ---------- musique ----------
  const musique = $('musique');
  const curseur = $('volume');
  const valeur = $('volume-val');
  const lire = (cle) => { try { return localStorage.getItem(cle); } catch (_) { return null; } };
  const ecrire = (cle, v) => { try { localStorage.setItem(cle, String(v)); } catch (_) { /* stockage indisponible */ } };

  let volume = C.volumeBorne(lire('gf_loadscreen_volume'));
  let muet = lire('gf_loadscreen_muet') === '1';

  function appliquerSon() {
    musique.volume = volume;
    musique.muted = muet;
    const pc = C.curseurVolume(volume);
    curseur.value = pc;
    curseur.style.setProperty('--v', pc + '%');
    valeur.textContent = pc;
    corps.classList.toggle('muet', muet);
    $('astuce-texte').textContent = muet ? 'remettre la musique' : 'couper la musique';
    $('muet').setAttribute('aria-label', muet ? 'Remettre la musique' : 'Couper la musique');
  }
  function basculerMuet() {
    muet = !muet;
    ecrire('gf_loadscreen_muet', muet ? 1 : 0);
    appliquerSon();
    jouer();
  }
  function jouer() {
    if (!musique.paused) return;
    const p = musique.play();
    if (p && p.catch) p.catch(() => { /* lecture refusée : relancée au premier geste */ });
  }

  curseur.addEventListener('input', () => {
    volume = C.volumeCurseur(curseur.value);
    if (volume > 0 && muet) { muet = false; ecrire('gf_loadscreen_muet', 0); }
    ecrire('gf_loadscreen_volume', volume);
    appliquerSon();
    jouer();
  });
  // Bouton et curseur ne gardent pas le focus : sinon ESPACE activerait aussi
  // le bouton et la musique basculerait deux fois.
  $('muet').addEventListener('click', (e) => { basculerMuet(); e.currentTarget.blur(); });
  curseur.addEventListener('change', () => curseur.blur());
  window.addEventListener('keydown', (e) => {
    if (!C.estToucheMuet(e)) return;
    e.preventDefault();
    basculerMuet();
  });
  window.addEventListener('keyup', (e) => { if (C.estToucheMuet(e)) e.preventDefault(); });
  ['pointerdown', 'keydown'].forEach((t) => window.addEventListener(t, jouer));
  appliquerSon();
  jouer();

  // ---------- particules ----------
  const toile = $('particules');
  const ctx = toile.getContext('2d');
  let W = 0, H = 0;
  const parts = [];
  function taille() {
    W = toile.width = window.innerWidth;
    H = toile.height = window.innerHeight;
  }
  window.addEventListener('resize', taille);
  taille();
  for (let i = 0; i < 60; i++) {
    parts.push({ x: Math.random(), y: Math.random(), v: 0.015 + Math.random() * 0.04,
      r: 0.8 + Math.random() * 2.2, ph: Math.random() * 6.28, couleur: Math.random() < 0.3 ? '#e1ffe1' : '#3dff57' });
  }

  // ---------- boucle ----------
  const etape = $('etape');
  const pourcent = $('pourcent');
  const remplissage = $('remplissage');
  let precedent, cible, libelle, largeur, entier, fini;
  function progression(dt) {
    // Les événements de FiveM changent la cible. Le lissage continue entre
    // deux événements, sans réécrire les éléments dont le rendu est identique.
    if (etat !== precedent) {
      precedent = etat;
      cible = C.cible(etat);
      const texte = C.libelle(etat);
      if (texte !== libelle) etape.textContent = libelle = texte;
    } else if (affiche === cible) {
      return;
    }
    affiche = C.lisser(affiche, cible, dt);
    const tailleBarre = affiche.toFixed(2) + '%';
    const pc = Math.floor(affiche);
    const complet = C.termine(etat) && affiche >= 99.9;
    if (tailleBarre !== largeur) remplissage.style.width = largeur = tailleBarre;
    if (pc !== entier) {
      entier = pc;
      pourcent.textContent = pc + ' %';
    }
    if (complet !== fini) {
      fini = complet;
      corps.classList.toggle('fini', fini);
    }
  }

  let avant = performance.now();
  function image(maintenant) {
    const dt = Math.min((maintenant - avant) / 1000, 0.1);
    avant = maintenant;

    progression(dt);

    ctx.clearRect(0, 0, W, H);
    let couleur;
    for (const p of parts) {
      p.y -= p.v * dt;
      if (p.y < -0.05) { p.y = 1.05; p.x = Math.random(); }
      p.ph += dt;
      const x = (p.x + Math.sin(p.ph * 0.6) * 0.01) * W;
      if (couleur !== p.couleur) ctx.fillStyle = couleur = p.couleur;
      ctx.globalAlpha = 0.25 + 0.55 * (0.5 + 0.5 * Math.sin(p.ph * 1.7));
      ctx.beginPath();
      ctx.arc(x, p.y * H, p.r, 0, 6.2832);
      ctx.fill();
    }
    ctx.globalAlpha = 1;
    requestAnimationFrame(image);
  }
  requestAnimationFrame(image);
})();
