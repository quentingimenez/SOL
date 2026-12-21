'use strict';
/* gf_killcam : page NUI.
   Recoit les messages du Lua (init, start, stop, clip, play, adminList, close),
   pilote la capture et affiche la killcam (lecture victime ou admin) ou la liste admin.
   La liste admin et ses formatages sont dans liste_admin.js, charge juste avant.
   Aucun message n est envoye si la page ne peut rien faire : elle poste une erreur
   et reste en vie. */
(function (global) {
  'use strict';

  var RESSOURCE = 'gf_killcam';
  try {
    if (typeof global.GetParentResourceName === 'function') {
      var nomRessource = global.GetParentResourceName();
      if (typeof nomRessource === 'string' && nomRessource.length > 0) RESSOURCE = nomRessource;
    }
  } catch (e) { /* NUI indisponible : on garde le nom par defaut. */ }

  var doc = typeof global.document !== 'undefined' ? global.document : null;
  /* Victime : garde-fou en cas de blocage du client. Le Lua ferme a 30 s de visionnage
     (MaxWatchMs) ; 31 s ici, pour qu une pause ou un retour arriere ne ferme jamais avant. */
  var GARDE_VICTIME_MS = 31000;

  function post(endpoint, charge) {
    try {
      return fetch('https://' + RESSOURCE + '/' + endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(charge || {})
      }).catch(function () { return null; });
    } catch (e) {
      return Promise.resolve(null);
    }
  }

  function raisonDe(erreur) {
    if (!erreur) return 'erreur inconnue';
    if (typeof erreur === 'string') return erreur;
    if (erreur.message) return String(erreur.message);
    return String(erreur);
  }

  /* Le JSON ne porte que les commandes. Le WebM reste binaire sur le
     pont NUI, y compris les octets nuls. Une erreur libère le ticket Lua. */
  async function envoyerFichier(ticket, octets) {
    try {
      var reponse = await fetch('https://' + RESSOURCE + '/killcamUpload?ticket=' +
        encodeURIComponent(ticket), { method: 'POST', body: octets, cache: 'no-store' });
      if (reponse.ok) return;
    } catch (e) { /* Même refus en cas de panne du pont. */ }
    post('killcamClip', { ticket: ticket, ok: false, reason: 'transfert impossible' });
  }

  async function chargerFichier(courant, session, admin) {
    try {
      var reponse = await fetch('https://' + RESSOURCE + '/killcamVideo?session=' + session,
        { method: 'POST', body: 'video', cache: 'no-store' });
      if (lecteur !== courant) return;
      if (!reponse.ok) throw new Error('clip expiré');
      var octets = new Uint8Array(await reponse.arrayBuffer());
      if (lecteur !== courant) return;
      if (!octets.length) throw new Error('clip vide');
      await courant.charger(octets);
      if (lecteur !== courant) return;
      ecran.style.visibility = '';
      courant.lire();
      rafraichirCommandes();
    } catch (e) {
      if (lecteur === courant) echecLecture(raisonDe(e), admin);
    }
  }

  /* --- Capture ----------------------------------------------------------- */

  var capture = null;
  var configVideo = {};

  function assurerCapture() {
    if (capture) return capture;
    var api = global.GFKillcamCapture;
    if (!api || typeof api.createCapture !== 'function') return null;
    try {
      capture = api.createCapture({
        config: configVideo,
        onError: function (raison) {
          post('captureError', { reason: String(raison) });
        }
      });
    } catch (e) {
      capture = null;
      post('captureError', { reason: 'capture impossible : ' + raisonDe(e) });
    }
    return capture;
  }

  function transmettre(methode, valeur) {
    var actif = assurerCapture();
    if (actif && typeof actif[methode] === 'function') actif[methode](valeur);
  }

  async function demanderClip(ticket, dureeMs) {
    var duree = Math.round(Number(dureeMs));
    if (!isFinite(duree) || duree <= 0) duree = 8000;
    var actif = assurerCapture();
    try {
      if (!actif) throw new Error('capture indisponible');
      var resultat = await actif.clip(duree);
      if (resultat && resultat.ok && resultat.octets instanceof Uint8Array && resultat.octets.length) {
        return envoyerFichier(ticket, resultat.octets);
      }
      post('killcamClip', { ticket: ticket, ok: false, reason: (resultat && resultat.reason) || 'clip indisponible' });
    } catch (e) {
      post('killcamClip', { ticket: ticket, ok: false, reason: raisonDe(e) });
    }
  }

  /* Polices du HUD : un canvas n attend pas leur arrivee, le calque est donc
     redessine une fois qu elles sont la. Un echec laisse la police de repli. */
  function chargerPolices() {
    if (!doc || !doc.fonts || typeof doc.fonts.load !== 'function') return;
    ['italic 800 40px "Saira Condensed"', '500 16px "Saira Condensed"',
      '400 16px "Saira Condensed"', '700 12px "JetBrains Mono"'].forEach(function (police) {
      Promise.resolve(doc.fonts.load(police)).then(function () {
        if (capture && typeof capture.redessiner === 'function') capture.redessiner();
      }, function () { return null; });
    });
  }

  /* --- Elements ---------------------------------------------------------- */

  function el(id) {
    return doc ? doc.getElementById(id) : null;
  }

  var couche = el('replay');
  var ecran = el('ecran');
  var tueurEl = el('tueur');
  var detailEl = el('detail');
  var boutonLecture = el('lecture');
  var boutonMoins2 = el('moins2');
  var boutonPlus2 = el('plus2');
  var boutonImagePrec = el('imagePrec');
  var boutonImageSuiv = el('imageSuiv');
  var progression = el('progression');
  var remplissage = el('remplissage');
  var tempsEl = el('temps');
  var boutonPasser = el('passer');
  var boutonRetour = el('retourListe');
  var panneauListe = el('liste');
  var boutonFermerListe = el('fermerListe');
  var boutonsVitesse = doc ? doc.querySelectorAll('[data-vitesse]') : [];
  var commandesEl = el('commandes');
  var attenteEl = el('attente');

  /* --- Liste admin (liste_admin.js) : lignes, statut et attente du clip -- */

  var sessionListe = null;
  var sessionLecture = null;
  var listeAdmin = global.GFKillcamListeAdmin || null;
  var formater = listeAdmin ? listeAdmin.formater : null;
  var liste = listeAdmin ? listeAdmin.creer({
    document: doc,
    listeVide: el('listeVide'),
    tableau: el('tableau'),
    lignes: el('lignes'),
    statut: el('statut'),
    surDemande: function (id) { post('killcamAdminWatch', { session: sessionListe, id: id }); }
  }) : null;

  /* --- Etat -------------------------------------------------------------- */

  var vue = 'rien';                 /* 'rien' | 'lecture' | 'liste' */
  var modeLecture = 'victime';      /* 'victime' | 'admin' */
  var lecteur = null;               /* GFKillcamLecteur en cours */
  var terminee = true;              /* victime : killcamEnded ou killcamSkip deja envoye */
  var minuterieGarde = null;
  var glissement = false;           /* le curseur de progression est tenu */

  function montrerVue(nom) {
    vue = nom;
    var video = nom === 'lecture' || nom === 'attente';
    if (couche) {
      couche.classList.toggle('hidden', !video);
      couche.setAttribute('aria-hidden', video ? 'false' : 'true');
    }
    /* L image du clip et les commandes ne servent qu a la lecture ; l attente a son bloc. */
    if (ecran) ecran.classList.toggle('hidden', nom !== 'lecture');
    if (commandesEl) commandesEl.classList.toggle('hidden', nom !== 'lecture');
    if (attenteEl) attenteEl.classList.toggle('hidden', nom !== 'attente');
    if (panneauListe) {
      panneauListe.classList.toggle('hidden', nom !== 'liste');
      panneauListe.setAttribute('aria-hidden', nom === 'liste' ? 'false' : 'true');
    }
  }

  function setStatut(texte) {
    if (liste) liste.definirStatut(texte);
  }

  /* Attente d un clip admin : annulee par la reception du clip, la fermeture ou le delai. */
  function annulerAttente() {
    if (liste) liste.annulerAttente();
  }

  function annulerGarde() {
    if (minuterieGarde) {
      global.clearTimeout(minuterieGarde);
      minuterieGarde = null;
    }
  }

  function detruireLecteur() {
    if (!lecteur) return;
    var ancien = lecteur;
    lecteur = null;
    try {
      ancien.detruire();
    } catch (e) { /* deja detruit */ }
  }

  /* Ferme tout : lecture, liste, attentes. Aucun message n est envoye. */
  function fermerTout() {
    terminee = true;
    annulerGarde();
    annulerAttente();
    setStatut('');
    detruireLecteur();
    montrerVue('rien');
  }

  /* Victime : fin, Passer ou Echap. Un seul message par killcam. */
  function terminerVictime(evenement, charge) {
    if (terminee) return;
    terminee = true;
    annulerGarde();
    detruireLecteur();
    montrerVue('rien');
    post(evenement, Object.assign({ session: sessionLecture }, charge));
  }

  function echecLecture(raison, admin) {
    if (admin) {
      annulerGarde();
      detruireLecteur();
      montrerVue('liste');
      setStatut('Lecture impossible : ' + raison);
      return;
    }
    terminerVictime('killcamError', { reason: raison });
  }

  function surFinLecture() {
    rafraichirCommandes();   /* Le lecteur garde la dernière image et peut repartir du début. */
  }

  /* --- Bandeau et commandes ---------------------------------------------- */

  function renseignerBandeau(nomTueur, meta, admin) {
    var m = meta && typeof meta === 'object' ? meta : {};
    /* Le detail admin (victime, heure, arme, mode) passe par les formatages partages. */
    var detailAdmin = !!admin && formater !== null;
    if (tueurEl) {
      var nom = typeof nomTueur === 'string' ? nomTueur : (m.killerName || '');
      tueurEl.textContent = detailAdmin ? formater.libelleJoueur(nom, m.killerId) : nom;
    }
    if (detailEl) {
      detailEl.classList.toggle('hidden', !detailAdmin);
      detailEl.textContent = detailAdmin
        ? 'Victime : ' + formater.libelleJoueur(m.victimName, m.victimId) +
          '  |  Heure : ' + formater.heureLocale(m.killedAt) +
          '  |  Arme : ' + (m.weapon || '-') +
          '  |  Mode : ' + formater.libelleMode(m.mode)
        : '';
    }
    if (boutonPasser) boutonPasser.classList.toggle('hidden', admin);
    if (boutonRetour) boutonRetour.classList.toggle('hidden', !admin);
  }

  function afficherPosition(tempsMs, dureeMs) {
    var ratio = dureeMs > 0 ? Math.min(1, Math.max(0, tempsMs / dureeMs)) : 0;
    // La propriété CSS renvoie « 50% » même si on lui écrit « 50.00% ».
    var largeur = Math.round(ratio * 10000) / 100 + '%';
    var valeur = String(Math.round(ratio * 100));
    if (remplissage && remplissage.style.width !== largeur) remplissage.style.width = largeur;
    if (progression && progression.getAttribute('aria-valuenow') !== valeur) {
      progression.setAttribute('aria-valuenow', valeur);
    }
  }

  var derniereVitesse = null;

  function rafraichirCommandes() {
    if (!lecteur) return;
    var etat = lecteur.etat();
    if (tempsEl) {
      var texte = global.GFKillcamLecteur.formaterTemps(etat.tempsMs) + ' / ' +
        global.GFKillcamLecteur.formaterTemps(etat.dureeMs);
      if (tempsEl.textContent !== texte) tempsEl.textContent = texte;
    }
    if (!glissement) afficherPosition(etat.tempsMs, etat.dureeMs);
    var fin = etat.images > 0 && etat.image === etat.images - 1;
    var libelle = etat.enLecture ? 'Pause' : (fin ? 'Revoir' : 'Lecture');
    if (boutonLecture && boutonLecture.textContent !== libelle) boutonLecture.textContent = libelle;
    if (derniereVitesse === etat.vitesse) return;
    derniereVitesse = etat.vitesse;
    Array.prototype.forEach.call(boutonsVitesse, function (bouton) {
      var valeur = parseFloat(bouton.getAttribute('data-vitesse'));
      bouton.classList.toggle('actif', valeur === etat.vitesse);
    });
  }

  /* Action sur le lecteur courant ; le bouton perd le focus pour que Espace ne le reactive pas. */
  function agir(methode, argument) {
    if (!lecteur) return;
    lecteur[methode](argument);
    rafraichirCommandes();
  }

  function retourListeAdmin() {
    annulerGarde();
    detruireLecteur();
    montrerVue('liste');
    setStatut('');
  }

  function fermerListeAdmin() {
    fermerTout();
    post('killcamAdminClose', { session: sessionListe });
  }

  function surCommande(bouton, action) {
    if (!bouton) return;
    bouton.addEventListener('click', function (evenement) {
      if (evenement && evenement.preventDefault) evenement.preventDefault();
      if (bouton.blur) bouton.blur();
      action();
    });
  }

  surCommande(boutonLecture, function () { agir('basculer'); });
  surCommande(boutonMoins2, function () { agir('reculer'); });
  surCommande(boutonPlus2, function () { agir('avancer'); });
  surCommande(boutonImagePrec, function () { agir('imagePrecedente'); });
  surCommande(boutonImageSuiv, function () { agir('imageSuivante'); });
  surCommande(boutonPasser, function () { terminerVictime('killcamSkip'); });
  surCommande(boutonRetour, function () { retourListeAdmin(); });
  surCommande(boutonFermerListe, function () { fermerListeAdmin(); });
  Array.prototype.forEach.call(boutonsVitesse, function (bouton) {
    surCommande(bouton, function () {
      agir('vitesse', parseFloat(bouton.getAttribute('data-vitesse')));
    });
  });

  /* Barre de progression : l image suit au relachement, le curseur bouge pendant le glisser. */
  function positionDepuis(evenement) {
    var rect = progression.getBoundingClientRect();
    var largeur = rect.width || 1;
    var ratio = Math.min(1, Math.max(0, (evenement.clientX - rect.left) / largeur));
    return ratio * (lecteur ? lecteur.etat().dureeMs : 0);
  }

  if (progression) {
    progression.addEventListener('pointerdown', function (evenement) {
      if (!lecteur) return;
      glissement = true;
      try {
        progression.setPointerCapture(evenement.pointerId);
      } catch (e) { /* capture indisponible : le glisser reste utilisable au clic */ }
      afficherPosition(positionDepuis(evenement), lecteur.etat().dureeMs);
    });
    progression.addEventListener('pointermove', function (evenement) {
      if (!glissement || !lecteur) return;
      afficherPosition(positionDepuis(evenement), lecteur.etat().dureeMs);
    });
    progression.addEventListener('pointerup', function (evenement) {
      if (!glissement) return;
      glissement = false;
      if (!lecteur) return;
      lecteur.aller(positionDepuis(evenement));
      rafraichirCommandes();
    });
    progression.addEventListener('pointercancel', function () {
      glissement = false;
      rafraichirCommandes();
    });
  }

  /* --- Lecteur ----------------------------------------------------------- */

  function creerLecteur() {
    var instance = null;
    instance = global.GFKillcamLecteur.creer({
      canvas: ecran,
      demux: global.GFKillcamDemux,
      raf: function (cb) { return global.requestAnimationFrame(cb); },
      annulerRaf: function (id) { global.cancelAnimationFrame(id); },
      horloge: function () { return global.performance.now(); },
      onTemps: function () {
        if (instance === lecteur) rafraichirCommandes();
      },
      onFin: function () {
        if (instance === lecteur) surFinLecture();
      },
      onErreur: function (raison) {
        if (instance === lecteur) echecLecture(raison, modeLecture === 'admin');
      }
    });
    return instance;
  }

  /* Message « pending » : la victime est morte, son clip arrive. Calque noir, nom du tueur,
     sans commandes ni focus (le Lua ne le rend pas). Ignore pendant une lecture ou la liste
     admin, qui ont deja le focus. Aucun message n est envoye depuis cet ecran. */
  function afficherAttente(nomTueur) {
    if (!couche || vue === 'lecture' || vue === 'liste') return;
    annulerGarde();
    detruireLecteur();
    terminee = true;
    renseignerBandeau(typeof nomTueur === 'string' && nomTueur !== '' ? nomTueur : '?', null, false);
    montrerVue('attente');
  }

  /* Message « play » : clip complet recu du serveur. meta.admin decide du mode. */
  function jouer(session, nomTueur, meta) {
    var admin = !!(meta && meta.admin === true);
    annulerAttente();
    annulerGarde();
    detruireLecteur();
    terminee = false;
    sessionLecture = session;
    modeLecture = admin ? 'admin' : 'victime';

    if (!couche || !ecran || !global.GFKillcamLecteur || !global.GFKillcamDemux) {
      echecLecture('lecteur indisponible', admin);
      return;
    }
    if (!Number.isSafeInteger(session) || session < 1) {
      echecLecture('aucun segment lisible', admin);
      return;
    }

    if (!admin) {
      /* Garde-fou victime : limite de sécurité indépendante de la durée du clip. */
      minuterieGarde = global.setTimeout(function () {
        minuterieGarde = null;
        terminerVictime('killcamEnded');
      }, GARDE_VICTIME_MS);
    }

    renseignerBandeau(nomTueur, meta, admin);
    // Garder les commandes accessibles sans montrer la dernière image
    // du clip précédent sous le nouveau nom pendant le transfert local.
    ecran.style.visibility = 'hidden';
    montrerVue('lecture');
    var courant;
    try {
      courant = creerLecteur();
    } catch (e) {
      echecLecture('lecteur indisponible : ' + raisonDe(e), admin);
      return;
    }
    lecteur = courant;
    rafraichirCommandes();
    chargerFichier(courant, session, admin);
  }

  /* --- Liste admin : affichage (le module gere les lignes et l attente) -- */

  /* Message « adminList » : liste du plus recent au plus ancien, telle que servie. */
  function afficherListe(clips, session) {
    sessionListe = session;
    annulerGarde();
    terminee = true;
    if (liste) liste.afficher(clips);
    detruireLecteur();
    montrerVue('liste');
  }

  /* --- Clavier ----------------------------------------------------------- */

  if (typeof global.addEventListener === 'function') {
    global.addEventListener('keydown', function (evenement) {
      /* Attente victime : pas de focus NUI, la touche ne fait rien. */
      if (!evenement || vue === 'rien' || vue === 'attente') return;
      var touche = evenement.key || evenement.code;

      if (vue === 'liste') {
        if (touche === 'Escape' || touche === 'Esc') {
          evenement.preventDefault();
          fermerListeAdmin();
        }
        return;
      }

      if (touche === ' ' || touche === 'Spacebar' || evenement.code === 'Space') {
        evenement.preventDefault();
        agir('basculer');
      } else if (touche === 'ArrowLeft') {
        agir('reculer');
      } else if (touche === 'ArrowRight') {
        agir('avancer');
      } else if (touche === ',') {
        agir('imagePrecedente');
      } else if (touche === '.') {
        agir('imageSuivante');
      } else if (touche === 'Escape' || touche === 'Esc') {
        evenement.preventDefault();
        if (modeLecture === 'admin') retourListeAdmin();
        else terminerVictime('killcamSkip');
      }
    });

    /* --- Messages NUI ------------------------------------------------------ */

    global.addEventListener('message', function (evenement) {
      var data = evenement && evenement.data;
      if (!data || typeof data.action !== 'string') return;

      switch (data.action) {
        case 'init': {
          configVideo = data.config && typeof data.config === 'object' ? data.config : {};
          transmettre('setConfig', configVideo);
          break;
        }
        case 'hud':
          transmettre('hud', data.message);
          break;
        case 'hudEtat':
          transmettre('hudEtat', data.etat);
          break;
        case 'horloge':
          transmettre('horloge', data.epochMs);
          break;
        case 'identite':
          transmettre('identite', { nom: data.nom, id: data.id });
          break;
        case 'start': {
          var pourStart = assurerCapture();
          if (!pourStart) {
            post('captureError', { reason: 'capture indisponible' });
            break;
          }
          Promise.resolve(pourStart.start()).then(function () {
            return null;
          }, function (e) {
            post('captureError', { reason: raisonDe(e) });
          });
          break;
        }
        case 'stop': {
          if (capture) {
            Promise.resolve(capture.stop()).catch(function () { return null; });
          }
          break;
        }
        case 'clip':
          demanderClip(data.ticket, data.durationMs);
          break;
        case 'pending': {
          afficherAttente(data.killerName);
          break;
        }
        case 'play': {
          jouer(data.session, data.killerName, data.meta);
          break;
        }
        case 'adminList': {
          afficherListe(data.clips, data.session);
          break;
        }
        case 'close': {
          fermerTout();
          break;
        }
        default:
          break;
      }
    });
  }

  var api = {
    post: post,
    jouer: jouer,
    fermerTout: fermerTout
  };

  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else global.GFKillcamApp = api;

  try { chargerPolices(); } catch (e) { /* police de repli */ }
  if (doc) post('killcamReady', {});
})(typeof globalThis !== 'undefined' ? globalThis : this);
