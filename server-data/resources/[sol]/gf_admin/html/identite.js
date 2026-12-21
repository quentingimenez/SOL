(function(root) {
  'use strict';
  function filtrer(joueur, requete) {
    const q = requete.trim().toLowerCase();
    if (/^#?\d+$/.test(q)) return String(joueur.uid) === q.replace('#','');
    return joueur.name.toLowerCase().includes(q);
  }
  function touche(nom, autres) {
    const code = /^F([1-9]|1[0-2])$/.test(nom) ? 111 + Number(nom.slice(1))
      : /^[a-z0-9]$/i.test(nom) ? nom.toUpperCase().charCodeAt(0) : null;
    return [119,121,...Object.values(autres)].includes(code) ? null : code;
  }
  const api = { filtrer, touche };
  if (typeof module !== 'undefined') module.exports = api;
  else root.Identite = api;
})(globalThis);
