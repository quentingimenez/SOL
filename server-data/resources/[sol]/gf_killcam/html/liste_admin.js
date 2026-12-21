(function (racine) {
  'use strict';
  /* gf_killcam : vue « liste admin » de la page.
     Une ligne par killcam gardee en memoire. Un clic ou Entree demande le clip
     (surDemande) ; sans reponse au bout du delai, un message d echec apparait.
     Les formatages sont partages avec la lecture (bandeau admin) : formater. */

  var DELAI_CHARGEMENT_MS = 20000;  /* clip demande mais jamais recu */

  function deuxChiffres(nombre) {
    return (nombre < 10 ? '0' : '') + nombre;
  }

  function heureLocale(epochMs) {
    var date = new Date(Number(epochMs));
    if (isNaN(date.getTime())) return '--:--:--';
    return deuxChiffres(date.getHours()) + ':' + deuxChiffres(date.getMinutes()) + ':' +
      deuxChiffres(date.getSeconds());
  }

  function libelleMode(mode) {
    if (mode === 'attack') return 'Attaque';
    if (mode === 'redzone') return 'Zone rouge';
    return typeof mode === 'string' && mode.length > 0 ? mode : '-';
  }

  function libelleJoueur(nom, id) {
    var texte = typeof nom === 'string' && nom.length > 0 ? nom : '?';
    return id !== undefined && id !== null ? texte + ' #' + id : texte;
  }

  /* Taille du fichier WebM en Ko. */
  function tailleKo(octets) {
    var nombre = Number(octets);
    if (!isFinite(nombre) || nombre <= 0) return '-';
    return Math.round(nombre / 1024) + ' Ko';
  }

  function dureeSecondes(ms) {
    var nombre = Number(ms);
    if (!isFinite(nombre) || nombre <= 0) return '-';
    return (nombre / 1000).toFixed(1).replace('.', ',') + ' s';
  }

  var formater = {
    deuxChiffres: deuxChiffres,
    heureLocale: heureLocale,
    libelleMode: libelleMode,
    libelleJoueur: libelleJoueur,
    tailleKo: tailleKo,
    dureeSecondes: dureeSecondes
  };

  /* deps : document (createElement), listeVide, tableau, lignes, statut (elements
     DOM, tous optionnels), surDemande(id), delaiMs, setTimeout / clearTimeout
     (injectables pour les tests). */
  function creer(deps) {
    var opts = deps || {};
    var doc = opts.document || null;
    var listeVide = opts.listeVide || null;
    var tableau = opts.tableau || null;
    var lignes = opts.lignes || null;
    var statut = opts.statut || null;
    var surDemande = typeof opts.surDemande === 'function' ? opts.surDemande : function () {};
    var delaiMs = opts.delaiMs > 0 ? opts.delaiMs : DELAI_CHARGEMENT_MS;
    var planifier = opts.setTimeout || function (fn, ms) { return racine.setTimeout(fn, ms); };
    var annuler = opts.clearTimeout || function (id) { racine.clearTimeout(id); };
    var minuterie = null;

    function definirStatut(texte) {
      if (statut) statut.textContent = texte || '';
    }

    /* Surligne la ligne demandee (tr) ; tr null retire tout surlignage. */
    function marquer(tr) {
      if (!lignes) return;
      Array.prototype.forEach.call(lignes.children, function (ligne) {
        ligne.classList.toggle('en-attente', ligne === tr);
      });
    }

    function annulerAttente() {
      if (minuterie !== null) {
        annuler(minuterie);
        minuterie = null;
      }
      marquer(null);
    }

    function demander(id, tr) {
      if (typeof id !== 'string' || id.length === 0) return;
      annulerAttente();
      marquer(tr);
      definirStatut('chargement…');
      minuterie = planifier(function () {
        minuterie = null;
        marquer(null);
        definirStatut('Killcam indisponible : clip expiré ou non reçu.');
      }, delaiMs);
      surDemande(id);
    }

    function ligne(clip) {
      var tr = doc.createElement('tr');
      tr.tabIndex = 0;
      var cellules = [
        heureLocale(clip.killedAt),
        libelleJoueur(clip.killerName, clip.killerId),
        libelleJoueur(clip.victimName, clip.victimId),
        libelleMode(clip.mode),
        dureeSecondes(clip.durationMs),
        tailleKo(clip.bytes)
      ];
      for (var i = 0; i < cellules.length; i += 1) {
        var td = doc.createElement('td');
        td.textContent = cellules[i];
        tr.appendChild(td);
      }
      tr.addEventListener('click', function () { demander(clip.id, tr); });
      tr.addEventListener('keydown', function (evenement) {
        if (evenement.key === 'Enter') {
          evenement.preventDefault();
          demander(clip.id, tr);
        }
      });
      return tr;
    }

    /* Remplace le contenu ; une attente en cours est annulee. */
    function afficher(clips) {
      annulerAttente();
      definirStatut('');
      var entrees = Array.isArray(clips) ? clips : [];
      if (lignes) {
        while (lignes.firstChild) lignes.removeChild(lignes.firstChild);
        if (doc) {
          for (var i = 0; i < entrees.length; i += 1) {
            if (entrees[i] && typeof entrees[i] === 'object') lignes.appendChild(ligne(entrees[i]));
          }
        }
      }
      var vide = entrees.length === 0;
      if (listeVide) listeVide.classList.toggle('hidden', !vide);
      if (tableau) tableau.classList.toggle('hidden', vide);
    }

    return {
      afficher: afficher,
      annulerAttente: annulerAttente,
      definirStatut: definirStatut
    };
  }

  var api = {
    creer: creer,
    formater: formater,
    DELAI_CHARGEMENT_MS: DELAI_CHARGEMENT_MS
  };

  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else racine.GFKillcamListeAdmin = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
