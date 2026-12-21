/* Etat pur du HUD de la killcam : module sans DOM ni ctx, testable sous Node.
   Il recoit les messages NUI de gf_ui et garde une vue nettoyee, bornee et
   horodatee, prete a etre dessinee. Aucune entree hostile ne doit lever. */
(function (racine, fabrique) {
  'use strict';
  var api = fabrique(typeof require === 'function'
    ? require('./nettoyage.js') : racine.GFKillcamNettoyage);
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    racine.GFKillcamHudEtat = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (N) {
  'use strict';

  var texte = N.texte;
  var nombre = N.nombre;
  var booleen = N.booleen;
  var couleur = N.couleur;
  var estObjet = N.estObjet;
  var borner = N.borner;

  var KILLFEED_MAX = 6;
  var KILLFEED_MS = 6500;
  var HIT_MAX = 8;
  var HIT_MS = 850;
  var MARQUEUR_MS = 220;        /* memes durees que la page gf_ui */
  var MARQUEUR_FATAL_MS = 450;
  var KILL_MS_SIMPLE = 1600;
  var KILL_MS_MULTI = 2600;
  var NOTIF_MAX = 5;
  var TREFLES_MAX = 3;
  var NOTIF_MS_DEFAUT = 5000;
  var NOTIF_MS_MIN = 1500;
  var NOTIF_MS_MAX = 15000;
  var ANNONCE_MS_DEFAUT = 3000;
  var ANNONCE_MS_MIN = 500;
  var ANNONCE_MS_MAX = 15000;
  var ITEMS_MAX = 6;
  var ARMES_MAX = 8;
  var COLONNES_MAX = 10;
  var LIGNES_MAX = 64;
  var TEXTE_MAX = 64;
  var LONG_MAX = 160;

  /* Le timer accepte null (absent) ; toute autre valeur non finie devient null. */
  function nombreOuNull(valeur) {
    if (valeur === null || valeur === undefined) return null;
    return nombre(valeur, null);
  }

  /* Temps sur : une entree invalide est ramenee a 0 plutot que de lever. */
  function tempsSur(valeur) {
    return nombre(valeur, 0);
  }

  /* Duree : null/undefined valent le defaut, une valeur numerique est bornee. */
  function dureeSur(valeur, defaut, minimum, maximum) {
    if (valeur === null || valeur === undefined) return defaut;
    return borner(nombre(valeur, defaut), minimum, maximum);
  }

  function nettoyerCote(cote) {
    if (!estObjet(cote)) return null;
    return {
      label: texte(cote.label, TEXTE_MAX),
      sub: texte(cote.sub, TEXTE_MAX),
      value: texte(cote.value, TEXTE_MAX),
      color: couleur(cote.color)
    };
  }

  function nettoyerHud(donnees) {
    if (!estObjet(donnees)) return undefined;
    var badge = estObjet(donnees.badge) ? {
      text: texte(donnees.badge.text, TEXTE_MAX),
      color: couleur(donnees.badge.color)
    } : { text: '', color: null };
    return {
      title: texte(donnees.title, TEXTE_MAX),
      subtitle: texte(donnees.subtitle, LONG_MAX),
      timer: nombreOuNull(donnees.timer),
      badge: badge,
      left: nettoyerCote(donnees.left),
      right: nettoyerCote(donnees.right)
    };
  }

  function nettoyerVitals(donnees) {
    if (!estObjet(donnees)) return undefined;
    return {
      health: nombre(donnees.health, 0),
      armour: nombre(donnees.armour, 0)
    };
  }

  function nettoyerItems(donnees) {
    if (!Array.isArray(donnees)) return undefined;
    var sortie = [];
    for (var i = 0; i < donnees.length && sortie.length < ITEMS_MAX; i += 1) {
      var item = donnees[i];
      if (!estObjet(item)) continue;
      sortie.push({
        id: texte(item.id, TEXTE_MAX),
        key: texte(item.key, TEXTE_MAX),
        label: texte(item.label, TEXTE_MAX),
        count: nombre(item.count, 0)
      });
    }
    return sortie;
  }

  function nettoyerArmes(donnees) {
    if (!Array.isArray(donnees)) return undefined;
    var sortie = [];
    for (var i = 0; i < donnees.length && sortie.length < ARMES_MAX; i += 1) {
      var arme = donnees[i];
      if (!estObjet(arme)) continue;
      sortie.push({
        key: texte(arme.key, TEXTE_MAX),
        name: texte(arme.name, TEXTE_MAX),
        label: texte(arme.label, TEXTE_MAX),
        clip: nombre(arme.clip, 0),
        clipMax: nombre(arme.clipMax, 0),
        active: booleen(arme.active)
      });
    }
    return sortie;
  }

  function nettoyerEntreeKillfeed(donnees) {
    if (!estObjet(donnees)) return undefined;
    return {
      killer: texte(donnees.killer, TEXTE_MAX),
      killerTeam: texte(donnees.killerTeam, TEXTE_MAX),
      victim: texte(donnees.victim, TEXTE_MAX),
      victimTeam: texte(donnees.victimTeam, TEXTE_MAX),
      weaponLabel: texte(donnees.weaponLabel, TEXTE_MAX),
      involvesMe: booleen(donnees.involvesMe)
    };
  }

  function nettoyerHit(donnees) {
    if (!estObjet(donnees)) return undefined;
    return {
      damage: nombre(donnees.damage, 0),
      fatal: booleen(donnees.fatal)
    };
  }

  function nettoyerKill(donnees) {
    if (!estObjet(donnees)) return undefined;
    return {
      count: nombre(donnees.count, 0),
      victim: texte(donnees.victim, TEXTE_MAX)
    };
  }

  function nettoyerAnnonce(donnees) {
    if (!estObjet(donnees)) return undefined;
    return {
      title: texte(donnees.title, TEXTE_MAX),
      subtitle: texte(donnees.subtitle, LONG_MAX),
      duration: dureeSur(donnees.duration, ANNONCE_MS_DEFAUT,
        ANNONCE_MS_MIN, ANNONCE_MS_MAX)
    };
  }

  function nettoyerNotif(donnees) {
    if (!estObjet(donnees)) return undefined;
    var niveau = donnees.level;
    if (niveau !== 'success' && niveau !== 'error' && niveau !== 'info') {
      niveau = 'info';
    }
    return {
      text: texte(donnees.text, LONG_MAX),
      title: texte(donnees.title, TEXTE_MAX),
      level: niveau,
      duration: dureeSur(donnees.duration, NOTIF_MS_DEFAUT,
        NOTIF_MS_MIN, NOTIF_MS_MAX),
      clovers: nombre(donnees.clovers, 0),
      reason: texte(donnees.reason, 80),
      mult: nombre(donnees.mult, 0)
    };
  }

  function nettoyerScoreboard(donnees) {
    if (!estObjet(donnees)) return undefined;
    var columns = [];
    if (Array.isArray(donnees.columns)) {
      for (var c = 0; c < donnees.columns.length && columns.length < COLONNES_MAX; c += 1) {
        columns.push(texte(donnees.columns[c], TEXTE_MAX));
      }
    }
    var rows = [];
    if (Array.isArray(donnees.rows)) {
      for (var r = 0; r < donnees.rows.length && rows.length < LIGNES_MAX; r += 1) {
        var ligne = donnees.rows[r];
        if (!estObjet(ligne)) continue;
        var cells = [];
        if (Array.isArray(ligne.cells)) {
          for (var k = 0; k < ligne.cells.length && cells.length < COLONNES_MAX; k += 1) {
            cells.push(texte(ligne.cells[k], TEXTE_MAX));
          }
        }
        rows.push({ cells: cells, color: couleur(ligne.color) });
      }
    }
    return {
      title: texte(donnees.title, TEXTE_MAX),
      columns: columns,
      rows: rows
    };
  }

  /* Copies : la vue ne partage aucune reference avec l etat interne. */
  function copierCote(cote) {
    if (!cote) return null;
    return { label: cote.label, sub: cote.sub, value: cote.value, color: cote.color };
  }

  function copierHud(hud) {
    if (!hud) return null;
    return {
      title: hud.title,
      subtitle: hud.subtitle,
      timer: hud.timer,
      badge: { text: hud.badge.text, color: hud.badge.color },
      left: copierCote(hud.left),
      right: copierCote(hud.right)
    };
  }

  function copierListeSimple(liste) {
    if (!liste) return null;
    return liste.map(function (element) {
      var copie = {};
      Object.keys(element).forEach(function (cle) { copie[cle] = element[cle]; });
      return copie;
    });
  }

  function copierKillfeed(liste) {
    return liste.map(function (entree) {
      return {
        killer: entree.killer,
        killerTeam: entree.killerTeam,
        victim: entree.victim,
        victimTeam: entree.victimTeam,
        weaponLabel: entree.weaponLabel,
        involvesMe: entree.involvesMe
      };
    });
  }

  function copierHits(liste) {
    return liste.map(function (hit) {
      return { damage: hit.damage, fatal: hit.fatal };
    });
  }

  function copierNotifs(liste) {
    return liste.map(function (notif) {
      return {
        text: notif.text,
        title: notif.title,
        level: notif.level,
        duration: notif.duration,
        clovers: notif.clovers,
        reason: notif.reason,
        mult: notif.mult
      };
    });
  }

  function copierScoreboard(tableau) {
    if (!tableau) return null;
    return {
      title: tableau.title,
      columns: tableau.columns.slice(),
      rows: tableau.rows.map(function (ligne) {
        return { cells: ligne.cells.slice(), color: ligne.color };
      })
    };
  }

  function creer() {
    var etat = {
      hud: null,
      vitals: null,
      items: null,
      weapons: null,
      scoreboard: null,
      scoreboardVisible: false,
      killfeed: [],
      hits: [],
      marqueur: null,
      medaille: null,
      annonce: null,
      notifs: []
    };
    var revision = 0;

    /* Signature de l etat visible remplacable : elle sert a ne faire avancer
       la revision que quand le rendu change vraiment. L etat interne est deja
       normalise, borne et sans cycle, donc JSON.stringify est stable. */
    function signature() {
      return JSON.stringify({
        hud: etat.hud,
        vitals: etat.vitals,
        items: etat.items,
        weapons: etat.weapons,
        classement: etat.scoreboardVisible ? etat.scoreboard : null
      });
    }

    /* Une mise à jour de la vie ne doit pas sérialiser le classement,
       les armes et tout le HUD à chaque changement. */
    function remplacer(champ, valeur) {
      var avant = etat[champ];
      etat[champ] = valeur;
      if (champ === 'scoreboard' && !etat.scoreboardVisible) return;
      if (avant === valeur) return;
      if (champ === 'vitals' && avant && valeur) {
        if (avant.health !== valeur.health || avant.armour !== valeur.armour) revision += 1;
      } else if (JSON.stringify(avant) !== JSON.stringify(valeur)) {
        revision += 1;
      }
    }

    /* Les trois listes sont privées et de petite taille. Conserver les
       éléments vivants sur place sans fabriquer trois tableaux par image. */
    function retirerEchus(liste, temps) {
      var n = 0;
      for (var i = 0; i < liste.length; i++) {
        if (liste[i].expiresAt > temps) liste[n++] = liste[i];
      }
      if (n === liste.length) return false;
      liste.length = n;
      return true;
    }

    /* Retire les elements echus. Toute expiration est un changement visible :
       la revision avance une seule fois par appel, meme si plusieurs elements
       tombent en meme temps. */
    function elaguer(temps) {
      var change = retirerEchus(etat.killfeed, temps);
      if (retirerEchus(etat.hits, temps)) change = true;
      if (retirerEchus(etat.notifs, temps)) change = true;

      if (etat.marqueur && etat.marqueur.expiresAt <= temps) {
        etat.marqueur = null;
        change = true;
      }
      if (etat.medaille && etat.medaille.expiresAt <= temps) {
        etat.medaille = null;
        change = true;
      }
      if (etat.annonce && etat.annonce.expiresAt <= temps) {
        etat.annonce = null;
        change = true;
      }

      if (change) revision += 1;
    }

    /* Comme la page : cinq notifications et trois cartes de trefles, comptees
       a part. La plus vieille du meme genre tombe. */
    function limiterNotifs(trefles) {
      var meme = etat.notifs.filter(function (n) { return (n.clovers >= 1) === trefles; });
      if (meme.length <= (trefles ? TREFLES_MAX : NOTIF_MAX)) return;
      etat.notifs.splice(etat.notifs.indexOf(meme[0]), 1);
    }

    /* Un message valide met a jour l etat et rend true. Un message inconnu ou
       mal forme rend false sans rien toucher. Toute lecture hostile (Proxy,
       getter qui leve) est absorbee ici. */
    function appliquer(msg, tMs) {
      var temps = tempsSur(tMs);
      try {
        if (msg === null || typeof msg !== 'object' || Array.isArray(msg)) return false;
        var type = msg.type;
        if (typeof type !== 'string') return false;

        if (type === 'killfeed_clear') {
          if (etat.killfeed.length > 0) {
            etat.killfeed = [];
            revision += 1;
          }
          return true;
        }

        if (type === 'scoreboard_visible') {
          var visible = msg.visible;
          if (visible === undefined) {
            var charge = msg.data;
            if (estObjet(charge)) visible = charge.visible;
            else if (typeof charge === 'boolean') visible = charge;
          }
          var avantVisible = etat.scoreboardVisible;
          etat.scoreboardVisible = booleen(visible);
          if (etat.scoreboard && avantVisible !== etat.scoreboardVisible) revision += 1;
          return true;
        }

        var donnees = msg.data;
        var valeur;

        switch (type) {
          case 'hud':
            if (donnees === null || donnees === undefined) { remplacer('hud', null); return true; }
            valeur = nettoyerHud(donnees);
            if (!valeur) return false;
            remplacer('hud', valeur);
            return true;

          case 'vitals':
            if (donnees === null || donnees === undefined) { remplacer('vitals', null); return true; }
            valeur = nettoyerVitals(donnees);
            if (!valeur) return false;
            remplacer('vitals', valeur);
            return true;

          case 'items':
            if (donnees === null || donnees === undefined) { remplacer('items', null); return true; }
            valeur = nettoyerItems(donnees);
            if (!valeur) return false;
            remplacer('items', valeur);
            return true;

          case 'weapons':
            if (donnees === null || donnees === undefined) { remplacer('weapons', null); return true; }
            valeur = nettoyerArmes(donnees);
            if (!valeur) return false;
            remplacer('weapons', valeur);
            return true;

          case 'killfeed':
            valeur = nettoyerEntreeKillfeed(donnees);
            if (!valeur) return false;
            valeur.expiresAt = temps + KILLFEED_MS;
            etat.killfeed.unshift(valeur);
            if (etat.killfeed.length > KILLFEED_MAX) etat.killfeed.length = KILLFEED_MAX;
            revision += 1;
            return true;

          case 'hit':
            valeur = nettoyerHit(donnees);
            if (!valeur) return false;
            valeur.expiresAt = temps + HIT_MS;
            etat.marqueur = {
              fatal: valeur.fatal,
              expiresAt: temps + (valeur.fatal ? MARQUEUR_FATAL_MS : MARQUEUR_MS)
            };
            etat.hits.unshift(valeur);
            if (etat.hits.length > HIT_MAX) etat.hits.length = HIT_MAX;
            revision += 1;
            return true;

          case 'kill':
            valeur = nettoyerKill(donnees);
            if (!valeur) return false;
            valeur.duration = valeur.count >= 2 ? KILL_MS_MULTI : KILL_MS_SIMPLE;
            valeur.expiresAt = temps + valeur.duration;
            etat.medaille = valeur;
            etat.marqueur = { fatal: true, expiresAt: temps + MARQUEUR_FATAL_MS };
            revision += 1;
            return true;

          case 'announce':
            valeur = nettoyerAnnonce(donnees);
            if (!valeur) return false;
            valeur.expiresAt = temps + valeur.duration;
            etat.annonce = valeur;
            revision += 1;
            return true;

          case 'notify':
            valeur = nettoyerNotif(donnees);
            if (!valeur) return false;
            valeur.expiresAt = temps + valeur.duration;
            /* Comme la page : la plus recente en bas, la plus vieille tombe. */
            etat.notifs.push(valeur);
            limiterNotifs(valeur.clovers >= 1);
            revision += 1;
            return true;

          case 'scoreboard':
            if (donnees === null || donnees === undefined) {
              remplacer('scoreboard', null);
              return true;
            }
            valeur = nettoyerScoreboard(donnees);
            if (!valeur) return false;
            remplacer('scoreboard', valeur);
            return true;

          default:
            return false;
        }
      } catch (e) {
        return false;
      }
    }

    /* Remplace les cinq etats fournis ; une cle absente ou invalide masque.
       Kill feed, touches, annonces, notifications et classement ouvert restent :
       les messages arrivent aussi quand la capture est arretee, et ce qui est
       minute expire seul. La video montre donc ce que le joueur voit encore. */
    function charger(brut) {
      try {
        /* Une table Lua vide arrive en JSON comme []. Elle vaut un etat vide. */
        if (Array.isArray(brut)) {
          if (brut.length !== 0) return false;
          brut = {};
        }
        if (!estObjet(brut)) return false;

        var hud = brut.hud === null || brut.hud === undefined ? null : nettoyerHud(brut.hud);
        var vitals = brut.vitals === null || brut.vitals === undefined ? null
          : nettoyerVitals(brut.vitals);
        var items = brut.items === null || brut.items === undefined ? null
          : nettoyerItems(brut.items);
        var weapons = brut.weapons === null || brut.weapons === undefined ? null
          : nettoyerArmes(brut.weapons);
        var scoreboard = brut.scoreboard === null || brut.scoreboard === undefined ? null
          : nettoyerScoreboard(brut.scoreboard);

        var avant = signature();
        etat.hud = hud === undefined ? null : hud;
        etat.vitals = vitals === undefined ? null : vitals;
        etat.items = items === undefined ? null : items;
        etat.weapons = weapons === undefined ? null : weapons;
        etat.scoreboard = scoreboard === undefined ? null : scoreboard;
        if (signature() !== avant) revision += 1;
        return true;
      } catch (e) {
        return false;
      }
    }

    function vue(tMs) {
      var temps = tempsSur(tMs);
      elaguer(temps);
      return {
        hud: copierHud(etat.hud),
        vitals: etat.vitals ? { health: etat.vitals.health, armour: etat.vitals.armour } : null,
        items: copierListeSimple(etat.items),
        weapons: copierListeSimple(etat.weapons),
        killfeed: copierKillfeed(etat.killfeed),
        hits: copierHits(etat.hits),
        marqueur: etat.marqueur ? { fatal: etat.marqueur.fatal } : null,
        medaille: etat.medaille ? {
          count: etat.medaille.count,
          victim: etat.medaille.victim,
          duration: etat.medaille.duration
        } : null,
        annonce: etat.annonce ? {
          title: etat.annonce.title,
          subtitle: etat.annonce.subtitle,
          duration: etat.annonce.duration
        } : null,
        notifs: copierNotifs(etat.notifs),
        classement: etat.scoreboardVisible ? copierScoreboard(etat.scoreboard) : null
      };
    }

    /* Entier de cache : stable tant que rien de visible ne change, avance
       aussi quand une expiration retire un element. */
    function version(tMs) {
      elaguer(tempsSur(tMs));
      return revision;
    }

    return {
      appliquer: appliquer,
      charger: charger,
      vue: vue,
      version: version
    };
  }

  return { creer: creer };
});
