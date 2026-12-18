# depannage

Scripts de dépannage, un dossier par problème. Chaque dossier contient le script, ses tests et un README qui explique quoi lancer, dans quel ordre, et ce que chaque étape modifie sur la machine.

| Projet | Plateforme | Pour quoi faire |
|---|---|---|
| [imprimante-hp-8120e](imprimante-hp-8120e/) | Windows 10/11 | Diagnostiquer et réparer une HP OfficeJet Pro 81xx dont les impressions disparaissent de la file sans rien imprimer |

## Guides

| Guide | Pour quoi faire |
|---|---|
| [Ouvrir PowerShell en administrateur](https://rsauget.github.io/depannage/powershell-admin/) ([source](guides/powershell-admin.html)) | Ouvrir la fenêtre de commandes avec les droits d'administrateur, sous Windows 10 et 11 (deux méthodes, vérification, problèmes fréquents) |
| [Laisser quelqu'un prendre la main à distance](https://rsauget.github.io/depannage/anydesk/) ([source](guides/anydesk.html)) | Faire intervenir quelqu'un à distance sur un PC Windows (AnyDesk), depuis un Mac ou un PC, y compris sur les fenêtres administrateur |

Un guide est un fragment HTML dans `guides/` : `guides/<nom>.html` est publié à l'adresse `/<nom>/` du site. Le site s'adresse à des personnes qui ne maîtrisent pas l'informatique : vouvoiement, étapes numérotées, aucun terme technique sans explication, détails techniques repliés.

## Télécharger un script

**→ [rsauget.github.io/depannage](https://rsauget.github.io/depannage/)** : une page par projet, avec la commande à copier dans PowerShell. Elle télécharge la dernière version publiée du script et la lance.

Chaque version est aussi conservée dans l'onglet *Releases* (fichier + `SHA256SUMS.txt`), pour revenir à une version précédente ou savoir exactement quel code a tourné (le rapport du script affiche son numéro de version).

Les scripts se téléchargent puis se lancent. Ils ne sont pas prévus pour être exécutés directement depuis Internet (`irm … | iex`) : tu dois pouvoir relire ce qui va tourner, et garder le rapport produit.

## Qualité

À chaque modification, l'intégration continue :

- analyse le code avec PSScriptAnalyzer ;
- lance les tests unitaires (Pester 5) sous Windows PowerShell 5.1, la version présente sur les PC, et sous PowerShell 7 ;
- exécute réellement les scripts sur une machine Windows sans imprimante, pour valider tout ce que les tests unitaires ne couvrent pas (cmdlets d'impression, registre, sécurité, réseau).

## Ajouter un projet

1. Crée un dossier `<nom-du-projet>/` avec le script, ses tests (`*.Tests.ps1`), un `README.md` (technique) et un `page.html` : la page du site, écrite pour des non-informaticiens. Le générateur y remplit `{{BLOC_COMMANDE}}` (commande à copier : télécharge le script puis le lance), `{{VERSION}}`, `{{SCRIPT}}`, `{{LIEN_VERSION}}`, `{{LIEN_MODE_EMPLOI}}` et `{{LIEN_SOURCE}}`.
2. Déclare la version dans le script (`$VersionScript = 'x.y.z'`).
3. Pour publier, augmente `$VersionScript`. Après une CI verte sur `main`, le workflow *Publication* crée la version `<nom-du-projet>-v<x.y.z>` (tag compris) et met à jour le site. Une version déjà publiée n'est jamais republiée.

## Publication

- **Versions** : créées par le workflow *Publication* quand `$VersionScript` change, après une CI verte. Personne n'a de tag à pousser.
- **Site** : régénéré à chaque publication. Chaque page de projet pointe vers la dernière version *de ce projet*. Le lien GitHub « dernière version » vaut pour tout le dépôt, donc il serait ambigu avec plusieurs projets.
- **Prérequis unique** : *Settings > Pages > Source* = **GitHub Actions**.

## Licence

[MIT](LICENSE)
