# Imprimante HP OfficeJet Pro 81xx — impressions qui disparaissent

**Symptôme :** sous Windows 10/11, le document apparaît brièvement dans la file d'impression puis disparaît comme s'il était imprimé, mais l'imprimante ne réagit pas. Les consommables s'affichent normalement, d'autres PC impriment sur cette imprimante, et ce PC imprime sur d'autres imprimantes.

**Ce que fait le script :** diagnostic complet, nettoyage, réinstallation du pilote, copie de la configuration d'un PC qui fonctionne, réparation de Windows. Chaque étape est séparée et dit ce qu'elle va modifier.

## Télécharger

**→ [rsauget.github.io/depannage/imprimante-hp-8120e](https://rsauget.github.io/depannage/imprimante-hp-8120e/)** : la commande à copier, avec l'empreinte de la dernière version.

En résumé, dans PowerShell **ouvert en administrateur** (clic droit sur le menu Démarrer > Terminal (administrateur)) :

```powershell
New-Item -ItemType Directory C:\Depannage -Force | Set-Location
Invoke-WebRequest https://rsauget.github.io/depannage/imprimante-hp-8120e/Depannage-HP-8120e.ps1 -OutFile Depannage-HP-8120e.ps1 -UseBasicParsing
(Get-FileHash .\Depannage-HP-8120e.ps1).Hash -eq '<empreinte affichée sur la page>'   # doit afficher True
Unblock-File .\Depannage-HP-8120e.ps1
Set-ExecutionPolicy -Scope Process Bypass
```

Les versions précédentes sont dans les [Releases](https://github.com/rsauget/depannage/releases).

## Faire intervenir quelqu'un à distance (facultatif)

Pour qu'une personne prenne la main à distance, y compris sur PowerShell en administrateur, utilise **AnyDesk sans installation** :

1. Télécharge [AnyDesk.exe](https://download.anydesk.com/AnyDesk.exe) depuis le site officiel (ou passe par la [page de téléchargement](https://anydesk.com/fr/downloads/windows)).
2. Lance-le sans l'installer, puis communique le numéro affiché à la personne qui t'aide.
3. Quand sa demande de connexion arrive, vérifie que c'est bien elle, puis clique sur le grand bouton **« Accepter »** précédé de l'icône bouclier de Windows. La session aura les droits administrateur. Valide la fenêtre de Windows qui suit.
4. À la fin, ferme AnyDesk : rien ne reste installé.

N'accepte une connexion que de quelqu'un que tu connais et que tu as contacté toi-même : AnyDesk est très utilisé par les escrocs au faux support technique. La version gratuite est réservée à l'usage privé.

Pourquoi pas Chrome Remote Desktop ou TeamViewer : par défaut, le premier ne laisse pas la personne qui aide piloter les fenêtres administrateur, et le module sans installation du second ne démarre pas avec les droits administrateur.

## Utiliser

Ordre conseillé, en s'arrêtant dès que l'impression refonctionne :

| Étape | Commande | Modifie le PC ? |
|---|---|---|
| 0. Voir les imprimantes du réseau | `.\Depannage-HP-8120e.ps1 -Detecter` | Non |
| 1. Diagnostic | `.\Depannage-HP-8120e.ps1` | Active le journal d'impression ; active l'audit du pare-feu le temps de la page de test, puis le restaure |
| 2. Comparer avec un PC qui imprime | sur le PC qui marche : `-Exporter` ; sur le PC en panne : `-Importer <zip>` | Non tant que tu ne confirmes pas l'application |
| 3. Nettoyage | `.\Depannage-HP-8120e.ps1 -Nettoyer` puis **redémarrage** | Oui : point de restauration, puis suppression du logiciel, des files, ports et pilotes HP (avec confirmation) |
| 4a. Réinstallation | `.\Depannage-HP-8120e.ps1 -Installer` | Oui : pilote HP officiel, file sur port TCP/IP |
| 4b. ou copie d'un PC qui imprime | `.\Depannage-HP-8120e.ps1 -Importer <zip>` | Oui : pilote et configuration du PC de référence |
| 5. Si rien n'y fait | `.\Depannage-HP-8120e.ps1 -ReparerWindows` (15-30 min) | Oui : DISM + SFC |

Chaque lancement enregistre un **rapport sur le Bureau** (`depannage-imprimante-*.txt`).

### Options

| Option | Effet |
|---|---|
| `-IP 192.168.1.50` | Adresse de l'imprimante (sinon détectée automatiquement) |
| `-NomHote HP1A2B3C` | Port sur le nom de l'imprimante au lieu de son IP : il la suit si la box lui donne une autre adresse |
| `-Filtre 'Universal'` | Cible un autre pilote, par exemple le pilote universel HP |
| `-SansTest` | Diagnostic sans page de test |
| `-Installeur <chemin>` | Installeur HP déjà téléchargé |
| `-Dossier <chemin>` | Dossier de destination de l'export |

Codes de sortie : `0` OK, `1` arrêt sur erreur (le message dit pourquoi), `2` terminé avec des alertes.

## Ce que le diagnostic vérifie

- **Windows et spouleur** : redémarrage en attente, état du spouleur, fichiers orphelins, droits, composants tiers (moniteurs de port, processeurs d'impression).
- **File, port, pilote** : type de port (WSD ou TCP/IP), version et type de pilote (v3/v4), packages en double, comparaison avec les files qui fonctionnent.
- **Réseau** : détection de l'imprimante par le port 9100, WSD et mDNS/Bonjour ; vérification du modèle ; ports 9100, 631 et 80 ; VPN.
- **Sécurité** : antivirus et pare-feu déclarés, outils tiers connus, règles de pare-feu, Defender (ASR, accès contrôlé aux dossiers), protections des processus du spouleur, blocages journalisés (Defender, intégrité du code, AppLocker, pare-feu).
- **Page de test** : séquence d'événements du spouleur interprétée (job créé, rendu, envoyé ou jeté) et blocages de sécurité survenus pendant l'impression.

## Limites connues

- Un antivirus tiers peut bloquer sans rien écrire dans les journaux Windows : le script signale sa présence, mais seul un essai avec son module pare-feu/HIPS désactivé le confirme.
- Un port WSD n'est pas recréé : il est remplacé volontairement par un port TCP/IP, plus fiable.
- La lecture du modèle via la page web de l'imprimante n'a pas été vérifiée sur tous les firmwares HP ; à défaut, le script demande l'IP.

## Développement

```powershell
Invoke-Pester .\Depannage-HP-8120e.Tests.ps1      # Pester 5
Invoke-ScriptAnalyzer . -Settings ..\PSScriptAnalyzerSettings.psd1
```

Les tests couvrent la logique pure (interprétation des journaux, réseau, empreintes, comparaisons, décodage mDNS/WSD, gestion des erreurs). Les parties qui agissent sur Windows sont validées par l'essai réel de l'intégration continue.
