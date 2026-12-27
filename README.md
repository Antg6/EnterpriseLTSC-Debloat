# EnterpriseLTSC-Debloat

Script PowerShell autonome pour **Windows 11 Enterprise, Enterprise LTSC, IoT Enterprise LTSC et Education**. Il retire les applications grand public, les fonctions IA/publicitaires et une partie de la télémétrie, puis applique une configuration aussi proche que possible de **Windows 11 IoT Enterprise LTSC**, sans désactiver les composants de sécurité ni Windows Update.

> **Projet communautaire non officiel**, sans affiliation avec Microsoft.
> Testez toujours le script dans une machine virtuelle ou sur un poste de test avant de l'utiliser en production.

> **Microsoft Store :** il est retiré par défaut, comme sur IoT Enterprise LTSC. Ajoutez `-KeepStore` si vous souhaitez le conserver.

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

- **Applications :** retire les paquets installés et provisionnés des applications grand public, jeux/Xbox, communication, Office Hub, Copilot/IA, Widgets, DevHome, Feedback Hub, etc.
- **Registre :** applique des stratégies de type LTSC pour la télémétrie (dont le téléchargement OneSettings), les publicités et suggestions, Copilot/Recall/Click to Do, la recherche web/Cortana, la localisation, les widgets, Game DVR, Delivery Optimization sans partage pair-à-pair, WPBT, Edge et l'Explorateur.
- **Profil par défaut :** les réglages utilisateur sont appliqués au compte courant **et** au profil `C:\Users\Default`.
- **Services et tâches :** désactive de façon ciblée les services et tâches de télémétrie, de feedback et de cartes (28 tâches planifiées, dont `Device Information` et `Flighting`).
- **OneDrive :** désinstalle OneDrive, nettoie ses tâches planifiées et bloque la synchronisation, **sans supprimer les fichiers personnels**.
- **Sécurité :** ne désactive ni Defender, ni Windows Update, ni le pare-feu, ni BITS, ni WpnService, ni Edge Update, et ne retire pas Edge, WebView2 ou les runtimes Appx.
- **Garde-fous :** des invariants de sécurité vérifient le plan complet avant toute action (même en `-DryRun`) et interrompent le script si une cible protégée est détectée ; chaque fonction d'exécution applique aussi ses propres protections.
- **Sauvegardes :** point de restauration système (si possible), export du registre avant modification, copie du profil par défaut, journalisation détaillée du plan et résumé final.
- **Tests :** harnais autonome `tests/Test-DebloatScript.ps1` (41 tests, dont 9 scénarios `-DryRun` en processus enfant avec environnement simulé, exécutés aussi sur runner Windows Server) et analyse PSScriptAnalyzer sans avertissement.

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

# 2. Exécuter réellement (confirmation demandée)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1

# 3. Exemple : conserver Store et OneDrive, sans confirmation
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore -KeepOneDrive -Force
```

> La commande `powershell.exe -File` permet de contourner une stratégie d'exécution restrictive. N'utilisez pas `pwsh` : les commandes Appx ne sont pas fiables sous PowerShell 7.

Après l'exécution, **déconnectez-vous et reconnectez-vous**, ou redémarrez, pour appliquer complètement les réglages du menu Démarrer et de la barre des tâches.

## Options

| Option | Description |
|---|---|
| `-DryRun` | Affiche le plan complet sans modifier le système. |
| `-KeepStore` | Conserve le Microsoft Store et `StorePurchaseApp`. |
| `-KeepOneDrive` | Conserve OneDrive et n'applique pas les stratégies de blocage. |
| `-KeepApps 'A,B'` | Noms de paquets ou motifs (`*`) à ne jamais retirer ; un motif couvrant `Microsoft.WindowsStore` conserve aussi `StorePurchaseApp`. |
| `-RemoveEssentials` | Retire aussi les accessoires conservés par défaut. |
| `-PerformanceVisuals` | Désactive transparence, animations, délai des menus et préchargement de l'Explorateur. |
| `-SkipRestorePoint` | N'essaie pas de créer un point de restauration. |
| `-Force` | Supprime la question de confirmation. |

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
- **Navigateur :** Microsoft Edge et WebView2.
- **Accessoires Windows :** Terminal, Bloc-notes, Paint, Photos, Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal, Lecteur multimédia — sauf avec `-RemoveEssentials`.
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
# 1. Tests automatisés (structure, BOM, aide, garde dot-source, invariants, plan, DryRun)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DebloatScript.ps1

# 2. Simulation directe sur la machine cible
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun

# 3. Analyse statique (optionnel : nécessite le module PSScriptAnalyzer)
Invoke-ScriptAnalyzer -Path .\Invoke-EnterpriseLTSCDebloat.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-ScriptAnalyzer -Path .\tests\Test-DebloatScript.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
```

Le harnais de tests simule Windows 11 Enterprise dans un processus enfant pour exécuter les scénarios `-DryRun` (`défaut`, `-KeepStore`, `-KeepApps`, `-RemoveEssentials`, `-PerformanceVisuals`, `-KeepOneDrive`, combinaisons) sans modifier le système. Il vérifie également que le plan par défaut contient 177 opérations de registre sur 69 clés (dont 9 services), 61 applications ciblées et 28 tâches planifiées, et qu'aucun composant protégé n'est ciblé.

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
