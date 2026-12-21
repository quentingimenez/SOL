# ADR 0028 — Réduire les fichiers transmis et refuser les armes sans attribution

Statut accepté pour le niveau de pureté et les contrôles d'armes.
La mise en service d'Asset Escrow et le changement de visibilité des
sources nécessitent une décision séparée du propriétaire.

## Contexte

Un joueur peut conserver les fichiers reçus par FiveM. Le serveur maîtrise
l'attribution des armes et les dégâts, même si le client est modifié. Les
modèles et leurs textures restent nécessaires au rendu. Le dépôt public
([ADR 0001](0001-protection-branche.md)) rend ses originaux accessibles
indépendamment des téléchargements en jeu.

## Décision

- Réserver au serveur les règles d'attribution, les contrôles de combat et
  les paramètres d'administration. Limiter les déclarations de fichiers
  et vérifier en CI l'inventaire des scripts téléchargés.
- Fixer `sv_pureLevel 1` pour conserver l'audio et les mods graphiques
  reconnus. Masquer les adresses des joueurs dans les rapports publics
  et désactiver les explosions par téléphone ainsi que les changements
  d'état d'entité relayés par script.
- Annuler les dégâts d'une arme sans attribution courante contre un autre
  joueur identifié. Une transition
  peut annuler un tir tardif. Garder les poings et les armes données par
  les modes. Refuser les dons réseau et les projectiles, absents du
  catalogue à tir instantané. Journaliser les refus sans bannissement.
- Préparer hors du dépôt les [lots destinés à Asset Escrow](../protection-addons.md).
  Conserver séparément les originaux, les retours du portail et la
  livraison privée. Une clé incluse dans un script client serait elle-même
  récupérable.

## Conséquences

Les réglages de mode qui restent privés changent de fichier. En particulier,
`Config.MaxPlayers` de Redzone se règle dans `gf_redzone/config_serveur.lua`.
Un ajout de script client demande une revue de l'inventaire. Une arme
à projectile demanderait une nouvelle règle. Le contrôle des copies
reste indépendant du démarrage normal. Une livraison privée doit être
qualifiée sur un serveur de développement autorisé et sur un second
serveur de test sans droit. Le niveau de pureté n'assure aucun chiffrement.
