/* Section TRÈFLES du panneau admin : offrir des trèfles au joueur affiché
   dans la fiche (#detail-id, « ID 12 ») ou à tous les joueurs connectés
   (onglet OUTILS). Le serveur valide (admin, montant de 1 à 1 000 000) et
   répond par gf_admin:trefleResult, affiché sous le bouton concerné. */
(function () {
  'use strict';

  var DUREE_MS = 6000;
  var ressource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'gf_admin';
  var zoneAttendue = null;
  var minuterie = null;

  function post(nom, donnees) {
    try {
      window.fetch('https://' + ressource + '/' + nom, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(donnees || {}),
      }).catch(function () { /* panneau hors jeu */ });
    } catch (erreur) { /* panneau hors jeu */ }
  }

  function afficher(zone, ok, texte) {
    if (!zone) return;
    zone.textContent = texte;
    zone.classList.remove('hidden');
    zone.classList.toggle('is-ok', ok === true);
    zone.classList.toggle('is-error', ok !== true);
    window.clearTimeout(minuterie);
    minuterie = window.setTimeout(function () { zone.classList.add('hidden'); }, DUREE_MS);
  }

  function joueurAffiche() {
    var texte = document.getElementById('detail-id').dataset.session || '';
    var trouve = texte.match(/(\d+)/);
    return trouve ? Number(trouve[1]) : null;
  }

  function brancher(idChamp, idBouton, idZone, cible) {
    var champ = document.getElementById(idChamp);
    var bouton = document.getElementById(idBouton);
    var zone = document.getElementById(idZone);
    if (!champ || !bouton) return;
    function envoyer() {
      var montant = Math.floor(Number(champ.value));
      if (!(montant >= 1 && montant <= 1000000)) {
        afficher(zone, false, 'Montant invalide : de 1 à 1 000 000 trèfles.');
        return;
      }
      var qui = cible();
      if (qui === null) { afficher(zone, false, 'Sélectionne un joueur.'); return; }
      zoneAttendue = zone;
      post('trefles', { cible: qui, montant: montant });
    }
    bouton.addEventListener('click', envoyer);
    champ.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') { event.preventDefault(); envoyer(); }
    });
  }

  function demarrer() {
    brancher('trefle-joueur', 'btn-trefle-joueur', 'trefle-joueur-status', joueurAffiche);
    brancher('trefle-tous', 'btn-trefle-tous', 'trefle-tous-status', function () { return 'tous'; });
  }

  window.addEventListener('message', function (event) {
    var message = event && event.data;
    if (!message || message.type !== 'trefleResult') return;
    afficher(zoneAttendue, message.ok, typeof message.message === 'string' ? message.message : '');
  });

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', demarrer);
  else demarrer();
})();
