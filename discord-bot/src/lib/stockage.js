'use strict';
// État d'une seule instance du bot. Un fichier endommagé bloque la réécriture.

const { isUtf8 } = require('node:buffer');
const { randomUUID } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { MAX_GAGNANTS } = require('./giveaway');

const NEUF = { compteur: 0, giveaways: [] };
const identifiant = (id) => typeof id === 'string' && /^\d{17,20}$/.test(id);

function identifiants(liste) {
  return Array.isArray(liste) && liste.every(identifiant) && new Set(liste).size === liste.length;
}

function concoursValide(g) {
  if (!g || !identifiant(g.id) || !identifiant(g.salonId) || !identifiant(g.hoteId)
      || typeof g.prix !== 'string' || !g.prix.trim() || g.prix.length > 200
      || !Number.isInteger(g.gagnants) || g.gagnants < 1 || g.gagnants > MAX_GAGNANTS
      || !Number.isSafeInteger(g.finA) || g.finA < 0 || !Number.isFinite(new Date(g.finA).getTime())
      || typeof g.fini !== 'boolean' || !identifiants(g.participants) || !identifiants(g.gagnantsTires)) {
    return false;
  }
  if (!g.fini) return !g.gagnantsTires.length && g.publication === undefined;
  const inscrits = new Set(g.participants);
  if (g.gagnantsTires.length < Math.min(g.gagnants, inscrits.size)
      || !g.gagnantsTires.every((id) => inscrits.has(id))) return false;
  // Les concours terminés avant la prise en charge des reprises n'ont pas ce champ.
  const p = g.publication;
  if (p === undefined) return true;
  if (!p || typeof p.annonce !== 'boolean' || typeof p.edition !== 'boolean'
      || typeof p.reroll !== 'boolean' || !identifiant(p.nonce) || !identifiants(p.mentions)
      || (p.apres !== undefined && !identifiant(p.apres))) return false;
  const n = p.mentions.length;
  if (p.reroll) {
    if (p.nonce === g.id || n < 1 || n > MAX_GAGNANTS || n >= g.gagnantsTires.length) return false;
  } else if (p.nonce !== g.id || n !== g.gagnantsTires.length) return false;
  return p.mentions.every((id, i) => id === g.gagnantsTires[g.gagnantsTires.length - n + i]);
}

function valider(etat) {
  if (!etat || !Number.isSafeInteger(etat.compteur) || etat.compteur < 0
      || (etat.reglementMessage !== undefined && !identifiant(etat.reglementMessage))
      || !Array.isArray(etat.giveaways) || !etat.giveaways.every(concoursValide)
      || new Set(etat.giveaways.map((g) => g.id)).size !== etat.giveaways.length) {
    throw new Error('état Discord invalide');
  }
  return etat;
}

function existant(fichier) {
  let octets;
  try {
    octets = fs.readFileSync(fichier);
  } catch (e) {
    if (e.code !== 'ENOENT') throw e;
    // Un secours ou un fichier temporaire orphelin exclut un premier démarrage.
    const nom = path.basename(fichier);
    const dossier = path.dirname(fichier);
    if (fs.existsSync(dossier) && fs.readdirSync(dossier).some((n) => n === nom || n.startsWith(nom + '.'))) {
      throw new Error('état principal absent, fichiers de récupération présents');
    }
    return null;
  }
  if (!isUtf8(octets)) throw new Error('état Discord illisible (UTF-8 invalide)');
  const brut = octets.toString('utf8');
  let donnees;
  try {
    donnees = JSON.parse(brut);
  } catch {
    throw new Error('état Discord illisible (JSON invalide)');
  }
  return { brut, donnees: valider(donnees) };
}

function lire(fichier, defaut = NEUF) {
  return existant(fichier)?.donnees ?? structuredClone(valider(defaut));
}

function remplacer(fichier, contenu) {
  const temporaire = fichier + '.' + randomUUID() + '.tmp';
  let ecrit = false;
  try {
    fs.writeFileSync(temporaire, contenu, { flag: 'wx', mode: 0o600, flush: true });
    ecrit = true;
    fs.renameSync(temporaire, fichier);
  } catch (e) {
    // EEXIST à la création exclusive signale le fichier d'un autre processus.
    // Au renommage, le temporaire nous appartient et peut être retiré.
    if (ecrit || e.code !== 'EEXIST') fs.rmSync(temporaire, { force: true });
    throw e;
  }
}

function ecrire(fichier, valeur, attendu) {
  const contenu = JSON.stringify(valider(valeur), null, 2);
  const precedent = existant(fichier)?.brut ?? null;
  if (attendu !== undefined && attendu !== precedent) throw new Error('état modifié par un autre processus');
  if (contenu === precedent) return contenu;
  fs.mkdirSync(path.dirname(fichier), { recursive: true });
  if (precedent !== null) remplacer(fichier + '.bak', precedent);
  remplacer(fichier, contenu);
  return contenu;
}

function ouvrir(fichier) {
  const lu = existant(fichier);
  let attendu = lu?.brut ?? null;
  return {
    donnees: lu?.donnees ?? structuredClone(NEUF),
    sauver() { attendu = ecrire(fichier, this.donnees, attendu); },
  };
}

// Sauf tirage à publier, une écriture refusée doit annuler aussi l'effet en mémoire.
function modifier(etat, objet, champ, valeur) {
  const avant = objet[champ];
  objet[champ] = valeur;
  try {
    etat.sauver();
  } catch (e) {
    if (avant === undefined) delete objet[champ];
    else objet[champ] = avant;
    throw e;
  }
}

module.exports = { lire, ecrire, ouvrir, modifier };
