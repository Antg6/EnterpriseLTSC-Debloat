# Journal des modifications

Toutes les modifications notables de ce projet sont documentées dans ce fichier.

Le format s'inspire de [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) et le projet suit le [versionnage sémantique](https://semver.org/lang/fr/).

## [1.2.0] - 2026-12-27

### Ajouté

- **Mode interactif par défaut (sans `-Force`)** : le script demande votre accord pour **chaque catégorie de modifications** en expliquant brièvement ce qu'elle apporte. Réponses : `O` (oui), `N` (non), `A` (tout accepter), `R` (tout refuser), `?` (affiche le détail — applications, registre, services, tâches — puis repose la question) ; Entrée seule = Non ; toute réponse inconnue repose la question. Un récapitulatif des catégories acceptées et refusées, puis une confirmation finale `OUI` (toute autre réponse annule), précèdent toute modification. Si aucune catégorie n'est acceptée, le script s'arrête avec le code `0` sans rien modifier.
- **Catalogue de catégories** : Applications grand public, Microsoft Store, Accessoires Windows, OneDrive, Télémétrie et diagnostics, Publicités et suggestions, Vie privée, IA/Copilot/Recall, Recherche et localisation, Widgets et jeux, Microsoft Edge, Explorateur/Démarrer/barre des tâches, Système/firmware/mises à jour, Services en arrière-plan, Tâches planifiées et Effets visuels (performance). 14 catégories sont proposées par défaut ; Accessoires n'est proposée qu'avec `-RemoveEssentials`, Effets visuels qu'avec `-PerformanceVisuals`, Store et OneDrive sont omises avec `-KeepStore`/`-KeepOneDrive`, et toute catégorie vide est omise.
- `-DryRun` affiche désormais les catégories avec leur apport et leur effet, ainsi que les compteurs du plan candidat, sans poser de question ni rien modifier.
- Nouveaux réglages de registre : `DisablePCA=1` (assistant de compatibilité, AppCompat), `RotatingLockScreenEnabled=0` (écran de verrouillage tournant), `AllowClipboardHistory=0` et `AllowCrossDeviceClipboard=0` (historique et presse-papiers inter-appareils), `DisableWidgetsBoard=1` et `DisableWidgetsOnLockScreen=1` (tableau Widgets et widgets sur l'écran de verrouillage), `AddressBarTrendingSuggestEnabled=0` et `VisualSearchEnabled=0` (Edge), `fAllowToGetHelp=0` et `fAllowUnsolicited=0` (assistance à distance, sans affecter le Bureau à distance).
- Nouveaux services configurés en démarrage manuel (`Start=3`) : `DPS` (stratégie de diagnostic) et `PcaSvc` (assistant de compatibilité), soit **11 services** (8 désactivés, 3 en manuel).
- Nouvelles tâches planifiées désactivées : `Flighting\FeatureConfig\BootstrapUsageDataReporting`, `Windows Media Sharing\UpdateLibrary`, `Speech\SpeechModelDownloadTask` et `PerfTrack\BackgroundConfigSurveyor`, soit **32 tâches**.
- Protections étendues : services `WSearch`, `Dnscache`, `Dhcp`, `nsi`, `LanmanWorkstation`, `ProfSvc`, `SamSs`, `KeyIso`, `AudioSrv`, `AudioEndpointBuilder` (recherche locale, réseau, sessions, comptes, audio) ; dossiers de tâches `\Microsoft\Windows\Sysmain\*` et `\Microsoft\Windows\Windows Search\*` ; application `Microsoft.Windows.SecHealthUI*`.
- **Tests** : 4 scénarios interactifs simulés en processus enfant (`?` puis `N`, `A` puis annulation, `R`, `O`/`N`/Entrée), portant le harnais à **55 tests**.

### Modifié

- `-Force` accepte toutes les catégories proposées sans aucune question (récapitulatif et confirmation finale ignorés). Sans `-Force`, toute réponse finale autre que `OUI` (`O`, `Y` ou `YES` également acceptés, sans distinction de casse) annule l'exécution.
- Le plan candidat est construit puis contrôlé par les invariants, filtré selon les catégories acceptées, et **recontrôlé** par les invariants avant la confirmation finale et l'exécution.
- Les étapes sans contenu retenu sont ignorées : sauvegarde du registre s'il n'y a aucune opération, services, tâches et applications. OneDrive n'est désinstallé et bloqué que si `-KeepOneDrive` n'est pas demandé **et** que la catégorie OneDrive est acceptée.
- Le journal détaillé enregistre les décisions par catégorie (acceptée/refusée et raison : choix explicite, tout accepter, tout refuser, `-Force`), les catégories acceptées et refusées, et le plan retenu.
- Fonctions internes renommées pour respecter `PSUseSingularNouns` : `Get-ConsentCategoryList`, `Get-ConsentCategoryDetail`, `Resolve-ConsentDecision`.
- Documentation (README, options, fonctionnement, restauration, contribution) actualisée pour la version 1.2.0.

### Corrigé

- `Get-PresentTargetApp` en `-DryRun` : la fonction accepte désormais le plan candidat via `-TargetApps` (auparavant, la variable globale vide filtrait toutes les applications et « Présentes maintenant » n'affichait rien).
- Compatibilité Windows PowerShell 5.1 : les listes génériques sont converties en tableaux avec `.ToArray()` au lieu de `@($liste)` (le transtypage ne déballait pas correctement `List[object]`/`List[string]`).

### Sécurité

- Les nouveaux services protégés (`WSearch`, `Dnscache`, `Dhcp`, `nsi`, `LanmanWorkstation`, `ProfSvc`, `SamSs`, `KeyIso`, `AudioSrv`, `AudioEndpointBuilder`), les tâches SysMain/Windows Search et `SecHealthUI` sont couverts par les invariants et les protections d'exécution.
- Aucune régression : Defender, Windows Update, pare-feu, BITS, WpnService, Edge Update, SysMain, imprimante, recherche locale/indexation, audio, réseau et plan d'alimentation ne sont jamais désactivés ; Edge, WebView2 et les runtimes Appx ne sont jamais retirés ; aucun fichier personnel n'est supprimé.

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
