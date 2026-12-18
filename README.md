# depannage

Scripts de dépannage, un dossier par problème. Chaque dossier contient le script, ses tests et un README qui explique quoi lancer, dans quel ordre, et ce que chaque étape modifie sur la machine.

| Projet | Plateforme | Pour quoi faire |
|---|---|---|
| [imprimante-hp-8120e](imprimante-hp-8120e/) | Windows 10/11 | Diagnostiquer et réparer une HP OfficeJet Pro 81xx dont les impressions disparaissent de la file sans rien imprimer |

## Télécharger un script

Chaque projet est publié en **versions numérotées** (onglet *Releases*), avec les empreintes SHA-256 des fichiers. Utilise une version publiée plutôt que la branche `main`, qui peut être en cours de modification. Les commandes exactes sont dans le README de chaque projet.

Les scripts se téléchargent puis se lancent. Ils ne sont pas prévus pour être exécutés directement depuis Internet (`irm … | iex`) : tu dois pouvoir relire ce qui va tourner, et garder le rapport produit.

## Qualité

À chaque modification, l'intégration continue :

- analyse le code avec PSScriptAnalyzer ;
- lance les tests unitaires (Pester 5) sous Windows PowerShell 5.1, la version présente sur les PC, et sous PowerShell 7 ;
- exécute réellement les scripts sur une machine Windows sans imprimante, pour valider tout ce que les tests unitaires ne couvrent pas (cmdlets d'impression, registre, sécurité, réseau).

## Ajouter un projet

1. Crée un dossier `<nom-du-projet>/` avec le script, ses tests (`*.Tests.ps1`) et un `README.md`.
2. Déclare la version dans le script (`$VersionScript = 'x.y.z'`).
3. Publie avec un tag `<nom-du-projet>-v<x.y.z>` : la version GitHub est créée automatiquement, et refusée si le tag ne correspond pas à `$VersionScript`.

## Licence

[MIT](LICENSE)
