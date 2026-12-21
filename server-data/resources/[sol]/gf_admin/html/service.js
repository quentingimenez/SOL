// Fenêtre indépendante du panneau, également utilisée depuis le lobby.
window.GfService = function (byId, post, closePanel) {
  'use strict';
  var prise = false;
  function proposerService(entrer) {
    prise = entrer;
    byId('staff-question').textContent = entrer ? 'Veux-tu te mettre en service ?' : 'Sortir de service et revenir à l’accueil ?';
    byId('staff-overlay').classList.remove('hidden');
    byId('staff-non').focus();
  }

  function annulerService() {
    byId('staff-overlay').classList.add('hidden');
    if (prise || byId('app').classList.contains('hidden')) post('close', {});
    else byId('quitter-service').focus();
  }

  byId('quitter-service').addEventListener('click', function () { proposerService(false); });
  byId('staff-non').addEventListener('click', annulerService);
  byId('staff-oui').addEventListener('click', function () {
    post('service', { entrer: prise });
    closePanel();
  });

  return {
    proposer: proposerService,
    fermer: function () { byId('staff-overlay').classList.add('hidden'); },
    annuler: function (event) {
      if (byId('staff-overlay').classList.contains('hidden')) return false;
      event.preventDefault();
      annulerService();
      return true;
    }
  };
};
