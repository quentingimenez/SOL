/* Logique pure du panneau : sanctions, messages privés, rôles et journal.
   Aucun DOM ici : la saisie, la pagination, la visibilité des actions et la mise
   en forme des bans sont testées par tests/js/admin_sanctions.test.js. Le serveur
   reste seul juge ; ces règles ne servent qu'à refuser une saisie évidente et à
   cacher ce qui n'est pas permis. */
(function (racine, fabrique) {
  'use strict';
  var api = fabrique();
  if (typeof module === 'object' && module && module.exports) {
    module.exports = api;
  } else {
    racine.AdminSanctions = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var UNITES = { m: 'minutes', h: 'heures', j: 'jours', perm: 'définitif' };
  var ROLES = { fondateur: 'Fondateur', helper: 'Helper', moderateur: 'Modérateur', admin: 'Admin' };
  var NOM_MAX = 64;
  var TEXTE_MP_MAX = 160;
  var RAISON_MAX = 80;
  var NOMBRE_MAX = 99999;

  /** Texte sans espaces de bord. */
  function nettoyerBords(texte) {
    return typeof texte === 'string' ? texte.replace(/^\s+|\s+$/g, '') : '';
  }

  /** Vrai si la chaîne contient un caractère de contrôle (hors espaces ordinaires). */
  function contientControle(texte) {
    return /[\u0000-\u001f\u007f]/.test(texte);
  }

  /** Nombre entier de 1 à `max`, ou null. Accepte un nombre ou une chaîne numérique. */
  function entierDans(valeur, max) {
    var n = typeof valeur === 'string' && valeur.trim() !== '' ? Number(valeur) : valeur;
    if (typeof n !== 'number' || !isFinite(n) || n % 1 !== 0 || n < 1 || n > max) { return null; }
    return n;
  }

  /** Durée saisie : nombre et unité m, h ou j ; « perm » = définitif (nombre ignoré). */
  function valeurDuree(nombre, unite) {
    if (!Object.prototype.hasOwnProperty.call(UNITES, unite)) {
      return { ok: false, message: 'Choisis une unité : minutes, heures, jours ou définitif.' };
    }
    if (unite === 'perm') { return { ok: true, nombre: null, unite: 'perm' }; }
    var n = entierDans(nombre, NOMBRE_MAX);
    if (n === null) {
      return { ok: false, message: 'Durée : un nombre entier de 1 à ' + NOMBRE_MAX + '.' };
    }
    return { ok: true, nombre: n, unite: unite };
  }

  /** Raison facultative : bords retirés, 80 caractères au plus, sans contrôle. */
  function raisonSaisie(texte) {
    var propre = nettoyerBords(texte);
    if (contientControle(propre)) { return { ok: false, message: 'La raison contient un caractère interdit.' }; }
    if (propre.length > RAISON_MAX) { return { ok: false, message: 'La raison dépasse ' + RAISON_MAX + ' caractères.' }; }
    return { ok: true, texte: propre };
  }

  /** Nom exact d'un joueur absent : espaces permis, 64 caractères au plus. */
  function nomExact(texte) {
    var propre = nettoyerBords(texte);
    if (propre === '' || contientControle(propre) || propre.length > NOM_MAX) {
      return { ok: false, message: 'Nom : de 1 à ' + NOM_MAX + ' caractères, sans caractère spécial de contrôle.' };
    }
    return { ok: true, texte: propre };
  }

  /** Texte d'un message privé : 160 caractères au plus, non vide. */
  function texteMp(texte) {
    var propre = nettoyerBords(texte);
    if (propre === '') { return { ok: false, message: 'Écris un message.' }; }
    if (contientControle(propre)) { return { ok: false, message: 'Le message contient un caractère interdit.' }; }
    if (propre.length > TEXTE_MP_MAX) { return { ok: false, message: 'Le message dépasse ' + TEXTE_MP_MAX + ' caractères.' }; }
    return { ok: true, texte: propre };
  }

  /** Date locale « JJ/MM/AAAA HH:MM » à partir de secondes Unix ; '' si absente. */
  function formaterDate(secondes) {
    if (typeof secondes !== 'number' || !isFinite(secondes)) { return ''; }
    var d = new Date(secondes * 1000);
    var deux = function (n) { return (n < 10 ? '0' : '') + n; };
    return deux(d.getDate()) + '/' + deux(d.getMonth() + 1) + '/' + d.getFullYear() + ' '
      + deux(d.getHours()) + ':' + deux(d.getMinutes());
  }

  /** Pagination bornée : pages >= 1, page demandée ramenée dans l'intervalle. */
  function pagination(page, total, taille) {
    var pages = Math.max(1, Math.ceil((Number(total) || 0) / Math.max(1, taille)));
    var courante = Math.min(pages, Math.max(1, Math.floor(Number(page)) || 1));
    return { page: courante, pages: pages, precedent: courante > 1, suivant: courante < pages };
  }

  /** Ligne d'un ban prête à afficher : aucune donnée d'identification n'y figure. */
  function ligneBan(ban, maintenant) {
    var levee = typeof ban.levee_ts === 'number';
    var expire = typeof ban.expire_ts === 'number' ? ban.expire_ts : null;
    var expire_expire = expire !== null && expire <= maintenant;
    var etat = levee ? 'levé' : (expire_expire ? 'expiré' : 'en cours');
    return {
      id: ban.id,
      joueur: String(ban.nom_joueur || '—'),
      raison: String(ban.raison || 'aucune raison'),
      auteur: String(ban.auteur_nom || '—') + ' (' + libelleRole(ban.auteur_role) + ')',
      debut: formaterDate(ban.cree_ts),
      fin: expire === null ? 'définitif' : formaterDate(expire),
      etat: etat,
      levePar: levee ? String(ban.levee_par_nom || '—') + ' (' + libelleRole(ban.levee_par_role) + ')' : '',
      peutLever: !levee && ban.peutLever === true,
    };
  }

  /** Ligne du journal prête à afficher : date lisible (created_ts, secondes Unix), administrateur, action, cible, détails. */
  function ligneJournal(entree) {
    var date = formaterDate(entree.created_ts) || '—';
    var morceaux = [date + ' · ' + String(entree.admin_name || '—') + ' · ' + String(entree.action || '')];
    if (entree.target_name) { morceaux.push('Joueur : ' + String(entree.target_name)); }
    if (entree.details) { morceaux.push(String(entree.details)); }
    return morceaux;
  }

  var RECHARGEMENTS = {
    unban: ['panelBans'], banHors: ['panelBans'], ban: ['refresh'], role: ['refresh'], journalErase: ['panelJournal'],
  };

  /** Ce qu'il faut redemander au serveur après une action : rien si elle est refusée. */
  function rechargements(action, ok) {
    return ok === true && Object.prototype.hasOwnProperty.call(RECHARGEMENTS, action) ? RECHARGEMENTS[action] : [];
  }

  /** Libellé d'un rôle, « Joueur » si inconnu ou absent. */
  function libelleRole(role) {
    return Object.prototype.hasOwnProperty.call(ROLES, role) ? ROLES[role] : 'Joueur';
  }

  /** Badge affiché dans la liste des joueurs : vide pour un simple joueur. */
  function badgeRole(role) {
    return Object.prototype.hasOwnProperty.call(ROLES, role) ? ROLES[role] : '';
  }

  /** Visibilité des actions selon les droits envoyés par le serveur (gf_admin:data). */
  function visibilite(droits) {
    var d = droits && typeof droits === 'object' ? droits : {};
    return {
      'archives': d.bansVoir === true,
      'tab-journal': d.journalVoir === true,
      'sheet-sanctions': d.avertir === true || d.ban === true || d.mp === true || d.role === true,
      'form-ban': d.ban === true,
      'form-ban-hors': d.ban === true,
      'form-mp': d.mp === true,
      'form-role': d.role === true,
      'btn-journal-effacer': d.journalEffacer === true,
      // Boutons et onglets déjà présents dans le panneau (app.js ne les cache pas).
      'btn-kick': d.kick === true,
      'btn-goto': d.goto === true,
      'btn-bring': d.bring === true,
      'btn-freeze': d.freeze === true,
      'btn-screen': d.screen === true,
      'btn-resetchar': d.resetchar === true,
      'btn-give': d.donArme === true,
      'btn-give-vehicle': d.donVoiture === true,
      'btn-trefle-joueur': d.donTrefles === true,
      'btn-trefle-tous': d.donTrefles === true,
      'btn-announce': d.annonce === true,
      'btn-killcams': d.killcams === true,
      'gifts': d.donTrefles === true,
      'armory': d.donArme === true,
      'character-reset': d.resetchar === true,
      'tab-tools': d.outils === true,
      'tab-matches': d.partie === true,
    };
  }

  return {
    valeurDuree: valeurDuree,
    raisonSaisie: raisonSaisie,
    nomExact: nomExact,
    texteMp: texteMp,
    formaterDate: formaterDate,
    pagination: pagination,
    ligneBan: ligneBan,
    ligneJournal: ligneJournal,
    libelleRole: libelleRole,
    badgeRole: badgeRole,
    visibilite: visibilite,
    rechargements: rechargements,
    constantes: { NOM_MAX: NOM_MAX, TEXTE_MP_MAX: TEXTE_MP_MAX, RAISON_MAX: RAISON_MAX, NOMBRE_MAX: NOMBRE_MAX },
  };
});
