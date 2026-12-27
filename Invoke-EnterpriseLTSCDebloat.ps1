<#
.SYNOPSIS
    Transforme Windows 11 Enterprise / Education en configuration proche de Windows 11 IoT Enterprise LTSC.

.DESCRIPTION
    Script de débloatage agressif mais encadré pour Windows 11 Enterprise, Enterprise LTSC,
    IoT Enterprise LTSC et Education (build 22000+). Il retire les applications grand public,
    OneDrive, les fonctions IA/Copilot/Recall, les publicités et suggestions, la télémétrie,
    les tâches planifiées et services de télémétrie, puis applique des stratégies proches
    d'une installation LTSC.

    Par défaut, le Microsoft Store est retiré (comme sur IoT LTSC). Utilisez -KeepStore pour le garder.
    Par défaut, OneDrive est désinstallé. Utilisez -KeepOneDrive pour le garder.
    Les accessoires Windows (Bloc-notes, Paint, Photos, Capture, Calculatrice, Horloge,
    Appareil photo, Enregistreur vocal, Lecteur multimédia, Terminal) sont conservés.
    Utilisez -RemoveEssentials pour les retirer aussi.

    Ce que le script NE fait PAS :
      - ne désactive jamais Defender, Windows Update, le pare-feu, BITS, WpnService, Edge Update ;
      - ne supprime pas Edge, WebView2, les frameworks .NET/VC++/UI.Xaml/WinAppRuntime ;
      - ne coupe pas la recherche locale, l'indexation, l'imprimante ou SysMain ;
      - ne modifie pas le plan d'alimentation ;
      - ne supprime aucun fichier personnel (dossier OneDrive inclus).

.PARAMETER DryRun
    Simule tout : affiche le plan sans modifier le système. Fonctionne sans élévation (inventaire partiel).

.PARAMETER Force
    Ne pose pas de question de confirmation. À utiliser aussi pour une exécution automatisée.

.PARAMETER SkipRestorePoint
    N'essaie pas de créer un point de restauration système. La sauvegarde du registre est toujours faite.

.PARAMETER KeepStore
    Conserve le Microsoft Store et son application d'achat (par défaut ils sont retirés).

.PARAMETER KeepOneDrive
    Conserve OneDrive (par défaut il est désinstallé et bloqué par stratégie).

.PARAMETER RemoveEssentials
    Retire aussi les accessoires Windows conservés par défaut : Bloc-notes, Paint, Photos,
    Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal,
    Lecteur multimédia et Terminal.

.PARAMETER PerformanceVisuals
    Désactive transparence, animations, délai des menus et préchargement de l'Explorateur.
    Ce n'est pas le réglage LTSC par défaut : à activer seulement si vous privilégiez la performance.

.PARAMETER KeepApps
    Liste de noms de paquets (ou motifs avec *) à NE PAS retirer, même s'ils sont dans la liste de débloat.
    Exemple : -KeepApps 'Microsoft.ZuneMusic','Microsoft.XboxGamingOverlay'

.EXAMPLE
    .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun -Verbose

.EXAMPLE
    .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore

.EXAMPLE
    .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore -KeepOneDrive -Force

.NOTES
    Cible : Windows 11 Enterprise / Enterprise LTSC / IoT Enterprise LTSC / Education (build 22000+).
    Exécuter depuis votre propre compte, dans une console Windows PowerShell 5.1 64 bits élevée
    (powershell.exe, et non PowerShell 7 / pwsh).
    Un redémarrage (ou au minimum une déconnexion/reconnexion) est recommandé après exécution.
#>

#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Force,
    [switch]$SkipRestorePoint,
    [switch]$KeepStore,
    [switch]$KeepOneDrive,
    [switch]$RemoveEssentials,
    [switch]$PerformanceVisuals,
    [string[]]$KeepApps = @()
)

$ErrorActionPreference = 'Continue'
$script:LogPath = $null
$script:BackupDir = $null
$script:WarningCount = 0
$script:ErrorCount = 0
$script:DefaultHiveKey = '_EnterpriseDebloatDefault'
$script:DefaultHiveMounted = $false
$script:RegOps = New-Object 'System.Collections.Generic.List[object]'
$script:ServicesToChange = New-Object 'System.Collections.Generic.List[object]'

# ============================================================================
#  Journalisation
# ============================================================================
function Write-Log {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'STEP', 'DRYRUN')][string]$Level = 'INFO'
    )

    $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
    $color = switch ($Level) {
        'OK'     { 'Green' }
        'WARN'   { 'Yellow' }
        'ERROR'  { 'Red' }
        'STEP'   { 'Cyan' }
        'DRYRUN' { 'DarkCyan' }
        default  { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color

    if ($Level -eq 'WARN')  { $script:WarningCount++ }
    if ($Level -eq 'ERROR') { $script:ErrorCount++ }

    if ($script:LogPath) {
        try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
    }
}

function Write-Detail {
    param([string]$Message)
    if ($script:LogPath) {
        try {
            $line = '[{0}] [DETAIL] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
            Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
        } catch { }
    }
    Write-Verbose $Message
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ============================================================================
#  Listes d'applications
# ============================================================================
$script:CoreBloatApps = @(
    'Clipchamp.Clipchamp',
    'Microsoft.3DBuilder',
    'Microsoft.549981C3F5F10',
    'Microsoft.BingFinance',
    'Microsoft.BingFoodAndDrink',
    'Microsoft.BingHealthAndFitness',
    'Microsoft.BingNews',
    'Microsoft.BingSearch',
    'Microsoft.BingSports',
    'Microsoft.BingTranslator',
    'Microsoft.BingTravel',
    'Microsoft.BingWeather',
    'Microsoft.Copilot',
    'Microsoft.GamingApp',
    'Microsoft.GetHelp',
    'Microsoft.Getstarted',
    'Microsoft.M365Companions',
    'Microsoft.Messaging',
    'Microsoft.Microsoft3DViewer',
    'Microsoft.MicrosoftJournal',
    'Microsoft.MicrosoftOfficeHub',
    'Microsoft.MicrosoftPCManager',
    'Microsoft.MicrosoftPowerBIForWindows',
    'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.MicrosoftStickyNotes',
    'Microsoft.MixedReality.Portal',
    'Microsoft.NetworkSpeedTest',
    'Microsoft.Office.OneNote',
    'Microsoft.Office.Sway',
    'Microsoft.OneConnect',
    'Microsoft.OutlookForWindows',
    'Microsoft.PCManager',
    'Microsoft.People',
    'Microsoft.PowerAutomateDesktop',
    'Microsoft.Print3D',
    'Microsoft.SkypeApp',
    'Microsoft.StartExperiencesApp',
    'Microsoft.Teams',
    'Microsoft.Todos',
    'Microsoft.WidgetsPlatformRuntime',
    'Microsoft.Windows.AIHub',
    'Microsoft.Windows.DevHome',
    'Microsoft.WindowsFeedbackHub',
    'Microsoft.WindowsMaps',
    'Microsoft.Xbox.TCUI',
    'Microsoft.XboxApp',
    'Microsoft.XboxGameOverlay',
    'Microsoft.XboxGamingOverlay',
    'Microsoft.XboxIdentityProvider',
    'Microsoft.XboxSpeechToTextOverlay',
    'Microsoft.ZuneVideo',
    'MicrosoftCorporationII.MicrosoftFamily',
    'MicrosoftCorporationII.QuickAssist',
    'MicrosoftTeams',
    'MicrosoftWindows.Client.WebExperience',
    'MicrosoftWindows.CrossDevice',
    'Microsoft.YourPhone',
    'Microsoft.windowscommunicationsapps',
    'MSTeams'
)

$script:EssentialApps = @(
    'Microsoft.WindowsNotepad',
    'Microsoft.Paint',
    'Microsoft.MSPaint',
    'Microsoft.Windows.Photos',
    'Microsoft.ScreenSketch',
    'Microsoft.WindowsCalculator',
    'Microsoft.WindowsAlarms',
    'Microsoft.WindowsCamera',
    'Microsoft.WindowsSoundRecorder',
    'Microsoft.ZuneMusic',
    'Microsoft.WindowsTerminal'
)

$script:StoreApps = @(
    'Microsoft.WindowsStore',
    'Microsoft.StorePurchaseApp'
)

# Frameworks et runtimes Appx à ne jamais retirer, même si -RemoveEssentials est utilisé.
$script:ProtectedAppPatterns = @(
    'Microsoft.UI.Xaml*',
    'Microsoft.VCLibs*',
    'Microsoft.WindowsAppRuntime*',
    'Microsoft.WindowsAppRuntime.CBS*'
)

# ============================================================================
#  Construction des opérations registre
# ============================================================================
function Add-RegValue {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value
    )

    if ($Value -is [string]) {
        $type = 'String'
        $val = [string]$Value
    }
    elseif ($Value -is [int] -or $Value -is [long]) {
        $type = 'DWord'
        $val = [int]$Value
    }
    else {
        throw "Type de valeur non géré pour $Path\$Name : $($Value.GetType().FullName)"
    }

    $script:RegOps.Add([pscustomobject]@{
        Action = 'Set'
        Hive   = $Hive
        Path   = $Path
        Name   = $Name
        Type   = $type
        Value  = $val
    })
}

function Remove-RegValueOp {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $script:RegOps.Add([pscustomobject]@{
        Action = 'Delete'
        Hive   = $Hive
        Path   = $Path
        Name   = $Name
        Type   = $null
        Value  = $null
    })
}

function Add-MultiRegValues {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][hashtable]$Values
    )

    foreach ($key in $Values.Keys) {
        Add-RegValue -Hive $Hive -Path $Path -Name $key -Value $Values[$key]
    }
}

function Build-RegistryPlan {
    # ------------------------------------------------------------------
    #  Télémétrie, confidentialité, contenu grand public, IA (HKLM)
    # ------------------------------------------------------------------
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Values @{
        'AllowTelemetry'                 = 0
        'AllowDeviceNameInTelemetry'     = 0
        'LimitDiagnosticLogCollection'   = 1
        'LimitDumpCollection'            = 1
        'DoNotShowFeedbackNotifications' = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' -Values @{
        'AllowTelemetry' = 0
    }

    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\AppCompat' -Values @{
        'AITEnable'       = 0
        'DisableInventory' = 1
        'DisableUAR'      = 1
    }

    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' -Values @{
        'Disabled' = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\Windows Error Reporting' -Values @{
        'Disabled' = 1
    }

    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\SQMClient\Windows' -Values @{
        'CEIPEnable' = 0
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Microsoft\SQMClient\Windows' -Values @{
        'CEIPEnable' = 0
    }

    # Cloud Content : supprime les suggestions, publicités, applis poussées, Spotlight, etc.
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Values @{
        'DisableWindowsConsumerFeatures'              = 1
        'DisableConsumerAccountStateContent'          = 1
        'DisableCloudOptimizedContent'                = 1
        'DisableSoftLanding'                          = 1
        'DisableWindowsSpotlightFeatures'             = 1
        'DisableThirdPartySuggestions'                = 1
        'DisableTailoredExperiencesWithDiagnosticData' = 1
        'DisableCopilotPinScreen'                     = 1
        'DisableGetStarted'                           = 1
    }

    # Recall / Click to Do / Copilot
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -Values @{
        'DisableAIDataAnalysis'  = 1
        'AllowRecallEnablement'  = 0
        'AllowRecallExport'      = 0
        'TurnOffSavingSnapshots' = 1
        'DisableClickToDo'       = 1
        'DisableSettingsAgent'   = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Values @{
        'TurnOffWindowsCopilot' = 1
    }
    # Runtime Copilot : clé utilisateur (et non une stratégie HKLM)
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\WindowsCopilot' -Values @{
        'AllowCopilotRuntime' = 0
    }

    # Identifiant publicitaire, historique d'activité, recherche, localisation
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' -Values @{
        'DisabledByGroupPolicy' = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\System' -Values @{
        'EnableActivityFeed'    = 0
        'PublishUserActivities' = 0
        'UploadUserActivities'  = 0
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Windows Search' -Values @{
        'AllowCortana'                               = 0
        'CortanaConsent'                             = 0
        'DisableWebSearch'                           = 1
        'ConnectedSearchUseWeb'                      = 0
        'ConnectedSearchUseWebOverMeteredConnection' = 0
        'AllowCloudSearch'                           = 0
        'AllowSearchToUseLocation'                   = 0
        'EnableDynamicContentInWSB'                  = 0
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\LocationAndSensors' -Values @{
        'DisableLocation'         = 1
        'DisableLocationScripting' = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\FindMyDevice' -Values @{
        'AllowFindMyDevice' = 0
    }

    # Widgets, Game DVR, Delivery Optimization sans partage pair-à-pair
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Dsh' -Values @{
        'AllowNewsAndInterests' = 0
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Values @{
        'AllowGameDVR' = 0
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Values @{
        'DODownloadMode' = 0
    }

    # Métadonnées de périphériques et exécution WPBT (apps OEM injectées par le firmware)
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Device Metadata' -Values @{
        'PreventDeviceMetadataFromNetwork' = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Control\Session Manager' -Values @{
        'DisableWpbtExecution' = 1
    }

    # Ne pas recevoir les mises à jour de fonctionnalités "au plus tôt"
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Values @{
        'IsContinuousInnovationOptedIn' = 0
    }

    # IA dans les applis conservées (Bloc-notes, Paint)
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\WindowsNotepad' -Values @{
        'DisableAIFeatures' = 1
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint' -Values @{
        'DisableCocreator'          = 1
        'DisableGenerativeFill'     = 1
        'DisableImageCreator'       = 1
        'DisableGenerativeErase'    = 1
        'DisableRemoveBackground'   = 1
    }

    # Microsoft Edge : publicités, suggestions, Copilot, démarrage en arrière-plan
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Edge' -Values @{
        'NewTabPageContentEnabled'                  = 0
        'NewTabPageHideDefaultTopSites'             = 1
        'EdgeShoppingAssistantEnabled'              = 0
        'TabServicesEnabled'                        = 0
        'AlternateErrorPagesEnabled'                = 0
        'UserFeedbackAllowed'                       = 0
        'ShowRecommendationsEnabled'                = 0
        'WalletDonationEnabled'                     = 0
        'HideFirstRunExperience'                    = 1
        'ShowMicrosoftRewards'                      = 0
        'DefaultBrowserSettingEnabled'              = 0
        'DefaultBrowserSettingsCampaignEnabled'     = 0
        'SpotlightExperiencesAndRecommendationsEnabled' = 0
        'ShowAcrobatSubscriptionButton'             = 0
        'StartupBoostEnabled'                       = 0
        'BackgroundModeEnabled'                     = 0
        'PersonalizationReportingEnabled'           = 0
        'DiagnosticData'                            = 0
        'CopilotCDPPageContext'                     = 0
        'CopilotPageContext'                        = 0
        'HubsSidebarEnabled'                        = 0
        'Microsoft365CopilotChatIconEnabled'        = 0
        'EdgeEntraCopilotPageContext'               = 0
        'EdgeHistoryAISearchEnabled'                = 0
        'ComposeInlineEnabled'                      = 0
        'GenAILocalFoundationalModelSettings'       = 1
        'NewTabPageBingChatEnabled'                 = 0
        'BuiltInAIAPIsEnabled'                      = 0
        'AIGenThemesEnabled'                        = 0
        'ShareBrowsingHistoryWithCopilotSearchAllowed' = 0
    }

    # Explorateur / menu Démarrer / Paramètres
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Values @{
        'SettingsPageVisibility' = 'hide:home'
    }
    Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Explorer' -Values @{
        'HideRecommendedSection'         = 1
        'HideRecommendedPersonalizedSites' = 1
        'DisableGraphRecentItems'        = 1
    }

    # OneDrive : blocage par stratégie uniquement si on le retire
    if (-not $KeepOneDrive) {
        Add-MultiRegValues -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Values @{
            'DisableFileSyncNGSC'                   = 1
            'DisableLibrariesDefaultSaveToOneDrive' = 1
        }
        Remove-RegValueOp -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDriveSetup'
        Remove-RegValueOp -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive'
        Remove-RegValueOp -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDriveSetup'
    }

    # ------------------------------------------------------------------
    #  Réglages utilisateur (appliqués au compte courant + profil par défaut)
    # ------------------------------------------------------------------
    Add-MultiRegValues -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\Explorer' -Values @{
        'DisableSearchBoxSuggestions' = 1
        'HideRecommendedSection'      = 1
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\CloudContent' -Values @{
        'DisableSpotlightCollectionOnDesktop' = 1
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\WindowsCopilot' -Values @{
        'TurnOffWindowsCopilot' = 1
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\WindowsAI' -Values @{
        'DisableAIDataAnalysis' = 1
        'DisableClickToDo'      = 1
    }

    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Values @{
        'ShowCopilotButton'            = 0
        'CopilotPWAPin'                = 0
        'TaskbarCompanion'             = 0
        'ShowCopilotNudges'            = 0
        'RecallPin'                    = 0
        'TaskbarMn'                    = 0
        'TaskbarDa'                    = 0
        'Start_TrackProgs'             = 0
        'Start_IrisRecommendations'    = 0
        'Start_AccountNotifications'   = 0
        'ShowSyncProviderNotifications' = 0
        'HideFileExt'                  = 0
        'LaunchTo'                     = 1
        'ShouldPrelaunchFileExplorer'  = 0
    }

    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Values @{
        'ContentDeliveryAllowed'           = 0
        'SubscribedContentEnabled'         = 0
        'OemPreInstalledAppsEnabled'       = 0
        'PreInstalledAppsEnabled'          = 0
        'SilentInstalledAppsEnabled'       = 0
        'SystemPaneSuggestionsEnabled'     = 0
        'SoftLandingEnabled'               = 0
        'RotatingLockScreenOverlayEnabled' = 0
        'SubscribedContent-310093Enabled'  = 0
        'SubscribedContent-338387Enabled'  = 0
        'SubscribedContent-338388Enabled'  = 0
        'SubscribedContent-338389Enabled'  = 0
        'SubscribedContent-338393Enabled'  = 0
        'SubscribedContent-353694Enabled'  = 0
        'SubscribedContent-353696Enabled'  = 0
        'SubscribedContent-353698Enabled'  = 0
    }

    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\SystemSettings\AccountNotifications' -Values @{
        'EnableAccountNotifications' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' -Values @{
        'ScoobeSystemSettingEnabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested' -Values @{
        'Enabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.BackupReminder' -Values @{
        'Enabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Mobility' -Values @{
        'OptedIn' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\CDP' -Values @{
        'EnablePromotionalAppsForShare' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\SearchSettings' -Values @{
        'IsStoreSuggestionsEnabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Search' -Values @{
        'BackgroundAppGlobalToggle' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Values @{
        'GlobalUserDisabled' = 1
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Start' -Values @{
        'HideUserInformation' = 1
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Start\Companions\Microsoft.YourPhone_8wekyb3d8bbwe' -Values @{
        'IsEnabled' = 0
    }

    # Télémétrie / vie privée côté utilisateur
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' -Values @{
        'Enabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Privacy' -Values @{
        'TailoredExperiencesWithDiagnosticDataEnabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' -Values @{
        'HasAccepted' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Input\TIPC' -Values @{
        'Enabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\InputPersonalization' -Values @{
        'RestrictImplicitInkCollection'  = 1
        'RestrictImplicitTextCollection' = 1
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\InputPersonalization\TrainedDataStore' -Values @{
        'HarvestContacts' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Personalization\Settings' -Values @{
        'AcceptedPrivacyPolicy' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Siuf\Rules' -Values @{
        'NumberOfSIUFInPeriod' = 0
    }
    Remove-RegValueOp -Hive HKCU -Path 'Software\Microsoft\Siuf\Rules' -Name 'PeriodInNanoSeconds'
    Add-MultiRegValues -Hive HKCU -Path 'Control Panel\International\User Profile' -Values @{
        'HttpAcceptLanguageOptOut' = 1
    }

    # Game Bar / Game DVR
    Add-MultiRegValues -Hive HKCU -Path 'System\GameConfigStore' -Values @{
        'GameDVR_Enabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\GameDVR' -Values @{
        'AppCaptureEnabled' = 0
    }
    Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\GameBar' -Values @{
        'UseNexusForGameBarEnabled' = 0
    }

    # Effets visuels (optionnel)
    if ($PerformanceVisuals) {
        Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Values @{
            'EnableTransparency' = 0
        }
        Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Values @{
            'TaskbarAnimations' = 0
        }
        Add-MultiRegValues -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Values @{
            'VisualFXSetting' = 2
        }
        Add-MultiRegValues -Hive HKCU -Path 'Control Panel\Desktop' -Values @{
            'MenuShowDelay' = '0'
        }
        Add-MultiRegValues -Hive HKCU -Path 'Control Panel\Desktop\WindowMetrics' -Values @{
            'MinAnimate' = '0'
        }
    }
}

# ============================================================================
#  Services et tâches planifiées
# ============================================================================
function Add-ServiceOperations {
    # Start : 4 = Désactivé, 3 = Manuel
    $services = @(
        @{ Name = 'DiagTrack';           Start = 4 }, # Expériences des utilisateurs connectés et télémétrie
        @{ Name = 'dmwappushservice';    Start = 4 }, # Routage des messages WAP Push
        @{ Name = 'WerSvc';              Start = 4 }, # Rapport d'erreurs Windows
        @{ Name = 'MapsBroker';          Start = 4 }, # Gestionnaire de cartes téléchargées
        @{ Name = 'RetailDemo';          Start = 4 }, # Mode démo magasin
        @{ Name = 'WMPNetworkSvc';       Start = 4 }, # Partage multimédia Windows Media Player
        @{ Name = 'RemoteRegistry';      Start = 4 }, # Registre distant
        @{ Name = 'lfsvc';               Start = 4 }, # Service de géolocalisation
        @{ Name = 'WSAIFabricSvc';       Start = 3 }  # Service IA Windows (manuel, non lancé)
    )

    foreach ($svc in $services) {
        if (-not (Get-Service -Name $svc.Name -ErrorAction SilentlyContinue)) { continue }
        Add-RegValue -Hive HKLM -Path "SYSTEM\CurrentControlSet\Services\$($svc.Name)" -Name 'Start' -Value ([int]$svc.Start)
        $script:ServicesToChange.Add([pscustomobject]@{ Name = $svc.Name; Start = [int]$svc.Start })
    }
}

$script:TelemetryTasks = @(
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'Microsoft Compatibility Appraiser' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'Microsoft Compatibility Appraiser Exp' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'ProgramDataUpdater' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'StartupAppTask' },
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'Consolidator' },
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'UsbCeip' },
    @{ Path = '\Microsoft\Windows\DiskDiagnostic\';                          Name = 'Microsoft-Windows-DiskDiagnosticDataCollector' },
    @{ Path = '\Microsoft\Windows\Autochk\';                                 Name = 'Proxy' },
    @{ Path = '\Microsoft\Windows\Feedback\Siuf\';                           Name = 'DmClient' },
    @{ Path = '\Microsoft\Windows\Feedback\Siuf\';                           Name = 'DmClientOnScenarioDownload' },
    @{ Path = '\Microsoft\Windows\Maps\';                                    Name = 'MapsToastTask' },
    @{ Path = '\Microsoft\Windows\Maps\';                                    Name = 'MapsUpdateTask' },
    @{ Path = '\Microsoft\Windows\Windows Error Reporting\';                 Name = 'QueueReporting' },
    @{ Path = '\Microsoft\Windows\PerformanceTrace\';                        Name = 'ShowFeedbackToast' },
    @{ Path = '\Microsoft\Windows\Sustainability\';                          Name = 'SustainabilityTelemetry' }
)

# ============================================================================
#  Aide au registre et au profil par défaut
# ============================================================================
function Get-RegistryProviderPath {
    param(
        [ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$DefaultHive
    )

    if ($DefaultHive) {
        return "Registry::HKEY_USERS\$($script:DefaultHiveKey)\$Path"
    }
    $root = switch ($Hive) {
        'HKLM' { 'HKEY_LOCAL_MACHINE' }
        'HKCU' { 'HKEY_CURRENT_USER' }
        'HKCR' { 'HKEY_CLASSES_ROOT' }
    }
    return "Registry::$root\$Path"
}

function Set-RegValueOnPath {
    param(
        [Parameter(Mandatory = $true)][string]$RegPath,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Value
    )

    if (-not (Test-Path -LiteralPath $RegPath)) {
        $null = New-Item -Path $RegPath -Force -ErrorAction Stop
    }
    $null = New-ItemProperty -LiteralPath $RegPath -Name $Name -PropertyType $Type -Value $Value -Force -ErrorAction Stop
}

function Remove-RegValueOnPath {
    param(
        [Parameter(Mandatory = $true)][string]$RegPath,
        [Parameter(Mandatory = $true)][string]$Name
    )

    if (-not (Test-Path -LiteralPath $RegPath)) { return }
    $item = Get-ItemProperty -LiteralPath $RegPath -ErrorAction Stop
    if ($item.PSObject.Properties.Name -contains $Name) {
        Remove-ItemProperty -LiteralPath $RegPath -Name $Name -ErrorAction Stop
    }
}

function Mount-DefaultUserHive {
    $hiveFile = "$env:SystemDrive\Users\Default\NTUSER.DAT"
    if (-not (Test-Path -LiteralPath $hiveFile)) {
        Write-Log "Profil par défaut introuvable ($hiveFile) : les réglages HKCU ne seront pas appliqués aux nouveaux comptes." WARN
        return $false
    }
    if (Test-Path -LiteralPath "Registry::HKEY_USERS\$($script:DefaultHiveKey)") {
        Write-Log "La clé HKU\$($script:DefaultHiveKey) existe déjà : profil par défaut non chargé." WARN
        return $false
    }

    try {
        $output = & reg.exe load "HKU\$($script:DefaultHiveKey)" $hiveFile 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Impossible de charger le profil par défaut : $($output -join ' ')." WARN
            return $false
        }
        $script:DefaultHiveMounted = $true
        return $true
    }
    catch {
        Write-Log "Impossible de charger le profil par défaut : $($_.Exception.Message)" WARN
        return $false
    }
}

function Dismount-DefaultUserHive {
    if (-not $script:DefaultHiveMounted) { return }

    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    $output = & reg.exe unload "HKU\$($script:DefaultHiveKey)" 2>&1
    if ($LASTEXITCODE -ne 0) {
        Start-Sleep -Milliseconds 700
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        $output = & reg.exe unload "HKU\$($script:DefaultHiveKey)" 2>&1
    }

    if ($LASTEXITCODE -eq 0) {
        $script:DefaultHiveMounted = $false
        Write-Log "Profil par défaut déchargé." OK
    }
    else {
        Write-Log "Impossible de décharger le profil par défaut ($($output -join ' ')). Un redémarrage sera nécessaire pour libérer la ruche." WARN
    }
}

function Invoke-RegistryPlan {
    param(
        [Parameter(Mandatory = $true)][object[]]$Ops,
        [bool]$ApplyToDefaultHive = $true
    )

    $ok = 0; $fail = 0; $defOk = 0; $defFail = 0
    $mounted = $false

    if (-not $DryRun -and $ApplyToDefaultHive) {
        $mounted = Mount-DefaultUserHive
    }

    try {
        foreach ($op in $Ops) {
            $targets = New-Object 'System.Collections.Generic.List[object]'
            if ($op.Hive -eq 'HKCU') {
                $targets.Add([pscustomobject]@{ Path = (Get-RegistryProviderPath -Hive 'HKCU' -Path $op.Path); IsDefault = $false })
                if ($mounted) {
                    $targets.Add([pscustomobject]@{ Path = (Get-RegistryProviderPath -Hive 'HKCU' -Path $op.Path -DefaultHive); IsDefault = $true })
                }
            }
            else {
                $targets.Add([pscustomobject]@{ Path = (Get-RegistryProviderPath -Hive $op.Hive -Path $op.Path); IsDefault = $false })
            }

            foreach ($target in $targets) {
                $label = '{0}\{1} :: {2}' -f $op.Hive, $op.Path, $op.Name
                if ($op.Action -eq 'Set') {
                    Write-Detail ("Set   {0} = {1} ({2}){3}" -f $label, $op.Value, $op.Type, $(if ($target.IsDefault) { ' [profil défaut]' } else { '' }))
                }
                else {
                    Write-Detail ("Delete {0}{1}" -f $label, $(if ($target.IsDefault) { ' [profil défaut]' } else { '' }))
                }

                if ($DryRun) { continue }

                try {
                    if ($op.Action -eq 'Set') {
                        Set-RegValueOnPath -RegPath $target.Path -Name $op.Name -Type $op.Type -Value $op.Value
                    }
                    else {
                        Remove-RegValueOnPath -RegPath $target.Path -Name $op.Name
                    }

                    if ($target.IsDefault) { $defOk++ } else { $ok++ }
                }
                catch {
                    if ($target.IsDefault) { $defFail++ } else { $fail++ }
                    $suffix = ''
                    if ($target.IsDefault) { $suffix = ' [profil défaut]' }
                    Write-Log "Échec registre : $label$suffix - $($_.Exception.Message)" WARN
                }
            }
        }
    }
    finally {
        if ($mounted) { Dismount-DefaultUserHive }
    }

    return [pscustomobject]@{ Ok = $ok; Fail = $fail; DefaultOk = $defOk; DefaultFail = $defFail }
}

# ============================================================================
#  Sauvegarde
# ============================================================================
function Export-RegistryBackup {
    param(
        [Parameter(Mandatory = $true)][object[]]$Ops,
        [Parameter(Mandatory = $true)][string]$BackupDir,
        [bool]$IncludeDefaultProfile = $true
    )

    $keys = @($Ops | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique)
    $manifest = New-Object 'System.Collections.Generic.List[string]'
    $manifest.Add("# Sauvegarde du registre - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $manifest.Add("# Format : fichier<TAB>clé. Les clés absentes avant modification sont listées dans cles-creees.txt.")
    $created = New-Object 'System.Collections.Generic.List[string]'
    $index = 0
    $exported = 0

    foreach ($key in $keys) {
        $index++
        $safe = ($key -replace '[\\/:*?"<>|]', '_')
        if ($safe.Length -gt 90) { $safe = $safe.Substring(0, 90) }
        $fileName = '{0:D3}_{1}.reg' -f $index, $safe
        $fullPath = Join-Path $BackupDir $fileName

        & reg.exe export $key $fullPath /y 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $fullPath)) {
            $exported++
            $manifest.Add("$fileName`t$key")
        }
        else {
            if (Test-Path -LiteralPath $fullPath) {
                Remove-Item -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue
            }
            $created.Add($key)
            $manifest.Add("(absent avant modification)`t$key")
        }
    }

    $manifest | Set-Content -LiteralPath (Join-Path $BackupDir 'manifest.txt') -Encoding UTF8
    $created | Set-Content -LiteralPath (Join-Path $BackupDir 'cles-creees.txt') -Encoding UTF8
    Write-Log "Sauvegarde du registre : $exported clés exportées, $($created.Count) clés absentes avant modification." OK

    if ($IncludeDefaultProfile) {
        $hiveFile = "$env:SystemDrive\Users\Default\NTUSER.DAT"
        if (Test-Path -LiteralPath $hiveFile) {
            try {
                Copy-Item -LiteralPath $hiveFile -Destination (Join-Path $BackupDir 'NTUSER.DAT.default.bak') -Force -ErrorAction Stop
                Write-Log "Profil par défaut sauvegardé (NTUSER.DAT.default.bak)." OK
            }
            catch {
                Write-Log "Impossible de sauvegarder le NTUSER.DAT du profil par défaut : $($_.Exception.Message)" WARN
            }
        }
    }

    $readme = @"
Sauvegarde créée le $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') avant exécution de Invoke-EnterpriseLTSCDebloat.ps1.

Contenu :
  - *.reg              : export des clés de registre modifiées, AVANT modification.
  - manifest.txt       : correspondance fichier .reg <-> clé de registre.
  - cles-creees.txt    : clés qui n'existaient pas avant (non exportables).
  - taches-desactivees.txt : tâches planifiées désactivées, avec commandes de réactivation.
  - NTUSER.DAT.default.bak : copie du profil utilisateur par défaut.

Restaurer le registre et les tâches :
  1. Ouvrez une console PowerShell en administrateur.
  2. Dans ce dossier, exécutez :
       Get-ChildItem *.reg | ForEach-Object { reg import `$_.FullName }
  3. Les valeurs créées dans des clés qui n'existaient pas (voir cles-creees.txt) ne sont pas
     supprimées par un import : supprimez ces clés manuellement si nécessaire.
  4. Pour réactiver les tâches planifiées, exécutez les commandes listées dans taches-desactivees.txt.
  5. Pour le profil par défaut : redémarrez en environnement de récupération si besoin, puis
     remplacez C:\Users\Default\NTUSER.DAT par NTUSER.DAT.default.bak.

Autres moyens de retour arrière :
  - Point de restauration système créé par le script (si disponible) : rstrui.exe
  - Réinstaller les applications retirées depuis le Microsoft Store (wsreset -i pour le réinstaller).
  - Les réglages HKCU du compte courant peuvent être réinitialisés en supprimant les valeurs
    concernées, ou en réimportant les .reg ci-dessus.
"@
    $readme | Set-Content -LiteralPath (Join-Path $BackupDir 'LISEZ-MOI.txt') -Encoding UTF8
}

# ============================================================================
#  Point de restauration
# ============================================================================
function New-SystemRestorePoint {
    if ($SkipRestorePoint) {
        Write-Log "Point de restauration ignoré (-SkipRestorePoint). La sauvegarde du registre reste disponible." INFO
        return
    }

    try {
        Checkpoint-Computer -Description 'Debloat Enterprise vers IoT LTSC' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Log "Point de restauration système créé." OK
    }
    catch {
        Write-Log "Première tentative de point de restauration impossible : $($_.Exception.Message)" WARN
        try {
            Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
            Checkpoint-Computer -Description 'Debloat Enterprise vers IoT LTSC' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
            Write-Log "Point de restauration système créé après activation de la protection système." OK
        }
        catch {
            Write-Log "Point de restauration non créé ($($_.Exception.Message)). La sauvegarde du registre reste disponible." WARN
        }
    }
}

# ============================================================================
#  Services
# ============================================================================
function Invoke-ServiceChanges {
    param([object[]]$Services)

    $changed = 0; $failed = 0
    foreach ($svc in $Services) {
        $startup = if ($svc.Start -eq 4) { 'Disabled' } else { 'Manual' }
        try {
            Set-Service -Name $svc.Name -StartupType $startup -ErrorAction Stop
            $changed++
            Write-Log "Service $($svc.Name) : démarrage = $startup." INFO
        }
        catch {
            $failed++
            Write-Log "Impossible de configurer le service $($svc.Name) ($startup) : $($_.Exception.Message)" WARN
        }

        try {
            $current = Get-Service -Name $svc.Name -ErrorAction SilentlyContinue
            if ($current -and $current.Status -ne 'Stopped') {
                Stop-Service -Name $svc.Name -Force -ErrorAction Stop
                Write-Log "Service $($svc.Name) arrêté." INFO
            }
        }
        catch {
            Write-Log "Impossible d'arrêter le service $($svc.Name) : $($_.Exception.Message)" WARN
        }
    }

    Write-Log "Services configurés : $changed (échecs : $failed)." INFO
}

# ============================================================================
#  Tâches planifiées
# ============================================================================
function Disable-TelemetryTasks {
    $allTasks = @{}
    try {
        foreach ($found in @(Get-ScheduledTask -ErrorAction Stop)) {
            $allTasks["$($found.TaskPath)$($found.TaskName)"] = $found
        }
    }
    catch {
        Write-Log "Impossible d'énumérer les tâches planifiées : $($_.Exception.Message)" WARN
        return
    }

    $disabled = 0; $failed = 0
    $disabledTasks = New-Object 'System.Collections.Generic.List[object]'
    foreach ($task in $script:TelemetryTasks) {
        $fullName = "$($task.Path)$($task.Name)"
        if (-not $allTasks.ContainsKey($fullName)) {
            Write-Detail "Tâche absente : $fullName"
            continue
        }
        if ($allTasks[$fullName].State -eq 'Disabled') {
            Write-Detail "Tâche déjà désactivée : $fullName"
            continue
        }
        try {
            Disable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop | Out-Null
            $disabled++
            $disabledTasks.Add([pscustomobject]@{ Path = $task.Path; Name = $task.Name })
            Write-Log "Tâche planifiée désactivée : $fullName" INFO
        }
        catch {
            $failed++
            Write-Log "Impossible de désactiver la tâche $fullName : $($_.Exception.Message)" WARN
        }
    }
    Write-Log "Tâches de télémétrie désactivées : $disabled (échecs : $failed)." INFO

    if ($script:BackupDir) {
        try {
            $lines = New-Object 'System.Collections.Generic.List[string]'
            $lines.Add("# Tâches planifiées désactivées le $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
            $lines.Add("# Pour les réactiver, exécutez ces commandes dans une console PowerShell élevée :")
            if ($disabledTasks.Count -eq 0) {
                $lines.Add("# (aucune tâche nouvellement désactivée lors de cette exécution)")
            }
            foreach ($t in $disabledTasks) {
                if ($t.Path -match "'" -or $t.Name -match "'") { continue }
                $lines.Add("Enable-ScheduledTask -TaskPath '$($t.Path)' -TaskName '$($t.Name)'")
            }
            $lines | Set-Content -LiteralPath (Join-Path $script:BackupDir 'taches-desactivees.txt') -Encoding UTF8
        }
        catch {
            Write-Log "Impossible d'écrire la liste des tâches désactivées : $($_.Exception.Message)" WARN
        }
    }
}

# ============================================================================
#  Applications
# ============================================================================
function Test-IsKeptByPattern {
    param([string]$Name)
    foreach ($pattern in $script:KeepPatterns) {
        if ($Name -like $pattern) { return $true }
    }
    foreach ($pattern in $script:ProtectedAppPatterns) {
        if ($Name -like $pattern) { return $true }
    }
    return $false
}

function Get-ProvisionedPackageBaseName {
    # PackageName d'un paquet provisionné : Nom_Version_Architecture_~_Editeur
    # (le nom du paquet ne contient jamais de tiret bas).
    param([Parameter(Mandatory = $true)][string]$PackageName)
    if ($PackageName -match '^([^_]+)_') { return $Matches[1] }
    return $PackageName
}

function Get-AppInventory {
    param([bool]$IncludeProvisioned = $false)

    $installed = @()
    $provisioned = @()
    $gotAllUsers = $false

    if ($script:IsAdmin) {
        try {
            $installed = @(Get-AppxPackage -AllUsers -ErrorAction Stop)
            $gotAllUsers = $true
        }
        catch {
            $installed = @()
        }
    }
    if (-not $gotAllUsers) {
        try { $installed = @(Get-AppxPackage -ErrorAction SilentlyContinue) } catch { $installed = @() }
    }

    if ($IncludeProvisioned -and $script:IsAdmin) {
        try {
            $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
        }
        catch {
            Write-Log "Inventaire des paquets provisionnés indisponible : $($_.Exception.Message)" WARN
        }
    }

    return [pscustomobject]@{ Installed = $installed; Provisioned = $provisioned }
}

function Get-PresentTargetApps {
    param([object]$Inventory)
    $present = @()
    $present += @($Inventory.Installed | ForEach-Object { $_.Name } | Where-Object { $script:TargetApps -contains $_ })
    $present += @($Inventory.Provisioned | ForEach-Object { Get-ProvisionedPackageBaseName -PackageName $_.PackageName } | Where-Object { $script:TargetApps -contains $_ })
    return @($present | Sort-Object -Unique)
}

function Remove-TargetApps {
    Write-Log "Suppression des applications ciblées..." STEP
    $before = Get-AppInventory -IncludeProvisioned:$script:IsAdmin

    # 1) Paquets installés (tous utilisateurs si possible)
    $installedMatches = @(
        $before.Installed |
            Where-Object { $script:TargetApps -contains $_.Name } |
            Sort-Object PackageFullName -Unique
    )
    $removedInstalled = 0; $failedInstalled = 0

    foreach ($pkg in $installedMatches) {
        $done = $false
        try {
            Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
            $done = $true
        }
        catch {
            try {
                Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                $done = $true
            }
            catch {
                Write-Detail "Échec du retrait de $($pkg.PackageFullName) : $($_.Exception.Message)"
            }
        }
        if ($done) {
            $removedInstalled++
            Write-Detail "Retiré : $($pkg.PackageFullName)"
        }
        else {
            $failedInstalled++
        }
    }
    Write-Log "Applications installées retirées : $removedInstalled (échecs : $failedInstalled)." INFO

    # 2) Paquets provisionnés (empêche la réinstallation pour les nouveaux profils)
    $provisionedMatches = @(
        $before.Provisioned |
            Where-Object { $script:TargetApps -contains (Get-ProvisionedPackageBaseName -PackageName $_.PackageName) }
    )
    $removedProvisioned = 0; $failedProvisioned = 0
    foreach ($pkg in $provisionedMatches) {
        try {
            Remove-AppxProvisionedPackage -Online -PackageName $pkg.PackageName -AllUsers -ErrorAction Stop | Out-Null
            $removedProvisioned++
            Write-Detail "Déprovisionné : $($pkg.PackageName)"
        }
        catch {
            $failedProvisioned++
            Write-Log "Échec du déprovisionnement de $($pkg.PackageName) : $($_.Exception.Message)" WARN
        }
    }
    Write-Log "Paquets provisionnés retirés : $removedProvisioned (échecs : $failedProvisioned)." INFO

    # 3) Vérification
    $after = Get-AppInventory -IncludeProvisioned:$script:IsAdmin
    $remainingInstalled = @($after.Installed | ForEach-Object { $_.Name } | Where-Object { $script:TargetApps -contains $_ } | Sort-Object -Unique)
    $remainingProvisioned = @($after.Provisioned | ForEach-Object { Get-ProvisionedPackageBaseName -PackageName $_.PackageName } | Where-Object { $script:TargetApps -contains $_ } | Sort-Object -Unique)

    if ($remainingInstalled.Count -gt 0) {
        Write-Log ("Applications encore présentes pour au moins un compte : {0}" -f ($remainingInstalled -join ', ')) WARN
    }
    else {
        Write-Log "Aucune application ciblée restante dans les paquets installés." OK
    }
    if ($remainingProvisioned.Count -gt 0) {
        Write-Log ("Paquets provisionnés encore présents : {0}" -f ($remainingProvisioned -join ', ')) WARN
    }
    else {
        Write-Log "Aucun paquet provisionné ciblé restant." OK
    }

    return [pscustomobject]@{
        RemovedInstalled     = $removedInstalled
        FailedInstalled      = $failedInstalled
        RemovedProvisioned   = $removedProvisioned
        FailedProvisioned    = $failedProvisioned
        RemainingInstalled   = $remainingInstalled
        RemainingProvisioned = $remainingProvisioned
    }
}

# ============================================================================
#  OneDrive
# ============================================================================
function Remove-OneDriveClient {
    if ($script:KeepOneDrive) {
        Write-Log "OneDrive conservé (-KeepOneDrive) : désinstallation et stratégies de blocage ignorées." INFO
        return
    }

    Write-Log "Désinstallation de OneDrive..." STEP

    foreach ($proc in @(Get-Process -Name OneDrive -ErrorAction SilentlyContinue)) {
        try {
            Stop-Process -Id $proc.Id -Force -ErrorAction Stop
            Write-Detail "Processus OneDrive arrêté (PID $($proc.Id))."
        }
        catch {
            Write-Log "Impossible d'arrêter le processus OneDrive (PID $($proc.Id)) : $($_.Exception.Message)" WARN
        }
    }

    $setups = @(
        "$env:SystemRoot\System32\OneDriveSetup.exe",
        "$env:SystemRoot\SysWOW64\OneDriveSetup.exe",
        "$env:ProgramFiles\Microsoft OneDrive\OneDriveSetup.exe",
        "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDriveSetup.exe",
        "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDriveSetup.exe"
    ) | Where-Object { $_ } | Select-Object -Unique

    $ran = $false
    foreach ($setup in $setups) {
        if (-not (Test-Path -LiteralPath $setup)) { continue }
        $ran = $true
        try {
            Write-Log "Exécution de $setup /uninstall..." INFO
            $proc = Start-Process -FilePath $setup -ArgumentList '/uninstall' -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
            Write-Log "Désinstalleur OneDrive terminé (code de sortie $($proc.ExitCode))." INFO
        }
        catch {
            Write-Log "Échec du désinstalleur OneDrive ($setup) : $($_.Exception.Message)" WARN
        }
    }
    if (-not $ran) {
        Write-Log "Aucun programme de désinstallation OneDrive trouvé (déjà absent ?)." INFO
    }

    # Tâches planifiées OneDrive restantes
    try {
        $oneDriveTasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskName -like '*OneDrive*' -or $_.TaskPath -like '*OneDrive*' })
        foreach ($task in $oneDriveTasks) {
            try {
                Unregister-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -Confirm:$false -ErrorAction Stop
                Write-Log "Tâche OneDrive supprimée : $($task.TaskPath)$($task.TaskName)" INFO
            }
            catch {
                Write-Log "Impossible de supprimer la tâche OneDrive $($task.TaskPath)$($task.TaskName) : $($_.Exception.Message)" WARN
            }
        }
    }
    catch {
        Write-Log "Impossible de nettoyer les tâches planifiées OneDrive : $($_.Exception.Message)" WARN
    }

    $remaining = @(
        "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe",
        "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe",
        "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe"
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

    if (@($remaining).Count -gt 0) {
        Write-Log ("OneDrive semble encore présent : {0}. Vous pouvez le désinstaller via Paramètres > Applications." -f (@($remaining) -join ', ')) WARN
    }
    else {
        Write-Log "OneDrive désinstallé (ou déjà absent)." OK
    }
    Write-Log "Vos fichiers déjà présents dans le dossier OneDrive ne sont pas supprimés." INFO
}

# ============================================================================
#  Programme principal
# ============================================================================
try {
    Write-Host ''
    Write-Host '======================================================================' -ForegroundColor Cyan
    Write-Host '  Windows 11 Enterprise -> configuration proche IoT Enterprise LTSC' -ForegroundColor Cyan
    Write-Host '======================================================================' -ForegroundColor Cyan
    Write-Host ''

    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Log "Windows PowerShell 5.1 ou supérieur est requis." ERROR
        exit 1
    }

    if ($PSVersionTable.PSEdition -eq 'Core') {
        Write-Log "PowerShell 7 (pwsh) détecté : ce script doit être exécuté avec Windows PowerShell 5.1 (powershell.exe), car les commandes Appx ne sont pas fiables sous PowerShell 7." ERROR
        Write-Host '  Chemin : %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe' -ForegroundColor Yellow
        exit 1
    }

    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        if (-not $DryRun) {
            Write-Log "PowerShell 32 bits détecté. Relancez le script avec le PowerShell 64 bits (par défaut depuis le menu Démarrer) pour éviter les redirections de registre." ERROR
            Write-Host '  Chemin 64 bits : %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe' -ForegroundColor Yellow
            exit 1
        }
        Write-Log "DryRun en PowerShell 32 bits : les modifications réelles nécessiteront PowerShell 64 bits." WARN
    }

    $script:IsAdmin = Test-IsAdministrator
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $currentVersion = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $editionId = [string]$currentVersion.EditionID
    $build = [int]$os.BuildNumber

    Write-Log "Système : $($os.Caption) | Édition : $editionId | Build : $build.$($currentVersion.UBR) | PowerShell : $($PSVersionTable.PSVersion)" INFO

    if ($build -lt 22000) {
        Write-Log "Ce script cible Windows 11 (build 22000 ou supérieur). Build détecté : $build." ERROR
        exit 1
    }

    $allowedEditions = @('Enterprise', 'EnterpriseN', 'EnterpriseS', 'EnterpriseSN', 'IoTEnterprise', 'IoTEnterpriseS', 'IoTEnterpriseSN', 'Education', 'EducationN')
    if ($allowedEditions -notcontains $editionId) {
        Write-Log "Édition non prise en charge : '$editionId'. Ce script cible Windows 11 Enterprise, Enterprise LTSC, IoT Enterprise LTSC ou Education." ERROR
        exit 1
    }

    if ($editionId -match 'S$' -or $editionId -like 'IoT*') {
        Write-Log "Cette édition est déjà de type LTSC/IoT LTSC : le script retirera surtout les applis ajoutées et appliquera les réglages LTSC." INFO
    }

    if (-not $script:IsAdmin -and -not $DryRun) {
        Write-Host ''
        Write-Log "Ce script doit être exécuté dans une console PowerShell élevée (Administrateur)." ERROR
        Write-Host '  Clic droit sur PowerShell > Exécuter en tant qu''administrateur, puis relancez le script.' -ForegroundColor Yellow
        Write-Host '  Pour prévisualiser sans élévation : .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun' -ForegroundColor Yellow
        exit 1
    }

    if (-not $script:IsAdmin -and $DryRun) {
        Write-Log "DryRun sans élévation : inventaire limité au compte courant, paquets provisionnés non visibles." WARN
    }

    # Liste des motifs à conserver (accepte aussi "A,B" via powershell.exe -File)
    $keepPatternsList = New-Object 'System.Collections.Generic.List[string]'
    foreach ($entry in @($KeepApps)) {
        if ($null -eq $entry) { continue }
        foreach ($part in ([string]$entry -split ',')) {
            $trimmed = $part.Trim()
            if ($trimmed) { $keepPatternsList.Add($trimmed) }
        }
    }
    $script:KeepPatterns = @($keepPatternsList | Select-Object -Unique)
    $keepStoreEffective = $KeepStore
    if (-not $keepStoreEffective) {
        foreach ($pattern in $script:KeepPatterns) {
            if ('Microsoft.WindowsStore' -like $pattern) { $keepStoreEffective = $true; break }
        }
    }

    $targets = New-Object 'System.Collections.Generic.List[string]'
    foreach ($name in $script:CoreBloatApps) {
        if (-not (Test-IsKeptByPattern -Name $name)) { $targets.Add($name) }
    }
    if ($RemoveEssentials) {
        foreach ($name in $script:EssentialApps) {
            if (-not (Test-IsKeptByPattern -Name $name)) { $targets.Add($name) }
        }
    }
    if (-not $keepStoreEffective) {
        foreach ($name in $script:StoreApps) {
            if (-not (Test-IsKeptByPattern -Name $name)) { $targets.Add($name) }
        }
    }
    $script:TargetApps = @($targets | Select-Object -Unique)

    # Construction du plan registre / services
    Build-RegistryPlan
    Add-ServiceOperations

    Write-Host ''
    Write-Log ("Plan : {0} applications ciblées | {1} opérations registre | {2} services | {3} tâches planifiées." -f $script:TargetApps.Count, $script:RegOps.Count, $script:ServicesToChange.Count, $script:TelemetryTasks.Count) INFO
    Write-Log ("Microsoft Store : {0} | OneDrive : {1} | Accessoires : {2} | Effets visuels : {3}" -f $(if ($keepStoreEffective) { 'conservé' } else { 'retiré' }), $(if ($KeepOneDrive) { 'conservé' } else { 'retiré' }), $(if ($RemoveEssentials) { 'retirés' } else { 'conservés' }), $(if ($PerformanceVisuals) { 'allégés' } else { 'par défaut' })) INFO

    # ------------------------------------------------------------------
    #  Mode simulation
    # ------------------------------------------------------------------
    if ($DryRun) {
        Write-Host ''
        Write-Log "MODE DRY-RUN : aucune modification ne sera effectuée." DRYRUN
        Write-Log ("Applications ciblées ({0}) : {1}" -f $script:TargetApps.Count, ($script:TargetApps -join ', ')) DRYRUN

        $inventory = Get-AppInventory -IncludeProvisioned:$script:IsAdmin
        $present = @(Get-PresentTargetApps -Inventory $inventory)
        if ($present.Count -gt 0) {
            Write-Log ("  Présentes maintenant ({0}) : {1}" -f $present.Count, ($present -join ', ')) DRYRUN
        }
        else {
            Write-Log "  Aucune application ciblée présente dans l'inventaire accessible." DRYRUN
        }
        if (-not $script:IsAdmin) {
            Write-Log "  Les paquets provisionnés ne sont pas visibles sans élévation (relancez en admin pour l'inventaire complet)." DRYRUN
        }

        $keyCount = @($script:RegOps | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique).Count
        Write-Log ("Registre : {0} opérations sur {1} clés (les opérations HKCU visent aussi le profil par défaut)." -f $script:RegOps.Count, $keyCount) DRYRUN
        Write-Log ("Services à configurer : {0}" -f ((@($script:ServicesToChange | ForEach-Object { "$($_.Name) (Start=$($_.Start))" })) -join ', ')) DRYRUN

        $existingTasks = @()
        try {
            $map = @{}
            foreach ($t in @(Get-ScheduledTask -ErrorAction Stop)) { $map["$($t.TaskPath)$($t.TaskName)"] = $t.State }
            foreach ($t in $script:TelemetryTasks) {
                $full = "$($t.Path)$($t.Name)"
                if ($map.ContainsKey($full) -and $map[$full] -ne 'Disabled') { $existingTasks += $full }
            }
        }
        catch { }
        Write-Log ("Tâches planifiées qui seraient désactivées ({0}) : {1}" -f $existingTasks.Count, $(if ($existingTasks.Count -gt 0) { $existingTasks -join ', ' } else { 'aucune' })) DRYRUN

        if ($KeepOneDrive) {
            Write-Log "OneDrive : conservé." DRYRUN
        }
        else {
            Write-Log "OneDrive : désinstallation via OneDriveSetup.exe /uninstall, nettoyage des tâches et blocage de synchronisation." DRYRUN
        }
        Write-Log "DryRun terminé. Relancez sans -DryRun dans une console élevée pour appliquer." DRYRUN
        exit 0
    }

    # ------------------------------------------------------------------
    #  Confirmation
    # ------------------------------------------------------------------
    if (-not $Force) {
        Write-Host ''
        Write-Host 'Cette opération va notamment :' -ForegroundColor Yellow
        Write-Host ("  - retirer {0} applications ciblées (dont {1})" -f $script:TargetApps.Count, $(if ($keepStoreEffective) { 'hors Microsoft Store' } else { 'le Microsoft Store' })) -ForegroundColor Yellow
        if (-not $KeepOneDrive) { Write-Host '  - désinstaller OneDrive (sans supprimer vos fichiers)' -ForegroundColor Yellow }
        Write-Host '  - modifier des stratégies, services et tâches planifiées' -ForegroundColor Yellow
        Write-Host '  - créer un point de restauration et une sauvegarde du registre' -ForegroundColor Yellow
        Write-Host ''
        try {
            $answer = Read-Host 'Tapez OUI pour continuer (ou -Force pour éviter cette question)'
        }
        catch {
            $answer = ''
        }
        if ($answer -notmatch '^(o|oui|y|yes)$') {
            Write-Log "Opération annulée. Aucune modification effectuée." INFO
            exit 0
        }
    }

    # ------------------------------------------------------------------
    #  Dossiers de log et de sauvegarde
    # ------------------------------------------------------------------
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $baseDir = Join-Path $env:ProgramData 'EnterpriseLTSC-Debloat'
    $logDir = Join-Path $baseDir 'Logs'
    $backupDir = Join-Path $baseDir "Backup\$stamp"

    try {
        New-Item -ItemType Directory -Path $logDir -Force -ErrorAction Stop | Out-Null
        New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop | Out-Null
    }
    catch {
        Write-Log "Impossible de créer les dossiers de travail sous $baseDir : $($_.Exception.Message)" ERROR
        exit 1
    }

    $script:LogPath = Join-Path $logDir "debloat-$stamp.log"
    $script:BackupDir = $backupDir
    Write-Log "Journal : $($script:LogPath)" INFO
    Write-Log "Sauvegarde : $backupDir" INFO
    Write-Log ("Options : KeepStore={0} KeepOneDrive={1} RemoveEssentials={2} PerformanceVisuals={3} KeepApps='{4}'" -f $KeepStore, $KeepOneDrive, $RemoveEssentials, $PerformanceVisuals, ($script:KeepPatterns -join ',')) INFO

    # ------------------------------------------------------------------
    #  1. Point de restauration
    # ------------------------------------------------------------------
    New-SystemRestorePoint

    # ------------------------------------------------------------------
    #  2. Sauvegarde du registre et du profil par défaut
    # ------------------------------------------------------------------
    Write-Log "Sauvegarde du registre avant modification..." STEP
    Export-RegistryBackup -Ops $script:RegOps -BackupDir $backupDir -IncludeDefaultProfile:$true

    # ------------------------------------------------------------------
    #  3. Registre (HKLM + HKCU + profil par défaut)
    # ------------------------------------------------------------------
    Write-Log "Application des stratégies et réglages registre..." STEP
    $regResult = Invoke-RegistryPlan -Ops $script:RegOps -ApplyToDefaultHive:$true
    Write-Log ("Registre : {0} valeurs appliquées, {1} échecs (profil courant) ; {2} appliquées, {3} échecs (profil par défaut)." -f $regResult.Ok, $regResult.Fail, $regResult.DefaultOk, $regResult.DefaultFail) INFO
    if ($regResult.Fail -eq 0 -and $regResult.DefaultFail -eq 0) {
        Write-Log "Stratégies registre appliquées." OK
    }

    # ------------------------------------------------------------------
    #  4. Services
    # ------------------------------------------------------------------
    Write-Log "Configuration des services..." STEP
    Invoke-ServiceChanges -Services @($script:ServicesToChange)

    # ------------------------------------------------------------------
    #  5. Tâches planifiées
    # ------------------------------------------------------------------
    Write-Log "Désactivation des tâches de télémétrie..." STEP
    Disable-TelemetryTasks

    # ------------------------------------------------------------------
    #  6. Applications
    # ------------------------------------------------------------------
    $appResult = Remove-TargetApps

    # ------------------------------------------------------------------
    #  7. OneDrive
    # ------------------------------------------------------------------
    Remove-OneDriveClient

    # ------------------------------------------------------------------
    #  8. Résumé final
    # ------------------------------------------------------------------
    Write-Host ''
    Write-Log "===================== TERMINÉ =====================" OK
    Write-Log ("Applications retirées : {0} installées + {1} provisionnées." -f $appResult.RemovedInstalled, $appResult.RemovedProvisioned) INFO
    Write-Log ("Échecs applications : {0} installées + {1} provisionnées." -f $appResult.FailedInstalled, $appResult.FailedProvisioned) INFO
    if ($appResult.RemainingInstalled.Count -gt 0 -or $appResult.RemainingProvisioned.Count -gt 0) {
        Write-Log "Certaines applications n'ont pas pu être retirées : consultez les avertissements ci-dessus." WARN
    }
    Write-Log ("Avertissements : {0} | Erreurs : {1}" -f $script:WarningCount, $script:ErrorCount) INFO
    Write-Log "Sauvegarde : $backupDir" INFO
    Write-Log "Journal : $($script:LogPath)" INFO
    Write-Host ''
    Write-Log "Déconnectez-vous et reconnectez-vous (ou redémarrez) pour appliquer complètement les réglages Démarrer/barre des tâches." INFO
    if (-not $keepStoreEffective) {
        Write-Log "Le Microsoft Store a été retiré (comme sur IoT LTSC). Pour le réinstaller plus tard : wsreset -i" INFO
        Write-Log "Winget/App Installer est conservé ; les applis modernes peuvent être réinstallées via winget ou sideload MSIX." INFO
    }
    Write-Log "Defender, Windows Update, le pare-feu, Edge et les frameworks n'ont pas été désactivés." INFO
    exit 0
}
catch {
    Write-Log "Erreur inattendue : $($_.Exception.Message)" ERROR
    Write-Log "Emplacement : $($_.InvocationInfo.PositionMessage)" ERROR
    exit 1
}
