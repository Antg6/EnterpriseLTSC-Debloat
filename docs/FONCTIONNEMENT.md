# Fonctionnement détaillé

Le script est un fichier PowerShell 5.1 autonome. Il ne contient aucun binaire externe, aucun script d'activation et aucune modification de licence. Toutes les opérations sont journalisées dans `C:\ProgramData\EnterpriseLTSC-Debloat\Logs\debloat-<horodatage>.log`.

## Déroulement d'une exécution réelle

1. **Contrôles préalables** : PowerShell 5.1 64 bits (Desktop), Windows 11 build 22000+, édition prise en charge, droits administrateur (sauf `-DryRun`).
2. **Construction du plan** : liste des applications cibles, opérations de registre, services à configurer, tâches planifiées à désactiver.
3. **Contrôle des invariants** : le plan complet est vérifié avant toute action (y compris en `-DryRun`). Si une cible protégée est détectée, le script s'arrête immédiatement avec le code de sortie `1`.
4. **Simulation (`-DryRun`) ou confirmation** : en `-DryRun`, le plan est affiché puis le script s'arrête sans rien modifier ; sinon, demande `OUI` sauf avec `-Force`.
5. **Dossiers de travail** : création de `C:\ProgramData\EnterpriseLTSC-Debloat\Logs` et `Backup\<horodatage>`, puis écriture du plan détaillé dans le journal.
6. **Point de restauration** : tentative via `Checkpoint-Computer`, puis activation de la protection système si nécessaire et seconde tentative, sauf avec `-SkipRestorePoint`.
7. **Sauvegarde** : export des clés de registre avant modification, liste des clés absentes, copie de `C:\Users\Default\NTUSER.DAT` et génération de `LISEZ-MOI.txt`.
8. **Registre** : application des opérations HKLM, HKCU et profil par défaut (dans la ruche `HKU\_EnterpriseDebloatDefault`).
9. **Services et tâches** : configuration des services, désactivation des tâches de télémétrie et écriture de `taches-desactivees.txt`.
10. **Applications et OneDrive** : retrait des paquets installés et provisionnés, puis désinstallation de OneDrive (sauf `-KeepOneDrive`).
11. **Résumé** : nombre d'applications retirées, échecs, état du profil par défaut, avertissements et erreurs, chemins du journal et de la sauvegarde.

Le script continue en cas d'échec d'une opération individuelle et signale le problème dans le journal et le résumé.

## Garde-fous et invariants de sécurité

Avant toute action, `Assert-SafetyInvariant` analyse le plan et interrompt le script si l'une des conditions suivantes est détectée :

- **Applications** : ciblage d'une application protégée ou entrée vide. Sont protégés les runtimes (`Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*`), Edge (`Microsoft.MicrosoftEdge*`), WebView2 (`Microsoft.Win32WebViewHost*`), les composants du shell et de la session (`ShellExperienceHost`, `StartMenuExperienceHost`, `Search`, `CloudExperienceHost`, `Client.CBS`, `Client.Core`, `Client.FileExp`, `AAD.BrokerPlugin`, `AccountsControl`, `LockApp`, `SecureAssessmentBrowser`) et winget (`Microsoft.DesktopAppInstaller*`).
- **Services** : ciblage d'un service protégé ou type de démarrage autre que `3` (manuel) ou `4` (désactivé). Sont protégés Defender et la sécurité (`WinDefend`, `WdNisSvc`, `Sense`, `SecurityHealthService`, `wscsvc`, `webthreatdefsvc`, `webthreatdefusersvc`, `SgrmAgent`, `SgrmBroker`), le pare-feu (`mpssvc`, `MpsSvc`, `SharedAccess`), Windows Update (`wuauserv`, `UsoSvc`, `WaaSMedicSvc`, `DoSvc`, `CryptSvc`, `TrustedInstaller`), `BITS`, `WpnService`, `WpnUserService*`, `edgeupdate`, `edgeupdatem`, `SysMain`, `Spooler` et les services système critiques (`EventLog`, `RpcSs`, `DcomLaunch`, `Power`, `PlugPlay`, `BrokerInfrastructure`, `Schedule`, `gpsvc`).
- **Registre** : toute opération sur une clé ou valeur interdite — stratégies et clés Defender, pare-feu, Windows Update, BITS, clés `Services` des services protégés, et valeurs telles que `DisableAntiSpyware`, `DisableRealtimeMonitoring`, `EnableFirewall`, `NoAutoUpdate`, `DisableWindowsUpdateAccess`, etc.
- **Tâches planifiées** : ciblage d'une tâche des dossiers protégés (`UpdateOrchestrator`, `WindowsUpdate`, `WaaSMedic`, `Maintenance`, `Registry`, `Defrag`, `BitLocker`, `SystemRestore`, `Windows Defender`).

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

S'y ajoutent, sans `-KeepStore` :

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

Les motifs `-KeepApps` (noms exacts ou jokers `*`) retirent les applications correspondantes des cibles ; il est possible d'en passer plusieurs séparés par des virgules.

### Paquets installés et provisionnés

- Les paquets **installés** sont retirés avec `Remove-AppxPackage -AllUsers` (repli sur le compte courant en cas d'échec).
- Les paquets **provisionnés** sont retirés avec `Remove-AppxProvisionedPackage -Online -AllUsers`, ce qui évite leur réinstallation pour les nouveaux profils.
- Le nom de base d'un paquet provisionné est extrait de `PackageName` au format `Nom_Version_Architecture_~_Éditeur`.
- Une vérification finale recherche les applications cibles encore présentes et émet un avertissement si nécessaire.

### Accessoires et runtimes

Les accessoires Windows ne sont retirés qu'avec `-RemoveEssentials` : Bloc-notes, Paint, Photos, Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal, Lecteur multimédia (`Microsoft.ZuneMusic`) et Terminal. Ils peuvent être conservés individuellement avec `-KeepApps`.

Les applications et runtimes suivants sont protégés dans le code, ne figurent dans aucune liste de suppression et ne peuvent pas être ciblés par les options :

- runtimes Appx : `Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*` ;
- Edge et Web : `Microsoft.MicrosoftEdge*`, `Microsoft.Win32WebViewHost*` ;
- shell, session et expérience de connexion : `ShellExperienceHost`, `StartMenuExperienceHost`, `Search`, `CloudExperienceHost`, `MicrosoftWindows.Client.CBS*`, `MicrosoftWindows.Client.Core*`, `MicrosoftWindows.Client.FileExp*`, `AAD.BrokerPlugin*`, `AccountsControl*`, `LockApp*`, `SecureAssessmentBrowser*` ;
- gestionnaire de paquets : `Microsoft.DesktopAppInstaller*` (winget).

## Registre

Les opérations sont construites sous forme de plan, sauvegardées, puis appliquées. Les opérations HKCU sont appliquées au compte courant et, si la ruche peut être chargée, au profil par défaut via `HKU\_EnterpriseDebloatDefault` (une ruche résiduelle est d'abord déchargée ; le déchargement final fait l'objet de 3 tentatives).

| Domaine | Exemples de réglages |
|---|---|
| Télémétrie et diagnostics | `AllowTelemetry=0` (stratégie et clé héritée), limitation des journaux et vidages, `DoNotShowFeedbackNotifications=1`, `DisableOneSettingsDownloads=1`, `AITEnable=0`, `DisableInventory=1`, `DisableUAR=1`, `CEIPEnable=0` |
| Rapports d'erreurs | `Windows Error Reporting\Disabled=1` (stratégie et clé système) |
| Contenu grand public (HKLM) | `DisableWindowsConsumerFeatures=1`, `DisableConsumerAccountStateContent=1`, `DisableCloudOptimizedContent=1`, `DisableSoftLanding=1`, `DisableCopilotPinScreen=1`, `DisableGetStarted=1` |
| Contenu grand public (HKCU) | `DisableSpotlightCollectionOnDesktop=1`, `DisableWindowsSpotlightFeatures=1`, `DisableWindowsSpotlightOnSettings=1`, `DisableWindowsSpotlightOnActionCenter=1`, `DisableWindowsSpotlightWindowsWelcomeExperience=1`, `DisableThirdPartySuggestions=1`, `DisableTailoredExperiencesWithDiagnosticData=1` |
| IA, Recall, Copilot | `DisableAIDataAnalysis=1`, `DisableClickToDo=1`, `AllowRecallEnablement=0`, `AllowRecallExport=0`, `TurnOffSavingSnapshots=1`, `DisableSettingsAgent=1` ; `DisableAIDataAnalysis=1` et `DisableClickToDo=1` sous HKCU ; `TurnOffWindowsCopilot=1` (HKLM et HKCU) ; `AllowCopilotRuntime=0` (HKCU) ; entrée « Ask Copilot » du menu contextuel bloquée (`Shell Extensions\Blocked`) |
| Publicité, activité, recherche | `DisabledByGroupPolicy=1`, `EnableActivityFeed=0`, `PublishUserActivities=0`, `UploadUserActivities=0` ; recherche web/Bing et Cortana désactivées (HKLM et HKCU : `BingSearchEnabled=0`, `CortanaConsent=0`, `ShowCortanaButton=0`, `IsDynamicSearchBoxEnabled=0`, `IsStoreSuggestionsEnabled=0`) |
| Localisation | `DisableLocation=1`, `DisableLocationScripting=1`, `AllowFindMyDevice=0` |
| Widgets, jeu, livraison | `AllowNewsAndInterests=0`, `AllowGameDVR=0`, `DODownloadMode=0` |
| Périphériques et firmware | `PreventDeviceMetadataFromNetwork=1`, `DisableWpbtExecution=1` |
| Mises à jour de fonctionnalités | `IsContinuousInnovationOptedIn=0` (pas de réception anticipée) ; Windows Update n'est jamais désactivé |
| IA dans les applications conservées | `WindowsNotepad\DisableAIFeatures=1`, désactivation des fonctions IA de Paint (`DisableCocreator`, `DisableGenerativeFill`, `DisableImageCreator`, `DisableGenerativeErase`, `DisableRemoveBackground`) |
| Edge | publicités, suggestions, Copilot, suivi publicitaire, démarrage en arrière-plan et fonctionnalités IA désactivés ; Edge reste installé et fonctionnel |
| Explorateur et Démarrer | `HideRecommendedSection=1`, `HideRecommendedPersonalizedSites=1` (HKLM et HKCU), `DisableGraphRecentItems=1`, `DisableSearchBoxSuggestions=1`, `NoUseStoreOpenWith=1` (HKLM et HKCU, seulement si le Store est retiré), ouverture sur « Ce PC », extensions affichées |
| OneDrive | `DisableFileSyncNGSC=1`, `DisableLibrariesDefaultSaveToOneDrive=1` et suppression des entrées `Run` (sans `-KeepOneDrive`) |
| Réglages utilisateur | identifiant publicitaire, historique de saisie/encre, expériences personnalisées, applications en arrière-plan, Game Bar/DVR, notifications suggérées |

L'option `-PerformanceVisuals` ajoute 6 réglages HKCU : transparence, animations de la barre des tâches, préchargement de l'Explorateur (`ShouldPrelaunchFileExplorer=0`), `VisualFXSetting=2`, délai des menus et animation de réduction/agrandissement des fenêtres. `ShouldPrelaunchFileExplorer` n'est jamais appliqué sans cette option.

### Volume du plan de registre

Sur une machine où les 9 services ciblés sont présents (les nombres incluent les 9 valeurs `Start` ajoutées pour ces services) :

| Scénario | Opérations registre | Clés concernées | dont réglages / services |
|---|---|---|---|
| Par défaut | 177 | 69 | 168 réglages + 9 services |
| `-KeepStore` | 175 | 69 | 166 réglages + 9 services |
| `-KeepOneDrive` | 172 | 66 | 163 réglages + 9 services |
| `-PerformanceVisuals` | 183 | 73 | 174 réglages + 9 services |

Sur une machine où certains services ciblés sont absents, seules les opérations correspondantes sont retirées du plan. Le nombre exact est affiché par `-DryRun` et journalisé au début de chaque exécution réelle (`Write-DebloatPlan`).

## Services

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

Un service absent de la machine est simplement ignoré. Les 9 services ciblés sont ajoutés au plan uniquement s'ils sont présents (et jamais s'ils figurent parmi les services protégés). Les services de sécurité, Windows Update, BITS, Edge Update, le pare-feu, l'imprimante et SysMain ne sont pas modifiés : toute tentative est bloquée par les invariants et ignorée par `Invoke-ServiceChange`.

## Tâches planifiées

Les 28 tâches suivantes sont désactivées si elles existent :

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

Les tâches `ReconcileFeatures`, `ReconcileConfigs` et `SafeguardsReconciliation` (dossier `Flighting\FeatureConfig`) sont volontairement conservées pour ne pas perturber les déploiements de fonctionnalités et les protections de mise à jour. Les tâches des dossiers protégés (`UpdateOrchestrator`, `WindowsUpdate`, `WaaSMedic`, `Maintenance`, `Registry`, `Defrag`, `BitLocker`, `SystemRestore`, `Windows Defender`) ne sont jamais désactivées.

Les tâches effectivement désactivées sont listées dans `taches-desactivees.txt` avec leur commande `Enable-ScheduledTask` de réactivation.

## OneDrive

Sans `-KeepOneDrive` :

1. arrêt des processus `OneDrive` ;
2. recherche de `OneDriveSetup.exe` dans plusieurs emplacements système et utilisateur, puis exécution de `/uninstall` ;
3. suppression des tâches planifiées dont le nom ou le chemin contient `OneDrive` ;
4. contrôle de la présence résiduelle de `OneDrive.exe` ;
5. blocage de la synchronisation par stratégie et suppression des entrées de démarrage automatique.

Les fichiers du dossier OneDrive ne sont jamais supprimés. En cas d'échec, le script l'indique et invite à désinstaller OneDrive depuis Paramètres > Applications.

## Après exécution

Une déconnexion/reconnexion ou un redémarrage est nécessaire pour appliquer complètement les réglages d'interface (menu Démarrer, barre des tâches, Explorateur) et la configuration des services. Les applications retirées peuvent être réinstallées depuis le Microsoft Store (`wsreset -i` pour le réinstaller), `winget` ou un paquet MSIX.

## Tests automatisés

Le harnais `tests/Test-DebloatScript.ps1` charge le script par dot-source (la garde en fin de fichier empêche l'exécution du programme principal) et vérifie notamment :

- l'encodage UTF-8 avec BOM, la syntaxe, l'aide intégrée et l'absence de sortie au chargement ;
- les fonctions pures : motifs `-KeepApps`, conservation du Store, listes d'applications, noms de paquets provisionnés ;
- les protections et les invariants pour les applications, services, registre et tâches ;
- le contenu exact du plan de registre, des services et des tâches, ainsi que les variantes d'options ;
- l'écriture et la suppression de valeurs dans une clé HKCU temporaire, y compris une chaîne vide et une opération interdite ignorée ;
- 9 scénarios `-DryRun` exécutés dans un processus Windows PowerShell 5.1 enfant simulant Windows 11 Enterprise, ses services, ses tâches planifiées et son inventaire Appx (afin d'obtenir les mêmes résultats sur un poste Windows 11 et sur un runner d'intégration continue Windows Server), sans création de fichier sous `ProgramData`.

Exécution : `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DebloatScript.ps1`. Le script de test renvoie `0` si tous les tests réussissent, `1` sinon.
