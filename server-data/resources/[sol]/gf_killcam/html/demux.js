/* Demultiplexeur WebM minimal : module pur, sans DOM, testable sous Node.
   lireWebm(octets) -> { width, height, fps, durationMs, chunks }, chunks etant
   { timestampUs, keyFrame, data: Uint8Array } dans l ordre du fichier.
   Relit le format de webm.js (Segment de taille inconnue, clusters a taille connue,
   SimpleBlocks) et aussi les tailles inconnues (0x01 FF FF FF FF FF FF FF) de
   MediaRecorder pour le Segment et les clusters. Toute entree invalide leve une
   erreur « webm: ... » : rien n est ignore en silence. */
(function (root, factory) {
  'use strict';
  var api = factory();
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    root.GFKillcamDemux = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var ID = {
    ebml: 0x1A45DFA3,
    segment: 0x18538067,
    info: 0x1549A966,
    timecodeScale: 0x2AD7B1,
    duration: 0x4489,
    tracks: 0x1654AE6B,
    trackEntry: 0xAE,
    trackNumber: 0xD7,
    trackType: 0x83,
    codecId: 0x86,
    defaultDuration: 0x23E383,
    video: 0xE0,
    pixelWidth: 0xB0,
    pixelHeight: 0xBA,
    cluster: 0x1F43B675,
    timecode: 0xE7,
    simpleBlock: 0xA3,
    blockGroup: 0xA0
  };

  /* Elements de niveau 1 : un cluster de taille inconnue finit a leur rencontre. */
  var NIVEAU_1 = [
    0x114D9B74, /* SeekHead */
    0x1549A966, /* Info */
    0x1654AE6B, /* Tracks */
    0x1F43B675, /* Cluster */
    0x1C53BB6B, /* Cues */
    0x1043A770, /* Chapters */
    0x1254C367, /* Tags */
    0x1941A469  /* Attachments */
  ];

  var TIMECODE_SCALE_DEFAUT = 1000000; /* ns par tick : 1 ms */
  var TYPE_VIDEO = 1;
  var CODEC_VP8 = 'V_VP8';

  function erreur(message) {
    return new Error('webm: ' + message);
  }

  /* Identifiant EBML : 1 a 4 octets, marqueur conserve dans la valeur. */
  function lireId(octets, pos, fin) {
    if (pos >= fin) throw erreur('fin de fichier a l octet ' + pos);
    var premier = octets[pos];
    var longueur = 1;
    var masque = 0x80;
    while (longueur <= 4 && (premier & masque) === 0) {
      masque >>= 1;
      longueur += 1;
    }
    if (longueur > 4) throw erreur('identifiant EBML invalide a l octet ' + pos);
    if (pos + longueur > fin) throw erreur('identifiant tronque a l octet ' + pos);
    var id = 0;
    for (var i = 0; i < longueur; i += 1) id = id * 256 + octets[pos + i];
    return { id: id, longueur: longueur };
  }

  /* Taille EBML (VINT) : 1 a 8 octets, marqueur retire ; tous les bits a 1 = inconnue. */
  function lireTaille(octets, pos, fin) {
    if (pos >= fin) throw erreur('fin de fichier a l octet ' + pos);
    var premier = octets[pos];
    var longueur = 1;
    var masque = 0x80;
    while (longueur <= 8 && (premier & masque) === 0) {
      masque >>= 1;
      longueur += 1;
    }
    if (longueur > 8) throw erreur('taille EBML invalide a l octet ' + pos);
    if (pos + longueur > fin) throw erreur('taille tronquee a l octet ' + pos);
    var valeur = premier & (masque - 1);
    var inconnue = valeur === masque - 1;
    for (var i = 1; i < longueur; i += 1) {
      var octet = octets[pos + i];
      valeur = valeur * 256 + octet;
      if (octet !== 0xFF) inconnue = false;
    }
    return { valeur: valeur, longueur: longueur, inconnue: inconnue };
  }

  /* En-tete d un element : identifiant, taille, debut du contenu. */
  function enTete(octets, pos, fin) {
    var id = lireId(octets, pos, fin);
    var taille = lireTaille(octets, pos + id.longueur, fin);
    return {
      id: id.id,
      taille: taille,
      debut: pos + id.longueur + taille.longueur
    };
  }

  /* Fin du contenu d un cluster de taille inconnue : premier element de niveau 1. */
  function finClusterInconnu(octets, debut, fin) {
    var pos = debut;
    while (pos < fin) {
      var tete = enTete(octets, pos, fin);
      if (NIVEAU_1.indexOf(tete.id) >= 0) return pos;
      if (tete.taille.inconnue) throw erreur('element de taille inconnue dans un cluster');
      pos = tete.debut + tete.taille.valeur;
      if (pos > fin) throw erreur('element qui depasse son conteneur');
    }
    return fin;
  }

  /* Liste les elements contenus entre debut et fin : { id, debut, fin }. */
  function elements(octets, debut, fin) {
    var liste = [];
    var pos = debut;
    while (pos < fin) {
      if (liste.length >= 4096) throw erreur('trop d’éléments EBML');
      var tete = enTete(octets, pos, fin);
      var finContenu;
      if (tete.taille.inconnue) {
        if (tete.id === ID.segment) {
          finContenu = fin;
        } else if (tete.id === ID.cluster) {
          finContenu = finClusterInconnu(octets, tete.debut, fin);
        } else {
          throw erreur('taille inconnue non prise en charge (0x' + tete.id.toString(16) + ')');
        }
      } else {
        finContenu = tete.debut + tete.taille.valeur;
        if (finContenu > fin) {
          throw erreur('element qui depasse son conteneur (0x' + tete.id.toString(16) + ')');
        }
      }
      liste.push({ id: tete.id, debut: tete.debut, fin: finContenu });
      pos = finContenu;
    }
    return liste;
  }

  function trouver(liste, id) {
    for (var i = 0; i < liste.length; i += 1) {
      if (liste[i].id === id) return liste[i];
    }
    return null;
  }

  function trouverTous(liste, id) {
    return liste.filter(function (el) { return el.id === id; });
  }

  function lireEntier(octets, el) {
    var valeur = 0;
    for (var i = el.debut; i < el.fin; i += 1) valeur = valeur * 256 + octets[i];
    return valeur;
  }

  function lireFlottant(octets, el) {
    var taille = el.fin - el.debut;
    var vue = new DataView(octets.buffer, octets.byteOffset + el.debut, taille);
    if (taille === 8) return vue.getFloat64(0, false);
    if (taille === 4) return vue.getFloat32(0, false);
    throw erreur('duree au format inconnu (' + taille + ' octets)');
  }

  /* Copie reelle (et non une vue : Buffer.slice de Node partage la memoire). */
  function copier(octets, debut, fin) {
    var copie = new Uint8Array(fin - debut);
    copie.set(octets.subarray(debut, fin));
    return copie;
  }

  /* SimpleBlock : piste (VINT), timecode relatif signe sur 16 bits, drapeaux, donnees. */
  function lireBloc(octets, debut, fin, partager) {
    var piste = lireTaille(octets, debut, fin);
    var pos = debut + piste.longueur;
    if (pos + 3 > fin) throw erreur('bloc tronque');
    var relatif = (octets[pos] << 8) | octets[pos + 1];
    if (relatif & 0x8000) relatif -= 0x10000;
    var drapeaux = octets[pos + 2];
    return {
      piste: piste.valeur,
      relatif: relatif,
      keyFrame: (drapeaux & 0x80) !== 0,
      lacing: (drapeaux & 0x06) !== 0,
      data: partager ? octets.subarray(pos + 3, fin) : copier(octets, pos + 3, fin)
    };
  }

  /* Piste video : numero, codec, dimensions, duree d image (ns). */
  function lirePisteVideo(octets, entrees) {
    for (var i = 0; i < entrees.length; i += 1) {
      var enfants = elements(octets, entrees[i].debut, entrees[i].fin);
      var type = trouver(enfants, ID.trackType);
      if (!type || lireEntier(octets, type) !== TYPE_VIDEO) continue;

      var numero = trouver(enfants, ID.trackNumber);
      var codec = trouver(enfants, ID.codecId);
      if (codec && codec.fin - codec.debut > 64) throw erreur('identifiant de codec trop long');
      var defaut = trouver(enfants, ID.defaultDuration);
      var video = trouver(enfants, ID.video);
      var dimensions = video ? elements(octets, video.debut, video.fin) : [];
      var largeur = trouver(dimensions, ID.pixelWidth);
      var hauteur = trouver(dimensions, ID.pixelHeight);
      return {
        numero: numero ? lireEntier(octets, numero) : 1,
        codec: codec ? String.fromCharCode.apply(null, octets.subarray(codec.debut, codec.fin)) : '',
        largeur: largeur ? lireEntier(octets, largeur) : 0,
        hauteur: hauteur ? lireEntier(octets, hauteur) : 0,
        dureeImageNs: defaut ? lireEntier(octets, defaut) : 0
      };
    }
    return null;
  }

  /* Le fichier provient d'un autre client. Vérifier la piste et les
     dimensions codées avant de redimensionner le canevas ou d'ouvrir VP8.
     Le muxeur SOL produit un seul flux de 60 i/s au plus. */
  function verifierImage(bloc, video, instant, precedente) {
    var data = bloc.data;
    if (instant < 0 || !Number.isSafeInteger(instant) || (precedente && instant <= precedente.timestampUs)) {
      throw erreur('horodatage invalide');
    }
    if (data.length < 3 || ((data[0] & 1) === 0) !== bloc.keyFrame) {
      throw erreur('type d’image VP8 invalide');
    }
    if (!bloc.keyFrame) return;

    if (data.length < 10 || data[3] !== 0x9d || data[4] !== 0x01 || data[5] !== 0x2a) {
      throw erreur('en-tête VP8 invalide');
    }
    var largeur = (data[6] | (data[7] << 8)) & 0x3fff;
    var hauteur = (data[8] | (data[9] << 8)) & 0x3fff;
    if (largeur !== video.largeur || hauteur !== video.hauteur) {
      throw erreur('dimensions VP8 différentes de la piste');
    }
  }

  /* Le lecteur possède le fichier reçu pour la durée de la lecture. Il
     peut en conserver des vues. Par défaut, les sorties restent isolées. */
  function lireWebm(octets, options) {
    var partager = options && options.partager === true;
    var verifier = options && options.verifierVideo === true;
    if (!(octets instanceof Uint8Array)) throw erreur('octets attendus (Uint8Array)');
    if (octets.length === 0) throw erreur('fichier vide');

    var haut = elements(octets, 0, octets.length);
    var entete = haut[0];
    if (!entete || entete.id !== ID.ebml) throw erreur('en-tete EBML absent');
    var segment = trouver(haut, ID.segment);
    if (!segment) throw erreur('segment absent');

    var enfantsSegment = elements(octets, segment.debut, segment.fin);

    var echelle = TIMECODE_SCALE_DEFAUT;
    var dureeBrute = null;
    var info = trouver(enfantsSegment, ID.info);
    if (info) {
      var enfantsInfo = elements(octets, info.debut, info.fin);
      var scale = trouver(enfantsInfo, ID.timecodeScale);
      if (scale) echelle = lireEntier(octets, scale);
      var duree = trouver(enfantsInfo, ID.duration);
      if (duree) dureeBrute = lireFlottant(octets, duree);
    }

    var tracks = trouver(enfantsSegment, ID.tracks);
    var video = null;
    if (tracks) {
      video = lirePisteVideo(octets, trouverTous(elements(octets, tracks.debut, tracks.fin),
        ID.trackEntry));
    }
    if (!video) throw erreur('aucune piste video');
    if (video.codec !== CODEC_VP8) {
      throw erreur('codec video non pris en charge (V_VP8 attendu) : ' + video.codec);
    }
    if (!video.largeur || !video.hauteur) throw erreur('dimensions video absentes');
    if (verifier && (video.largeur > 1920 || video.hauteur > 1080)) {
      throw erreur('dimensions vidéo hors limites');
    }

    var chunks = [];
    var clusters = trouverTous(enfantsSegment, ID.cluster);
    for (var c = 0; c < clusters.length; c += 1) {
      var enfantsCluster = elements(octets, clusters[c].debut, clusters[c].fin);
      var tc = trouver(enfantsCluster, ID.timecode);
      var base = tc ? lireEntier(octets, tc) : null;
      for (var e = 0; e < enfantsCluster.length; e += 1) {
        var el = enfantsCluster[e];
        if (el.id === ID.blockGroup) throw erreur('BlockGroup non pris en charge');
        if (el.id !== ID.simpleBlock) continue;
        if (base === null) throw erreur('bloc sans timecode de cluster');
        var bloc = lireBloc(octets, el.debut, el.fin, partager);
        if (bloc.piste !== video.numero) continue;
        if (bloc.lacing) throw erreur('lacing non pris en charge');
        var instant = Math.round((base + bloc.relatif) * echelle / 1000);
        if (verifier) {
          if (chunks.length >= 1801) throw erreur('trop d’images vidéo');
          verifierImage(bloc, video, instant, chunks[chunks.length - 1]);
        }
        chunks.push({
          timestampUs: instant,
          keyFrame: bloc.keyFrame,
          data: bloc.data
        });
      }
    }

    if (chunks.length === 0) throw erreur('aucune image video');
    if (!chunks[0].keyFrame) throw erreur('la premiere image n est pas une image cle');

    /* Cadence : duree d image declaree, sinon nulle. */
    var fps = video.dureeImageNs > 0 ? Math.round(1000000000 / video.dureeImageNs * 100) / 100 : null;
    var durationMs;
    if (dureeBrute !== null) {
      durationMs = Math.round(dureeBrute * echelle / 1000000);
    } else {
      var derniereMs = chunks[chunks.length - 1].timestampUs / 1000;
      durationMs = Math.round(derniereMs + (fps ? 1000 / fps : 0));
    }

    if (verifier && (!Number.isFinite(durationMs) || durationMs > 31000 ||
        durationMs * 1000 <= chunks[chunks.length - 1].timestampUs)) {
      throw erreur('durée vidéo hors limites');
    }
    return {
      width: video.largeur,
      height: video.hauteur,
      fps: fps,
      durationMs: durationMs,
      chunks: chunks
    };
  }

  return { lireWebm: lireWebm };
});
