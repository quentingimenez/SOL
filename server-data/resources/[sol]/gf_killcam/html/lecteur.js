/* Lecteur de killcam : WebCodecs VideoDecoder (vp8) dessine sur un canvas.
   Module sans DOM : canvas, decodeur, horloge et rAF sont injectes, donc testable
   sous Node. Pas d element <video> : un WebM sans Cues ne se navigue pas de facon
   fiable, le positionnement se fait ici, image par image.
   creer(deps) -> { charger, lire, pause, basculer, aller, reculer, avancer,
   imagePrecedente, imageSuivante, vitesse, etat, detruire }.
   deps : canvas, VideoDecoder, EncodedVideoChunk, demux, raf, annulerRaf,
   horloge, onTemps(tempsMs), onFin(), onErreur(raison).
   Une erreur (fichier invalide, decodage) rejette la promesse de charger() et
   appelle onErreur une seule fois ; le lecteur reste alors inerte. */
(function (root, factory) {
  'use strict';
  var api = factory(root);
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    root.GFKillcamLecteur = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (global) {
  'use strict';

  var VITESSES = [0.25, 0.5, 1];
  var SAUT_MS = 2000;
  var AVANCE_IMAGES = 6;  /* images donnees au decodeur d avance (chargement, pause et lecture) */

  function raisonDe(erreur) {
    if (!erreur) return 'erreur inconnue';
    if (typeof erreur === 'string') return erreur;
    if (erreur.message) return String(erreur.message);
    return String(erreur);
  }

  /* Un rappel qui leve ne doit pas casser la machine d etat du lecteur. */
  function appeler(fonction, argument) {
    if (typeof fonction !== 'function') return;
    try {
      fonction(argument);
    } catch (e) { /* rappel defaillant ignore */ }
  }

  function fermerTrame(trame) {
    try {
      if (trame && typeof trame.close === 'function') trame.close();
    } catch (e) { /* deja fermee */ }
  }

  /* Temps lisible « m:ss.cc », en centiemes. Valeur absente ou negative : 0:00.00. */
  function formaterTemps(ms) {
    var valeur = Number(ms);
    var centiemes = isFinite(valeur) && valeur > 0 ? Math.floor(valeur / 10 + 1e-6) : 0;
    var minutes = Math.floor(centiemes / 6000);
    var secondes = Math.floor(centiemes / 100) % 60;
    var reste = centiemes % 100;
    return minutes + ':' + (secondes < 10 ? '0' : '') + secondes + '.' +
      (reste < 10 ? '0' : '') + reste;
  }

  /* Dernier indice dont l horodatage (µs) est <= us ; -1 si aucun. */
  function indexDe(chunks, us) {
    var debut = 0;
    var fin = chunks.length - 1;
    var trouve = -1;
    while (debut <= fin) {
      var milieu = (debut + fin) >> 1;
      if (chunks[milieu].timestampUs <= us) {
        trouve = milieu;
        debut = milieu + 1;
      } else {
        fin = milieu - 1;
      }
    }
    return trouve;
  }

  /* Indice dont l horodatage est exactement us ; -1 sinon. */
  function indexExact(chunks, us) {
    var i = indexDe(chunks, us);
    return i >= 0 && chunks[i].timestampUs === us ? i : -1;
  }

  /* Keyframe le plus proche en arriere (ou sur) l indice i. */
  function indexCle(chunks, i) {
    var k = i;
    while (k > 0 && !chunks[k].keyFrame) k -= 1;
    return k;
  }

  function creer(deps) {
    var opts = deps || {};
    var canvas = opts.canvas;
    var contexte = canvas && typeof canvas.getContext === 'function' ? canvas.getContext('2d') : null;
    if (!contexte) throw new Error('contexte 2D indisponible');

    var DecodeurClasse = opts.VideoDecoder || global.VideoDecoder;
    var ChunkClasse = opts.EncodedVideoChunk || global.EncodedVideoChunk;
    var demux = opts.demux || global.GFKillcamDemux;
    /* Appels sans objet : une fonction native appelee comme methode d un autre objet
       leve « Illegal invocation » (voir capture.js). */
    var raf = opts.raf || function (cb) { return global.requestAnimationFrame(cb); };
    var annulerRaf = opts.annulerRaf || function (id) { global.cancelAnimationFrame(id); };
    var horloge = opts.horloge || function () { return global.performance.now(); };
    var surTemps = opts.onTemps;
    var surFin = opts.onFin;
    var surErreur = opts.onErreur;

    var donnees = null;        /* { width, height, fps, durationMs, chunks } */
    var detruit = false;
    var enLecture = false;
    var vitesseCourante = 1;
    var positionUs = 0;       /* position fixe en pause, ancre pendant la lecture */
    var ancreMs = 0;          /* horloge au moment de l ancrage */
    var imageCible = -1;      /* image de la position courante */
    var imageAffichee = -1;   /* derniere image dessinee */
    var plancher = 0;         /* indice en dessous duquel les trames sont inutiles */
    var rafId = null;
    var session = 0;          /* jeton du decodeur courant */
    var decodeur = null;
    var alimente = 0;         /* prochain indice a donner au decodeur */
    var videe = false;        /* flush() envoye : le positionnement suivant rouvre une session */
    var tampon = [];          /* { index, trame } decodees, pas encore affichees */
    var pret = false;         /* une image au moins a ete dessinee */
    var erreurSignalee = false;
    var attente = null;       /* { resoudre, rejeter } de charger() */

    function nombreImages() {
      return donnees ? donnees.chunks.length : 0;
    }

    function dureeUs() {
      return donnees ? donnees.durationMs * 1000 : 0;
    }

    function positionUsCourante() {
      if (!donnees) return 0;
      if (!enLecture) return positionUs;
      var courant = positionUs + (horloge() - ancreMs) * 1000 * vitesseCourante;
      return Math.min(Math.max(courant, 0), dureeUs());
    }

    /* --- Decodeur ---------------------------------------------------------- */

    function viderTampon() {
      for (var i = 0; i < tampon.length; i += 1) fermerTrame(tampon[i].trame);
      tampon = [];
    }

    function fermerDecodeur() {
      var ancien = decodeur;
      decodeur = null;
      viderTampon();
      if (ancien) {
        try {
          if (ancien.state !== 'closed') ancien.close();
        } catch (e) { /* deja ferme */ }
      }
    }

    /* Nouveau decodeur : les trames d une session precedente sont fermees sans dessin. */
    function ouvrirSession(indiceDepart, indiceCible) {
      session += 1;
      var jeton = session;
      fermerDecodeur();
      try {
        var nouveau = new DecodeurClasse({
          output: function (trame) { recevoir(jeton, trame); },
          error: function (erreur) { echec(jeton, 'decodage video : ' + raisonDe(erreur)); }
        });
        nouveau.configure({
          codec: 'vp8',
          codedWidth: donnees.width,
          codedHeight: donnees.height,
          optimizeForLatency: true
        });
        decodeur = nouveau;
      } catch (e) {
        echec(jeton, 'decodage video : ' + raisonDe(e));
        return false;
      }
      alimente = indiceDepart;
      plancher = indiceCible;
      videe = false;
      return true;
    }

    function recevoir(jeton, trame) {
      if (jeton !== session || detruit || !donnees) {
        fermerTrame(trame);
        return;
      }
      /* Horodatage repris a l identique par le decodeur ; sinon, la derniere image
         dont l horodatage ne depasse pas celui de la trame. */
      var i = indexExact(donnees.chunks, trame.timestamp);
      if (i < 0) i = indexDe(donnees.chunks, trame.timestamp);
      if (i < 0 || i < plancher) {
        fermerTrame(trame);
        return;
      }
      var position = 0;
      while (position < tampon.length && tampon[position].index < i) position += 1;
      tampon.splice(position, 0, { index: i, trame: trame });
      if (!enLecture) afficher();
    }

    /* Trames d avance devenues anterieures a la nouvelle position : fermees sans dessin,
       pour ne pas montrer une image plus ancienne que la cible pendant le decodage. */
    function elaguer(indice) {
      var garde = [];
      for (var k = 0; k < tampon.length; k += 1) {
        if (tampon[k].index < indice) fermerTrame(tampon[k].trame);
        else garde.push(tampon[k]);
      }
      tampon = garde;
    }

    /* Donne au decodeur les chunks jusqu a l indice demande (borne par la fin du clip).
       Fin du clip donnee : terminerDecodage() sort les trames que le decodeur retient. */
    function alimenterJusqua(indice) {
      if (!decodeur || !donnees) return;
      var fin = Math.min(indice, donnees.chunks.length - 1);
      while (decodeur && alimente <= fin) {
        var chunk = donnees.chunks[alimente];
        try {
          decodeur.decode(new ChunkClasse({
            type: chunk.keyFrame ? 'key' : 'delta',
            timestamp: chunk.timestampUs,
            data: chunk.data
          }));
        } catch (e) {
          echec(session, 'decodage video : ' + raisonDe(e));
          return;
        }
        alimente += 1;
      }
      if (decodeur && !videe && donnees.chunks.length > 0 && alimente >= donnees.chunks.length) {
        terminerDecodage();
      }
    }

    /* Fin du clip donnee : flush() sort les trames retenues par le decodeur (un vrai decodeur
       garde ses dernieres sorties tant qu il ne recoit rien de plus). Ensuite la session est
       « videe » : le positionnement suivant rouvre une session depuis un keyframe. */
    function terminerDecodage() {
      var jeton = session;
      videe = true;
      var promesse;
      try {
        promesse = decodeur.flush();
      } catch (e) {
        echec(jeton, 'flush video : ' + raisonDe(e));
        return;
      }
      Promise.resolve(promesse).then(function () {}, function (e) {
        echec(jeton, 'flush video : ' + raisonDe(e));
      });
    }

    /* Dessine la plus recente trame <= imageCible ; ferme celles devenues inutiles. */
    function afficher() {
      if (!donnees || imageCible < 0) return false;
      var choisi = -1;
      for (var k = 0; k < tampon.length && tampon[k].index <= imageCible; k += 1) choisi = k;
      if (choisi < 0) return false;

      for (var m = 0; m < choisi; m += 1) fermerTrame(tampon[m].trame);
      var entree = tampon[choisi];
      tampon.splice(0, choisi + 1);
      try {
        contexte.drawImage(entree.trame, 0, 0, donnees.width, donnees.height);
      } catch (e) {
        fermerTrame(entree.trame);
        echec(session, 'dessin image : ' + raisonDe(e));
        return false;
      }
      fermerTrame(entree.trame);

      imageAffichee = entree.index;
      plancher = imageAffichee;
      if (!pret) {
        pret = true;
        if (attente) {
          var attenteCourante = attente;
          attente = null;
          attenteCourante.resoudre();
        }
      }
      return true;
    }

    /* Une seule erreur par chargement ; la promesse de charger() est rejetee si elle attend. */
    function echec(jeton, raison) {
      if (jeton !== session || detruit || erreurSignalee) return;
      erreurSignalee = true;
      enLecture = false;
      annulerTic();
      fermerDecodeur();
      if (attente) {
        var attenteCourante = attente;
        attente = null;
        attenteCourante.rejeter(new Error(raison));
      }
      appeler(surErreur, raison);
    }

    /* Place la position sur l image contenant pUs. Ne rouvre le decodage que si le
       decodeur ne peut pas atteindre l image depuis sa position actuelle, ou s il a ete
       vide par un flush. AVANCE_IMAGES images d avance, en pause comme en lecture. */
    function positionner(pUs) {
      var p = Math.min(Math.max(Number(pUs) || 0, 0), dureeUs());
      var i = indexDe(donnees.chunks, p);
      if (i < 0) i = 0;
      imageCible = i;
      positionUs = donnees.chunks[i].timestampUs;
      ancreMs = horloge();

      var cle = indexCle(donnees.chunks, i);
      var continuer = decodeur !== null && !videe && i >= plancher && alimente >= cle;
      if (continuer) {
        plancher = i;
        elaguer(i);
      } else if (!ouvrirSession(cle, i)) {
        return;
      }
      alimenterJusqua(i + AVANCE_IMAGES);
      afficher();
    }

    /* --- Lecture ----------------------------------------------------------- */

    function annulerTic() {
      if (rafId === null) return;
      try {
        annulerRaf(rafId);
      } catch (e) { /* deja termine */ }
      rafId = null;
    }

    /* Après une longue pause du rendu, décoder depuis la clé la plus
       proche au lieu d'injecter toutes les secondes manquées en un tic. */
    function rattraper() {
      if (imageCible <= alimente) return true;
      var cle = indexCle(donnees.chunks, imageCible);
      if (cle <= alimente) return true;
      /* Garder la dernière image disponible à l'écran pendant que la
         nouvelle session décode la cible. Sa création vide le tampon. */
      afficher();
      return !erreurSignalee && ouvrirSession(cle, imageCible);
    }

    /* Une image de lecture : position = horloge, image = position, decodage d avance. */
    function tic() {
      rafId = null;
      if (!enLecture || detruit || erreurSignalee || !donnees) return;
      var p = positionUsCourante();
      var fin = dureeUs();
      if (p >= fin) {
        enLecture = false;
        positionUs = fin;
        imageCible = nombreImages() - 1;
        if (!rattraper()) return;
        alimenterJusqua(imageCible);
        afficher();
        appeler(surTemps, fin / 1000);
        appeler(surFin);
        return;
      }
      var i = indexDe(donnees.chunks, p);
      imageCible = i < 0 ? 0 : i;
      if (!rattraper()) return;
      alimenterJusqua(imageCible + AVANCE_IMAGES);
      afficher();
      if (erreurSignalee) return;
      appeler(surTemps, p / 1000);
      rafId = raf(tic);
    }

    function lire() {
      if (!donnees || detruit || erreurSignalee || enLecture) return;
      /* En fin de clip (derniere image), lire repart du debut. */
      if (imageCible >= nombreImages() - 1) positionner(0);
      if (erreurSignalee) return;
      ancreMs = horloge();
      enLecture = true;
      tic();
    }

    function pause() {
      if (!enLecture || detruit || !donnees) return;
      var p = positionUsCourante();
      enLecture = false;
      annulerTic();
      var i = indexDe(donnees.chunks, p);
      imageCible = i < 0 ? 0 : i;
      positionUs = donnees.chunks[imageCible].timestampUs;
      afficher();
      appeler(surTemps, positionUs / 1000);
    }

    function aller(ms) {
      var valeur = Number(ms);
      if (!donnees || detruit || erreurSignalee || !isFinite(valeur)) return;
      positionner(valeur * 1000);
      appeler(surTemps, positionUsCourante() / 1000);
    }

    function decaler(deltaMs) {
      if (!donnees || detruit || erreurSignalee) return;
      aller(positionUsCourante() / 1000 + deltaMs);
    }

    /* Pas d une image, pause comprise. */
    function pasImage(delta) {
      if (!donnees || detruit || erreurSignalee) return;
      pause();
      var cible = imageCible + delta;
      if (cible < 0 || cible >= nombreImages()) return;
      positionner(donnees.chunks[cible].timestampUs);
      appeler(surTemps, positionUs / 1000);
    }

    function vitesse(valeur) {
      var nouvelle = Number(valeur);
      if (VITESSES.indexOf(nouvelle) < 0) {
        throw new Error('vitesse invalide : ' + valeur + ' (0,25, 0,5 ou 1 attendu)');
      }
      if (enLecture && donnees) {
        positionUs = positionUsCourante();
        ancreMs = horloge();
      }
      vitesseCourante = nouvelle;
    }

    function etat() {
      return {
        tempsMs: donnees ? positionUsCourante() / 1000 : 0,
        dureeMs: donnees ? donnees.durationMs : 0,
        enLecture: enLecture,
        vitesse: vitesseCourante,
        image: donnees ? imageCible : -1,
        images: nombreImages()
      };
    }

    /* --- Chargement et cycle de vie ---------------------------------------- */

    function reinitialiser() {
      annulerTic();
      enLecture = false;
      erreurSignalee = false;
      pret = false;
      if (attente) {
        var ancienne = attente;
        attente = null;
        ancienne.rejeter(new Error('chargement remplace'));
      }
      fermerDecodeur();
      donnees = null;
      imageCible = -1;
      imageAffichee = -1;
    }

    function charger(octets) {
      if (detruit) return Promise.reject(new Error('lecteur detruit'));
      reinitialiser();

      if (typeof DecodeurClasse !== 'function' || typeof ChunkClasse !== 'function') {
        erreurSignalee = true;
        var absent = 'decodage video : WebCodecs indisponible (VideoDecoder absent)';
        appeler(surErreur, absent);
        return Promise.reject(new Error(absent));
      }

      var lecture;
      try {
        lecture = demux.lireWebm(octets, { partager: true, verifierVideo: true });
      } catch (e) {
        erreurSignalee = true;
        appeler(surErreur, raisonDe(e));
        return Promise.reject(e);
      }

      donnees = lecture;
      canvas.width = lecture.width;
      canvas.height = lecture.height;
      imageCible = 0;
      positionUs = 0;
      ancreMs = horloge();

      return new Promise(function (resoudre, rejeter) {
        attente = { resoudre: resoudre, rejeter: rejeter };
        if (!ouvrirSession(0, 0)) return;
        alimenterJusqua(AVANCE_IMAGES);
        /* La premiere image est dessinee a son arrivee (recevoir -> afficher). */
      });
    }

    function detruire() {
      if (detruit) return;
      annulerTic();
      enLecture = false;
      fermerDecodeur();
      if (attente) {
        var attenteCourante = attente;
        attente = null;
        attenteCourante.rejeter(new Error('lecteur detruit'));
      }
      donnees = null;
      detruit = true;
    }

    return {
      charger: charger,
      lire: lire,
      pause: pause,
      basculer: function () {
        if (enLecture) pause();
        else lire();
      },
      aller: aller,
      reculer: function () { decaler(-SAUT_MS); },
      avancer: function () { decaler(SAUT_MS); },
      imagePrecedente: function () { pasImage(-1); },
      imageSuivante: function () { pasImage(1); },
      vitesse: vitesse,
      etat: etat,
      detruire: detruire
    };
  }

  return {
    creer: creer,
    formaterTemps: formaterTemps
  };
});
