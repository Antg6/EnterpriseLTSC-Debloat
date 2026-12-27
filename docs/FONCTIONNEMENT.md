# Fonctionnement détaillé

Le script est un fichier PowerShell 5.1 autonome. Il ne contient aucun binaire externe, aucun script d'activation et aucune modification de licence. Toutes les opérations sont journalisées dans `C:\ProgramData\EnterpriseLTSC-Debloat\Logs\debloat-<horodatage>.log`.

## Déroulement d'une exécution

1. **Contrôles préalables** : PowerShell 5.1 64 bits (Desktop), Windows 11 build 22000+, édition prise en charge, droits administrateur (sauf `-DryRun`).
2. **Construction du plan candidat** : toutes les modifications possibles sont préparées et étiquetées par catégorie — applications ciblées (Applications grand public, Store, Accessoires), opérations de registre, services à configurer, tâches planifiées à désactiver.
3. **Contrôle des invariants (plan candidat)** : le plan complet est vérifié avant toute action (y compris en `-DryRun`). Si une cible protégée est détectée, le script s'arrête immédiatement avec le code de sortie `1`.
4. **Catégories proposées** : `Get-ConsentCategoryList` détermine les catégories non vides à soumettre (16 catégories possibles, 14 proposées par défaut ; Accessoires seulement avec `-RemoveEssentials`, Effets visuels seulement avec `-PerformanceVisuals`, Store omis avec `-KeepStore`, OneDrive omis avec `-KeepOneDrive`, catégorie vide omise).
5. **Simulation (`-DryRun`)** : les catégories sont affichées avec leur effet résumé et leur apport, puis le plan détaillé (applications ciblées et présentes, registre, services, tâches, OneDrive) ; le script s'arrête avec le code `0` sans rien modifier.
6. **Consentement par catégorie** (exécution réelle sans `-Force`) : pour chaque catégorie, le script affiche son titre, son effet et son apport, puis demande `O` (oui), `N` (non), `A` (tout accepter), `R` (tout refuser) ou `?` (détails) ; Entrée seule = Non, une réponse inconnue repose la question, `?` affiche le détail (contenu, applications, opérations de registre et clés, services, tâches) puis repose la question. Avec `-Force`, toutes les catégories sont acceptées sans question.
7. **Aucune catégorie acceptée** : si vous refusez tout, le script affiche « Aucune catégorie acceptée : aucune modification ne sera effectuée. » et s'arrête avec le code `0`.
8. **Filtrage du plan** : `Get-FilteredDebloatPlan` ne conserve que les applications, opérations de registre, services et tâches des catégories acceptées. Les étapes dont le contenu retenu est vide sont ignorées.
9. **Contrôle des invariants (plan retenu)** : le plan filtré est recontrôlé avant la confirmation finale et l'exécution.
10. **Récapitulatif et confirmation finale** (sauf `-Force`) : le script liste les catégories acceptées (`[x]`) et refusées (`[ ]`), les compteurs d'applications, de réglages, de services et de tâches, le sort de OneDrive et la sauvegarde prévue, puis demande de taper `OUI` (`O`, `Y` ou `YES` également acceptés, sans distinction de casse). Toute autre réponse annule l'opération sans aucune modification, avec le code `0`.
11. **Dossiers de travail et journal** : création de `C:\ProgramData\EnterpriseLTSC-Debloat\Logs` et `Backup\<horodatage>`, journalisation des options, des décisions par catégorie (acceptée/refusée et raison : choix explicite, tout accepter, tout refuser, `-Force`), des catégories acceptées et refusées, puis écriture du plan retenu détaillé (`Write-DebloatPlan`).
12. **Point de restauration** : tentative via `Checkpoint-Computer`, puis activation de la protection système si nécessaire et seconde tentative, sauf avec `-SkipRestorePoint`.
13. **Sauvegarde** : export des clés de registre avant modification (s'il y a des opérations de registre retenues), liste des clés absentes, copie de `C:\Users\Default\NTUSER.DAT` (si des réglages HKCU sont retenus) et génération de `LISEZ-MOI.txt`.
14. **Registre** : application des opérations HKLM, HKCU et profil par défaut (dans la ruche `HKU\_EnterpriseDebloatDefault`).
15. **Services et tâches** : configuration des services retenus, désactivation des tâches retenues et écriture de `taches-desactivees.txt`.
16. **Applications** : retrait des paquets installés et provisionnés des catégories d'applications acceptées.
17. **OneDrive** : désinstallation et blocage uniquement si `-KeepOneDrive` n'est pas demandé **et** que la catégorie OneDrive est acceptée.
18. **Résumé** : nombre d'applications retirées, échecs, état du profil par défaut, avertissements et erreurs, chemins du journal et de la sauvegarde.

Le script continue en cas d'échec d'une opération individuelle et signale le problème dans le journal et le résumé.

## Consentement par catégorie

Le catalogue (`$script:ModificationCatalog`) définit 16 catégories ordonnées ; chacune porte un identifiant, un titre, un apport (`Benefit`) et un contenu détaillé (`Content`). Chaque application, opération de registre, tâche et service porte l'identifiant de sa catégorie.

| Ordre | `Id` | Titre | Proposée par défaut |
|---|---|---|---|
| 1 | `Apps` | Applications grand public | Oui |
| 2 | `Store` | Microsoft Store | Oui (sauf `-KeepStore` ou motif `-KeepApps` couvrant le Store) |
| 3 | `Accessories` | Accessoires Windows | Non (avec `-RemoveEssentials`) |
| 4 | `OneDrive` | OneDrive | Oui (sauf `-KeepOneDrive`) |
| 5 | `Telemetry` | Télémétrie et diagnostics | Oui |
| 6 | `Ads` | Publicités et suggestions | Oui |
| 7 | `Privacy` | Vie privée | Oui |
| 8 | `AI` | IA, Copilot et Recall | Oui |
| 9 | `Search` | Recherche et localisation | Oui |
| 10 | `WidgetsGame` | Widgets et jeux | Oui |
| 11 | `Edge` | Microsoft Edge | Oui |
| 12 | `Explorer` | Explorateur, Démarrer et barre des tâches | Oui |
| 13 | `System` | Système, firmware et mises à jour | Oui |
| 14 | `Services` | Services en arrière-plan | Oui (si au moins un service ciblé est présent) |
| 15 | `Tasks` | Tâches planifiées | Oui |
| 16 | `Visuals` | Effets visuels (performance) | Non (avec `-PerformanceVisuals`) |

Fonctions associées :

- `Get-ConsentCategoryList` : construit la liste des catégories non vides à proposer, dans l'ordre du catalogue ;
- `Format-ConsentQuestion` et `Format-ConsentEffect` : mettent en forme la question, l'effet résumé (`Applications (n)`, `Registre (n)`, `Services (n)`, `Tâches (n)`) et l'apport ;
- `Get-ConsentCategoryDetail` : produit le détail affiché pour `?` (contenu, applications, opérations de registre sur `m` clés, services `désactivé`/`manuel`, tâches planifiées) ;
- `ConvertTo-ConsentAnswer` : normalise les réponses (`o`/`oui`/`y`/`yes`, `n`/`non`, `a`, `r`, `?`, Entrée = `n`) ;
- `Resolve-ConsentDecision` : déroule les questions, gère `A` (tout accepter), `R` (tout refuser), `?` (détails puis question reposée), les réponses inconnues reposées et `-Force` (aucune question) ; retourne les catégories acceptées/refusées et les décisions avec leur raison (`explicit`, `all`, `none`, `force`) ;
- `Get-FilteredDebloatPlan` : filtre applications, registre, services et tâches selon les catégories acceptées.

## Garde-fous et invariants de sécurité

Avant toute action, `Assert-SafetyInvariant` analyse le plan candidat, puis le plan retenu après filtrage, et interrompt le script si l'une des conditions suivantes est détectée :

- **Applications** : ciblage d'une application protégée ou entrée vide. Sont protégés les runtimes (`Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*`), Edge (`Microsoft.MicrosoftEdge*`), WebView2 (`Microsoft.Win32WebViewHost*`), les composants du shell et de la session (`ShellExperienceHost`, `StartMenuExperienceHost`, `Search`, `CloudExperienceHost`, `Client.CBS`, `Client.Core`, `Client.FileExp`, `AAD.BrokerPlugin`, `AccountsControl`, `LockApp`, `SecureAssessmentBrowser`), la sécurité de Windows (`Microsoft.Windows.SecHealthUI*`) et winget (`Microsoft.DesktopAppInstaller*`).
- **Services** : ciblage d'un service protégé ou type de démarrage autre que `3` (manuel) ou `4` (désactivé). Sont protégés Defender et la sécurité (`WinDefend`, `WdNisSvc`, `Sense`, `SecurityHealthService`, `wscsvc`, `webthreatdefsvc`, `webthreatdefusersvc`, `SgrmAgent`, `SgrmBroker`), le pare-feu (`mpssvc`, `MpsSvc`, `SharedAccess`), Windows Update (`wuauserv`, `UsoSvc`, `WaaSMedicSvc`, `DoSvc`, `CryptSvc`, `TrustedInstaller`), `BITS`, `WpnService`, `WpnUserService*`, `edgeupdate`, `edgeupdatem`, `SysMain`, `Spooler`, la recherche locale, le réseau et le partage (`WSearch`, `Dnscache`, `Dhcp`, `nsi`, `LanmanWorkstation`), les sessions, comptes et clés (`ProfSvc`, `SamSs`, `KeyIso`), l'audio (`AudioSrv`, `AudioEndpointBuilder`) et les services système critiques (`EventLog`, `RpcSs`, `DcomLaunch`, `Power`, `PlugPlay`, `BrokerInfrastructure`, `Schedule`, `gpsvc`).
- **Registre** : toute opération sur une clé ou valeur interdite — stratégies et clés Defender, pare-feu, Windows Update, BITS, clés `Services` des services protégés, et valeurs telles que `DisableAntiSpyware`, `DisableRealtimeMonitoring`, `EnableFirewall`, `NoAutoUpdate`, `DisableWindowsUpdateAccess`, etc.
- **Tâches planifiées** : ciblage d'une tâche des dossiers protégés (`UpdateOrchestrator`, `WindowsUpdate`, `WaaSMedic`, `Maintenance`, `Registry`, `Defrag`, `BitLocker`, `SystemRestore`, `Windows Defender`, `Sysmain`, `Windows Search`).

En complément, chaque fonction d'exécution (`Remove-TargetApp`, `Invoke-ServiceChange`, `Disable-TelemetryTask`, `Remove-OneDriveClient`, `Invoke-RegistryPlan`) revérifie les protections et ignore avec un avertissement toute entrée protégée.

## Applications

### Liste par défaut

<details>
<summary>Applications ciblées par défaut (hors <code>-KeepStore</code> et <code>-RemoveEssentials</code>)</summary>

```text
Clipchamp.Clipchamp
Microsoft.3DBuilder
Microsoft.549981C3F5F10
Microsoft.BingFinance
Microsoft.BingFoodAndDrink
Microsoft.BingHealthAndFitness
Microsoft.BingNews
Microsoft.BingSearch
Microsoft.BingSports
Microsoft.BingTranslator
Microsoft.BingTravel
Microsoft.BingWeather
Microsoft.Copilot
Microsoft.GamingApp
Microsoft.GetHelp
Microsoft.Getstarted
Microsoft.M365Companions
Microsoft.Messaging
Microsoft.Microsoft3DViewer
Microsoft.MicrosoftJournal
Microsoft.MicrosoftOfficeHub
Microsoft.MicrosoftPCManager
Microsoft.MicrosoftPowerBIForWindows
Microsoft.MicrosoftSolitaireCollection
Microsoft.MicrosoftStickyNotes
Microsoft.MixedReality.Portal
Microsoft.NetworkSpeedTest
Microsoft.Office.OneNote
Microsoft.Office.Sway
Microsoft.OneConnect
Microsoft.OutlookForWindows
Microsoft.PCManager
Microsoft.People
Microsoft.PowerAutomateDesktop
Microsoft.Print3D
Microsoft.SkypeApp
Microsoft.StartExperiencesApp
Microsoft.Teams
Microsoft.Todos
Microsoft.WidgetsPlatformRuntime
Microsoft.Windows.AIHub
Microsoft.Windows.DevHome
Microsoft.WindowsFeedbackHub
Microsoft.WindowsMaps
Microsoft.Xbox.TCUI
Microsoft.XboxApp
Microsoft.XboxGameOverlay
Microsoft.XboxGamingOverlay
Microsoft.XboxIdentityProvider
Microsoft.XboxSpeechToTextOverlay
Microsoft.ZuneVideo
MicrosoftCorporationII.MicrosoftFamily
MicrosoftCorporationII.QuickAssist
MicrosoftTeams
MicrosoftWindows.Client.WebExperience
MicrosoftWindows.CrossDevice
Microsoft.YourPhone
Microsoft.windowscommunicationsapps
MSTeams
```

S'y ajoutent, sans `-KeepStore` (catégorie Store) :

```text
Microsoft.WindowsStore
Microsoft.StorePurchaseApp
```

</details>

### Nombre d'applications ciblées

| Scénario | Applications ciblées |
|---|---|
| Par défaut (59 applications grand public + Store et `StorePurchaseApp`) | 61 |
| Avec `-KeepStore` (ou un motif `-KeepApps` couvrant `Microsoft.WindowsStore`) | 59 |
| Avec `-RemoveEssentials` | 72 |
| Avec `-RemoveEssentials -KeepStore` | 70 |

En mode interactif, seules les applications des catégories acceptées sont effectivement retirées (`Get-FilteredDebloatPlan`) ; les compteurs ci-dessus décrivent le plan candidat. Les motifs `-KeepApps` (noms exacts ou jokers `*`) retirent les applications correspondantes des cibles ; il est possible d'en passer plusieurs séparés par des virgules.

### Paquets installés et provisionnés

- Les paquets **installés** sont retirés avec `Remove-AppxPackage -AllUsers` (repli sur le compte courant en cas d'échec).
- Les paquets **provisionnés** sont retirés avec `Remove-AppxProvisionedPackage -Online -AllUsers`, ce qui évite leur réinstallation pour les nouveaux profils.
- Le nom de base d'un paquet provisionné est extrait de `PackageName` au format `Nom_Version_Architecture_~_Éditeur`.
- Une vérification finale recherche les applications cibles encore présentes et émet un avertissement si nécessaire.

### Accessoires et runtimes

Les accessoires Windows ne sont proposés qu'avec `-RemoveEssentials` (catégorie Accessoires) et ne sont retirés que si cette catégorie est acceptée : Bloc-notes, Paint, Photos, Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal, Lecteur multimédia (`Microsoft.ZuneMusic`) et Terminal. Ils peuvent être conservés individuellement avec `-KeepApps`.

Les applications et runtimes suivants sont protégés dans le code, ne figurent dans aucune liste de suppression et ne peuvent pas être ciblés par les options :

- runtimes Appx : `Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*` ;
- Edge et Web : `Microsoft.MicrosoftEdge*`, `Microsoft.Win32WebViewHost*` ;
- shell, session et expérience de connexion : `ShellExperienceHost`, `StartMenuExperienceHost`, `Search`, `CloudExperienceHost`, `MicrosoftWindows.Client.CBS*`, `MicrosoftWindows.Client.Core*`, `MicrosoftWindows.Client.FileExp*`, `AAD.BrokerPlugin*`, `AccountsControl*`, `LockApp*`, `SecureAssessmentBrowser*` ;
- sécurité de Windows : `Microsoft.Windows.SecHealthUI*` ;
- gestionnaire de paquets : `Microsoft.DesktopAppInstaller*` (winget).

## Registre

Les opérations sont construites sous forme de plan, étiquetées par catégorie, sauvegardées, puis appliquées (uniquement pour les catégories acceptées). Les opérations HKCU sont appliquées au compte courant et, si la ruche peut être chargée, au profil par défaut via `HKU\_EnterpriseDebloatDefault` (une ruche résiduelle est d'abord déchargée ; le déchargement final fait l'objet de 3 tentatives).

| Domaine (catégorie) | Exemples de réglages |
|---|---|
| Télémétrie et diagnostics (`Telemetry`) | `AllowTelemetry=0` (stratégie et clé héritée), limitation des journaux et vidages, `DoNotShowFeedbackNotifications=1`, `DisableOneSettingsDownloads=1`, `AITEnable=0`, `DisableInventory=1`, `DisableUAR=1`, `DisablePCA=1`, `CEIPEnable=0`, rapports d'erreurs désactivés, demandes de commentaires (SIUF) coupées |
| Publicités et suggestions (`Ads`) | `DisableWindowsConsumerFeatures=1`, `DisableConsumerAccountStateContent=1`, `DisableCloudOptimizedContent=1`, `DisableSoftLanding=1`, `DisableCopilotPinScreen=1`, `DisableGetStarted=1` ; CloudContent HKCU (`DisableSpotlightCollectionOnDesktop`, `DisableWindowsSpotlightFeatures`, `DisableWindowsSpotlightOnSettings`, `DisableWindowsSpotlightOnActionCenter`, `DisableWindowsSpotlightWindowsWelcomeExperience`, `DisableThirdPartySuggestions`) ; ContentDeliveryManager (dont `RotatingLockScreenEnabled=0` et `RotatingLockScreenOverlayEnabled=0`), notifications suggérées et sauvegarde, offres mobiles, partage promotionnel |
| Vie privée (`Privacy`) | `DisabledByGroupPolicy=1` (identifiant publicitaire), historique d'activité (`EnableActivityFeed=0`, `PublishUserActivities=0`, `UploadUserActivities=0`), presse-papiers (`AllowClipboardHistory=0`, `AllowCrossDeviceClipboard=0`), personnalisation par télémétrie, saisie et dictée en ligne, collecte d'encre et de texte, contacts et langue, applications en arrière-plan (`GlobalUserDisabled=1`) |
| IA, Copilot et Recall (`AI`) | `DisableAIDataAnalysis=1`, `DisableClickToDo=1`, `AllowRecallEnablement=0`, `AllowRecallExport=0`, `TurnOffSavingSnapshots=1`, `DisableSettingsAgent=1` ; `DisableAIDataAnalysis=1` et `DisableClickToDo=1` sous HKCU ; `TurnOffWindowsCopilot=1` (HKLM et HKCU) ; `AllowCopilotRuntime=0` (HKCU) ; entrée « Ask Copilot » du menu contextuel bloquée (`Shell Extensions\Blocked`) ; IA de Paint et du Bloc-notes désactivées ; boutons et épingles Copilot/Recall masqués |
| Recherche et localisation (`Search`) | Stratégies Windows Search (Cortana, web, cloud, contenu dynamique) ; recherche web/Bing et Cortana désactivées (HKLM et HKCU : `BingSearchEnabled=0`, `CortanaConsent=0`, `ShowCortanaButton=0`, `IsDynamicSearchBoxEnabled=0`, `IsStoreSuggestionsEnabled=0`) ; `DisableLocation=1`, `DisableLocationScripting=1`, `AllowFindMyDevice=0` |
| Widgets et jeux (`WidgetsGame`) | `AllowNewsAndInterests=0`, `DisableWidgetsBoard=1`, `DisableWidgetsOnLockScreen=1`, `AllowGameDVR=0`, `GameDVR_Enabled=0`, `AppCaptureEnabled=0`, `UseNexusForGameBarEnabled=0`, `TaskbarDa=0` |
| Microsoft Edge (`Edge`) | 32 stratégies : nouvel onglet, achats, récompenses, Copilot et IA, barre latérale, démarrage anticipé, mode arrière-plan, `AddressBarTrendingSuggestEnabled=0`, `VisualSearchEnabled=0` ; Edge reste installé et fonctionnel |
| Explorateur, Démarrer et barre des tâches (`Explorer`) | `HideRecommendedSection=1`, `HideRecommendedPersonalizedSites=1` (HKLM et HKCU), `DisableGraphRecentItems=1`, `DisableSearchBoxSuggestions=1`, `SettingsPageVisibility='hide:home'`, `HideFileExt=0`, `LaunchTo=1`, `HideUserInformation=1`, extensions affichées ; `NoUseStoreOpenWith=1` (HKLM et HKCU) dans la catégorie Store, seulement si le Store est retiré |
| Système, firmware et mises à jour (`System`) | `PreventDeviceMetadataFromNetwork=1`, `DisableWpbtExecution=1`, `IsContinuousInnovationOptedIn=0` (pas de réception anticipée ; Windows Update n'est jamais désactivé), assistance à distance (`fAllowToGetHelp=0`, `fAllowUnsolicited=0`, sans affecter le Bureau à distance), `DODownloadMode=0` |
| Microsoft Store (`Store`) | `NoUseStoreOpenWith=1` (HKLM et HKCU), seulement si le Store est retiré |
| OneDrive (`OneDrive`) | `DisableFileSyncNGSC=1`, `DisableLibrariesDefaultSaveToOneDrive=1` et suppression des entrées `Run` (sans `-KeepOneDrive`, si la catégorie est acceptée) |
| Effets visuels (`Visuals`, option `-PerformanceVisuals`) | transparence (`EnableTransparency=0`), animations de la barre des tâches et préchargement de l'Explorateur (`ShouldPrelaunchFileExplorer=0`), `VisualFXSetting=2`, délai des menus (`MenuShowDelay='0'`), animation des fenêtres (`MinAnimate='0'`) |

`ShouldPrelaunchFileExplorer` n'est jamais appliqué sans `-PerformanceVisuals`.

### Volume du plan de registre

Sur une machine où les 11 services ciblés sont présents (les nombres incluent les 11 valeurs `Start` ajoutées pour ces services) :

| Scénario | Opérations registre | Clés concernées | dont réglages / services |
|---|---|---|---|
| Par défaut | 189 | 72 | 178 réglages + 11 services |
| `-KeepStore` | 187 | 72 | 176 réglages + 11 services |
| `-KeepOneDrive` | 184 | 69 | 173 réglages + 11 services |
| `-PerformanceVisuals` | 195 | 76 | 184 réglages + 11 services |

Sur une machine où certains services ciblés sont absents, seules les opérations correspondantes sont retirées du plan. En mode interactif, le plan retenu ne conserve que les opérations des catégories acceptées. Le nombre exact est affiché par `-DryRun` et journalisé au début de chaque exécution réelle (`Write-DebloatPlan`).

## Services

Catégorie Services (`Services`) — 11 services ciblés s'ils sont présents :

| Service | Démarrage appliqué | Rôle |
|---|---|---|
| `DiagTrack` | Désactivé | Expériences des utilisateurs connectés et télémétrie |
| `dmwappushservice` | Désactivé | Routage des messages WAP Push |
| `WerSvc` | Désactivé | Rapport d'erreurs Windows |
| `MapsBroker` | Désactivé | Gestionnaire de cartes téléchargées |
| `RetailDemo` | Désactivé | Mode démonstration magasin |
| `WMPNetworkSvc` | Désactivé | Partage multimédia Windows Media Player |
| `RemoteRegistry` | Désactivé | Registre distant |
| `lfsvc` | Désactivé | Géolocalisation |
| `WSAIFabricSvc` | Manuel | Service IA Windows (arrêté s'il tourne) |
| `DPS` | Manuel | Service de stratégie de diagnostic (à la demande) |
| `PcaSvc` | Manuel | Assistant de compatibilité des programmes (à la demande) |

Soit 8 services désactivés et 3 passés en démarrage manuel. Un service absent de la machine est simplement ignoré. Les 11 services ciblés sont ajoutés au plan uniquement s'ils sont présents (et jamais s'ils figurent parmi les services protégés) ; leurs valeurs `Start` sont rattachées à la catégorie Services. Les services de sécurité, Windows Update, BITS, Edge Update, le pare-feu, l'imprimante, SysMain, la recherche locale, le réseau, les sessions, l'audio et les services système critiques ne sont pas modifiés : toute tentative est bloquée par les invariants et ignorée par `Invoke-ServiceChange`.

## Tâches planifiées

Catégorie Tâches planifiées (`Tasks`) — les 32 tâches suivantes sont désactivées si elles existent et si la catégorie est acceptée :

| Chemin | Nom |
|---|---|
| `\Microsoft\Windows\Application Experience\` | `Microsoft Compatibility Appraiser` |
| `\Microsoft\Windows\Application Experience\` | `Microsoft Compatibility Appraiser Exp` |
| `\Microsoft\Windows\Application Experience\` | `ProgramDataUpdater` |
| `\Microsoft\Windows\Application Experience\` | `StartupAppTask` |
| `\Microsoft\Windows\Application Experience\` | `MareBackup` |
| `\Microsoft\Windows\Application Experience\` | `PcaPatchDbTask` |
| `\Microsoft\Windows\Application Experience\` | `SdbinstMergeDbTask` |
| `\Microsoft\Windows\Customer Experience Improvement Program\` | `Consolidator` |
| `\Microsoft\Windows\Customer Experience Improvement Program\` | `UsbCeip` |
| `\Microsoft\Windows\DiskDiagnostic\` | `Microsoft-Windows-DiskDiagnosticDataCollector` |
| `\Microsoft\Windows\Autochk\` | `Proxy` |
| `\Microsoft\Windows\Feedback\Siuf\` | `DmClient` |
| `\Microsoft\Windows\Feedback\Siuf\` | `DmClientOnScenarioDownload` |
| `\Microsoft\Windows\Windows Error Reporting\` | `QueueReporting` |
| `\Microsoft\Windows\PerformanceTrace\` | `ShowFeedbackToast` |
| `\Microsoft\Windows\Sustainability\` | `SustainabilityTelemetry` |
| `\Microsoft\Windows\Device Information\` | `Device` |
| `\Microsoft\Windows\Device Information\` | `Device User` |
| `\Microsoft\Windows\Location\` | `WindowsActionDialog` |
| `\Microsoft\Windows\Maps\` | `MapsToastTask` |
| `\Microsoft\Windows\Maps\` | `MapsUpdateTask` |
| `\Microsoft\Windows\CloudExperienceHost\` | `CreateObjectTask` |
| `\Microsoft\Windows\Shell\` | `CreateObjectTask` |
| `\Microsoft\Windows\Flighting\OneSettings\` | `RefreshCache` |
| `\Microsoft\Windows\Flighting\FeatureConfig\` | `UsageDataReporting` |
| `\Microsoft\Windows\Flighting\FeatureConfig\` | `UsageDataFlushing` |
| `\Microsoft\Windows\Flighting\FeatureConfig\` | `UsageDataReceiver` |
| `\Microsoft\Windows\Flighting\FeatureConfig\` | `GovernedFeatureUsageProcessing` |
| `\Microsoft\Windows\Flighting\FeatureConfig\` | `BootstrapUsageDataReporting` |
| `\Microsoft\Windows\Windows Media Sharing\` | `UpdateLibrary` |
| `\Microsoft\Windows\Speech\` | `SpeechModelDownloadTask` |
| `\Microsoft\Windows\PerfTrack\` | `BackgroundConfigSurveyor` |

Les tâches `ReconcileFeatures`, `ReconcileConfigs` et `SafeguardsReconciliation` (dossier `Flighting\FeatureConfig`) sont volontairement conservées pour ne pas perturber les déploiements de fonctionnalités et les protections de mise à jour. Les tâches des dossiers protégés (`UpdateOrchestrator`, `WindowsUpdate`, `WaaSMedic`, `Maintenance`, `Registry`, `Defrag`, `BitLocker`, `SystemRestore`, `Windows Defender`, `Sysmain`, `Windows Search`) ne sont jamais désactivées.

Les tâches effectivement désactivées sont listées dans `taches-desactivees.txt` avec leur commande `Enable-ScheduledTask` de réactivation.

## OneDrive

Sans `-KeepOneDrive` et si la catégorie OneDrive est acceptée :

1. arrêt des processus `OneDrive` ;
2. recherche de `OneDriveSetup.exe` dans plusieurs emplacements système et utilisateur, puis exécution de `/uninstall` ;
3. suppression des tâches planifiées dont le nom ou le chemin contient `OneDrive` ;
4. contrôle de la présence résiduelle de `OneDrive.exe` ;
5. blocage de la synchronisation par stratégie et suppression des entrées de démarrage automatique.

Si OneDrive est conservé (`-KeepOneDrive` ou catégorie refusée), ni la désinstallation, ni le nettoyage des tâches, ni les stratégies de blocage ne sont appliqués. Les fichiers du dossier OneDrive ne sont jamais supprimés. En cas d'échec, le script l'indique et invite à désinstaller OneDrive depuis Paramètres > Applications.

## Après exécution

Une déconnexion/reconnexion ou un redémarrage est nécessaire pour appliquer complètement les réglages d'interface (menu Démarrer, barre des tâches, Explorateur) et la configuration des services. Les applications retirées peuvent être réinstallées depuis le Microsoft Store (`wsreset -i` pour le réinstaller), `winget` ou un paquet MSIX.

## Tests automatisés

Le harnais `tests/Test-DebloatScript.ps1` (55 tests) charge le script par dot-source (la garde en fin de fichier empêche l'exécution du programme principal) et vérifie notamment :

- l'encodage UTF-8 avec BOM, la syntaxe, l'aide intégrée et l'absence de sortie au chargement ;
- les fonctions pures : motifs `-KeepApps`, conservation du Store, listes d'applications, noms de paquets provisionnés ;
- les protections et les invariants pour les applications, services, registre et tâches ;
- le contenu exact du plan de registre, des services et des tâches, ainsi que les variantes d'options (189 opérations sur 72 clés, 11 services, 32 tâches par défaut) ;
- le catalogue des 16 catégories, le classement des applications par catégorie, la liste des catégories proposées selon les options, la mise en forme des questions et des détails, la normalisation des réponses et la résolution du consentement (`O`/`N`, `?`, réponse inconnue reposée, `A`, `R`, `-Force`, cas limites), ainsi que le filtrage du plan selon les catégories acceptées ;
- l'écriture et la suppression de valeurs dans une clé HKCU temporaire, y compris une chaîne vide et une opération interdite ignorée ;
- 9 scénarios `-DryRun` exécutés dans un processus Windows PowerShell 5.1 enfant simulant Windows 11 Enterprise, ses services, ses tâches planifiées et son inventaire Appx (afin d'obtenir les mêmes résultats sur un poste Windows 11 et sur un runner d'intégration continue Windows Server), sans création de fichier sous `ProgramData` ;
- 4 scénarios interactifs simulés en processus enfant : `?` puis `N` (réponse inconnue reposée, Entrée = Non), `A` puis annulation à la confirmation finale, `R` dès la première question, et `O` pour Applications / `N` pour Store / Entrée pour la suite puis annulation — sans aucune modification.

Exécution : `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DebloatScript.ps1`. Le script de test renvoie `0` si tous les tests réussissent, `1` sinon.
