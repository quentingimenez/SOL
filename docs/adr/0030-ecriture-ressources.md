# ADR 0030 — Vérifier les écritures avant publication

Décision technique du 22 décembre 2026.

## Contexte

Les cartes de l'éditeur, le modèle de base et les photos des menus vivent
dans des volumes persistants séparés. En cas de disque en lecture seule,
le serveur pouvait annoncer un succès et publier la modification aux joueurs.
L'état précédent revenait au prochain démarrage. Un fichier vide pouvait
aussi empêcher la réparation automatique d'une miniature.

## Options

Vérifier seulement le retour de `SaveResourceFile` laisse un risque de
troncature du fichier définitif. Un simple contrôle du retour de
`os.rename` pose aussi problème sur [l'hôte testé](../pieges-fivem.md#remplacer-un-fichier-de-ressource).
Déplacer tous ces fichiers vers MariaDB changerait les outils d'édition,
l'amorçage des volumes et la livraison des PNG par FiveM.

## Décision

Chaque ressource charge le même module serveur `@gf_core/stockage.lua` et
reste propriétaire de ses fichiers. Le serveur lit l'original, valide
le contenu en mémoire et contrôle la nouvelle représentation JSON ou PNG.
Il écrit un fichier temporaire voisin, le relit intégralement, compare
encore l'original avant le renommage, puis vérifie la destination. Si la
lecture de confirmation échoue, il la reprend jusqu'à trois fois. Une
réponse positive de renommage garde sa valeur si toutes les relectures
sont impossibles. Sinon, le serveur vérifie dans le même répertoire
que la destination est présente et que le temporaire a disparu. Si
le répertoire est lui-même inaccessible, l'opérateur reçoit un avis
de résultat incertain. Les écritures du JSON sont alors suspendues
jusqu'au rechargement. Trois échecs consécutifs de relecture laissent
une alerte dans le journal.

Un JSON initial illisible est préservé en lecture seule. La validation
des cartes produit les nombres utilisés par les modes, y compris pour
les fichiers historiques. L'édition manuelle d'un JSON doit être suivie
d'une recharge de la ressource. L'index de photos ignore les fichiers
vides, tronqués ou de structure invalide. Chaque réponse attendue par un
client est confrontée à la version de la photo au moment de la demande.

## Conséquences

Les événements, l'état partagé et le journal de succès suivent la
confirmation d'écriture. Les fichiers `*.sol.tmp` peuvent subsister après
un arrêt brutal et seront réutilisés à la prochaine tentative. Ils sont
exclus de Git et du contexte de construction de l'image. Le volume
doit accepter un renommage dans le répertoire du fichier et disposer
de la place pour les deux versions. Le contrôle de concurrence détecte
les modifications déjà visibles à la dernière comparaison. Il ne verrouille
pas les outils externes. La sauvegarde des volumes reste indispensable en
cas de perte du support ou d'une panne pendant la synchronisation disque.

La validation PNG contrôle signature, dimensions, blocs et CRC. Elle
n'essaie pas de décoder les pixels dans le serveur Lua.
