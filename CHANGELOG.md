# Journal des modifications

Toutes les modifications notables de ce projet sont documentées dans ce fichier.

Le format s'inspire de [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) et le projet suit le [versionnage sémantique](https://semver.org/lang/fr/).

## [1.0.0] - 2026-12-27

### Ajouté

- Script PowerShell 5.1 autonome `Invoke-EnterpriseLTSCDebloat.ps1` pour Windows 11 Enterprise, Enterprise LTSC, IoT Enterprise LTSC et Education.
- Retrait des applications grand public, IA, jeux/Xbox, communication et Office Hub, pour les paquets installés et provisionnés.
- Retrait par défaut du Microsoft Store et de `StorePurchaseApp`, avec option `-KeepStore`.
- Désinstallation de OneDrive sans suppression des fichiers personnels, avec option `-KeepOneDrive`.
- Stratégies de registre de type LTSC : télémétrie, publicités et suggestions, Copilot/Recall/Click to Do, recherche web, localisation, widgets, Game DVR, Delivery Optimization sans partage pair-à-pair, WPBT, Edge, Explorateur.
- Application des réglages utilisateur au compte courant et au profil par défaut.
- Désactivation ciblée de services et de tâches planifiées de télémétrie.
- Modes `-DryRun`, `-Force`, `-SkipRestorePoint`, `-KeepApps`, `-RemoveEssentials` et `-PerformanceVisuals`.
- Point de restauration système, sauvegarde du registre, copie du profil par défaut, journalisation et résumé final.
- Protection intégrée des runtimes `Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*` et `Microsoft.WindowsAppRuntime.CBS*`.
- Documentation : README, options, fonctionnement, restauration, contribution et sécurité.
- Workflow GitHub Actions de validation de la syntaxe, de l'encodage UTF-8 avec BOM et de l'aide intégrée.
- Modèles de ticket et de pull request GitHub.

### Corrigé

- Extraction du nom de base des paquets provisionnés au format `Nom_Version_Architecture_~_Éditeur`.
- Emplacement de `AllowCopilotRuntime` : clé utilisateur `HKCU\Software\Microsoft\Windows\CurrentVersion\WindowsCopilot`.
- Refus explicite de PowerShell 7 (`pwsh`) pour garantir la fiabilité des commandes Appx.
- Refus de PowerShell 32 bits en exécution réelle pour éviter les redirections de registre.
- Liste des tâches désactivées enregistrée dans la sauvegarde pour permettre leur réactivation.
