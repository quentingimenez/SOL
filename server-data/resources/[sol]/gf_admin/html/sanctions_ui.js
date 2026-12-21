/* Panneau admin : fiche joueur (bannir, message privé, rôle), onglet SANCTIONS
   (bans, levée, ban d'un joueur absent) et onglet JOURNAL (effacement fondateur).
   La saisie est vérifiée par sanctions.js. Tout texte venant du serveur ou des
   joueurs est écrit avec textContent, jamais comme du HTML. Le serveur reste seul
   juge : chaque envoi est revérifié et sa réponse arrive par « panelResult ». */
(function () {
  'use strict';

  var S = window.AdminSanctions;
  var ressource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'gf_admin';
  var etat = { droits: {}, joueurId: null, roles: {}, bansPage: 1, journalPage: 1, effacerArme: false, minuterie: null };

  function el(id) { return document.getElementById(id); }

  function post(nom, donnees) {
    try {
      window.fetch('https://' + ressource + '/' + nom, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(donnees || {}),
      }).catch(function () { /* panneau hors jeu */ });
    } catch (erreur) { /* panneau hors jeu */ }
  }

  function montrer(element, visible) {
    if (element) { element.classList.toggle('hidden', !visible); }
  }

  function statut(id, ok, texte) {
    var zone = el(id);
    if (!zone) { return; }
    zone.textContent = texte;
    zone.classList.remove('hidden', 'is-ok', 'is-error');
    if (ok === true) { zone.classList.add('is-ok'); }
    if (ok === false) { zone.classList.add('is-error'); }
  }

  function vider(element) {
    while (element && element.firstChild) { element.removeChild(element.firstChild); }
  }

  /** Affiche les actions que les droits permettent ; le serveur reste seul juge. */
  function appliquerDroits(droits) {
    etat.droits = droits || {};
    var visibles = S.visibilite(etat.droits);
    Object.keys(visibles).forEach(function (id) { montrer(el(id), visibles[id]); });
    // Si l'onglet actif vient d'être caché (droits changés), on revient à « players ».
    var actif = document.querySelector('#tabs .tab.is-active');
    if (actif && window.AdminOnglets) {
      var nom = actif.getAttribute('data-tab');
      var cible = window.AdminOnglets.apresChangementDroits(window.AdminOnglets.visibles(document.querySelectorAll('#tabs .tab')), nom);
      if (cible !== nom && el('tab-' + cible)) { el('tab-' + cible).click(); }
    }
  }

  /** Identifiant de session du joueur affiché dans la fiche (« ID 12 »). */
  function lireJoueur() {
    var texte = el('detail-id') ? el('detail-id').dataset.session : '';
    var trouve = /(\d+)/.exec(texte || '');
    etat.joueurId = trouve ? Number(trouve[1]) : null;
    var role = etat.joueurId !== null ? (etat.roles[etat.joueurId] || 'joueur') : 'joueur';
    var zoneRole = el('sheet-role');
    if (zoneRole) {
      zoneRole.textContent = 'Rôle : ' + S.libelleRole(role);
      zoneRole.classList.remove('hidden');
    }
  }

  /** Badge de rôle dans la liste des joueurs, sans toucher au reste de la ligne. */
  function decorerLignes() {
    var liste = el('player-list');
    if (!liste) { return; }
    var lignes = liste.querySelectorAll('.player-row');
    for (var i = 0; i < lignes.length; i += 1) {
      var ligne = lignes[i];
      var identifiant = ligne.querySelector('.player-id');
      var trouve = identifiant ? /(\d+)/.exec(identifiant.dataset.session || '') : null;
      var role = trouve ? (etat.roles[Number(trouve[1])] || 'joueur') : 'joueur';
      var libelle = S.badgeRole(role);
      var badge = ligne.querySelector('.player-role');
      if (!libelle) {
        if (badge) { badge.parentNode.removeChild(badge); }
        continue;
      }
      if (!badge) {
        badge = document.createElement('span');
        badge.className = 'player-role';
        ligne.appendChild(badge);
      }
      badge.textContent = libelle;
    }
  }

  function ligneSanction(texte, action) {
    var ligne = document.createElement('div');
    ligne.className = 'sanction-row';
    ligne.setAttribute('role', 'listitem');
    texte.forEach(function (morceau) {
      var p = document.createElement('p');
      p.className = 'sanction-text';
      p.textContent = morceau;
      ligne.appendChild(p);
    });
    if (action) {
      var bouton = document.createElement('button');
      bouton.type = 'button';
      bouton.className = 'btn';
      bouton.textContent = action.libelle;
      bouton.addEventListener('click', action.surClic);
      ligne.appendChild(bouton);
    }
    return ligne;
  }

  function afficherBans(donnees) {
    if (!donnees || !Array.isArray(donnees.lignes)) { return; }
    var liste = el('bans-list');
    vider(liste);
    var maintenant = Math.floor(Date.now() / 1000);
    var page = S.pagination(donnees.page, donnees.total, donnees.taille || 15);
    etat.bansPage = page.page;
    donnees.lignes.forEach(function (brut) {
      var b = S.ligneBan(brut, maintenant);
      var lignes = [
        '#' + b.id + ' · ' + b.joueur + ' · ' + b.etat,
        'Raison : ' + b.raison,
        'Par ' + b.auteur + ' · début ' + b.debut + ' · fin ' + b.fin,
      ];
      if (b.levePar) { lignes.push('Levé par ' + b.levePar); }
      var action = b.peutLever ? {
        libelle: 'LEVER',
        surClic: function () { post('panelUnban', { numero: b.id }); },
      } : null;
      var entree = ligneSanction(lignes, action);
      entree.classList.add('ban');
      if (b.levePar) entree.querySelector('p:last-of-type').classList.add('lift');
      liste.appendChild(entree);
    });
    montrer(el('bans-empty'), donnees.lignes.length === 0);
    if (el('bans-page')) { el('bans-page').textContent = 'PAGE ' + page.page + ' / ' + page.pages; }
    if (el('btn-bans-prev')) { el('btn-bans-prev').disabled = !page.precedent; }
    if (el('btn-bans-next')) { el('btn-bans-next').disabled = !page.suivant; }
  }

  function afficherJournal(donnees) {
    if (!donnees || !Array.isArray(donnees.lignes)) { return; }
    var liste = el('journal-list');
    vider(liste);
    donnees.lignes.forEach(function (l) {
      var ligne = document.createElement('article');
      ligne.className = 'sanction-row';
      ligne.setAttribute('role','listitem');
      if (l.action === 'avertissement') ligne.classList.add('avertir');
      if (l.action === 'ban' || l.action === 'unban') ligne.classList.add(l.action);
      var titres = { kick:'Expulsion', ban:'Bannissement', unban:'Débannissement', avertissement:'Avertissement',
        bring:'Convocation', freeze:'Gel', spectate:'Observation', screen:'Écran', role:'Grade', resetchar:'Réinitialisation' };
      function cellule(tag, valeur) {
        var node = document.createElement(tag);
        node.textContent = valeur;
        ligne.appendChild(node);
      }
      cellule('time', S.formaterDate(Number(l.created_ts)) || '—');
      cellule('strong', titres[l.action] || l.action);
      cellule('span', 'Par ' + (l.admin_name || '—'));
      if (l.target_name || l.details) cellule('small', [l.target_name, l.details].filter(Boolean).join(' · '));
      liste.appendChild(ligne);
    });
    montrer(el('journal-empty'), donnees.lignes.length === 0);
    var page = S.pagination(donnees.page, donnees.total, donnees.taille || 15);
    etat.journalPage = page.page;
    if (el('journal-page')) { el('journal-page').textContent = 'PAGE ' + page.page + ' / ' + page.pages; }
    if (el('btn-journal-prev')) { el('btn-journal-prev').disabled = !page.precedent; }
    if (el('btn-journal-next')) { el('btn-journal-next').disabled = !page.suivant; }
  }

  /** Réponse d'une action : affichée sous le formulaire concerné. */
  function afficherResultat(r) {
    var zones = {
      ban: 'ban-status', banHors: 'ban-hors-status', unban: 'bans-status', bansVoir: 'bans-status',
      mp: 'mp-status', role: 'role-status', journalVoir: 'journal-status', journalErase: 'journal-status',
    };
    if (zones[r.action]) { statut(zones[r.action], r.ok, String(r.message || '')); }
    var pages = { panelBans: etat.bansPage, panelJournal: etat.journalPage };
    S.rechargements(r.action, r.ok).forEach(function (nom) { post(nom, pages[nom] ? { page: pages[nom] } : {}); });
  }

  function surMessage(evenement) {
    var message = evenement && evenement.data;
    if (typeof message === 'string') {
      try { message = JSON.parse(message); } catch (erreur) { return; }
    }
    if (!message || typeof message !== 'object') { return; }
    if (message.type === 'data' && message.data) {
      var donnees = message.data;
      etat.roles = {};
      (donnees.players || []).forEach(function (p) {
        if (p && typeof p.id === 'number') { etat.roles[p.id] = String(p.role || 'joueur'); }
      });
      appliquerDroits(donnees.droits);
      decorerLignes();
      lireJoueur();
    } else if (message.type === 'panelResult') {
      afficherResultat(message);
    } else if (message.type === 'bansData') {
      afficherBans(message.data);
    } else if (message.type === 'journalData') {
      afficherJournal(message.data);
    }
  }

  function saisieDuree(prefixe) {
    return S.valeurDuree(el(prefixe + '-nombre') ? el(prefixe + '-nombre').value : '',
      el(prefixe + '-unite') ? el(prefixe + '-unite').value : '');
  }

  function bannirFiche() {
    if (etat.joueurId === null) { statut('ban-status', false, 'Sélectionne un joueur.'); return; }
    var duree = saisieDuree('ban');
    if (!duree.ok) { statut('ban-status', false, duree.message); return; }
    var raison = S.raisonSaisie(el('ban-raison') ? el('ban-raison').value : '');
    if (!raison.ok) { statut('ban-status', false, raison.message); return; }
    post('panelBan', { cible: etat.joueurId, nombre: duree.nombre, unite: duree.unite, raison: raison.texte });
    statut('ban-status', null, 'Envoi…');
  }

  function bannirHorsLigne() {
    var nom = S.nomExact(el('ban-hors-nom') ? el('ban-hors-nom').value : '');
    if (!nom.ok) { statut('ban-hors-status', false, nom.message); return; }
    var duree = saisieDuree('ban-hors');
    if (!duree.ok) { statut('ban-hors-status', false, duree.message); return; }
    var raison = S.raisonSaisie(el('ban-hors-raison') ? el('ban-hors-raison').value : '');
    if (!raison.ok) { statut('ban-hors-status', false, raison.message); return; }
    post('panelBanHors', { nom: nom.texte, nombre: duree.nombre, unite: duree.unite, raison: raison.texte });
    statut('ban-hors-status', null, 'Envoi…');
  }

  function envoyerMp() {
    if (etat.joueurId === null) { statut('mp-status', false, 'Sélectionne un joueur.'); return; }
    var texte = S.texteMp(el('mp-texte') ? el('mp-texte').value : '');
    if (!texte.ok) { statut('mp-status', false, texte.message); return; }
    post('panelMp', { cible: etat.joueurId, texte: texte.texte });
    statut('mp-status', null, 'Envoi…');
  }

  function appliquerRole() {
    if (etat.joueurId === null) { statut('role-status', false, 'Sélectionne un joueur.'); return; }
    post('panelRole', { cible: etat.joueurId, role: el('role-choix') ? el('role-choix').value : 'aucun' });
    statut('role-status', null, 'Envoi…');
  }

  function desarmerEffacement() {
    etat.effacerArme = false;
    if (etat.minuterie) { clearTimeout(etat.minuterie); etat.minuterie = null; }
    if (el('btn-journal-effacer')) { el('btn-journal-effacer').textContent = 'EFFACER LE JOURNAL'; }
  }

  /** Effacement en deux temps : le premier clic arme, le second efface (fondateur). */
  function surEffacer() {
    if (!etat.effacerArme) {
      etat.effacerArme = true;
      el('btn-journal-effacer').textContent = 'CONFIRMER L’EFFACEMENT';
      statut('journal-status', null, 'Clique à nouveau pour effacer tout le journal. Irréversible.');
      etat.minuterie = setTimeout(desarmerEffacement, 6000);
      return;
    }
    desarmerEffacement();
    post('panelErase', {});
    statut('journal-status', null, 'Effacement demandé…');
  }

  function initialiser() {
    if (!S || !el('panel-journal')) { return; }
    el('btn-ban').addEventListener('click', bannirFiche);
    el('btn-ban-hors').addEventListener('click', bannirHorsLigne);
    el('btn-mp').addEventListener('click', envoyerMp);
    el('btn-role').addEventListener('click', appliquerRole);
    el('btn-bans-prev').addEventListener('click', function () { post('panelBans', { page: etat.bansPage - 1 }); });
    el('btn-bans-next').addEventListener('click', function () { post('panelBans', { page: etat.bansPage + 1 }); });
    el('btn-journal-prev').addEventListener('click', function () { post('panelJournal', { page: etat.journalPage - 1 }); });
    el('btn-journal-next').addEventListener('click', function () { post('panelJournal', { page: etat.journalPage + 1 }); });
    el('btn-journal-effacer').addEventListener('click', surEffacer);
    el('archives').addEventListener('toggle', function () { if (this.open) post('panelBans', { page: 1 }); });
    el('tab-journal').addEventListener('click', function () { post('panelJournal', { page: 1 }); });
    window.addEventListener('message', surMessage);
    if (window.MutationObserver) {
      if (el('detail-id')) {
        new MutationObserver(lireJoueur).observe(el('detail-id'), { childList: true, characterData: true, subtree: true });
      }
      if (el('player-list')) {
        new MutationObserver(decorerLignes).observe(el('player-list'), { childList: true });
      }
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initialiser);
  } else {
    initialiser();
  }
})();
