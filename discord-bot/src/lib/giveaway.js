'use strict';
// Règles des giveaways : création, inscription par bouton, tirage, fin.

const MAX_GAGNANTS = 20;

function creer({ id, salonId, hoteId, prix, gagnants, finA }) {
  const libelle = typeof prix === 'string' ? prix.trim() : '';
  if (!libelle || libelle.length > 200) throw new Error('prix invalide');
  if (!Number.isInteger(gagnants) || gagnants < 1 || gagnants > MAX_GAGNANTS) {
    throw new Error(`nombre de gagnants entre 1 et ${MAX_GAGNANTS}`);
  }
  return {
    id, salonId, hoteId, prix: libelle, gagnants, finA,
    participants: [], fini: false, gagnantsTires: [],
  };
}

// Inscrit, ou désinscrit au second clic. Rend true (inscrit), false (retiré),
// null (giveaway terminé).
function basculer(g, userId, maintenant = Date.now()) {
  if (g.fini || maintenant >= g.finA) return null;
  const i = g.participants.indexOf(userId);
  if (i === -1) {
    g.participants.push(userId);
    return true;
  }
  g.participants.splice(i, 1);
  return false;
}

// Tirage sans remise (Fisher-Yates partiel) ; la liste source reste intacte.
function tirer(participants, n, aleatoire = Math.random) {
  const pool = [...new Set(participants)];
  const total = Math.min(n, pool.length);
  for (let i = 0; i < total; i += 1) {
    const j = i + Math.floor(aleatoire() * (pool.length - i));
    [pool[i], pool[j]] = [pool[j], pool[i]];
  }
  return pool.slice(0, total);
}

function echus(liste, maintenant) {
  return liste.filter((g) => g.publication || (!g.fini && g.finA <= maintenant));
}

module.exports = { creer, basculer, tirer, echus, MAX_GAGNANTS };
