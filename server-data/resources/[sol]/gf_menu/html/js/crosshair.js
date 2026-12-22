/* Onglet CROSSHAIR du menu pause : éditeur à la Valorant (couleur, contour,
   point central, lignes intérieures et extérieures), aperçu en direct et
   profils enregistrés. Chaque réglage s'applique aussitôt en jeu
   (callback crosshairAppliquer) ; AUCUN rend le point de GTA.
   Géométrie : crosshair_geo.js. Stockage et dessin : crosshair.lua.
   app.js appelle window.GFCrosshairPanel(outils) à l'ouverture de l'onglet. */
(function () {
  'use strict';

  // Un calque indépendant du panneau Échap, centré en pixels physiques.
  var cible, formesJeu;
  function afficherCible() {
    if (!cible) {
      cible = document.createElement('canvas');
      cible.style.cssText = 'position:fixed;left:50%;top:50%;transform:translate(-50%,-50%);z-index:2147483647;pointer-events:none';
      document.body.appendChild(cible);
    }
    cible.hidden = !formesJeu;
    if (!formesJeu) return;
    var scale = window.innerHeight / 1080;
    var centre = Math.ceil(92 * scale);
    cible.width = cible.height = 2 * centre;
    var ctx = cible.getContext('2d');
    formesJeu.forEach(function (f) {
      var w = Math.max(1, Math.round(f.w * scale));
      var h = Math.max(1, Math.round(f.h * scale));
      ctx.fillStyle = 'rgba(' + [f.r, f.g, f.b, f.a / 255].join(',') + ')';
      ctx.fillRect(centre + Math.round(f.x * scale) - Math.floor(w / 2),
        centre + Math.round(f.y * scale) - Math.floor(h / 2), w, h);
    });
  }
  window.addEventListener('message', function (e) {
    if (!e.data || e.data.type !== 'reticuleJeu') return;
    formesJeu = e.data.formes;
    afficherCible();
  });
  window.addEventListener('resize', function () { if (formesJeu) afficherCible(); });

  var COULEURS = ['#3dff57', '#ffffff', '#00e5ff', '#ffe600', '#ff3df5', '#ff4d5e'];
  // Aperçu à la taille réelle : mêmes pixels et même arrondi que versEcran()
  // de crosshair_regles.lua (référence 1080p mise à l'échelle de l'écran).
  var REFERENCE = 1080;
  var DELAI_ENVOI = 200;

  window.GFCrosshairPanel = function (outils) {
    var geo = window.GFCrosshairGeo;
    var el = outils.el;
    var send = outils.send;
    var panel = outils.basePanel('ÉQUIPEMENT', 'CROSSHAIR');
    panel.classList.add('crosshair-panel');
    outils.addText(panel, 'Règle ton viseur : il s’applique tout de suite en jeu. AUCUN garde le point de GTA.');

    var reglages = geo.normaliser(geo.DEFAUT);
    var aucun = true;
    var profils = [];
    var minuterie = null;
    var controles = [];

    var grille = el('div', 'cx-grid');
    var gauche = el('div', 'cx-side');
    var droite = el('div', 'cx-settings');
    grille.appendChild(gauche);
    grille.appendChild(droite);
    panel.appendChild(grille);

    // ------------------------------------------------------------ Aperçu
    // Toile de 320 × 200 affichée sans étirement (crosshair.css).
    var apercu = el('div', 'cx-preview');
    var toile = document.createElement('canvas');
    toile.width = 320;
    toile.height = 200;
    apercu.appendChild(toile);
    var etiquette = el('span', 'cx-preview-tag', 'TAILLE RÉELLE');
    apercu.appendChild(etiquette);
    gauche.appendChild(apercu);

    var barre = el('div', 'cx-row');
    var boutonAucun = bouton('AUCUN · POINT GTA', function () {
      aucun = true;
      rendre();
      envoyerMaintenant();
    });
    var boutonDefaut = bouton('RÉINITIALISER', function () {
      reglages = geo.normaliser(geo.DEFAUT);
      modifie();
    });
    barre.appendChild(boutonAucun);
    barre.appendChild(boutonDefaut);
    gauche.appendChild(barre);

    // ----------------------------------------------------------- Profils
    gauche.appendChild(el('p', 'cx-group-title', 'PROFILS'));
    var ligneNom = el('div', 'cx-row');
    var champNom = el('input', 'cx-input');
    champNom.type = 'text';
    champNom.maxLength = 20;
    champNom.placeholder = 'Nom du profil';
    ligneNom.appendChild(champNom);
    ligneNom.appendChild(bouton('ENREGISTRER', function () {
      var nom = champNom.value.trim();
      if (!nom) { champNom.focus(); return; }
      send('crosshairEnregistrer', { nom: nom, reglages: reglages }).then(recevoir);
      champNom.value = '';
    }));
    gauche.appendChild(ligneNom);
    var listeProfils = el('div', 'cx-profiles');
    gauche.appendChild(listeProfils);

    // ---------------------------------------------------------- Réglages
    var groupeCouleur = groupe('COULEUR', null);
    var nuancier = el('div', 'cx-swatches');
    COULEURS.forEach(function (couleur) {
      var pastille = el('button', 'cx-swatch');
      pastille.type = 'button';
      pastille.style.background = couleur;
      pastille.setAttribute('aria-label', couleur);
      pastille.addEventListener('click', function () { reglages.couleur = couleur; modifie(); });
      nuancier.appendChild(pastille);
    });
    var champCouleur = el('input', 'cx-input cx-hex');
    champCouleur.type = 'text';
    champCouleur.maxLength = 7;
    champCouleur.addEventListener('input', function () {
      if (/^#[0-9a-fA-F]{6}$/.test(champCouleur.value)) {
        reglages.couleur = champCouleur.value.toLowerCase();
        modifie(true);
      }
    });
    nuancier.appendChild(champCouleur);
    groupeCouleur.appendChild(nuancier);

    var B = geo.BORNES;
    var groupeContour = groupe('CONTOUR', 'contour');
    curseur(groupeContour, 'Épaisseur', 'contour', 'epaisseur', B.contour, 1);
    curseur(groupeContour, 'Opacité', 'contour', 'opacite', B.opacite, 0.05);

    var groupePoint = groupe('POINT CENTRAL', 'point');
    curseur(groupePoint, 'Taille', 'point', 'taille', B.taille, 1);
    curseur(groupePoint, 'Opacité', 'point', 'opacite', B.opacite, 0.05);

    [['LIGNES INTÉRIEURES', 'interieur'], ['LIGNES EXTÉRIEURES', 'exterieur']].forEach(function (g) {
      var bloc = groupe(g[0], g[1]);
      curseur(bloc, 'Longueur', g[1], 'longueur', B.longueur, 1);
      curseur(bloc, 'Épaisseur', g[1], 'epaisseur', B.epaisseur, 1);
      curseur(bloc, 'Écart', g[1], 'ecart', B.ecart, 1);
      curseur(bloc, 'Opacité', g[1], 'opacite', B.opacite, 0.05);
    });

    // ------------------------------------------------------------ Outils
    function bouton(texte, action, classe) {
      var b = el('button', 'btn' + (classe ? ' ' + classe : ''), texte);
      b.type = 'button';
      b.addEventListener('click', action);
      return b;
    }

    function groupe(titre, cle) {
      var bloc = el('div', 'cx-group');
      var tete = el('div', 'cx-group-head');
      tete.appendChild(el('p', 'cx-group-title', titre));
      if (cle) {
        var interrupteur = bouton('', function () {
          reglages[cle].actif = !reglages[cle].actif;
          modifie();
        }, 'cx-toggle');
        controles.push(function () {
          var on = reglages[cle].actif;
          interrupteur.textContent = on ? 'ACTIVÉ' : 'DÉSACTIVÉ';
          interrupteur.classList.toggle('is-equipped', on);
          bloc.classList.toggle('is-off', !on);
        });
        tete.appendChild(interrupteur);
      }
      bloc.appendChild(tete);
      droite.appendChild(bloc);
      return bloc;
    }

    function curseur(bloc, libelle, cle, champ, bornes, pas) {
      var ligne = el('label', 'cx-slider');
      ligne.appendChild(el('span', 'cx-slider-label', libelle));
      var entree = el('input');
      entree.type = 'range';
      entree.min = String(bornes[0]);
      entree.max = String(bornes[1]);
      entree.step = String(pas);
      var valeur = el('span', 'cx-slider-value');
      entree.addEventListener('input', function () {
        reglages[cle][champ] = Number(entree.value);
        modifie(true);
      });
      ligne.appendChild(entree);
      ligne.appendChild(valeur);
      bloc.appendChild(ligne);
      controles.push(function () {
        var v = reglages[cle][champ];
        entree.value = String(v);
        valeur.textContent = pas < 1 ? Math.round(v * 100) + ' %' : String(v);
      });
    }

    // ------------------------------------------------------------- État
    function dessiner() {
      var ctx = toile.getContext && toile.getContext('2d');
      if (!ctx) return;
      ctx.clearRect(0, 0, toile.width, toile.height);
      if (aucun) {
        ctx.fillStyle = 'rgba(255,255,255,0.9)';
        ctx.beginPath();
        ctx.arc(toile.width / 2, toile.height / 2, 1.5, 0, Math.PI * 2);
        ctx.fill();
        return;
      }
      var echelle = (window.innerHeight || REFERENCE) / REFERENCE;
      geo.rectangles(reglages).forEach(function (f) {
        var w = Math.max(1, Math.round(f.w * echelle));
        var h = Math.max(1, Math.round(f.h * echelle));
        var x = toile.width / 2 + Math.round(f.x * echelle);
        var y = toile.height / 2 + Math.round(f.y * echelle);
        ctx.fillStyle = 'rgba(' + f.r + ',' + f.g + ',' + f.b + ',' + (f.a / 255) + ')';
        ctx.fillRect(x - w / 2, y - h / 2, w, h);
      });
    }

    function rendre(sansCouleur) {
      controles.forEach(function (maj) { maj(); });
      if (!sansCouleur) champCouleur.value = reglages.couleur;
      Array.prototype.forEach.call(nuancier.querySelectorAll('.cx-swatch'), function (p, i) {
        p.classList.toggle('is-current', !aucun && COULEURS[i] === reglages.couleur);
      });
      boutonAucun.classList.toggle('is-equipped', aucun);
      grille.classList.toggle('is-none', aucun);
      etiquette.textContent = aucun ? 'POINT DE GTA' : 'TAILLE RÉELLE';
      dessiner();
    }

    function envoyerMaintenant() {
      clearTimeout(minuterie);
      minuterie = null;
      if (aucun) send('crosshairAppliquer', { aucun: true });
      else send('crosshairAppliquer', { reglages: reglages, rects: geo.rectangles(reglages) });
    }

    function modifie(depuisSaisie) {
      reglages = geo.normaliser(reglages);
      aucun = false;
      rendre(depuisSaisie);
      clearTimeout(minuterie);
      minuterie = setTimeout(envoyerMaintenant, DELAI_ENVOI);
    }

    function afficherProfils() {
      listeProfils.replaceChildren();
      if (!profils.length) {
        listeProfils.appendChild(el('p', 'cx-empty', 'Aucun profil enregistré.'));
        return;
      }
      profils.forEach(function (p) {
        var ligne = el('div', 'cx-profile');
        ligne.appendChild(el('span', 'cx-profile-name', p.nom));
        ligne.appendChild(bouton('CHARGER', function () {
          reglages = geo.normaliser(p.reglages);
          modifie();
        }));
        ligne.appendChild(bouton('SUPPRIMER', function () {
          send('crosshairSupprimer', { nom: p.nom }).then(recevoir);
        }, 'btn-danger'));
        listeProfils.appendChild(ligne);
      });
    }

    function recevoir(reponse) {
      if (!reponse || reponse.ok === false) return;
      profils = Array.isArray(reponse.profils) ? reponse.profils : [];
      afficherProfils();
    }

    rendre();
    afficherProfils();
    send('crosshairEtat', {}).then(function (reponse) {
      if (!reponse || reponse.ok === false) return;
      if (reponse.actif && typeof reponse.actif === 'object') {
        reglages = geo.normaliser(reponse.actif);
        aucun = false;
      }
      recevoir(reponse);
      rendre();
    });
    return panel;
  };
})();
