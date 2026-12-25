# Administration F10

Les fiches affichent l'UID permanent de l'annuaire. L'administration, les dons
et les commandes utilisent cet UID. Le serveur retrouve la visite active,
vérifie les droits et contrôle que les participants sont toujours les mêmes
après une attente. [La clé Cfx.re](adr/0033-compte-cfx.md) reste côté serveur.

Les recherches et avertissements exigent la prise de service. Les bans suivent
les règles de `gf_core`. Le journal est accessible dès le rang helper. Les outils
de déplacement et les noms sont limités à la terrasse.

Vérifier la stabilité des numéros, les homonymes, le refus aux invités, les droits
fondateur, les dates et la pagination. Tester le clavier, les deux formats
d’écran et la sortie du service. Les [contrats](contrats.md) concernent
`gf_core`, `gf_lobby`, `gf_admin` et `gf_db`.
