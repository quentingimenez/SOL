/* Onglet OUTILS : DONNER UNE VOITURE (remplace l'ancien « véhicule de base »).
   Les joueurs et les voitures déclarées (dépôt et pack carspack) arrivent avec
   le message « data » du panneau. L'admin choisit un joueur (ou lui-même) et
   une voiture ; le serveur vérifie tout (admin, voiture déclarée, joueur
   connecté), range la voiture au garage et répond par vehicleResult. Le texte
   affiché passe par textContent. Les photos (gf_thumbs) arrivent ensuite par le
   message « vehiclePhotos » : URL cfx-nui ou image data:, sinon une silhouette. */
(function () {
  'use strict';

  var DUREE_MS = 6000;
  var ressource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'gf_admin';
  var voitures = [];
  var photos = {};
  var PHOTO = /^(https:\/\/cfx-nui-[\w-]+\/|data:image\/(png|jpeg|webp);base64,)/;
  var choisie = null;
  var minuterie = null;

  function $(id) { return document.getElementById(id); }

  function normaliser(texte) {
    return String(texte || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
  }

  function afficher(ok, texte) {
    var zone = $('veh-status');
    if (!zone) return;
    zone.textContent = texte;
    zone.classList.remove('hidden');
    zone.classList.toggle('is-ok', ok === true);
    zone.classList.toggle('is-error', ok !== true);
    window.clearTimeout(minuterie);
    minuterie = window.setTimeout(function () { zone.classList.add('hidden'); }, DUREE_MS);
  }

  function remplirJoueurs(joueurs) {
    var select = $('veh-cible');
    if (!select) return;
    var garde = select.value;
    select.replaceChildren();
    var moi = document.createElement('option');
    moi.value = 'moi';
    moi.textContent = 'Moi';
    select.appendChild(moi);
    joueurs.forEach(function (joueur) {
      if (!joueur || typeof joueur.uid !== 'number') return;
      var option = document.createElement('option');
      option.value = String(joueur.uid);
      option.textContent = (joueur.name || 'Joueur') + ' (#' + (joueur.uid || '—') + ')';
      select.appendChild(option);
    });
    if (Array.prototype.some.call(select.options, function (o) { return o.value === garde; })) select.value = garde;
  }

  function afficherListe() {
    var liste = $('veh-list');
    var vide = $('veh-empty');
    if (!liste) return;
    var requete = normaliser(($('veh-search') || {}).value).trim();
    liste.replaceChildren();
    voitures.forEach(function (voiture) {
      if (requete && normaliser(voiture.label + ' ' + (voiture.marque || '') + ' ' + voiture.model).indexOf(requete) < 0) return;
      var item = document.createElement('button');
      item.type = 'button';
      item.className = 'veh-item' + (voiture.model === choisie ? ' is-selected' : '');
      item.setAttribute('role', 'option');
      item.setAttribute('aria-selected', voiture.model === choisie ? 'true' : 'false');
      if (photos[voiture.model]) {
        var image = document.createElement('img');
        image.className = 'veh-photo';
        image.src = photos[voiture.model];
        image.alt = '';
        image.loading = 'lazy';
        item.appendChild(image);
      } else {
        var silhouette = document.createElement('span');
        silhouette.className = 'veh-photo veh-placeholder';
        silhouette.textContent = 'VOITURE';
        item.appendChild(silhouette);
      }
      var nom = document.createElement('span');
      nom.textContent = voiture.label;
      var detail = document.createElement('small');
      detail.textContent = (voiture.marque ? voiture.marque + ' · ' : '') + voiture.model;
      item.appendChild(nom);
      item.appendChild(detail);
      item.addEventListener('click', function () { choisie = voiture.model; afficherListe(); });
      liste.appendChild(item);
    });
    if (vide) vide.classList.toggle('hidden', liste.children.length > 0);
  }

  function donner() {
    if (!choisie) { afficher(false, 'Choisis une voiture.'); return; }
    var cible = ($('veh-cible') || {}).value || 'moi';
    try {
      window.fetch('https://' + ressource + '/giveVehicle', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify({ cible: cible, model: choisie }),
      }).catch(function () { /* panneau hors jeu */ });
    } catch (erreur) { /* panneau hors jeu */ }
  }

  function demarrer() {
    var recherche = $('veh-search');
    if (recherche) recherche.addEventListener('input', afficherListe);
    var bouton = $('btn-give-vehicle');
    if (bouton) bouton.addEventListener('click', donner);
  }

  window.addEventListener('message', function (event) {
    var message = event && event.data;
    if (!message) return;
    if (message.type === 'vehicleResult') {
      afficher(message.ok, typeof message.message === 'string' ? message.message : '');
      return;
    }
    if (message.type === 'vehiclePhotos') {
      var recues = message.photos && typeof message.photos === 'object' ? message.photos : {};
      Object.keys(recues).forEach(function (modele) {
        if (typeof recues[modele] === 'string' && PHOTO.test(recues[modele])) photos[modele] = recues[modele];
      });
      afficherListe();
      return;
    }
    if (message.type !== 'data' || !message.data) return;
    var donnees = message.data;
    remplirJoueurs(Array.isArray(donnees.players) ? donnees.players : []);
    voitures = (Array.isArray(donnees.vehicles) ? donnees.vehicles : []).filter(function (v) {
      return v && typeof v.model === 'string';
    }).map(function (v) {
      return { model: v.model, label: typeof v.label === 'string' ? v.label : v.model, marque: typeof v.marque === 'string' ? v.marque : '' };
    });
    voitures.sort(function (a, b) {
      return (a.marque || '').localeCompare(b.marque || '') || a.label.localeCompare(b.label);
    });
    if (choisie && !voitures.some(function (v) { return v.model === choisie; })) choisie = null;
    afficherListe();
  });

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', demarrer);
  else demarrer();
})();
