# EnterpriseLTSC-Debloat

Script PowerShell autonome pour **Windows 11 Enterprise, Enterprise LTSC, IoT Enterprise LTSC et Education**. Il retire les applications grand public, les fonctions IA/publicitaires et une partie de la télémétrie, puis applique une configuration aussi proche que possible de **Windows 11 IoT Enterprise LTSC**, sans désactiver les composants de sécurité ni Windows Update.

> **Projet communautaire non officiel**, sans affiliation avec Microsoft.
> Testez toujours le script dans une machine virtuelle ou sur un poste de test avant de l'utiliser en production.

> **Microsoft Store :** son retrait est proposé par défaut (catégorie Store), comme sur IoT Enterprise LTSC. Ajoutez `-KeepStore` si vous souhaitez le conserver sans question.

> **Mode interactif :** sans `-Force`, le script demande votre accord pour chaque catégorie de modifications (14 proposées par défaut) en expliquant brièvement ce que chacune apporte. Un récapitulatif puis une confirmation finale `OUI` sont demandés avant toute modification.

[![Validation PowerShell](https://github.com/Antg6/EnterpriseLTSC-Debloat/actions/workflows/validation.yml/badge.svg)](https://github.com/Antg6/EnterpriseLTSC-Debloat/actions/workflows/validation.yml)

## Sommaire

- [Points clés](#points-clés)
- [Prérequis](#prérequis)
- [Démarrage rapide](#démarrage-rapide)
- [Options](#options)
- [Ce qui est conservé](#ce-qui-est-conservé)
- [Sauvegarde et restauration](#sauvegarde-et-restauration)
- [Structure du projet](#structure-du-projet)
- [Validation](#validation)
- [Limites et avertissements](#limites-et-avertissements)
- [Contribution et licence](#contribution-et-licence)

## Points clés

- **Mode interactif :** sans `-Force`, chaque catégorie de modifications (16 catégories possibles, 14 proposées par défaut, les catégories vides étant omises) est soumise à votre accord avec une brève explication de son apport : `O` (oui), `N` (non), `A` (tout accepter), `R` (tout refuser), `?` (détails) ; Entrée seule = Non. Un récapitulatif puis une confirmation finale `OUI` précèdent toute modification ; si aucune catégorie n'est acceptée, le script s'arrête sans rien modifier. `-Force` accepte tout sans question et `-DryRun` affiche les catégories et leur apport sans rien demander.
- **Applications :** retire les paquets installés et provisionnés de 59 applications grand public (jeux/Xbox, communication, Office Hub, Copilot/IA, Widgets, Dev Home, Feedback Hub, etc.), du Microsoft Store et de `StorePurchaseApp` ; 11 accessoires Windows peuvent être ajoutés avec `-RemoveEssentials`.
- **Registre :** 178 réglages de type LTSC (189 opérations avec les 11 services) : télémétrie (dont OneSettings et l'assistant de compatibilité PCA), publicités et suggestions (dont l'écran de verrouillage tournant), vie privée (identifiant publicitaire, historique d'activité, presse-papiers, saisie et dictée en ligne, applications en arrière-plan), Copilot/Recall/Click to Do et IA de Paint/Bloc-notes, recherche web/Cortana, localisation, widgets (tableau et écran de verrouillage), Game DVR, Delivery Optimization sans partage pair-à-pair, WPBT, assistance à distance, Edge (32 stratégies) et Explorateur.
- **Profil par défaut :** les réglages utilisateur sont appliqués au compte courant **et** au profil `C:\Users\Default`.
- **Services et tâches :** configure de façon ciblée 11 services (8 désactivés, 3 en manuel) et 32 tâches planifiées de télémétrie, de collecte et de compatibilité.
- **OneDrive :** désinstalle OneDrive, nettoie ses tâches planifiées et bloque la synchronisation, **sans supprimer les fichiers personnels** (catégorie OneDrive, ou conservé avec `-KeepOneDrive`).
- **Sécurité et confort :** ne désactive ni Defender, ni Windows Update, ni le pare-feu, ni BITS, ni WpnService, ni Edge Update, ni SysMain, ni l'imprimante ; ne coupe ni la recherche locale et l'indexation, ni l'audio, ni le réseau, ni le plan d'alimentation ; ne retire pas Edge, WebView2 ou les runtimes Appx.
- **Garde-fous :** des invariants de sécurité vérifient le plan candidat **puis** le plan retenu après vos choix (même en `-DryRun`) et interrompent le script si une cible protégée est détectée ; chaque fonction d'exécution applique aussi ses propres protections.
- **Sauvegardes :** point de restauration système (si possible), export du registre avant modification, copie du profil par défaut, journalisation détaillée du plan et des choix, résumé final.
- **Tests :** harnais autonome `tests/Test-DebloatScript.ps1` (55 tests, dont 9 scénarios `-DryRun` et 4 scénarios interactifs à réponses simulées en processus enfant avec environnement simulé, exécutés aussi sur runner Windows Server) et analyse PSScriptAnalyzer sans avertissement.

## Prérequis

| Élément | Exigence |
|---|---|
| Système | Windows 11, build 22000 ou supérieur |
| Éditions | Enterprise, Enterprise LTSC, IoT Enterprise LTSC, Education (et variantes `N`) |
| PowerShell | **Windows PowerShell 5.1 64 bits** (`powershell.exe`) — PowerShell 7 / `pwsh` est refusé |
| Droits | Administrateur pour une exécution réelle ; `-DryRun` fonctionne sans élévation (inventaire partiel) |
| Réseau | Non requis pour le script ; Internet peut être utile pour réinstaller des applications ensuite |

Le script doit être lancé depuis votre propre compte, dans une console PowerShell élevée.

## Démarrage rapide

```powershell
# Récupérer le dépôt
git clone https://github.com/Antg6/EnterpriseLTSC-Debloat.git
Set-Location -LiteralPath .\EnterpriseLTSC-Debloat

# 1. Simuler, sans rien modifier
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun

# 2. Exécuter réellement (choix par catégorie, récapitulatif puis confirmation finale)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1

# 3. Exemple : conserver Store et OneDrive, tout accepter sans aucune question
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore -KeepOneDrive -Force
```

> La commande `powershell.exe -File` permet de contourner une stratégie d'exécution restrictive. N'utilisez pas `pwsh` : les commandes Appx ne sont pas fiables sous PowerShell 7.

Après l'exécution, **déconnectez-vous et reconnectez-vous**, ou redémarrez, pour appliquer complètement les réglages du menu Démarrer et de la barre des tâches.

## Options

| Option | Description |
|---|---|
| `-DryRun` | Affiche le plan complet et les catégories avec leur apport, sans poser de question ni modifier le système. |
| `-KeepStore` | Ne propose pas la catégorie Store : conserve le Microsoft Store et `StorePurchaseApp`. |
| `-KeepOneDrive` | Ne propose pas la catégorie OneDrive : conserve OneDrive et n'applique pas les stratégies de blocage. |
| `-KeepApps 'A,B'` | Noms de paquets ou motifs (`*`) à ne jamais retirer ; un motif couvrant `Microsoft.WindowsStore` conserve aussi `StorePurchaseApp`. |
| `-RemoveEssentials` | Propose la catégorie Accessoires : retire aussi les 11 accessoires conservés par défaut. |
| `-PerformanceVisuals` | Propose la catégorie Effets visuels : transparence, animations, délai des menus et préchargement de l'Explorateur. |
| `-SkipRestorePoint` | N'essaie pas de créer un point de restauration. |
| `-Force` | Accepte toutes les catégories proposées sans question (récapitulatif et confirmation finale ignorés). |

Exemples supplémentaires :

```powershell
# Conserver des applications précises
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepApps 'Microsoft.ZuneMusic,Microsoft.WindowsNotepad'

# Retirer les accessoires et alléger les effets visuels
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -RemoveEssentials -PerformanceVisuals

# Ne pas tenter de point de restauration
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -SkipRestorePoint

# Afficher l'aide intégrée
powershell.exe -NoProfile -Command "Get-Help '.\Invoke-EnterpriseLTSCDebloat.ps1' -Full"
```

Documentation détaillée : [docs/OPTIONS.md](docs/OPTIONS.md).

## Ce qui est conservé

- **Sécurité et maintenance :** Defender, Windows Update, pare-feu Windows, BITS, WpnService (notifications Push), Edge Update, SysMain, imprimante.
- **Système :** recherche locale et indexation (`WSearch`), audio, réseau et partage de fichiers, sessions et comptes, plan d'alimentation.
- **Navigateur :** Microsoft Edge et WebView2.
- **Accessoires Windows :** Terminal, Bloc-notes, Paint, Photos, Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal, Lecteur multimédia — sauf si la catégorie Accessoires est acceptée (proposée avec `-RemoveEssentials`).
- **Runtimes Appx :** `Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*`. Ils sont protégés dans le code et ne peuvent pas être ciblés par les listes de suppression.
- **Applications tierces :** toute application absente de la liste de débloatage n'est pas touchée.
- **Fichiers personnels :** aucun fichier utilisateur n'est supprimé, y compris dans le dossier OneDrive.

## Sauvegarde et restauration

| Élément | Emplacement |
|---|---|
| Journal | `C:\ProgramData\EnterpriseLTSC-Debloat\Logs\debloat-<horodatage>.log` |
| Sauvegarde | `C:\ProgramData\EnterpriseLTSC-Debloat\Backup\<horodatage>\` |

La sauvegarde contient les exports `.reg` des clés avant modification, `manifest.txt`, `cles-creees.txt`, `taches-desactivees.txt`, `NTUSER.DAT.default.bak` et `LISEZ-MOI.txt`.

Procédure détaillée : [docs/RESTAURATION.md](docs/RESTAURATION.md).

## Structure du projet

```text
EnterpriseLTSC-Debloat/
├─ .github/
│  ├─ ISSUE_TEMPLATE/         # Modèles de ticket GitHub
│  ├─ workflows/validation.yml # Intégration continue (PSScriptAnalyzer + tests + DryRun)
│  └─ pull_request_template.md
├─ docs/
│  ├─ FONCTIONNEMENT.md       # Détail des actions du script
│  ├─ OPTIONS.md              # Options et exemples
│  └─ RESTAURATION.md         # Retour arrière
├─ tests/
│  └─ Test-DebloatScript.ps1  # Harnais de tests autonome (PowerShell 5.1)
├─ .editorconfig
├─ .gitattributes
├─ .gitignore
├─ CHANGELOG.md
├─ CONTRIBUTING.md
├─ Invoke-EnterpriseLTSCDebloat.ps1
├─ LICENSE
├─ PSScriptAnalyzerSettings.psd1
├─ README.md
└─ SECURITY.md
```

## Validation

La validation peut être refaite localement avec Windows PowerShell 5.1 :

```powershell
# 1. Tests automatisés (structure, BOM, aide, garde dot-source, invariants, plan, consentement, DryRun et scénarios interactifs simulés)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DebloatScript.ps1

# 2. Simulation directe sur la machine cible
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun

# 3. Analyse statique (optionnel : nécessite le module PSScriptAnalyzer)
Invoke-ScriptAnalyzer -Path .\Invoke-EnterpriseLTSCDebloat.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-ScriptAnalyzer -Path .\tests\Test-DebloatScript.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
```

Le harnais de tests simule Windows 11 Enterprise dans un processus enfant pour exécuter les scénarios `-DryRun` (`défaut`, `-KeepStore`, `-KeepApps`, `-RemoveEssentials`, `-PerformanceVisuals`, `-KeepOneDrive`, combinaisons) et le mode interactif (réponses simulées : `?`, `O`, `N`, `A`, `R`, confirmation finale) sans modifier le système. Il vérifie également que le plan par défaut comporte 14 catégories, 61 applications ciblées, 189 opérations de registre sur 72 clés (dont 11 services) et 32 tâches planifiées, et qu'aucun composant protégé n'est ciblé.

Le workflow GitHub Actions `.github/workflows/validation.yml` exécute automatiquement PSScriptAnalyzer, les tests automatisés et les scénarios `-DryRun` à chaque `push` et `pull request`.

## Limites et avertissements

- Le script **ne transforme pas** une édition Enterprise en édition IoT Enterprise LTSC et **ne modifie pas la licence Windows**.
- L'exécution réelle nécessite les droits administrateur et modifie le registre, des services, des tâches planifiées et des paquets d'applications.
- Une politique de groupe d'entreprise ou un outil de gestion (Intune, GPO) peut réappliquer certains réglages.
- Le point de restauration peut échouer si la protection système est désactivée ou si un point a déjà été créé récemment ; le script continua après avertissement.
- Le Microsoft Store peut être réinstallé avec `wsreset -i`. Les applications retirées peuvent être réinstallées depuis le Store, `winget` (App Installer est conservé) ou un paquet MSIX.
- Testez d'abord avec `-DryRun` sur la machine cible.

## Contribution et licence

Les contributions sont bienvenues : consultez [CONTRIBUTING.md](CONTRIBUTING.md) et [SECURITY.md](SECURITY.md). Le projet est distribué sous licence [MIT](LICENSE).
