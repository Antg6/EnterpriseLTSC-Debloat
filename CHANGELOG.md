# Journal des modifications

Toutes les modifications notables de ce projet sont documentées dans ce fichier.

Le format s'inspire de [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) et le projet suit le [versionnage sémantique](https://semver.org/lang/fr/).

## [1.1.0] - 2026-12-27

### Ajouté

- **Garde-fous de sécurité** : invariants vérifiés avant toute action (y compris en `-DryRun`) sur les applications, services, opérations de registre et tâches planifiées. Toute cible protégée (Defender, Windows Update, pare-feu, BITS, WpnService, Edge Update, SysMain, imprimante, runtimes Appx, Edge/WebView2, tâches de maintenance) interrompt le script.
- Protections explicites dans les fonctions d'exécution : applications, services, tâches et opérations de registre protégés sont ignorés avec un avertissement même si le plan venait à contenir une entrée interdite.
- Nouvelles tâches planifiées désactivées : `MareBackup`, `PcaPatchDbTask`, `SdbinstMergeDbTask`, `Device`, `Device User`, `WindowsActionDialog`, `CloudExperienceHost\CreateObjectTask`, `Shell\CreateObjectTask`, `Flighting\OneSettings\RefreshCache`, `UsageDataReporting`, `UsageDataFlushing`, `UsageDataReceiver`, `GovernedFeatureUsageProcessing`.
- Nouveaux réglages de registre : `DisableOneSettingsDownloads=1`, blocage de l'entrée « Ask Copilot » du menu contextuel (`Shell Extensions\Blocked`), `BingSearchEnabled=0`, `CortanaConsent=0`, `ShowCortanaButton=0`, `IsDynamicSearchBoxEnabled=0`, `HideRecommendedPersonalizedSites=1` (HKLM et HKCU).
- `NoUseStoreOpenWith=1` (HKLM et HKCU) lorsque le Microsoft Store est retiré, pour masquer « Rechercher des applications dans le Microsoft Store » dans le menu « Ouvrir avec ».
- Stratégies `CloudContent` de portée utilisateur complétées sous HKCU : `DisableSpotlightCollectionOnDesktop`, `DisableWindowsSpotlightOnSettings`, `DisableWindowsSpotlightOnActionCenter`, `DisableWindowsSpotlightWindowsWelcomeExperience`, `DisableThirdPartySuggestions`, `DisableTailoredExperiencesWithDiagnosticData`.
- Journal détaillé du plan complet (applications, services, tâches, opérations registre) dans le fichier de log de chaque exécution réelle.
- Gestion d'une ruche `HKU\_EnterpriseDebloatDefault` résiduelle d'une exécution interrompue, et déchargement du profil par défaut avec 3 tentatives ; l'état est reporté dans le résumé final.
- **Tests automatisés** : harnais PowerShell 5.1 autonome `tests/Test-DebloatScript.ps1` (41 tests : structure, BOM, aide, garde dot-source, fonctions pures, protection des composants, invariants, contenu du plan, registre sur clé temporaire, opération interdite ignorée, 9 scénarios `-DryRun` en processus enfant avec système, services, tâches planifiées et inventaire Appx simulés, donc indépendants de l'hôte).
- Configuration `PSScriptAnalyzerSettings.psd1` avec exclusions justifiées ; analyse PSScriptAnalyzer sans aucun avertissement.
- Workflow GitHub Actions enrichi : `actions/checkout@v7`, analyse PSScriptAnalyzer, tests automatisés avec résumé dans le job et annotations d'échec, et scénarios `-DryRun`.

### Modifié

- Le script est structuré autour de fonctions testables et d'un point d'entrée unique `Invoke-EnterpriseLTSCDebloat`, avec une garde dot-source pour permettre les tests sans exécuter le programme principal.
- Fonctions internes renommées pour respecter les règles de nommage PowerShell (`Initialize-RegistryPlan`, `Add-RegValueSet`, `Add-RegValueDeletion`, `Write-RegValueOnPath`, `Clear-RegValueOnPath`, `Add-ServiceOperation`, `Invoke-ServiceChange`, `Disable-TelemetryTask`, `Get-PresentTargetApp`, `Remove-TargetApp`, `Assert-SafetyInvariant`, `Write-DebloatPlan`).
- La liste des applications cibles, des motifs `-KeepApps`, des services disponibles et des options est désormais construite par des fonctions dédiées (`ConvertTo-KeepPatternList`, `Test-IsStoreKept`, `Get-TargetAppList`).
- Les réglages `-PerformanceVisuals` sont isolés dans leur propre bloc du plan registre.
- Documentation (README, options, fonctionnement, restauration, contribution, sécurité) actualisée pour la version 1.1.0.

### Corrigé

- `ShouldPrelaunchFileExplorer=0` n'est appliqué qu'avec `-PerformanceVisuals` (il l'était auparavant par défaut).
- Les stratégies `CloudContent` de portée utilisateur (`DisableWindowsSpotlightFeatures`, `DisableThirdPartySuggestions`, `DisableTailoredExperiencesWithDiagnosticData`) sont appliquées sous HKCU et non plus sous HKLM.
- `HideRecommendedPersonalizedSites=1` est appliqué à la fois par stratégie machine (HKLM) et utilisateur (HKCU).
- Les valeurs `HKCU\...\Search` et `SearchSettings` de désactivation de Bing/Cortana et de la boîte de recherche dynamique sont bien présentes dans le plan.
- Un bloc `catch` vide dans l'énumération des tâches en `-DryRun` écrit désormais le détail dans le journal.
- `Invoke-RegistryPlan` ignore désormais elle-même toute opération interdite (avec avertissement), en complément du contrôle global des invariants.

### Sécurité

- Les valeurs de registre interdites (`DisableAntiSpyware`, `DisableRealtimeMonitoring`, `EnableFirewall`, `NoAutoUpdate`, etc.), les clés Defender/pare-feu/Windows Update/BITS et les clés `Services` des services protégés sont bloquées par invariant.
- Les tâches de déploiement et de protection des mises à jour (`ReconcileFeatures`, `ReconcileConfigs`, `SafeguardsReconciliation`) restent volontairement actives.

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
