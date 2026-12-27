<#
.SYNOPSIS
    Transforme Windows 11 Enterprise / Education en configuration proche de Windows 11 IoT Enterprise LTSC.

.DESCRIPTION
    Script de débloatage agressif mais encadré pour Windows 11 Enterprise, Enterprise LTSC,
    IoT Enterprise LTSC et Education (build 22000+). Il retire les applications grand public,
    OneDrive, les fonctions IA/Copilot/Recall, les publicités et suggestions, la télémétrie,
    les tâches planifiées et services de télémétrie, puis applique des stratégies proches
    d'une installation LTSC.

    Par défaut, le script demande votre accord pour chaque catégorie de modifications (applications
    grand public, Store, OneDrive, télémétrie, publicités, vie privée, IA, recherche, Edge, etc.) en
    expliquant brièvement ce que chaque catégorie apporte. Réponses : O (oui), N (non), A (tout
    accepter), R (tout refuser), ? (détails) ; Entrée seule = Non. Un récapitulatif puis une
    confirmation finale OUI sont demandés avant toute modification. -Force accepte tout sans question.

    Par défaut, le Microsoft Store est retiré (comme sur IoT LTSC). Utilisez -KeepStore pour le garder
    (la catégorie Store n'est alors plus proposée).
    Par défaut, OneDrive est désinstallé. Utilisez -KeepOneDrive pour le garder (la catégorie
    OneDrive n'est alors plus proposée).
    Les accessoires Windows (Bloc-notes, Paint, Photos, Capture, Calculatrice, Horloge,
    Appareil photo, Enregistreur vocal, Lecteur multimédia, Terminal) sont conservés.
    Utilisez -RemoveEssentials pour les retirer aussi (la catégorie Accessoires est alors proposée).

    Ce que le script NE fait PAS :
      - ne désactive jamais Defender, Windows Update, le pare-feu, BITS, WpnService, Edge Update ;
      - ne supprime pas Edge, WebView2, les frameworks .NET/VC++/UI.Xaml/WinAppRuntime ;
      - ne coupe pas la recherche locale, l'indexation, l'imprimante, l'audio, le réseau ou SysMain ;
      - ne modifie pas le plan d'alimentation ;
      - ne supprime aucun fichier personnel (dossier OneDrive inclus).

    Garde-fous : avant toute modification (et après filtrage par vos choix), une fonction d'invariants
    de sécurité vérifie le plan (applications, services, registre, tâches) et interrompt le script si
    une opération vise un composant protégé (Defender, Windows Update, pare-feu, BITS, WpnService,
    Edge Update, SysMain, recherche locale, imprimante, audio, réseau, runtimes Appx, Edge/WebView2,
    tâches de maintenance).

.PARAMETER DryRun
    Simule tout : affiche le plan et les catégories avec leur apport, sans poser de question ni
    modifier le système. Fonctionne sans élévation (inventaire partiel).

.PARAMETER Force
    Accepte toutes les catégories proposées sans poser aucune question (récapitulatif et confirmation
    finale ignorés). À utiliser aussi pour une exécution automatisée.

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
    .\Invoke-EnterpriseLTSCDebloat.ps1

.EXAMPLE
    .\Invoke-EnterpriseLTSCDebloat.ps1 -RemoveEssentials -PerformanceVisuals

.EXAMPLE
    .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore -KeepOneDrive -Force

.NOTES
    Version : 1.2.0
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
$script:ScriptVersion = '1.2.0'
$script:LogPath = $null
$script:BackupDir = $null
$script:WarningCount = 0
$script:ErrorCount = 0
$script:IsAdmin = $false
$script:KeepPatterns = @()
$script:TargetApps = @()
$script:KeepStoreEffective = $false
$script:DefaultHiveKey = '_EnterpriseDebloatDefault'
$script:DefaultHiveMounted = $false
$script:RegOps = New-Object 'System.Collections.Generic.List[object]'
$script:ServicesToChange = New-Object 'System.Collections.Generic.List[object]'
$script:CurrentCategory = $null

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
        try {
            Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 -ErrorAction Stop
        }
        catch {
            Write-Verbose "Impossible d'écrire dans le journal : $($_.Exception.Message)"
        }
    }
}

function Write-Detail {
    param([string]$Message)
    if ($script:LogPath) {
        try {
            $line = '[{0}] [DETAIL] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
            Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 -ErrorAction Stop
        }
        catch {
            Write-Verbose "Impossible d'écrire le détail dans le journal : $($_.Exception.Message)"
        }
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

# Catalogue ordonné des catégories de modifications proposées à l'utilisateur.
# Chaque opération (application, service, registre, tâche) porte l'identifiant de sa catégorie.
$script:ModificationCatalog = @(
    @{
        Id      = 'Apps'
        Title   = 'Applications grand public'
        Benefit = "Retire les applis préinstallées non essentielles (Bing, Copilot, Teams, Xbox, Dev Home…) : moins de processus en arrière-plan, d'espace disque et de mises à jour imposées."
        Content = "Désinstallation des applications grand public ciblées (liste complète dans docs/OPTIONS.md) pour tous les comptes et retrait des paquets provisionnés. Les accessoires Windows, Edge, WebView2, les runtimes et winget sont conservés."
    },
    @{
        Id      = 'Store'
        Title   = 'Microsoft Store'
        Benefit = "Retire la boutique et son application d'achat, comme sur IoT LTSC, et masque « Rechercher des applications dans le Microsoft Store » : système plus léger (réinstallation possible avec wsreset -i)."
        Content = "Désinstallation de Microsoft.WindowsStore et Microsoft.StorePurchaseApp, puis réglages NoUseStoreOpenWith (HKLM et HKCU)."
    },
    @{
        Id      = 'Accessories'
        Title   = 'Accessoires Windows'
        Benefit = "Retire aussi les accessoires fournis par défaut (Bloc-notes, Paint, Photos, Terminal…) : encore moins d'applis et de mises à jour à gérer."
        Content = "Désinstallation des 11 accessoires Windows (option -RemoveEssentials) : Bloc-notes, Paint, Photos, Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal, Lecteur multimédia et Terminal."
    },
    @{
        Id      = 'OneDrive'
        Title   = 'OneDrive'
        Benefit = "Désinstalle OneDrive (sans supprimer vos fichiers) et bloque sa synchronisation : moins de processus au démarrage et de rappels."
        Content = "Arrêt du client, exécution de OneDriveSetup.exe /uninstall, suppression des tâches OneDrive, blocage des stratégies de synchronisation et des entrées de démarrage automatique."
    },
    @{
        Id      = 'Telemetry'
        Title   = 'Télémétrie et diagnostics'
        Benefit = "Réduit la télémétrie au minimum et coupe les rapports d'erreurs, les demandes de commentaires et l'assistant de compatibilité (PCA) : moins de collecte et d'activité en arrière-plan."
        Content = "Stratégies DataCollection, AppCompat (dont DisablePCA), Windows Error Reporting, SQM/CEIP et fréquence des demandes de commentaires (SIUF)."
    },
    @{
        Id      = 'Ads'
        Title   = 'Publicités et suggestions'
        Benefit = "Coupe les publicités, suggestions et contenus poussés (écran de verrouillage, Démarrer, notifications, Paramètres, partage) : interface plus sobre et moins de trafic en arrière-plan."
        Content = "Contenu grand public et suggestions (CloudContent HKLM et HKCU), ContentDeliveryManager (dont l'écran de verrouillage tournant), notifications suggérées, offres mobiles et partage promotionnel."
    },
    @{
        Id      = 'Privacy'
        Title   = 'Vie privée'
        Benefit = "Désactive le suivi publicitaire, l'historique d'activité, la personnalisation par télémétrie, la saisie et la dictée en ligne, l'historique du presse-papiers et les applications en arrière-plan."
        Content = "Identifiant publicitaire, historique d'activité et presse-papiers (historique et partage inter-appareils), saisie et reconnaissance vocale en ligne, collecte d'encre et de texte, contacts et langue."
    },
    @{
        Id      = 'AI'
        Title   = 'IA, Copilot et Recall'
        Benefit = "Désactive Copilot, Recall (captures d'écran), Click to Do et les fonctions IA de Paint, du Bloc-notes et du menu contextuel : moins de traitements en arrière-plan et de données analysées."
        Content = "Stratégies WindowsAI, WindowsCopilot, Paint et Bloc-notes, blocage de l'entrée « Ask Copilot », runtime Copilot et boutons ou épingles Copilot et Recall (Explorateur)."
    },
    @{
        Id      = 'Search'
        Title   = 'Recherche et localisation'
        Benefit = "Désactive Bing, Cortana et la recherche cloud dans la recherche Windows ainsi que la géolocalisation : recherche locale plus directe et moins de requêtes sortantes (l'indexation locale est conservée)."
        Content = "Stratégies Windows Search (web, cloud, Cortana, contenu dynamique), localisation et « Localiser mon appareil », réglages utilisateur de recherche et suggestions du Store."
    },
    @{
        Id      = 'WidgetsGame'
        Title   = 'Widgets et jeux'
        Benefit = "Désactive le tableau Widgets, les widgets sur l'écran de verrouillage et l'enregistrement de jeux (Game DVR) : moins de contenu et de capture en arrière-plan."
        Content = "Stratégies Dsh (AllowNewsAndInterests, DisableWidgetsBoard, DisableWidgetsOnLockScreen), GameDVR, Game Bar et bouton Widgets de la barre des tâches."
    },
    @{
        Id      = 'Edge'
        Title   = 'Microsoft Edge'
        Benefit = "Allège Edge : coupe publicités, suggestions, widgets, campagnes et fonctions IA, ainsi que le démarrage et l'exécution en arrière-plan (le navigateur et ses mises à jour sont conservés)."
        Content = "32 stratégies Microsoft Edge (nouvel onglet, achats, récompenses, Copilot et IA, barre latérale, démarrage anticipé, mode arrière-plan, recherches visuelles et tendances)."
    },
    @{
        Id      = 'Explorer'
        Title   = 'Explorateur, Démarrer et barre des tâches'
        Benefit = "Masque les recommandations, publicités et raccourcis dans l'Explorateur, le Démarrer et la barre des tâches, et affiche les extensions de fichiers : interface plus proche d'une LTSC."
        Content = "Recommandations et éléments récents, suggestions de recherche, Page d'accueil des Paramètres, bouton Chat/Teams, barre des tâches et écran Démarrer (informations, applications compagnon)."
    },
    @{
        Id      = 'System'
        Title   = 'Système, firmware et mises à jour'
        Benefit = "Bloque les métadonnées de périphériques en ligne, l'exécution WPBT (programmes OEM du firmware), l'assistance à distance et le partage pair-à-pair des mises à jour : moins de télémétrie OEM et de changements non maîtrisés."
        Content = "Device Metadata, WPBT (Session Manager), IsContinuousInnovationOptedIn=0, assistance à distance (Terminal Services) et Delivery Optimization sans partage pair-à-pair. Windows Update n'est pas désactivé."
    },
    @{
        Id      = 'Services'
        Title   = 'Services en arrière-plan'
        Benefit = "Désactive ou passe en manuel 11 services non essentiels (télémétrie, erreurs, cartes, démo, localisation, diagnostics, compatibilité) : moins de processus résidents et de mémoire utilisée."
        Content = "DiagTrack, dmwappushservice, WerSvc, MapsBroker, RetailDemo, WMPNetworkSvc, RemoteRegistry et lfsvc désactivés ; WSAIFabricSvc, DPS et PcaSvc en manuel. Sécurité, mises à jour, réseau, son et impression conservés."
    },
    @{
        Id      = 'Tasks'
        Title   = 'Tâches planifiées'
        Benefit = "Désactive 32 tâches planifiées de télémétrie, de collecte et de compatibilité : moins de réveils et de travail en arrière-plan."
        Content = "Application Experience, CEIP, commentaires, rapports d'erreurs, localisation, cartes, Flighting, partage multimédia, téléchargement de modèles vocaux, PerfTrack, etc. Les tâches de mise à jour, de maintenance, SysMain et Windows Search sont protégées."
    },
    @{
        Id      = 'Visuals'
        Title   = 'Effets visuels (performance)'
        Benefit = "Coupe la transparence, les animations, le délai des menus et le préchargement de l'Explorateur : interface plus réactive (option -PerformanceVisuals)."
        Content = "Transparence, animations de la barre des tâches, effets visuels « Ajuster pour obtenir les meilleures performances », délai des menus, animation des fenêtres et préchargement de l'Explorateur."
    }
)

function Get-ModificationCatalog {
    return @($script:ModificationCatalog | ForEach-Object { [pscustomobject]$_ })
}

# Frameworks, runtimes, shell et composants système à ne jamais retirer, même avec -RemoveEssentials.
$script:ProtectedAppPatterns = @(
    # Frameworks et runtimes Appx
    'Microsoft.UI.Xaml*',
    'Microsoft.VCLibs*',
    'Microsoft.WindowsAppRuntime*',
    'Microsoft.WindowsAppRuntime.CBS*',
    'Microsoft.NET.Native.*',
    # Navigateur et composants Web
    'Microsoft.MicrosoftEdge*',
    'Microsoft.Win32WebViewHost*',
    # Shell, session et expérience de connexion
    'Microsoft.Windows.ShellExperienceHost*',
    'Microsoft.Windows.StartMenuExperienceHost*',
    'Microsoft.Windows.Search*',
    'Microsoft.Windows.CloudExperienceHost*',
    'MicrosoftWindows.Client.CBS*',
    'MicrosoftWindows.Client.Core*',
    'MicrosoftWindows.Client.FileExp*',
    'Microsoft.AAD.BrokerPlugin*',
    'Microsoft.AccountsControl*',
    'Microsoft.LockApp*',
    'Microsoft.Windows.SecureAssessmentBrowser*',
    # Sécurité de Windows
    'Microsoft.Windows.SecHealthUI*',
    # Gestionnaire de paquets (winget)
    'Microsoft.DesktopAppInstaller*'
)

# Services de sécurité et de maintenance : aucune opération de service ni de registre sur leurs clés.
$script:ProtectedServices = @(
    'WinDefend', 'WdNisSvc', 'Sense', 'SecurityHealthService', 'wscsvc', 'webthreatdefsvc', 'webthreatdefusersvc',
    'SgrmAgent', 'SgrmBroker',                                             # System Guard
    'mpssvc', 'MpsSvc', 'SharedAccess',                                    # Pare-feu (mpssvc ; MpsSvc = alias historique)
    'wuauserv', 'UsoSvc', 'WaaSMedicSvc', 'DoSvc', 'CryptSvc', 'TrustedInstaller', # Windows Update et dépendances
    'BITS', 'WpnService', 'WpnUserService*', 'edgeupdate', 'edgeupdatem',  # Transfert, notifications Push, Edge Update
    'SysMain', 'Spooler',                                                  # Préchargement mémoire et impression
    'WSearch', 'Dnscache', 'Dhcp', 'nsi', 'LanmanWorkstation',             # Recherche locale, réseau et partage de fichiers
    'ProfSvc', 'SamSs', 'KeyIso',                                          # Sessions, comptes et clés
    'AudioSrv', 'AudioEndpointBuilder',                                    # Audio
    'EventLog', 'RpcSs', 'DcomLaunch', 'Power', 'PlugPlay', 'BrokerInfrastructure', 'Schedule', 'gpsvc'
)

# Clés de registre interdites (motifs avec jokers, préfixés par la ruche).
$script:ProtectedRegistryPathPatterns = @(
    'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender*',
    'HKLM\SOFTWARE\Microsoft\Windows Defender*',
    'HKLM\SOFTWARE\Policies\Microsoft\WindowsFirewall*',
    'HKLM\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy*',
    'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate*',
    'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate*',
    'HKLM\SOFTWARE\Microsoft\WindowsUpdate\Auto Update*',
    'HKLM\SOFTWARE\Policies\Microsoft\Windows\BITS*'
)

# Noms de valeurs interdits où qu'ils soient (garde-fou contre une régression future).
$script:ForbiddenRegistryValueNames = @(
    'DisableAntiSpyware', 'DisableAntiVirus', 'DisableRealtimeMonitoring', 'DisableBehaviorMonitoring',
    'DisableIOAVProtection', 'DisableScriptScanning', 'DisableArchiveScanning', 'DisableIntrusionPreventionSystem',
    'DisableBlockAtFirstSeen', 'DisableSecurityHealthService', 'DisableFirewall', 'EnableFirewall',
    'NoAutoUpdate', 'DoNotConnectToWindowsUpdateInternetLocations', 'DisableWindowsUpdateAccess',
    'RemoveWindowsUpdateAccess', 'SetDisableUXWUAccess'
)

# Tâches planifiées interdites (mises à jour, maintenance, sécurité, sauvegarde système).
$script:ProtectedTaskPathPatterns = @(
    '\Microsoft\Windows\UpdateOrchestrator\*',
    '\Microsoft\Windows\WindowsUpdate\*',
    '\Microsoft\Windows\WaaSMedic\*',
    '\Microsoft\Windows\Maintenance\*',
    '\Microsoft\Windows\Registry\*',
    '\Microsoft\Windows\Defrag\*',
    '\Microsoft\Windows\BitLocker\*',
    '\Microsoft\Windows\SystemRestore\*',
    '\Microsoft\Windows\Windows Defender\*',
    '\Microsoft\Windows\Sysmain\*',
    '\Microsoft\Windows\Windows Search\*'
)

# ============================================================================
#  Invariants de sécurité
# ============================================================================
function Test-IsProtectedApp {
    param([Parameter(Mandatory = $true)][string]$Name)
    foreach ($pattern in $script:ProtectedAppPatterns) {
        if ($Name -like $pattern) { return $true }
    }
    return $false
}

function Test-IsProtectedService {
    param([Parameter(Mandatory = $true)][string]$Name)
    foreach ($pattern in $script:ProtectedServices) {
        if ($Name -like $pattern) { return $true }
    }
    return $false
}

function Test-IsForbiddenRegistryOperation {
    param(
        [Parameter(Mandatory = $true)][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [AllowEmptyString()][string]$Name = ''
    )

    $fullPath = '{0}\{1}' -f $Hive, $Path
    foreach ($pattern in $script:ProtectedRegistryPathPatterns) {
        if ($fullPath -like $pattern) { return $true }
    }

    if ($Hive -ieq 'HKLM' -and $Path -match '^SYSTEM\\CurrentControlSet\\Services\\([^\\]+)(\\|$)') {
        if (Test-IsProtectedService -Name $Matches[1]) { return $true }
    }

    foreach ($forbidden in $script:ForbiddenRegistryValueNames) {
        if ($Name -ieq $forbidden) { return $true }
    }
    return $false
}

function Test-IsProtectedTask {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )
    $fullName = "$Path$Name"
    foreach ($pattern in $script:ProtectedTaskPathPatterns) {
        if ($fullName -like $pattern) { return $true }
    }
    return $false
}

function Get-SafetyInvariantViolation {
    param(
        [string[]]$TargetApps = @(),
        [object[]]$Services = @(),
        [object[]]$RegistryOps = @(),
        [object[]]$Tasks = @()
    )

    $violations = New-Object 'System.Collections.Generic.List[string]'

    foreach ($app in @($TargetApps)) {
        if ([string]::IsNullOrWhiteSpace([string]$app)) {
            $violations.Add('Application ciblée vide ou nulle.')
            continue
        }
        if (Test-IsProtectedApp -Name ([string]$app)) {
            $violations.Add("Application protégée ciblée : $app")
        }
    }

    foreach ($svc in @($Services)) {
        if ($null -eq $svc) { continue }
        $name = [string]$svc.Name
        if ([string]::IsNullOrWhiteSpace($name)) {
            $violations.Add('Service ciblé sans nom.')
            continue
        }
        if (Test-IsProtectedService -Name $name) {
            $violations.Add("Service protégé ciblé : $name")
        }
        $start = [int]$svc.Start
        if ($start -ne 3 -and $start -ne 4) {
            $violations.Add("Service ${name} : type de démarrage non autorisé ($start) ; seuls 3 (manuel) et 4 (désactivé) sont permis.")
        }
    }

    foreach ($op in @($RegistryOps)) {
        if ($null -eq $op) { continue }
        if (Test-IsForbiddenRegistryOperation -Hive ([string]$op.Hive) -Path ([string]$op.Path) -Name ([string]$op.Name)) {
            $violations.Add("Opération registre interdite : $($op.Hive)\$($op.Path) :: $($op.Name)")
        }
    }

    foreach ($task in @($Tasks)) {
        if ($null -eq $task) { continue }
        if (Test-IsProtectedTask -Path ([string]$task.Path) -Name ([string]$task.Name)) {
            $violations.Add("Tâche planifiée protégée ciblée : $($task.Path)$($task.Name)")
        }
    }

    return @($violations)
}

function Assert-SafetyInvariant {
    param(
        [string[]]$TargetApps = @(),
        [object[]]$Services = @(),
        [object[]]$RegistryOps = @(),
        [object[]]$Tasks = @()
    )

    $violations = @(Get-SafetyInvariantViolation -TargetApps $TargetApps -Services $Services -RegistryOps $RegistryOps -Tasks $Tasks)
    if ($violations.Count -gt 0) {
        throw ("Invariants de sécurité violés :`n  - " + ($violations -join "`n  - "))
    }
}

# ============================================================================
#  Construction des opérations registre
# ============================================================================
function Resolve-OperationCategory {
    param([string]$Category = '')

    $resolved = if ([string]::IsNullOrWhiteSpace($Category)) { [string]$script:CurrentCategory } else { $Category }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        throw 'Catégorie de modification manquante pour une opération du plan.'
    }
    $known = $false
    foreach ($definition in $script:ModificationCatalog) {
        if ($definition.Id -eq $resolved) { $known = $true; break }
    }
    if (-not $known) {
        throw "Catégorie de modification inconnue : $resolved"
    }
    return $resolved
}

function Add-RegValue {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][AllowEmptyString()]$Value,
        [string]$Category = ''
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
        Action   = 'Set'
        Hive     = $Hive
        Path     = $Path
        Name     = $Name
        Type     = $type
        Value    = $val
        Category = (Resolve-OperationCategory -Category $Category)
    })
}

function Add-RegValueDeletion {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Category = ''
    )

    $script:RegOps.Add([pscustomobject]@{
        Action   = 'Delete'
        Hive     = $Hive
        Path     = $Path
        Name     = $Name
        Type     = $null
        Value    = $null
        Category = (Resolve-OperationCategory -Category $Category)
    })
}

function Add-RegValueSet {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('HKLM', 'HKCU', 'HKCR')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][hashtable]$Values,
        [string]$Category = ''
    )

    foreach ($key in $Values.Keys) {
        Add-RegValue -Hive $Hive -Path $Path -Name $key -Value $Values[$key] -Category $Category
    }
}

function Initialize-RegistryPlan {
    param(
        [switch]$KeepOneDrive,
        [switch]$PerformanceVisuals,
        [switch]$KeepStore
    )

    $script:RegOps.Clear()
    $script:CurrentCategory = $null

    # ------------------------------------------------------------------
    #  Télémétrie et diagnostics
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'Telemetry'
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Values @{
        'AllowTelemetry'                 = 0
        'AllowDeviceNameInTelemetry'     = 0
        'LimitDiagnosticLogCollection'   = 1
        'LimitDumpCollection'            = 1
        'DoNotShowFeedbackNotifications' = 1
        'DisableOneSettingsDownloads'    = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' -Values @{
        'AllowTelemetry' = 0
    }
    # Compatibilité : inventaire, assistant de compatibilité (PCA), données d'usage
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\AppCompat' -Values @{
        'AITEnable'        = 0
        'DisableInventory' = 1
        'DisableUAR'       = 1
        'DisablePCA'       = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' -Values @{
        'Disabled' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\Windows Error Reporting' -Values @{
        'Disabled' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\SQMClient\Windows' -Values @{
        'CEIPEnable' = 0
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\SQMClient\Windows' -Values @{
        'CEIPEnable' = 0
    }
    # Demandes de commentaires (SIUF)
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Siuf\Rules' -Values @{
        'NumberOfSIUFInPeriod' = 0
    }
    Add-RegValueDeletion -Hive HKCU -Path 'Software\Microsoft\Siuf\Rules' -Name 'PeriodInNanoSeconds'

    # ------------------------------------------------------------------
    #  Publicités et suggestions
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'Ads'
    # Cloud Content (portée machine) : contenu grand public, applis poussées, Copilot sur l'écran de verrouillage, Get Started
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Values @{
        'DisableWindowsConsumerFeatures'     = 1
        'DisableConsumerAccountStateContent' = 1
        'DisableCloudOptimizedContent'       = 1
        'DisableSoftLanding'                 = 1
        'DisableCopilotPinScreen'            = 1
        'DisableGetStarted'                  = 1
    }
    # Stratégies CloudContent de portée utilisateur (appliquées au compte courant et au profil par défaut)
    Add-RegValueSet -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\CloudContent' -Values @{
        'DisableSpotlightCollectionOnDesktop'             = 1
        'DisableWindowsSpotlightFeatures'                 = 1
        'DisableWindowsSpotlightOnSettings'               = 1
        'DisableWindowsSpotlightOnActionCenter'           = 1
        'DisableWindowsSpotlightWindowsWelcomeExperience' = 1
        'DisableThirdPartySuggestions'                    = 1
    }
    # Contenus poussés, suggestions et écran de verrouillage tournant
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Values @{
        'ContentDeliveryAllowed'           = 0
        'SubscribedContentEnabled'         = 0
        'OemPreInstalledAppsEnabled'       = 0
        'PreInstalledAppsEnabled'          = 0
        'SilentInstalledAppsEnabled'       = 0
        'SystemPaneSuggestionsEnabled'     = 0
        'SoftLandingEnabled'               = 0
        'RotatingLockScreenEnabled'        = 0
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
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\SystemSettings\AccountNotifications' -Values @{
        'EnableAccountNotifications' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' -Values @{
        'ScoobeSystemSettingEnabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested' -Values @{
        'Enabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.BackupReminder' -Values @{
        'Enabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Mobility' -Values @{
        'OptedIn' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\CDP' -Values @{
        'EnablePromotionalAppsForShare' = 0
    }

    # ------------------------------------------------------------------
    #  Vie privée
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'Privacy'
    # Identifiant publicitaire (machine et utilisateur), historique d'activité et presse-papiers
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' -Values @{
        'DisabledByGroupPolicy' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\System' -Values @{
        'EnableActivityFeed'        = 0
        'PublishUserActivities'     = 0
        'UploadUserActivities'      = 0
        'AllowCrossDeviceClipboard' = 0
        'AllowClipboardHistory'     = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\CloudContent' -Values @{
        'DisableTailoredExperiencesWithDiagnosticData' = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' -Values @{
        'Enabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Privacy' -Values @{
        'TailoredExperiencesWithDiagnosticDataEnabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' -Values @{
        'HasAccepted' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Input\TIPC' -Values @{
        'Enabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\InputPersonalization' -Values @{
        'RestrictImplicitInkCollection'  = 1
        'RestrictImplicitTextCollection' = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\InputPersonalization\TrainedDataStore' -Values @{
        'HarvestContacts' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Personalization\Settings' -Values @{
        'AcceptedPrivacyPolicy' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Control Panel\International\User Profile' -Values @{
        'HttpAcceptLanguageOptOut' = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Values @{
        'GlobalUserDisabled' = 1
    }

    # ------------------------------------------------------------------
    #  IA, Copilot et Recall
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'AI'
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -Values @{
        'DisableAIDataAnalysis'  = 1
        'AllowRecallEnablement'  = 0
        'AllowRecallExport'      = 0
        'TurnOffSavingSnapshots' = 1
        'DisableClickToDo'       = 1
        'DisableSettingsAgent'   = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Values @{
        'TurnOffWindowsCopilot' = 1
    }
    # Masque l'entrée "Ask Copilot" du menu contextuel (GUID du gestionnaire de shell Copilot).
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked' -Values @{
        '{CB3B0003-8088-4EDE-8769-8B354AB2FF8C}' = ''
    }
    # Runtime Copilot : clé utilisateur (et non une stratégie HKLM)
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\WindowsCopilot' -Values @{
        'AllowCopilotRuntime' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\WindowsCopilot' -Values @{
        'TurnOffWindowsCopilot' = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\WindowsAI' -Values @{
        'DisableAIDataAnalysis' = 1
        'DisableClickToDo'      = 1
    }
    # IA dans les applis conservées (Bloc-notes, Paint)
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\WindowsNotepad' -Values @{
        'DisableAIFeatures' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint' -Values @{
        'DisableCocreator'        = 1
        'DisableGenerativeFill'   = 1
        'DisableImageCreator'     = 1
        'DisableGenerativeErase'  = 1
        'DisableRemoveBackground' = 1
    }
    # Boutons et épingles Copilot / Recall dans l'Explorateur
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Values @{
        'ShowCopilotButton' = 0
        'CopilotPWAPin'     = 0
        'ShowCopilotNudges' = 0
        'RecallPin'         = 0
    }

    # ------------------------------------------------------------------
    #  Recherche et localisation
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'Search'
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Windows Search' -Values @{
        'AllowCortana'                               = 0
        'CortanaConsent'                             = 0
        'DisableWebSearch'                           = 1
        'ConnectedSearchUseWeb'                      = 0
        'ConnectedSearchUseWebOverMeteredConnection' = 0
        'AllowCloudSearch'                           = 0
        'AllowSearchToUseLocation'                   = 0
        'EnableDynamicContentInWSB'                  = 0
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\LocationAndSensors' -Values @{
        'DisableLocation'          = 1
        'DisableLocationScripting' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\FindMyDevice' -Values @{
        'AllowFindMyDevice' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\SearchSettings' -Values @{
        'IsStoreSuggestionsEnabled' = 0
        'IsDynamicSearchBoxEnabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Search' -Values @{
        'BackgroundAppGlobalToggle' = 0
        'BingSearchEnabled'         = 0
        'CortanaConsent'            = 0
        'ShowCortanaButton'         = 0
    }

    # ------------------------------------------------------------------
    #  Widgets et jeux
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'WidgetsGame'
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Dsh' -Values @{
        'AllowNewsAndInterests'      = 0
        'DisableWidgetsBoard'        = 1
        'DisableWidgetsOnLockScreen' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Values @{
        'AllowGameDVR' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'System\GameConfigStore' -Values @{
        'GameDVR_Enabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\GameDVR' -Values @{
        'AppCaptureEnabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\GameBar' -Values @{
        'UseNexusForGameBarEnabled' = 0
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Values @{
        'TaskbarDa' = 0
    }

    # ------------------------------------------------------------------
    #  Microsoft Edge
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'Edge'
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Edge' -Values @{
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
        'AddressBarTrendingSuggestEnabled'          = 0
        'VisualSearchEnabled'                       = 0
    }

    # ------------------------------------------------------------------
    #  Explorateur, Démarrer et barre des tâches
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'Explorer'
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Values @{
        'SettingsPageVisibility' = 'hide:home'
    }
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Explorer' -Values @{
        'HideRecommendedSection'           = 1
        'HideRecommendedPersonalizedSites' = 1
        'DisableGraphRecentItems'          = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\Explorer' -Values @{
        'DisableSearchBoxSuggestions'      = 1
        'HideRecommendedSection'           = 1
        'HideRecommendedPersonalizedSites' = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Values @{
        'TaskbarMn'                     = 0
        'TaskbarCompanion'              = 0
        'Start_TrackProgs'              = 0
        'Start_IrisRecommendations'     = 0
        'Start_AccountNotifications'    = 0
        'ShowSyncProviderNotifications' = 0
        'HideFileExt'                   = 0
        'LaunchTo'                      = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Start' -Values @{
        'HideUserInformation' = 1
    }
    Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Start\Companions\Microsoft.YourPhone_8wekyb3d8bbwe' -Values @{
        'IsEnabled' = 0
    }

    # ------------------------------------------------------------------
    #  Système, firmware et mises à jour
    # ------------------------------------------------------------------
    $script:CurrentCategory = 'System'
    # Métadonnées de périphériques et exécution WPBT (apps OEM injectées par le firmware)
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Device Metadata' -Values @{
        'PreventDeviceMetadataFromNetwork' = 1
    }
    Add-RegValueSet -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Control\Session Manager' -Values @{
        'DisableWpbtExecution' = 1
    }
    # Ne pas recevoir les mises à jour de fonctionnalités "au plus tôt"
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Values @{
        'IsContinuousInnovationOptedIn' = 0
    }
    # Assistance à distance désactivée (n'affecte pas le Bureau à distance)
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' -Values @{
        'fAllowToGetHelp'   = 0
        'fAllowUnsolicited' = 0
    }
    # Delivery Optimization sans partage pair-à-pair (les mises à jour restent actives)
    Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Values @{
        'DODownloadMode' = 0
    }

    # ------------------------------------------------------------------
    #  Microsoft Store (si retiré) : masque "Rechercher des applications dans le Microsoft Store"
    # ------------------------------------------------------------------
    if (-not $KeepStore) {
        $script:CurrentCategory = 'Store'
        Add-RegValue -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\Explorer' -Name 'NoUseStoreOpenWith' -Value 1
        Add-RegValue -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\Explorer' -Name 'NoUseStoreOpenWith' -Value 1
    }

    # ------------------------------------------------------------------
    #  OneDrive (si retiré) : blocage par stratégie et entrées de démarrage
    # ------------------------------------------------------------------
    if (-not $KeepOneDrive) {
        $script:CurrentCategory = 'OneDrive'
        Add-RegValueSet -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Values @{
            'DisableFileSyncNGSC'                   = 1
            'DisableLibrariesDefaultSaveToOneDrive' = 1
        }
        Add-RegValueDeletion -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDriveSetup'
        Add-RegValueDeletion -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive'
        Add-RegValueDeletion -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDriveSetup'
    }

    # ------------------------------------------------------------------
    #  Effets visuels (optionnel)
    # ------------------------------------------------------------------
    if ($PerformanceVisuals) {
        $script:CurrentCategory = 'Visuals'
        Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Values @{
            'EnableTransparency' = 0
        }
        Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Values @{
            'TaskbarAnimations'           = 0
            'ShouldPrelaunchFileExplorer' = 0
        }
        Add-RegValueSet -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Values @{
            'VisualFXSetting' = 2
        }
        Add-RegValueSet -Hive HKCU -Path 'Control Panel\Desktop' -Values @{
            'MenuShowDelay' = '0'
        }
        Add-RegValueSet -Hive HKCU -Path 'Control Panel\Desktop\WindowMetrics' -Values @{
            'MinAnimate' = '0'
        }
    }

    $script:CurrentCategory = $null
}

# ============================================================================
#  Services et tâches planifiées
# ============================================================================
function Add-ServiceOperation {
    param([string[]]$AvailableServices)

    $script:ServicesToChange.Clear()

    # Start : 4 = Désactivé, 3 = Manuel. Aucun service protégé ne peut figurer ici (voir invariants).
    $services = @(
        @{ Name = 'DiagTrack';           Start = 4 }, # Expériences des utilisateurs connectés et télémétrie
        @{ Name = 'dmwappushservice';    Start = 4 }, # Routage des messages WAP Push
        @{ Name = 'WerSvc';              Start = 4 }, # Rapport d'erreurs Windows
        @{ Name = 'MapsBroker';          Start = 4 }, # Gestionnaire de cartes téléchargées
        @{ Name = 'RetailDemo';          Start = 4 }, # Mode démo magasin
        @{ Name = 'WMPNetworkSvc';       Start = 4 }, # Partage multimédia Windows Media Player
        @{ Name = 'RemoteRegistry';      Start = 4 }, # Registre distant
        @{ Name = 'lfsvc';               Start = 4 }, # Service de géolocalisation
        @{ Name = 'WSAIFabricSvc';       Start = 3 }, # Service IA Windows (manuel, non lancé)
        @{ Name = 'DPS';                 Start = 3 }, # Service de stratégie de diagnostic (manuel, à la demande)
        @{ Name = 'PcaSvc';              Start = 3 }  # Assistant de compatibilité des programmes (manuel, à la demande)
    )

    $previousCategory = $script:CurrentCategory
    $script:CurrentCategory = 'Services'

    # -AvailableServices permet aux tests de s'affranchir des services réellement installés.
    $lookup = $null
    if ($null -ne $AvailableServices) {
        $lookup = @{}
        foreach ($available in @($AvailableServices)) { $lookup[[string]$available] = $true }
    }

    foreach ($svc in $services) {
        if (Test-IsProtectedService -Name $svc.Name) {
            Write-Log "Service protégé ignoré : $($svc.Name)" WARN
            continue
        }
        if ($null -ne $lookup) {
            if (-not $lookup.ContainsKey([string]$svc.Name)) { continue }
        }
        elseif (-not (Get-Service -Name $svc.Name -ErrorAction SilentlyContinue)) {
            continue
        }
        Add-RegValue -Hive HKLM -Path "SYSTEM\CurrentControlSet\Services\$($svc.Name)" -Name 'Start' -Value ([int]$svc.Start)
        $script:ServicesToChange.Add([pscustomobject]@{ Name = $svc.Name; Start = [int]$svc.Start; Category = 'Services' })
    }
    $script:CurrentCategory = $previousCategory
}

$script:TelemetryTasks = @(
    # Application Experience / compatibilité et télémétrie
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'Microsoft Compatibility Appraiser' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'Microsoft Compatibility Appraiser Exp' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'ProgramDataUpdater' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'StartupAppTask' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'MareBackup' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'PcaPatchDbTask' },
    @{ Path = '\Microsoft\Windows\Application Experience\';                  Name = 'SdbinstMergeDbTask' },
    # Expérience client, diagnostic, erreurs
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'Consolidator' },
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'UsbCeip' },
    @{ Path = '\Microsoft\Windows\DiskDiagnostic\';                          Name = 'Microsoft-Windows-DiskDiagnosticDataCollector' },
    @{ Path = '\Microsoft\Windows\Autochk\';                                 Name = 'Proxy' },
    @{ Path = '\Microsoft\Windows\Feedback\Siuf\';                           Name = 'DmClient' },
    @{ Path = '\Microsoft\Windows\Feedback\Siuf\';                           Name = 'DmClientOnScenarioDownload' },
    @{ Path = '\Microsoft\Windows\Windows Error Reporting\';                 Name = 'QueueReporting' },
    @{ Path = '\Microsoft\Windows\PerformanceTrace\';                        Name = 'ShowFeedbackToast' },
    @{ Path = '\Microsoft\Windows\Sustainability\';                          Name = 'SustainabilityTelemetry' },
    # Recensement de l'appareil et localisation
    @{ Path = '\Microsoft\Windows\Device Information\';                      Name = 'Device' },
    @{ Path = '\Microsoft\Windows\Device Information\';                      Name = 'Device User' },
    @{ Path = '\Microsoft\Windows\Location\';                                Name = 'WindowsActionDialog' },
    @{ Path = '\Microsoft\Windows\Maps\';                                    Name = 'MapsToastTask' },
    @{ Path = '\Microsoft\Windows\Maps\';                                    Name = 'MapsUpdateTask' },
    # Pré-création d'objets COM cachés (SYSTEM) et cache OneSettings
    @{ Path = '\Microsoft\Windows\CloudExperienceHost\';                     Name = 'CreateObjectTask' },
    @{ Path = '\Microsoft\Windows\Shell\';                                   Name = 'CreateObjectTask' },
    @{ Path = '\Microsoft\Windows\Flighting\OneSettings\';                   Name = 'RefreshCache' },
    # Données d'usage des fonctionnalités (les tâches ReconcileFeatures, ReconcileConfigs et
    # SafeguardsReconciliation sont volontairement conservées pour les déploiements et protections de mise à jour).
    @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\';                 Name = 'UsageDataReporting' },
    @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\';                 Name = 'UsageDataFlushing' },
    @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\';                 Name = 'UsageDataReceiver' },
    @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\';                 Name = 'GovernedFeatureUsageProcessing' },
    @{ Path = '\Microsoft\Windows\Flighting\FeatureConfig\';                 Name = 'BootstrapUsageDataReporting' },
    # Partage multimédia, modèles vocaux et suivi de performances
    @{ Path = '\Microsoft\Windows\Windows Media Sharing\';                  Name = 'UpdateLibrary' },
    @{ Path = '\Microsoft\Windows\Speech\';                                  Name = 'SpeechModelDownloadTask' },
    @{ Path = '\Microsoft\Windows\PerfTrack\';                               Name = 'BackgroundConfigSurveyor' }
)

foreach ($telemetryTask in $script:TelemetryTasks) {
    $telemetryTask['Category'] = 'Tasks'
}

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

function Write-RegValueOnPath {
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

function Clear-RegValueOnPath {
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
    $hiveKey = "HKU\$($script:DefaultHiveKey)"

    if (-not (Test-Path -LiteralPath $hiveFile)) {
        Write-Log "Profil par défaut introuvable ($hiveFile) : les réglages HKCU ne seront pas appliqués aux nouveaux comptes." WARN
        return $false
    }

    # Ruche résiduelle d'une exécution interrompue : tenter de la décharger avant de continuer.
    if (Test-Path -LiteralPath "Registry::HKEY_USERS\$($script:DefaultHiveKey)") {
        Write-Log "Ruche résiduelle HKU\$($script:DefaultHiveKey) détectée : tentative de déchargement..." WARN
        $unloaded = $false
        for ($attempt = 1; $attempt -le 2; $attempt++) {
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            $unloadOutput = & reg.exe unload $hiveKey 2>&1
            if ($LASTEXITCODE -eq 0) {
                $unloaded = $true
                break
            }
            Start-Sleep -Milliseconds (400 * $attempt)
        }
        if (-not $unloaded) {
            Write-Log "Impossible de décharger la ruche résiduelle HKU\$($script:DefaultHiveKey) ($($unloadOutput -join ' ')) : profil par défaut non chargé." WARN
            return $false
        }
        Write-Log "Ruche résiduelle HKU\$($script:DefaultHiveKey) déchargée." INFO
    }

    try {
        $output = & reg.exe load $hiveKey $hiveFile 2>&1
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
    param([int]$MaxAttempts = 3)

    if (-not $script:DefaultHiveMounted) { return $true }

    $hiveKey = "HKU\$($script:DefaultHiveKey)"
    $output = @()
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        $output = & reg.exe unload $hiveKey 2>&1
        if ($LASTEXITCODE -eq 0) {
            $script:DefaultHiveMounted = $false
            Write-Log "Profil par défaut déchargé." OK
            return $true
        }
        Start-Sleep -Milliseconds (500 * $attempt)
    }

    Write-Log "Impossible de décharger le profil par défaut ($($output -join ' ')). Un redémarrage sera nécessaire pour libérer la ruche." WARN
    return $false
}

function Invoke-RegistryPlan {
    param(
        [Parameter(Mandatory = $true)][object[]]$Ops,
        [bool]$ApplyToDefaultHive = $true,
        [switch]$DryRun
    )

    $ok = 0; $fail = 0; $defOk = 0; $defFail = 0
    $mounted = $false
    $dismounted = $true

    if (-not $DryRun -and $ApplyToDefaultHive) {
        $mounted = Mount-DefaultUserHive
    }

    try {
        foreach ($op in $Ops) {
            if (Test-IsForbiddenRegistryOperation -Hive ([string]$op.Hive) -Path ([string]$op.Path) -Name ([string]$op.Name)) {
                Write-Log ("Opération registre interdite ignorée : {0}\{1} :: {2}" -f $op.Hive, $op.Path, $op.Name) WARN
                continue
            }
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
                        Write-RegValueOnPath -RegPath $target.Path -Name $op.Name -Type $op.Type -Value $op.Value
                    }
                    else {
                        Clear-RegValueOnPath -RegPath $target.Path -Name $op.Name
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
        if ($mounted) { $dismounted = Dismount-DefaultUserHive }
    }

    return [pscustomobject]@{
        Ok                    = $ok
        Fail                  = $fail
        DefaultOk             = $defOk
        DefaultFail           = $defFail
        DefaultProfileApplied = $mounted
        DefaultHiveReleased   = $dismounted
    }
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
    param([switch]$Skip)

    if ($Skip) {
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
function Invoke-ServiceChange {
    param([object[]]$Services)

    $changed = 0; $failed = 0
    foreach ($svc in $Services) {
        if (Test-IsProtectedService -Name ([string]$svc.Name)) {
            Write-Log "Service protégé ignoré : $($svc.Name)" WARN
            continue
        }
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
function Disable-TelemetryTask {
    param([object[]]$Tasks = $null)

    if ($null -eq $Tasks) { $Tasks = $script:TelemetryTasks }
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
    foreach ($task in @($Tasks)) {
        $fullName = "$($task.Path)$($task.Name)"
        if (Test-IsProtectedTask -Path ([string]$task.Path) -Name ([string]$task.Name)) {
            Write-Log "Tâche planifiée protégée ignorée : $fullName" WARN
            continue
        }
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
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [AllowEmptyCollection()][string[]]$Patterns = @()
    )
    foreach ($pattern in @($Patterns)) {
        if ($Name -like $pattern) { return $true }
    }
    return (Test-IsProtectedApp -Name $Name)
}

function ConvertTo-KeepPatternList {
    # Accepte aussi "A,B" via powershell.exe -File, supprime les espaces et les doublons.
    param([string[]]$Entries = @())

    $patterns = New-Object 'System.Collections.Generic.List[string]'
    foreach ($entry in @($Entries)) {
        if ($null -eq $entry) { continue }
        foreach ($part in ([string]$entry -split ',')) {
            $trimmed = $part.Trim()
            if ($trimmed) { $patterns.Add($trimmed) }
        }
    }
    return @($patterns | Select-Object -Unique)
}

function Test-IsStoreKept {
    param(
        [switch]$KeepStore,
        [string[]]$KeepPatterns = @()
    )
    if ($KeepStore) { return $true }
    foreach ($pattern in @($KeepPatterns)) {
        if ('Microsoft.WindowsStore' -like $pattern) { return $true }
    }
    return $false
}

function Get-CandidateAppPlan {
    # Plan candidat des applications avec leur catégorie de consentement (avant filtrage des choix).
    param(
        [string[]]$KeepPatterns = @(),
        [switch]$KeepStore,
        [switch]$RemoveEssentials
    )

    $plan = New-Object 'System.Collections.Generic.List[object]'
    $seen = @{}
    $add = {
        param([string]$Name, [string]$Category)
        if ($seen.ContainsKey($Name)) { return }
        $seen[$Name] = $true
        $plan.Add([pscustomobject]@{ Name = $Name; Category = $Category })
    }

    foreach ($name in $script:CoreBloatApps) {
        if (-not (Test-IsKeptByPattern -Name $name -Patterns $KeepPatterns)) { & $add $name 'Apps' }
    }
    if ($RemoveEssentials) {
        foreach ($name in $script:EssentialApps) {
            if (-not (Test-IsKeptByPattern -Name $name -Patterns $KeepPatterns)) { & $add $name 'Accessories' }
        }
    }
    if (-not $KeepStore) {
        foreach ($name in $script:StoreApps) {
            if (-not (Test-IsKeptByPattern -Name $name -Patterns $KeepPatterns)) { & $add $name 'Store' }
        }
    }
    return $plan.ToArray()
}

function Get-TargetAppList {
    param(
        [string[]]$KeepPatterns = @(),
        [switch]$KeepStore,
        [switch]$RemoveEssentials
    )

    return @(Get-CandidateAppPlan -KeepPatterns $KeepPatterns -KeepStore:$KeepStore -RemoveEssentials:$RemoveEssentials | ForEach-Object { $_.Name })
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

function Get-PresentTargetApp {
    param(
        [object]$Inventory,
        [string[]]$TargetApps = @()
    )
    $candidates = if (@($TargetApps).Count -gt 0) { @($TargetApps) } else { @($script:TargetApps) }
    $present = @()
    $present += @($Inventory.Installed | ForEach-Object { $_.Name } | Where-Object { $candidates -contains $_ })
    $present += @($Inventory.Provisioned | ForEach-Object { Get-ProvisionedPackageBaseName -PackageName $_.PackageName } | Where-Object { $candidates -contains $_ })
    return @($present | Sort-Object -Unique)
}

function Remove-TargetApp {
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
        if (Test-IsProtectedApp -Name ([string]$pkg.Name)) {
            Write-Log "Application protégée ignorée : $($pkg.Name)" WARN
            continue
        }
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
        $baseName = Get-ProvisionedPackageBaseName -PackageName ([string]$pkg.PackageName)
        if (Test-IsProtectedApp -Name $baseName) {
            Write-Log "Paquet provisionné protégé ignoré : $($pkg.PackageName)" WARN
            continue
        }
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
    $remainingInstalled = @($after.Installed | ForEach-Object { $_.Name } | Where-Object { ($script:TargetApps -contains $_) -and -not (Test-IsProtectedApp -Name $_) } | Sort-Object -Unique)
    $remainingProvisioned = @($after.Provisioned | ForEach-Object { Get-ProvisionedPackageBaseName -PackageName $_.PackageName } | Where-Object { ($script:TargetApps -contains $_) -and -not (Test-IsProtectedApp -Name $_) } | Sort-Object -Unique)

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
    param([switch]$KeepOneDrive)

    if ($KeepOneDrive) {
        Write-Log "OneDrive conservé (option -KeepOneDrive ou choix utilisateur) : désinstallation et stratégies de blocage ignorées." INFO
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
            if (Test-IsProtectedTask -Path ([string]$task.TaskPath) -Name ([string]$task.TaskName)) {
                Write-Log "Tâche planifiée protégée ignorée : $($task.TaskPath)$($task.TaskName)" WARN
                continue
            }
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
#  Consentement par catégorie
# ============================================================================
function Get-ConsentCategoryList {
    # Résumé ordonné des catégories du plan candidat (uniquement celles qui ont au moins un effet).
    param(
        [AllowEmptyCollection()][object[]]$AppPlan = @(),
        [AllowEmptyCollection()][object[]]$Services = @(),
        [AllowEmptyCollection()][object[]]$RegistryOps = @(),
        [AllowEmptyCollection()][object[]]$Tasks = @()
    )

    $result = New-Object 'System.Collections.Generic.List[object]'
    foreach ($definition in $script:ModificationCatalog) {
        $id = [string]$definition.Id
        $appCount = @($AppPlan | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id }).Count
        $serviceCount = @($Services | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id }).Count
        $regOpCount = @($RegistryOps | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id }).Count
        $taskCount = @($Tasks | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id }).Count
        if (($appCount + $serviceCount + $regOpCount + $taskCount) -eq 0) { continue }
        $result.Add([pscustomobject]@{
            Id           = $id
            Title        = [string]$definition.Title
            Benefit      = [string]$definition.Benefit
            Content      = [string]$definition.Content
            AppCount     = $appCount
            ServiceCount = $serviceCount
            RegOpCount   = $regOpCount
            TaskCount    = $taskCount
            TotalCount   = $appCount + $serviceCount + $regOpCount + $taskCount
        })
    }
    return $result.ToArray()
}

function Get-FilteredDebloatPlan {
    # Ne conserve que les applications, services, opérations registre et tâches des catégories acceptées.
    param(
        [AllowEmptyCollection()][object[]]$AppPlan = @(),
        [AllowEmptyCollection()][object[]]$Services = @(),
        [AllowEmptyCollection()][object[]]$RegistryOps = @(),
        [AllowEmptyCollection()][object[]]$Tasks = @(),
        [AllowEmptyCollection()][string[]]$AcceptedCategories = @()
    )

    $accepted = @{}
    foreach ($id in @($AcceptedCategories)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$id)) { $accepted[[string]$id] = $true }
    }

    $apps = New-Object 'System.Collections.Generic.List[string]'
    foreach ($app in @($AppPlan)) {
        if ($null -eq $app) { continue }
        $name = [string]$app.Name
        if ($accepted.ContainsKey([string]$app.Category) -and -not ($apps -contains $name)) { $apps.Add($name) }
    }

    return [pscustomobject]@{
        Apps        = $apps.ToArray()
        Services    = @(@($Services) | Where-Object { $null -ne $_ -and $accepted.ContainsKey([string]$_.Category) })
        RegistryOps = @(@($RegistryOps) | Where-Object { $null -ne $_ -and $accepted.ContainsKey([string]$_.Category) })
        Tasks       = @(@($Tasks) | Where-Object { $null -ne $_ -and $accepted.ContainsKey([string]$_.Category) })
    }
}

function Format-ConsentEffect {
    param([Parameter(Mandatory = $true)]$Category)

    $parts = New-Object 'System.Collections.Generic.List[string]'
    $appCount = [int]$Category.AppCount
    $regOpCount = [int]$Category.RegOpCount
    $serviceCount = [int]$Category.ServiceCount
    $taskCount = [int]$Category.TaskCount
    if ($appCount -gt 0) { $parts.Add(("{0} application{1}" -f $appCount, $(if ($appCount -gt 1) { 's' } else { '' }))) }
    if ($regOpCount -gt 0) { $parts.Add(("{0} réglage{1} registre" -f $regOpCount, $(if ($regOpCount -gt 1) { 's' } else { '' }))) }
    if ($serviceCount -gt 0) { $parts.Add(("{0} service{1}" -f $serviceCount, $(if ($serviceCount -gt 1) { 's' } else { '' }))) }
    if ($taskCount -gt 0) { $parts.Add(("{0} tâche{1} planifiée{1}" -f $taskCount, $(if ($taskCount -gt 1) { 's' } else { '' }))) }
    if ($parts.Count -eq 0) { return 'aucun élément' }
    return ($parts -join ', ')
}

function Format-ConsentQuestion {
    param(
        [Parameter(Mandatory = $true)]$Category,
        [int]$Position = 1,
        [int]$Total = 1
    )

    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add(("[{0}/{1}] [{2}] {3} — {4}" -f $Position, $Total, $Category.Id, $Category.Title, (Format-ConsentEffect -Category $Category)))
    $lines.Add(("  Apport : {0}" -f $Category.Benefit))
    $lines.Add('  [O]ui   [N]on   [A] tout accepter   [R] tout refuser   [?] détails   (Entrée = Non)')
    return ($lines -join [Environment]::NewLine)
}

function Get-ConsentCategoryDetail {
    param(
        [Parameter(Mandatory = $true)]$Category,
        [AllowEmptyCollection()][object[]]$AppPlan = @(),
        [AllowEmptyCollection()][object[]]$Services = @(),
        [AllowEmptyCollection()][object[]]$RegistryOps = @(),
        [AllowEmptyCollection()][object[]]$Tasks = @()
    )

    $id = [string]$Category.Id
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add(("  Contenu : {0}" -f $Category.Content))

    $apps = @($AppPlan | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id } | ForEach-Object { [string]$_.Name })
    if ($apps.Count -gt 0) {
        $lines.Add(("  Applications ({0}) : {1}" -f $apps.Count, ($apps -join ', ')))
    }

    $ops = @($RegistryOps | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id })
    if ($ops.Count -gt 0 -and $id -ne 'Services') {
        $keys = @($ops | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique)
        $lines.Add(("  Registre ({0} opérations sur {1} clés) : {2}" -f $ops.Count, $keys.Count, ($keys -join ' ; ')))
    }

    $svcs = @($Services | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id })
    if ($svcs.Count -gt 0) {
        $svcLabels = @($svcs | ForEach-Object {
            $label = if ([int]$_.Start -eq 4) { 'désactivé' } else { 'manuel' }
            '{0} ({1})' -f $_.Name, $label
        })
        $lines.Add(("  Services ({0}) : {1}" -f $svcs.Count, ($svcLabels -join ', ')))
    }

    $taskItems = @($Tasks | Where-Object { $null -ne $_ -and [string]$_.Category -eq $id })
    if ($taskItems.Count -gt 0) {
        $taskLabels = @($taskItems | ForEach-Object { '{0}{1}' -f $_.Path, $_.Name })
        $lines.Add(("  Tâches planifiées ({0}) : {1}" -f $taskItems.Count, ($taskLabels -join ', ')))
    }
    return $lines.ToArray()
}

function ConvertTo-ConsentAnswer {
    # O/oui/y/yes -> Yes ; N/non/no ou vide -> No ; A/tout/all -> All ; R/rien/aucun/none -> None ; ?/d/détails -> Details.
    param([AllowNull()][AllowEmptyString()][string]$Text)

    if ($null -eq $Text) { return 'No' }
    $normalized = $Text.Trim().ToLowerInvariant()
    if ($normalized.Length -eq 0) { return 'No' }
    switch -Regex ($normalized) {
        '^(o|oui|y|yes)$' { return 'Yes' }
        '^(n|non|no)$' { return 'No' }
        '^(a|tout|all)$' { return 'All' }
        '^(r|rien|aucun|none)$' { return 'None' }
        '^(\?|d|details|détails)$' { return 'Details' }
    }
    return 'Unknown'
}

function Resolve-ConsentDecision {
    # Demande un accord pour chaque catégorie (ou accepte tout avec -Force).
    # -Prompt est appelé avec (catégorie, position, total) et retourne la réponse brute.
    # -OnDetails est appelé quand l'utilisateur demande les détails (?) avant de reposer la question.
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Categories,
        [scriptblock]$Prompt = $null,
        [scriptblock]$OnDetails = $null,
        [switch]$Force
    )

    $categoryList = @($Categories)
    $decisions = New-Object 'System.Collections.Generic.List[object]'
    $accepted = New-Object 'System.Collections.Generic.List[string]'
    $declined = New-Object 'System.Collections.Generic.List[string]'
    $acceptedSet = @{}
    $declinedSet = @{}

    if ($categoryList.Count -eq 0) {
        return [pscustomobject]@{ Accepted = @(); Declined = @(); Decisions = @(); AcceptedSet = $acceptedSet; DeclinedSet = $declinedSet }
    }

    if ($Force) {
        foreach ($category in $categoryList) {
            $id = [string]$category.Id
            $decisions.Add([pscustomobject]@{ Id = $id; Title = [string]$category.Title; Accepted = $true; Reason = 'force' })
            $accepted.Add($id)
            $acceptedSet[$id] = $true
        }
        return [pscustomobject]@{ Accepted = $accepted.ToArray(); Declined = @(); Decisions = $decisions.ToArray(); AcceptedSet = $acceptedSet; DeclinedSet = $declinedSet }
    }

    if ($null -eq $Prompt) {
        throw 'Un scriptblock Prompt est requis pour demander le consentement.'
    }

    $total = $categoryList.Count
    for ($index = 0; $index -lt $total; $index++) {
        $category = $categoryList[$index]
        $answer = 'No'
        while ($true) {
            $raw = & $Prompt $category ($index + 1) $total
            $answer = ConvertTo-ConsentAnswer -Text ([string]$raw)
            if ($answer -eq 'Details') {
                if ($null -ne $OnDetails) { & $OnDetails $category }
                continue
            }
            if ($answer -eq 'Unknown') { continue }
            break
        }

        if ($answer -eq 'Yes') {
            $id = [string]$category.Id
            $decisions.Add([pscustomobject]@{ Id = $id; Title = [string]$category.Title; Accepted = $true; Reason = 'explicit' })
            $accepted.Add($id)
            $acceptedSet[$id] = $true
        }
        elseif ($answer -eq 'No') {
            $id = [string]$category.Id
            $decisions.Add([pscustomobject]@{ Id = $id; Title = [string]$category.Title; Accepted = $false; Reason = 'explicit' })
            $declined.Add($id)
            $declinedSet[$id] = $true
        }
        elseif ($answer -eq 'All' -or $answer -eq 'None') {
            $acceptAll = ($answer -eq 'All')
            $reason = if ($acceptAll) { 'all' } else { 'none' }
            for ($rest = $index; $rest -lt $total; $rest++) {
                $restId = [string]$categoryList[$rest].Id
                $decisions.Add([pscustomobject]@{ Id = $restId; Title = [string]$categoryList[$rest].Title; Accepted = $acceptAll; Reason = $reason })
                if ($acceptAll) {
                    $accepted.Add($restId)
                    $acceptedSet[$restId] = $true
                }
                else {
                    $declined.Add($restId)
                    $declinedSet[$restId] = $true
                }
            }
            break
        }
    }

    return [pscustomobject]@{
        Accepted    = $accepted.ToArray()
        Declined    = $declined.ToArray()
        Decisions   = $decisions.ToArray()
        AcceptedSet = $acceptedSet
        DeclinedSet = $declinedSet
    }
}

# ============================================================================
#  Journalisation du plan
# ============================================================================
function Write-DebloatPlan {
    param(
        [AllowEmptyCollection()][string[]]$TargetApps = @(),
        [object[]]$Services = @(),
        [object[]]$RegistryOps = @(),
        [object[]]$Tasks = @()
    )

    Write-Detail ("Applications ciblées ({0}) : {1}" -f @($TargetApps).Count, (@($TargetApps) -join ', '))
    foreach ($svc in @($Services)) {
        $label = if ([int]$svc.Start -eq 4) { 'désactivé' } else { 'manuel' }
        Write-Detail ("Service prévu : {0} -> démarrage {1} ({2})" -f $svc.Name, $svc.Start, $label)
    }
    foreach ($task in @($Tasks)) {
        Write-Detail ("Tâche prévue : {0}{1}" -f $task.Path, $task.Name)
    }
    foreach ($op in @($RegistryOps)) {
        if ($op.Action -eq 'Set') {
            Write-Detail ("Registre prévu : Set {0}\{1} :: {2} = {3} ({4})" -f $op.Hive, $op.Path, $op.Name, $op.Value, $op.Type)
        }
        else {
            Write-Detail ("Registre prévu : Delete {0}\{1} :: {2}" -f $op.Hive, $op.Path, $op.Name)
        }
    }
    Write-Detail "Fin du plan détaillé."
}

# ============================================================================
#  Programme principal
# ============================================================================
function Invoke-EnterpriseLTSCDebloat {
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

    $script:LogPath = $null
    $script:BackupDir = $null
    $script:WarningCount = 0
    $script:ErrorCount = 0
    $script:DefaultHiveMounted = $false
    $script:RegOps.Clear()
    $script:ServicesToChange.Clear()

    try {
        Write-Host ''
        Write-Host '======================================================================' -ForegroundColor Cyan
        Write-Host '  Windows 11 Enterprise -> configuration proche IoT Enterprise LTSC' -ForegroundColor Cyan
        Write-Host ("  Version {0}" -f $script:ScriptVersion) -ForegroundColor Cyan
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
        $script:KeepPatterns = @(ConvertTo-KeepPatternList -Entries $KeepApps)
        $keepStoreEffective = Test-IsStoreKept -KeepStore:$KeepStore -KeepPatterns $script:KeepPatterns
        $script:KeepStoreEffective = $keepStoreEffective

        # Construction du plan candidat (toutes catégories confondues, avant les choix de l'utilisateur)
        $candidateApps = @(Get-CandidateAppPlan -KeepPatterns $script:KeepPatterns -KeepStore:$keepStoreEffective -RemoveEssentials:$RemoveEssentials)
        Initialize-RegistryPlan -KeepOneDrive:$KeepOneDrive -PerformanceVisuals:$PerformanceVisuals -KeepStore:$keepStoreEffective
        Add-ServiceOperation
        $candidateServices = @($script:ServicesToChange.ToArray())
        $candidateRegistryOps = @($script:RegOps.ToArray())
        $candidateTasks = @($script:TelemetryTasks)
        $candidateAppNames = @($candidateApps | ForEach-Object { $_.Name })

        # Contrôle des invariants de sécurité sur le plan candidat (y compris en DryRun)
        try {
            Assert-SafetyInvariant -TargetApps $candidateAppNames -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks
        }
        catch {
            Write-Log $_.Exception.Message ERROR
            exit 1
        }

        $categories = @(Get-ConsentCategoryList -AppPlan $candidateApps -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks)

        Write-Host ''
        Write-Log ("Plan candidat : {0} catégories | {1} applications ciblées | {2} opérations registre | {3} services | {4} tâches planifiées." -f $categories.Count, $candidateAppNames.Count, $candidateRegistryOps.Count, $candidateServices.Count, $candidateTasks.Count) INFO
        Write-Log ("Microsoft Store : {0} | OneDrive : {1} | Accessoires : {2} | Effets visuels : {3}" -f $(if ($keepStoreEffective) { 'conservé' } else { 'retiré' }), $(if ($KeepOneDrive) { 'conservé' } else { 'retiré' }), $(if ($RemoveEssentials) { 'retirés' } else { 'conservés' }), $(if ($PerformanceVisuals) { 'allégés' } else { 'par défaut' })) INFO
        Write-Log "Contrôle des invariants de sécurité : OK (aucun composant protégé ciblé)." OK

        # ------------------------------------------------------------------
        #  Mode simulation : présente les catégories sans poser de question
        # ------------------------------------------------------------------
        if ($DryRun) {
            Write-Host ''
            Write-Log "MODE DRY-RUN : aucune modification ne sera effectuée." DRYRUN
            Write-Log ("Catégories de modifications ({0}) — chacune est proposée séparément lors d'une exécution réelle :" -f $categories.Count) DRYRUN
            foreach ($category in $categories) {
                Write-Log ("  [{0}] {1} — {2} | Apport : {3}" -f $category.Id, $category.Title, (Format-ConsentEffect -Category $category), $category.Benefit) DRYRUN
            }
            Write-Host ''
            Write-Log ("Applications ciblées ({0}) : {1}" -f $candidateAppNames.Count, ($candidateAppNames -join ', ')) DRYRUN

            $inventory = Get-AppInventory -IncludeProvisioned:$script:IsAdmin
            $present = @(Get-PresentTargetApp -Inventory $inventory -TargetApps $candidateAppNames)
            if ($present.Count -gt 0) {
                Write-Log ("  Présentes maintenant ({0}) : {1}" -f $present.Count, ($present -join ', ')) DRYRUN
            }
            else {
                Write-Log "  Aucune application ciblée présente dans l'inventaire accessible." DRYRUN
            }
            if (-not $script:IsAdmin) {
                Write-Log "  Les paquets provisionnés ne sont pas visibles sans élévation (relancez en admin pour l'inventaire complet)." DRYRUN
            }

            $keyCount = @($candidateRegistryOps | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique).Count
            Write-Log ("Registre : {0} opérations sur {1} clés (les opérations HKCU visent aussi le profil par défaut)." -f $candidateRegistryOps.Count, $keyCount) DRYRUN
            $serviceList = @($candidateServices | ForEach-Object { "$($_.Name) (Start=$($_.Start))" }) -join ', '
            Write-Log ("Services à configurer : {0}" -f $serviceList) DRYRUN

            $existingTasks = @()
            try {
                $map = @{}
                foreach ($t in @(Get-ScheduledTask -ErrorAction Stop)) { $map["$($t.TaskPath)$($t.TaskName)"] = $t.State }
                foreach ($t in $candidateTasks) {
                    $full = "$($t.Path)$($t.Name)"
                    if ($map.ContainsKey($full) -and $map[$full] -ne 'Disabled') { $existingTasks += $full }
                }
            }
            catch {
                Write-Detail "Impossible d'énumérer les tâches planifiées : $($_.Exception.Message)"
            }
            $taskLabel = if ($existingTasks.Count -gt 0) { $existingTasks -join ', ' } else { 'aucune' }
            Write-Log ("Tâches planifiées qui seraient désactivées ({0}) : {1}" -f $existingTasks.Count, $taskLabel) DRYRUN

            if ($KeepOneDrive) {
                Write-Log "OneDrive : conservé." DRYRUN
            }
            else {
                Write-Log "OneDrive : désinstallation via OneDriveSetup.exe /uninstall, nettoyage des tâches et blocage de synchronisation." DRYRUN
            }
            Write-Log "DryRun terminé. Relancez sans -DryRun dans une console élevée pour choisir les catégories et appliquer." DRYRUN
            exit 0
        }

        # ------------------------------------------------------------------
        #  Consentement par catégorie
        # ------------------------------------------------------------------
        $promptBlock = {
            param($category, $position, $total)
            Write-Host ''
            Write-Host (Format-ConsentQuestion -Category $category -Position $position -Total $total)
            try {
                return (Read-Host 'Votre choix')
            }
            catch {
                return ''
            }
        }
        $detailsBlock = {
            param($category)
            foreach ($line in @(Get-ConsentCategoryDetail -Category $category -AppPlan $candidateApps -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks)) {
                Write-Host $line -ForegroundColor DarkGray
            }
        }

        if (-not $Force) {
            Write-Host ''
            Write-Host ("Vous allez choisir chaque catégorie ({0}) : O = accepter, N = refuser, A = tout accepter, R = tout refuser, ? = détails." -f $categories.Count) -ForegroundColor Cyan
            Write-Host 'Rien ne sera modifié avant le récapitulatif et la confirmation finale.' -ForegroundColor Cyan
        }
        $consent = Resolve-ConsentDecision -Categories $categories -Prompt $promptBlock -OnDetails $detailsBlock -Force:$Force

        $acceptedCategories = @($consent.Accepted)
        $declinedCategories = @($consent.Declined)

        Write-Host ''
        if ($acceptedCategories.Count -eq 0) {
            Write-Log "Aucune catégorie acceptée : aucune modification ne sera effectuée." INFO
            exit 0
        }

        # Filtrage du plan selon les choix de l'utilisateur
        $filtered = Get-FilteredDebloatPlan -AppPlan $candidateApps -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks -AcceptedCategories $acceptedCategories

        $script:TargetApps = @($filtered.Apps)
        $script:RegOps.Clear()
        foreach ($op in @($filtered.RegistryOps)) { $script:RegOps.Add($op) }
        $script:ServicesToChange.Clear()
        foreach ($svc in @($filtered.Services)) { $script:ServicesToChange.Add($svc) }
        $activeTasks = @($filtered.Tasks)

        # Contrôle des invariants de sécurité sur le plan retenu après filtrage
        try {
            Assert-SafetyInvariant -TargetApps $script:TargetApps -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $activeTasks
        }
        catch {
            Write-Log $_.Exception.Message ERROR
            exit 1
        }

        $oneDriveKeptEffective = ($KeepOneDrive -or -not $consent.AcceptedSet.ContainsKey('OneDrive'))
        $storeRemovedEffective = ((-not $keepStoreEffective) -and $consent.AcceptedSet.ContainsKey('Store'))

        Write-Log ("Plan retenu : {0} catégories acceptées, {1} refusées | {2} applications | {3} opérations registre | {4} services | {5} tâches." -f $acceptedCategories.Count, $declinedCategories.Count, $script:TargetApps.Count, $script:RegOps.Count, $script:ServicesToChange.Count, $activeTasks.Count) INFO
        Write-Log "Contrôle des invariants de sécurité (plan retenu) : OK." OK

        # ------------------------------------------------------------------
        #  Récapitulatif et confirmation finale
        # ------------------------------------------------------------------
        if (-not $Force) {
            Write-Host ''
            Write-Host 'Récapitulatif des modifications qui vont être appliquées :' -ForegroundColor Yellow
            foreach ($decision in @($consent.Decisions)) {
                if ($decision.Accepted) {
                    $categoryInfo = @($categories | Where-Object { $_.Id -eq $decision.Id })[0]
                    Write-Host ("  [x] {0} — {1}" -f $decision.Title, (Format-ConsentEffect -Category $categoryInfo)) -ForegroundColor Yellow
                }
                else {
                    Write-Host ("  [ ] {0} — refusée" -f $decision.Title) -ForegroundColor DarkGray
                }
            }
            Write-Host ''
            Write-Host ("  {0} applications, {1} réglages registre, {2} services et {3} tâches planifiées seront modifiés." -f $script:TargetApps.Count, $script:RegOps.Count, $script:ServicesToChange.Count, $activeTasks.Count) -ForegroundColor Yellow
            if ($oneDriveKeptEffective) {
                Write-Host '  OneDrive sera conservé (aucune désinstallation).' -ForegroundColor Yellow
            }
            else {
                Write-Host '  OneDrive sera désinstallé (sans supprimer vos fichiers).' -ForegroundColor Yellow
            }
            if ($SkipRestorePoint) {
                Write-Host '  Sauvegarde du registre avant modification (point de restauration ignoré par -SkipRestorePoint).' -ForegroundColor Yellow
            }
            else {
                Write-Host '  Point de restauration tenté et sauvegarde du registre avant modification.' -ForegroundColor Yellow
            }
            Write-Host ''
            try {
                $answer = Read-Host 'Tapez OUI pour appliquer ces modifications (ou autre chose pour annuler)'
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
        Write-Log ("Options : KeepStore={0} KeepStoreEffectif={1} KeepOneDrive={2} RemoveEssentials={3} PerformanceVisuals={4} SkipRestorePoint={5} Force={6} KeepApps='{7}'" -f $KeepStore, $keepStoreEffective, $KeepOneDrive, $RemoveEssentials, $PerformanceVisuals, $SkipRestorePoint, $Force, ($script:KeepPatterns -join ',')) INFO
        foreach ($decision in @($consent.Decisions)) {
            $statusLabel = if ($decision.Accepted) { 'acceptée' } else { 'refusée' }
            $reasonLabel = switch ($decision.Reason) {
                'explicit' { 'choix explicite' }
                'all'      { 'tout accepter' }
                'none'     { 'tout refuser' }
                'force'    { 'option -Force' }
                default    { [string]$decision.Reason }
            }
            Write-Detail ("Catégorie {0} ({1}) : {2} — {3}" -f $decision.Id, $decision.Title, $statusLabel, $reasonLabel)
        }
        $acceptedLabel = if ($acceptedCategories.Count -gt 0) { $acceptedCategories -join ', ' } else { 'aucune' }
        $declinedLabel = if ($declinedCategories.Count -gt 0) { $declinedCategories -join ', ' } else { 'aucune' }
        Write-Log ("Catégories acceptées ({0}) : {1} | refusées ({2}) : {3}" -f $acceptedCategories.Count, $acceptedLabel, $declinedCategories.Count, $declinedLabel) INFO
        Write-DebloatPlan -TargetApps $script:TargetApps -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $activeTasks

        # ------------------------------------------------------------------
        #  1. Point de restauration
        # ------------------------------------------------------------------
        New-SystemRestorePoint -Skip:$SkipRestorePoint

        # ------------------------------------------------------------------
        #  2. Sauvegarde du registre et du profil par défaut (si réglages retenus)
        # ------------------------------------------------------------------
        $hasHkcuOps = @($script:RegOps | Where-Object { $_.Hive -eq 'HKCU' }).Count -gt 0
        $regResult = $null
        if ($script:RegOps.Count -gt 0) {
            Write-Log "Sauvegarde du registre avant modification..." STEP
            Export-RegistryBackup -Ops $script:RegOps.ToArray() -BackupDir $backupDir -IncludeDefaultProfile:$hasHkcuOps
        }
        else {
            Write-Log "Aucun réglage registre retenu : sauvegarde du registre ignorée." INFO
        }

        # ------------------------------------------------------------------
        #  3. Registre (HKLM + HKCU + profil par défaut si des valeurs HKCU sont retenues)
        # ------------------------------------------------------------------
        if ($script:RegOps.Count -gt 0) {
            Write-Log "Application des stratégies et réglages registre..." STEP
            $regResult = Invoke-RegistryPlan -Ops $script:RegOps.ToArray() -ApplyToDefaultHive:$hasHkcuOps
            Write-Log ("Registre : {0} valeurs appliquées, {1} échecs (profil courant) ; {2} appliquées, {3} échecs (profil par défaut)." -f $regResult.Ok, $regResult.Fail, $regResult.DefaultOk, $regResult.DefaultFail) INFO
            if ($regResult.Fail -eq 0 -and $regResult.DefaultFail -eq 0) {
                Write-Log "Stratégies registre appliquées." OK
            }
        }
        else {
            Write-Log "Aucune stratégie registre retenue : étape ignorée." INFO
        }

        # ------------------------------------------------------------------
        #  4. Services
        # ------------------------------------------------------------------
        if ($script:ServicesToChange.Count -gt 0) {
            Write-Log "Configuration des services..." STEP
            Invoke-ServiceChange -Services $script:ServicesToChange.ToArray()
        }
        else {
            Write-Log "Aucun service retenu : étape ignorée." INFO
        }

        # ------------------------------------------------------------------
        #  5. Tâches planifiées
        # ------------------------------------------------------------------
        if ($activeTasks.Count -gt 0) {
            Write-Log "Désactivation des tâches planifiées retenues..." STEP
            Disable-TelemetryTask -Tasks $activeTasks
        }
        else {
            Write-Log "Aucune tâche planifiée retenue : étape ignorée." INFO
        }

        # ------------------------------------------------------------------
        #  6. Applications
        # ------------------------------------------------------------------
        $appResult = $null
        if ($script:TargetApps.Count -gt 0) {
            $appResult = Remove-TargetApp
        }
        else {
            Write-Log "Aucune application retenue : étape ignorée." INFO
        }

        # ------------------------------------------------------------------
        #  7. OneDrive (désinstallé uniquement s'il n'est pas conservé)
        # ------------------------------------------------------------------
        Remove-OneDriveClient -KeepOneDrive:$oneDriveKeptEffective

        # ------------------------------------------------------------------
        #  8. Résumé final
        # ------------------------------------------------------------------
        Write-Host ''
        Write-Log "===================== TERMINÉ =====================" OK
        if ($null -ne $appResult) {
            Write-Log ("Applications retirées : {0} installées + {1} provisionnées." -f $appResult.RemovedInstalled, $appResult.RemovedProvisioned) INFO
            Write-Log ("Échecs applications : {0} installées + {1} provisionnées." -f $appResult.FailedInstalled, $appResult.FailedProvisioned) INFO
            if ($appResult.RemainingInstalled.Count -gt 0 -or $appResult.RemainingProvisioned.Count -gt 0) {
                Write-Log "Certaines applications n'ont pas pu être retirées : consultez les avertissements ci-dessus." WARN
            }
        }
        else {
            Write-Log "Applications : aucune catégorie d'applications acceptée (rien à retirer)." INFO
        }
        if ($null -ne $regResult -and $hasHkcuOps) {
            if (-not $regResult.DefaultHiveReleased) {
                Write-Log "Profil par défaut : la ruche HKU\$($script:DefaultHiveKey) n'a pas pu être déchargée ; redémarrez pour la libérer." WARN
            }
            elseif (-not $regResult.DefaultProfileApplied) {
                Write-Log "Profil par défaut : réglages HKCU non appliqués (profil introuvable ou ruche indisponible, voir avertissements ci-dessus)." WARN
            }
            else {
                Write-Log "Profil par défaut : réglages HKCU appliqués et ruche déchargée." OK
            }
        }
        Write-Log ("Avertissements : {0} | Erreurs : {1}" -f $script:WarningCount, $script:ErrorCount) INFO
        Write-Log "Sauvegarde : $backupDir" INFO
        Write-Log "Journal : $($script:LogPath)" INFO
        Write-Host ''
        Write-Log "Déconnectez-vous et reconnectez-vous (ou redémarrez) pour appliquer complètement les réglages Démarrer/barre des tâches." INFO
        if ($storeRemovedEffective) {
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
}

# Garde dot-source : permet aux tests unitaires de charger les fonctions sans exécuter le script.
if ($MyInvocation.InvocationName -ne '.') {
    Invoke-EnterpriseLTSCDebloat @PSBoundParameters
}
