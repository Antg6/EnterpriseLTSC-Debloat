# Fonctionnement détaillé

Le script est un fichier PowerShell 5.1 autonome. Il ne contient aucun binaire externe, aucun script d'activation et aucune modification de licence. Toutes les opérations sont journalisées dans `C:\ProgramData\EnterpriseLTSC-Debloat\Logs\debloat-<horodatage>.log`.

## Déroulement d'une exécution réelle

1. **Contrôles préalables** : PowerShell 5.1 64 bits (Desktop), Windows 11 build 22000+, édition prise en charge, droits administrateur.
2. **Construction du plan** : liste des applications cibles, opérations de registre, services à configurer, tâches planifiées à désactiver.
3. **Confirmation** : demande `OUI` sauf avec `-Force`.
4. **Point de restauration** : tentative via `Checkpoint-Computer`, puis activation de la protection système si nécessaire et seconde tentative, sauf avec `-SkipRestorePoint`.
5. **Sauvegarde** : export des clés de registre avant modification, liste des clés absentes, copie de `C:\Users\Default\NTUSER.DAT` et génération de `LISEZ-MOI.txt`.
6. **Registre** : application des opérations HKLM, HKCU et profil par défaut.
7. **Services et tâches** : configuration des services, désactivation des tâches de télémétrie et écriture de `taches-desactivees.txt`.
8. **Applications et OneDrive** : retrait des paquets installés et provisionnés, puis désinstallation de OneDrive.
9. **Résumé** : nombre d'applications retirées, échecs, avertissements et erreurs, chemins du journal et de la sauvegarde.

Le script continue en cas d'échec d'une opération individuelle et signale le problème dans le journal et le résumé.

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

### Paquets installés et provisionnés

- Les paquets **installés** sont retirés avec `Remove-AppxPackage -AllUsers` (repli sur le compte courant en cas d'échec).
- Les paquets **provisionnés** sont retirés avec `Remove-AppxProvisionedPackage -Online -AllUsers`, ce qui évite leur réinstallation pour les nouveaux profils.
- Le nom de base d'un paquet provisionné est extrait de `PackageName` au format `Nom_Version_Architecture_~_Éditeur`.
- Une vérification finale recherche les applications cibles encore présentes et émet un avertissement si nécessaire.

### Accessoires et runtimes

Les accessoires Windows ne sont retirés qu'avec `-RemoveEssentials`. Les runtimes suivants sont protégés dans le code et ne figurent dans aucune liste de suppression :

- `Microsoft.UI.Xaml*`
- `Microsoft.VCLibs*`
- `Microsoft.WindowsAppRuntime*`
- `Microsoft.WindowsAppRuntime.CBS*`

## Registre

Les opérations sont construites sous forme de plan, sauvegardées, puis appliquées. Les opérations HKCU sont appliquées au compte courant et, si la ruche peut être chargée, au profil par défaut via `HKU\_EnterpriseDebloatDefault`.

| Domaine | Exemples de réglages |
|---|---|
| Télémétrie et diagnostics | `AllowTelemetry=0`, limitation des journaux et vidages, `DoNotShowFeedbackNotifications=1`, `AITEnable=0`, `CEIPEnable=0` |
| Rapports d'erreurs | `Windows Error Reporting\Disabled=1` (stratégie et clé système) |
| Contenu grand public | `DisableWindowsConsumerFeatures=1`, `DisableCloudOptimizedContent=1`, `DisableWindowsSpotlightFeatures=1`, `DisableSoftLanding=1`, `DisableCopilotPinScreen=1` |
| IA, Recall, Copilot | `DisableAIDataAnalysis=1`, `AllowRecallEnablement=0`, `AllowRecallExport=0`, `TurnOffSavingSnapshots=1`, `DisableClickToDo=1`, `DisableSettingsAgent=1`, `TurnOffWindowsCopilot=1`, `AllowCopilotRuntime=0` (HKCU) |
| Publicité, activité, recherche | `DisabledByGroupPolicy=1`, `EnableActivityFeed=0`, `PublishUserActivities=0`, `UploadUserActivities=0`, recherche web/Bing désactivée, Cortana désactivée |
| Localisation | `DisableLocation=1`, `DisableLocationScripting=1`, `AllowFindMyDevice=0` |
| Widgets, jeu, livraison | `AllowNewsAndInterests=0`, `AllowGameDVR=0`, `DODownloadMode=0` |
| Périphériques et firmware | `PreventDeviceMetadataFromNetwork=1`, `DisableWpbtExecution=1` |
| Mises à jour de fonctionnalités | `IsContinuousInnovationOptedIn=0` (pas de réception anticipée) |
| IA dans les applications conservées | `WindowsNotepad\DisableAIFeatures=1`, désactivation des fonctions IA de Paint |
| Edge | publicités, suggestions, Copilot, suivi publicitaire, démarrage en arrière-plan et fonctionnalités IA désactivés ; Edge reste installé et fonctionnel |
| Explorateur et Démarrer | recommandations masquées, suggestions de recherche désactivées, ouverture sur « Ce PC », extensions affichées |
| OneDrive | `DisableFileSyncNGSC=1`, `DisableLibrariesDefaultSaveToOneDrive=1` et suppression des entrées `Run` (sans `-KeepOneDrive`) |
| Réglages utilisateur | identifiant publicitaire, historique de saisie/encre, expériences personnalisées, applications en arrière-plan, Game Bar/DVR, notifications suggérées |

L'option `-PerformanceVisuals` ajoute des réglages HKCU sur la transparence, les animations, le délai des menus et `VisualFXSetting`.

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

Un service absent de la machine est simplement ignoré. Les services de sécurité, Windows Update, BITS, Edge Update, le pare-feu, l'imprimante et SysMain ne sont pas modifiés.

## Tâches planifiées

Les tâches suivantes sont désactivées si elles existent :

| Chemin | Nom |
|---|---|
| `\Microsoft\Windows\Application Experience\` | `Microsoft Compatibility Appraiser` |
| `\Microsoft\Windows\Application Experience\` | `Microsoft Compatibility Appraiser Exp` |
| `\Microsoft\Windows\Application Experience\` | `ProgramDataUpdater` |
| `\Microsoft\Windows\Application Experience\` | `StartupAppTask` |
| `\Microsoft\Windows\Customer Experience Improvement Program\` | `Consolidator` |
| `\Microsoft\Windows\Customer Experience Improvement Program\` | `UsbCeip` |
| `\Microsoft\Windows\DiskDiagnostic\` | `Microsoft-Windows-DiskDiagnosticDataCollector` |
| `\Microsoft\Windows\Autochk\` | `Proxy` |
| `\Microsoft\Windows\Feedback\Siuf\` | `DmClient` |
| `\Microsoft\Windows\Feedback\Siuf\` | `DmClientOnScenarioDownload` |
| `\Microsoft\Windows\Maps\` | `MapsToastTask` |
| `\Microsoft\Windows\Maps\` | `MapsUpdateTask` |
| `\Microsoft\Windows\Windows Error Reporting\` | `QueueReporting` |
| `\Microsoft\Windows\PerformanceTrace\` | `ShowFeedbackToast` |
| `\Microsoft\Windows\Sustainability\` | `SustainabilityTelemetry` |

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

Une déconnexion/reconnexion ou un redémarrage est nécessaire pour appliquer complètement les réglages d'interface (menu Démarrer, barre des tâches, Explorateur). Les applications retirées peuvent être réinstallées depuis le Microsoft Store, `winget` ou un paquet MSIX.
