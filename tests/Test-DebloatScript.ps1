#requires -Version 5.1
<#
.SYNOPSIS
    Tests automatisés autonomes pour Invoke-EnterpriseLTSCDebloat.ps1.

.DESCRIPTION
    Harnais PowerShell 5.1 sans dépendance externe (pas de Pester).
    Il vérifie :
      - l'encodage UTF-8 avec BOM, la syntaxe, l'aide et la garde dot-source ;
      - les fonctions pures (protection des applications, services, registre, tâches) ;
      - les invariants de sécurité et le contenu du plan de débloatage ;
      - les variantes DryRun du script dans un processus enfant Windows PowerShell 5.1.

    Les tests DryRun utilisent un script enfant qui simule Windows 11 Enterprise (build 26100),
    ses services, ses tâches planifiées et son inventaire Appx afin de s'exécuter à l'identique
    sur un poste Windows 11 ou sur un runner d'intégration continue Windows Server.

.PARAMETER ScriptPath
    Chemin du script principal à tester. Par défaut, le script situé à la racine du dépôt.

.PARAMETER SkipDryRun
    Saute les tests DryRun en processus enfant (utile pour un diagnostic rapide).
#>
[CmdletBinding()]
param(
    [string]$ScriptPath = '',
    [switch]$SkipDryRun
)

$ErrorActionPreference = 'Stop'
if (-not $ScriptPath) {
    $ScriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-EnterpriseLTSCDebloat.ps1'
}

$script:TestsPassed = 0
$script:TestsFailed = 0
$script:TestsSkipped = 0
$script:Failures = New-Object 'System.Collections.Generic.List[string]'

# ============================================================================
#  Harnais minimal
# ============================================================================
function Assert-True {
    param($Condition, [string]$Message = 'Condition fausse')
    if (-not $Condition) { throw $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    if ($Expected -ne $Actual) {
        $prefix = if ($Message) { "$Message - " } else { '' }
        throw ("{0}Attendu : [{1}] ; obtenu : [{2}]" -f $prefix, $Expected, $Actual)
    }
}

function Assert-HasText {
    param([string]$Text, [string]$Needle, [string]$Message = '')
    if ($Text.IndexOf($Needle, [StringComparison]::Ordinal) -lt 0) {
        $prefix = if ($Message) { "$Message - " } else { '' }
        throw ("{0}Fragment introuvable : [{1}]" -f $prefix, $Needle)
    }
}

function Assert-HasNoText {
    param([string]$Text, [string]$Needle, [string]$Message = '')
    if ($Text.IndexOf($Needle, [StringComparison]::Ordinal) -ge 0) {
        $prefix = if ($Message) { "$Message - " } else { '' }
        throw ("{0}Fragment inattendu présent : [{1}]" -f $prefix, $Needle)
    }
}

function Assert-Match {
    param([string]$Text, [string]$Pattern, [string]$Message = '')
    if ($Text -notmatch $Pattern) {
        $prefix = if ($Message) { "$Message - " } else { '' }
        throw ("{0}Motif introuvable : [{1}]" -f $prefix, $Pattern)
    }
}

function Assert-NotMatch {
    param([string]$Text, [string]$Pattern, [string]$Message = '')
    if ($Text -match $Pattern) {
        $prefix = if ($Message) { "$Message - " } else { '' }
        throw ("{0}Motif inattendu présent : [{1}]" -f $prefix, $Pattern)
    }
}

function Test-Case {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Body
    )
    try {
        & $Body
        $script:TestsPassed++
        Write-Host ("[OK]   {0}" -f $Name) -ForegroundColor Green
    }
    catch {
        $script:TestsFailed++
        $message = $_.Exception.Message
        $script:Failures.Add("$Name : $message")
        Write-Host ("[FAIL] {0}" -f $Name) -ForegroundColor Red
        Write-Host ("       {0}" -f $message) -ForegroundColor Yellow
    }
}

function Skip-Case {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Reason
    )
    $script:TestsSkipped++
    Write-Host ("[SKIP] {0} ({1})" -f $Name, $Reason) -ForegroundColor Yellow
}

function Invoke-NativePowerShellFile {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @()
    )
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & $FilePath @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    $text = (@($raw | ForEach-Object { [string]$_ }) -join "`n")
    return [pscustomobject]@{ ExitCode = [int]$code; Output = $text }
}

# ============================================================================
#  Chargement du script (garde dot-source : le programme principal ne doit pas s'exécuter)
# ============================================================================
$resolvedScript = (Resolve-Path -LiteralPath $ScriptPath).Path
$sourceText = [IO.File]::ReadAllText($resolvedScript, [Text.Encoding]::UTF8)

$previousErrorAction = $ErrorActionPreference
. $resolvedScript
$ErrorActionPreference = $previousErrorAction

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('EnterpriseLTSCDebloatTests_' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot -Force
$powershellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

$script:AllTestServices = @(
    'DiagTrack', 'dmwappushservice', 'WerSvc', 'MapsBroker', 'RetailDemo',
    'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc', 'DPS', 'PcaSvc'
)

function Initialize-FullTestPlan {
    param(
        [switch]$KeepStore,
        [switch]$KeepOneDrive,
        [switch]$PerformanceVisuals
    )
    Initialize-RegistryPlan -KeepStore:$KeepStore -KeepOneDrive:$KeepOneDrive -PerformanceVisuals:$PerformanceVisuals
    Add-ServiceOperation -AvailableServices $script:AllTestServices
}

function Get-PlanOperation {
    param(
        [Parameter(Mandatory = $true)][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )
    return @($script:RegOps | Where-Object { $_.Hive -eq $Hive -and $_.Path -eq $Path -and $_.Name -eq $Name })
}

function Get-PlanOperationsByPath {
    param(
        [Parameter(Mandatory = $true)][string]$Hive,
        [Parameter(Mandatory = $true)][string]$Path
    )
    return @($script:RegOps | Where-Object { $_.Hive -eq $Hive -and $_.Path -eq $Path })
}

function Get-PlanKeyCount {
    $keys = @($script:RegOps | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique)
    return $keys.Count
}

function Get-PlanMetric {
    param([Parameter(Mandatory = $true)][string]$Text)
    $plan = [regex]::Match($Text, 'Plan candidat : (\d+) cat\S*gories \| (\d+) applications cibl\S* \| (\d+) op\S* registre \| (\d+) services \| (\d+) t\S*ches planifi')
    if (-not $plan.Success) { throw 'Ligne « Plan candidat : ... » introuvable dans la sortie DryRun.' }
    $reg = [regex]::Match($Text, 'Registre : (\d+) op\S* sur (\d+) cl\S*s')
    if (-not $reg.Success) { throw 'Ligne « Registre : ... » introuvable dans la sortie DryRun.' }
    return [pscustomobject]@{
        Categories = [int]$plan.Groups[1].Value
        Apps       = [int]$plan.Groups[2].Value
        RegOps     = [int]$plan.Groups[3].Value
        Services   = [int]$plan.Groups[4].Value
        Tasks      = [int]$plan.Groups[5].Value
        Keys       = [int]$reg.Groups[2].Value
        RegDry     = [int]$reg.Groups[1].Value
    }
}

$finalExitCode = 0
try {
    # ========================================================================
    #  Structure, encodage, aide et garde dot-source
    # ========================================================================
    Test-Case 'Le script principal existe et porte la version 1.2.0' {
        Assert-True (Test-Path -LiteralPath $resolvedScript -PathType Leaf) 'Script introuvable'
        Assert-Equal '1.2.0' $script:ScriptVersion 'Version de script'
        Assert-HasText $sourceText "Version : 1.2.0" 'Version dans les notes d''aide'
        Assert-HasText $sourceText "`$script:ScriptVersion = '1.2.0'" 'Initialisation de la version'
    }

    Test-Case 'Encodage UTF-8 avec BOM du script principal' {
        $bytes = [IO.File]::ReadAllBytes($resolvedScript)
        Assert-True ($bytes.Length -ge 3) 'Fichier vide'
        Assert-Equal 0xEF ([int]$bytes[0]) 'Premier octet du BOM'
        Assert-Equal 0xBB ([int]$bytes[1]) 'Deuxième octet du BOM'
        Assert-Equal 0xBF ([int]$bytes[2]) 'Troisième octet du BOM'
    }

    Test-Case 'Syntaxe PowerShell valide (analyse AST sans erreur)' {
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($resolvedScript, [ref]$tokens, [ref]$errors)
        Assert-Equal 0 @($errors).Count ("Erreurs de syntaxe : " + (@($errors | ForEach-Object { "L$($_.Extent.StartLineNumber) $($_.Message)" }) -join ' | '))
        Assert-HasText $sourceText '#requires -Version 5.1' 'Directive #requires'
    }

    Test-Case 'Aide PowerShell complète (paramètres, synopsis, version)' {
        $help = Get-Help -Name $resolvedScript -Full -ErrorAction Stop
        Assert-True ($help.Synopsis.Length -gt 20) 'Synopsis vide ou trop court'
        $parameterNames = @($help.parameters.parameter | ForEach-Object { $_.name })
        foreach ($expectedParam in @('DryRun', 'Force', 'SkipRestorePoint', 'KeepStore', 'KeepOneDrive', 'RemoveEssentials', 'PerformanceVisuals', 'KeepApps')) {
            Assert-True ($parameterNames -contains $expectedParam) "Paramètre d'aide manquant : $expectedParam"
        }
        $notes = (@($help.alertSet.alert | ForEach-Object { $_.Text }) -join ' ')
        Assert-Match $notes '1\.2\.0' 'Version dans les NOTES de l''aide'
    }

    Test-Case 'Garde dot-source : chargement sans sortie ni exécution du programme principal' {
        $dotTestPath = Join-Path $tempRoot 'dot-source-check.ps1'
        $dotTestSource = @'
param([Parameter(Mandatory = $true)][string]$TargetScript)
$ErrorActionPreference = 'Continue'
$captured = . $TargetScript *>&1
"HAS_MAIN=$([bool](Get-Command Invoke-EnterpriseLTSCDebloat -ErrorAction SilentlyContinue))"
"VERSION=$script:ScriptVersion"
"CAPTURED_COUNT=$(@($captured).Count)"
exit 0
'@
        [IO.File]::WriteAllText($dotTestPath, $dotTestSource, (New-Object System.Text.UTF8Encoding($true)))
        $dotResult = Invoke-NativePowerShellFile -FilePath $powershellExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $dotTestPath, '-TargetScript', $resolvedScript)
        Assert-Equal 0 $dotResult.ExitCode "Code de sortie du test dot-source : $($dotResult.Output)"
        Assert-Match $dotResult.Output 'HAS_MAIN=True' 'Fonction principale non chargée par dot-source'
        Assert-Match $dotResult.Output 'VERSION=1\.2\.0' 'Version non chargée par dot-source'
        Assert-Match $dotResult.Output 'CAPTURED_COUNT=0' 'Le dot-source ne doit produire aucune sortie'
        Assert-HasText $sourceText "if (`$MyInvocation.InvocationName -ne '.')" 'Garde dot-source absente'
        Assert-HasText $sourceText 'Invoke-EnterpriseLTSCDebloat @PSBoundParameters' 'Appel du programme principal absent'
    }

    # ========================================================================
    #  Fonctions pures : noms, motifs, protection, invariants
    # ========================================================================
    Test-Case 'Get-ProvisionedPackageBaseName extrait le nom du paquet' {
        Assert-Equal 'Microsoft.WindowsStore' (Get-ProvisionedPackageBaseName -PackageName 'Microsoft.WindowsStore_22304.1401.2.0_neutral_~_8wekyb3d8bbwe')
        Assert-Equal 'Microsoft.VCLibs.140.00' (Get-ProvisionedPackageBaseName -PackageName 'Microsoft.VCLibs.140.00_14.0.33519.0_x64__8wekyb3d8bbwe')
        Assert-Equal 'PaquetSimple' (Get-ProvisionedPackageBaseName -PackageName 'PaquetSimple')
    }

    Test-Case 'ConvertTo-KeepPatternList normalise, découpe, nettoie et déduplique' {
        $list = @(ConvertTo-KeepPatternList -Entries @('Microsoft.ZuneMusic,Microsoft.WindowsTerminal'))
        Assert-Equal 2 $list.Count
        Assert-Equal 'Microsoft.ZuneMusic' $list[0]
        Assert-Equal 'Microsoft.WindowsTerminal' $list[1]

        $list = @(ConvertTo-KeepPatternList -Entries @('  Microsoft.ZuneMusic , Microsoft.ZuneMusic ,  Microsoft.Xbox*  '))
        Assert-Equal 2 $list.Count
        Assert-True ($list -contains 'Microsoft.ZuneMusic') 'Motif nettoyé manquant'
        Assert-True ($list -contains 'Microsoft.Xbox*') 'Motif générique manquant'

        $list = @(ConvertTo-KeepPatternList -Entries @('Microsoft.Paint', 'Microsoft.Paint', '  ', $null, '', 'Microsoft.WindowsCalculator'))
        Assert-Equal 2 $list.Count
        Assert-True ($list -contains 'Microsoft.Paint') 'Microsoft.Paint manquant'
        Assert-True ($list -contains 'Microsoft.WindowsCalculator') 'Microsoft.WindowsCalculator manquant'

        $empty = @(ConvertTo-KeepPatternList -Entries @())
        Assert-Equal 0 $empty.Count
        $empty = @(ConvertTo-KeepPatternList -Entries @('', '   ', ','))
        Assert-Equal 0 $empty.Count
    }

    Test-Case 'Test-IsKeptByPattern gère motifs, jokers et applications protégées' {
        Assert-True (Test-IsKeptByPattern -Name 'Microsoft.ZuneMusic' -Patterns @('Microsoft.ZuneMusic')) 'Correspondance exacte'
        Assert-True (Test-IsKeptByPattern -Name 'Microsoft.XboxGamingOverlay' -Patterns @('Microsoft.Xbox*')) 'Correspondance avec joker'
        Assert-True (-not (Test-IsKeptByPattern -Name 'Microsoft.Clipchamp' -Patterns @('Microsoft.Zune*'))) 'Faux positif'
        Assert-True (Test-IsKeptByPattern -Name 'Microsoft.VCLibs.140.00' -Patterns @()) 'Les applications protégées doivent toujours être conservées'
        Assert-True (Test-IsKeptByPattern -Name 'Microsoft.WindowsAppRuntime.1.5' -Patterns @()) 'Runtime protégé'
        Assert-True (-not (Test-IsKeptByPattern -Name 'Microsoft.WindowsNotepad' -Patterns @())) 'Application non ciblée'
    }

    Test-Case 'Test-IsStoreKept tient compte de -KeepStore et des motifs -KeepApps' {
        Assert-True (Test-IsStoreKept -KeepStore -KeepPatterns @()) '-KeepStore doit conserver le Store'
        Assert-True (Test-IsStoreKept -KeepPatterns @('Microsoft.WindowsStore')) 'Motif exact Microsoft.WindowsStore'
        Assert-True (Test-IsStoreKept -KeepPatterns @('Microsoft.Windows*')) 'Motif générique Microsoft.Windows*'
        Assert-True (-not (Test-IsStoreKept -KeepPatterns @())) 'Sans motif, le Store doit être retiré'
        Assert-True (-not (Test-IsStoreKept -KeepPatterns @('Microsoft.StorePurchaseApp'))) 'Le seul motif StorePurchaseApp ne conserve pas le Store'
        Assert-True (-not (Test-IsStoreKept -KeepPatterns @('Microsoft.ZuneMusic'))) 'Motif sans rapport'
    }

    Test-Case 'Test-IsProtectedApp protège runtimes, Edge, WebView2, shell et winget' {
        $requiredPatterns = @(
            'Microsoft.UI.Xaml*', 'Microsoft.VCLibs*', 'Microsoft.WindowsAppRuntime*', 'Microsoft.WindowsAppRuntime.CBS*',
            'Microsoft.MicrosoftEdge*', 'Microsoft.Win32WebViewHost*', 'Microsoft.DesktopAppInstaller*',
            'Microsoft.Windows.ShellExperienceHost*', 'Microsoft.Windows.StartMenuExperienceHost*',
            'Microsoft.Windows.Search*', 'Microsoft.AAD.BrokerPlugin*', 'Microsoft.Windows.CloudExperienceHost*',
            'Microsoft.LockApp*', 'Microsoft.AccountsControl*', 'MicrosoftWindows.Client.CBS*',
            'MicrosoftWindows.Client.Core*', 'MicrosoftWindows.Client.FileExp*', 'Microsoft.Windows.SecHealthUI*'
        )
        foreach ($pattern in $requiredPatterns) {
            Assert-True ($script:ProtectedAppPatterns -contains $pattern) "Motif protégé manquant : $pattern"
        }
        foreach ($protectedName in @(
            'Microsoft.UI.Xaml.2.8', 'Microsoft.VCLibs.140.00', 'Microsoft.VCLibs.140.00.UWPDesktop',
            'Microsoft.WindowsAppRuntime.1.5', 'Microsoft.WindowsAppRuntime.CBS.1.6',
            'Microsoft.MicrosoftEdge.Stable', 'Microsoft.Win32WebViewHost',
            'Microsoft.Windows.ShellExperienceHost', 'Microsoft.Windows.StartMenuExperienceHost',
            'Microsoft.Windows.Search', 'Microsoft.AAD.BrokerPlugin', 'Microsoft.Windows.CloudExperienceHost',
            'Microsoft.LockApp', 'Microsoft.AccountsControl', 'MicrosoftWindows.Client.CBS',
            'MicrosoftWindows.Client.Core', 'MicrosoftWindows.Client.FileExp', 'Microsoft.DesktopAppInstaller',
            'Microsoft.Windows.SecHealthUI'
        )) {
            Assert-True (Test-IsProtectedApp -Name $protectedName) "Application non protégée : $protectedName"
        }
        foreach ($removableName in @(
            'Clipchamp.Clipchamp', 'Microsoft.Copilot', 'Microsoft.XboxGamingOverlay', 'Microsoft.WindowsStore',
            'Microsoft.Windows.DevHome', 'Microsoft.WindowsNotepad', 'Microsoft.ZuneMusic', 'MicrosoftTeams',
            'MicrosoftWindows.Client.WebExperience'
        )) {
            Assert-True (-not (Test-IsProtectedApp -Name $removableName)) "Application protégée à tort : $removableName"
        }
    }

    Test-Case 'Test-IsProtectedService protège sécurité, mise à jour, réseau et maintenance' {
        foreach ($protectedService in @(
            'WinDefend', 'WdNisSvc', 'Sense', 'SecurityHealthService', 'wscsvc',
            'wuauserv', 'UsoSvc', 'WaaSMedicSvc', 'BITS', 'WpnService', 'WpnUserService_1234',
            'edgeupdate', 'edgeupdatem', 'SysMain', 'Spooler', 'mpssvc', 'MpsSvc',
            'EventLog', 'RpcSs', 'DcomLaunch', 'Power', 'PlugPlay',
            'WSearch', 'Dnscache', 'Dhcp', 'nsi', 'LanmanWorkstation', 'ProfSvc', 'SamSs', 'KeyIso',
            'AudioSrv', 'AudioEndpointBuilder'
        )) {
            Assert-True (Test-IsProtectedService -Name $protectedService) "Service non protégé : $protectedService"
        }
        foreach ($removableService in @('DiagTrack', 'dmwappushservice', 'WerSvc', 'MapsBroker', 'RetailDemo', 'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc', 'DPS', 'PcaSvc')) {
            Assert-True (-not (Test-IsProtectedService -Name $removableService)) "Service protégé à tort : $removableService"
        }
    }

    Test-Case 'Test-IsForbiddenRegistryOperation bloque Defender, pare-feu, Windows Update et services protégés' {
        $forbiddenCases = @(
            @('HKLM', 'SOFTWARE\Policies\Microsoft\Windows Defender', 'DisableAntiSpyware'),
            @('HKLM', 'SOFTWARE\Microsoft\Windows Defender\Real-Time Protection', 'Anything'),
            @('HKLM', 'SOFTWARE\Policies\Microsoft\WindowsFirewall\DomainProfile', 'EnableFirewall'),
            @('HKLM', 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\StandardProfile', 'EnableFirewall'),
            @('HKLM', 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU', 'NoAutoUpdate'),
            @('HKLM', 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update', 'Anything'),
            @('HKLM', 'SYSTEM\CurrentControlSet\Services\WinDefend', 'Start'),
            @('HKLM', 'SYSTEM\CurrentControlSet\Services\BITS\Parameters', 'Anything'),
            @('HKLM', 'SYSTEM\CurrentControlSet\Services\wuauserv', 'Start'),
            @('HKLM', 'SOFTWARE\Policies\Microsoft\Windows\DataCollection', 'DisableRealtimeMonitoring'),
            @('HKLM', 'SOFTWARE\Policies\Microsoft\Windows\DataCollection', 'NoAutoUpdate'),
            @('HKCU', 'Software\Microsoft\Windows\CurrentVersion\Anything', 'DisableAntiVirus'),
            @('HKLM', 'SOFTWARE\Whatever', 'EnableFirewall')
        )
        foreach ($case in $forbiddenCases) {
            Assert-True (Test-IsForbiddenRegistryOperation -Hive $case[0] -Path $case[1] -Name $case[2]) "Opération interdite non détectée : $($case -join ' | ')"
        }
        $allowedCases = @(
            @('HKLM', 'SOFTWARE\Policies\Microsoft\Windows\DataCollection', 'AllowTelemetry'),
            @('HKLM', 'SOFTWARE\Microsoft\WindowsUpdate\UX\Settings', 'IsContinuousInnovationOptedIn'),
            @('HKLM', 'SYSTEM\CurrentControlSet\Services\DiagTrack', 'Start'),
            @('HKLM', 'SYSTEM\CurrentControlSet\Services\EventLog', 'Start'),   # service protégé : interdit
            @('HKLM', 'SYSTEM\CurrentControlSet\Control\Session Manager', 'DisableWpbtExecution'),
            @('HKCU', 'Software\Policies\Microsoft\Windows\CloudContent', 'DisableWindowsSpotlightFeatures'),
            @('HKLM', 'SOFTWARE\Policies\Microsoft\Windows\Explorer', 'NoUseStoreOpenWith')
        )
        foreach ($case in $allowedCases) {
            $expectedForbidden = ($case[2] -eq 'Start' -and $case[1] -eq 'SYSTEM\CurrentControlSet\Services\EventLog')
            $actual = Test-IsForbiddenRegistryOperation -Hive $case[0] -Path $case[1] -Name $case[2]
            Assert-Equal $expectedForbidden $actual "Résultat inattendu pour $($case -join ' | ')"
        }
    }

    Test-Case 'Test-IsProtectedTask protège mises à jour, maintenance et sécurité' {
        foreach ($protectedTask in @(
            @{ Path = '\Microsoft\Windows\UpdateOrchestrator\'; Name = 'Schedule Scan' },
            @{ Path = '\Microsoft\Windows\WindowsUpdate\'; Name = 'Scheduled Start' },
            @{ Path = '\Microsoft\Windows\WaaSMedic\'; Name = 'PerformRemediation' },
            @{ Path = '\Microsoft\Windows\Maintenance\'; Name = 'WinSAT' },
            @{ Path = '\Microsoft\Windows\Registry\'; Name = 'RegIdleBackup' },
            @{ Path = '\Microsoft\Windows\Defrag\'; Name = 'ScheduledDefrag' },
            @{ Path = '\Microsoft\Windows\BitLocker\'; Name = 'Anything' },
            @{ Path = '\Microsoft\Windows\SystemRestore\'; Name = 'SR' },
            @{ Path = '\Microsoft\Windows\Windows Defender\'; Name = 'VerifyTask' },
            @{ Path = '\Microsoft\Windows\Sysmain\'; Name = 'ResPriStaticDbSync' },
            @{ Path = '\Microsoft\Windows\Sysmain\'; Name = 'WsSwapAssessmentTask' },
            @{ Path = '\Microsoft\Windows\Windows Search\'; Name = 'IndexerAutomaticMaintenance' }
        )) {
            Assert-True (Test-IsProtectedTask -Path $protectedTask.Path -Name $protectedTask.Name) "Tâche non protégée : $($protectedTask.Path)$($protectedTask.Name)"
        }
        foreach ($telemetryTask in $script:TelemetryTasks) {
            Assert-True (-not (Test-IsProtectedTask -Path $telemetryTask.Path -Name $telemetryTask.Name)) "Tâche de télémétrie protégée à tort : $($telemetryTask.Path)$($telemetryTask.Name)"
        }
    }

    Test-Case 'Get-SafetyInvariantViolation et Assert-SafetyInvariant détectent toutes les violations' {
        Assert-Equal 0 @(Get-SafetyInvariantViolation).Count 'Aucune violation attendue sur un plan vide'
        Assert-Equal 0 @(Get-SafetyInvariantViolation -TargetApps @('Clipchamp.Clipchamp') -Services @([pscustomobject]@{ Name = 'DiagTrack'; Start = 4 }) -Tasks @(@{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'MareBackup' })).Count

        $appViolations = @(Get-SafetyInvariantViolation -TargetApps @('Clipchamp.Clipchamp', 'Microsoft.VCLibs.140.00', 'Microsoft.WindowsAppRuntime.CBS.1.6', ' '))
        Assert-Equal 3 $appViolations.Count 'Violations d''applications (VCLibs, WinAppRuntime.CBS et entrée vide)'
        Assert-Match ($appViolations -join "`n") 'Microsoft\.VCLibs\.140\.00' 'Violation VCLibs'
        Assert-Match ($appViolations -join "`n") 'Microsoft\.WindowsAppRuntime\.CBS\.1\.6' 'Violation WinAppRuntime.CBS'

        $serviceViolations = @(Get-SafetyInvariantViolation -Services @(
            [pscustomobject]@{ Name = 'BITS'; Start = 4 },
            [pscustomobject]@{ Name = 'DiagTrack'; Start = 2 },
            [pscustomobject]@{ Name = 'WerSvc'; Start = 0 },
            [pscustomobject]@{ Name = ''; Start = 4 }
        ))
        Assert-Equal 4 $serviceViolations.Count 'Violations de services'
        Assert-Match ($serviceViolations -join "`n") 'BITS' 'Violation BITS'
        Assert-Match ($serviceViolations -join "`n") 'type de démarrage non autorisé \(2\)' 'Violation type de démarrage 2'
        Assert-Match ($serviceViolations -join "`n") 'type de démarrage non autorisé \(0\)' 'Violation type de démarrage 0'
        Assert-Match ($serviceViolations -join "`n") 'sans nom' 'Violation service sans nom'

        $regViolations = @(Get-SafetyInvariantViolation -RegistryOps @(
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableAntiSpyware' },
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DisableRealtimeMonitoring' }
        ))
        Assert-Equal 2 $regViolations.Count 'Violations registre'

        $taskViolations = @(Get-SafetyInvariantViolation -Tasks @(
            @{ Path = '\Microsoft\Windows\WindowsUpdate\'; Name = 'Scheduled Start' },
            @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'MareBackup' }
        ))
        Assert-Equal 1 $taskViolations.Count 'Violations de tâches'

        $thrown = $false
        try {
            Assert-SafetyInvariant -TargetApps @('Microsoft.VCLibs.140.00') -Services @([pscustomobject]@{ Name = 'DiagTrack'; Start = 4 })
        }
        catch {
            $thrown = $true
            Assert-Match $_.Exception.Message 'Invariants de sécurité violés' 'Message d''invariant'
            Assert-Match $_.Exception.Message 'Microsoft\.VCLibs\.140\.00' 'Détail de l''invariant'
        }
        Assert-True $thrown 'Assert-SafetyInvariant aurait dû lever une exception'
        Assert-SafetyInvariant -TargetApps @('Clipchamp.Clipchamp') -Services @([pscustomobject]@{ Name = 'DiagTrack'; Start = 4 })
    }

    # ========================================================================
    #  Applications cibles
    # ========================================================================
    Test-Case 'Listes d''applications : aucune application protégée et aucun doublon' {
        Assert-Equal 59 @($script:CoreBloatApps).Count 'Nombre d''applications grand public'
        Assert-Equal 11 @($script:EssentialApps).Count 'Nombre d''accessoires Windows'
        Assert-Equal 2 @($script:StoreApps).Count 'Applications du Store'
        foreach ($listName in @('CoreBloatApps', 'EssentialApps', 'StoreApps')) {
            $listValue = Get-Variable -Name $listName -Scope Script -ValueOnly
            $list = @($listValue)
            Assert-Equal $list.Count @($list | Sort-Object -Unique).Count "Doublons dans $listName"
            foreach ($name in $list) {
                Assert-True (-not (Test-IsProtectedApp -Name $name)) "Application protégée dans $listName : $name"
            }
        }
    }

    Test-Case 'Get-TargetAppList : plan par défaut (61 applications, Store inclus)' {
        $targets = @(Get-TargetAppList -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false)
        Assert-Equal 61 $targets.Count 'Nombre d''applications ciblées par défaut'
        Assert-Equal $targets.Count @($targets | Sort-Object -Unique).Count 'Doublons dans les cibles'
        foreach ($expected in @('Clipchamp.Clipchamp', 'Microsoft.Copilot', 'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp', 'Microsoft.Windows.DevHome', 'Microsoft.XboxGamingOverlay', 'MicrosoftTeams')) {
            Assert-True ($targets -contains $expected) "Application attendue absente : $expected"
        }
        foreach ($essential in $script:EssentialApps) {
            Assert-True (-not ($targets -contains $essential)) "Accessoire ciblé à tort : $essential"
        }
        foreach ($name in $targets) {
            Assert-True (-not (Test-IsProtectedApp -Name $name)) "Application protégée ciblée : $name"
        }
    }

    Test-Case 'Get-TargetAppList : -KeepStore retire le Store et StorePurchaseApp des cibles' {
        $targets = @(Get-TargetAppList -KeepPatterns @() -KeepStore -RemoveEssentials:$false)
        Assert-Equal 59 $targets.Count 'Nombre d''applications ciblées avec -KeepStore'
        Assert-True (-not ($targets -contains 'Microsoft.WindowsStore')) 'Microsoft.WindowsStore ne doit pas être ciblé'
        Assert-True (-not ($targets -contains 'Microsoft.StorePurchaseApp')) 'Microsoft.StorePurchaseApp ne doit pas être ciblé'
        foreach ($name in $targets) {
            Assert-True (-not (Test-IsProtectedApp -Name $name)) "Application protégée ciblée : $name"
        }
    }

    Test-Case 'Get-TargetAppList : -RemoveEssentials ajoute les 11 accessoires (72 applications)' {
        $targets = @(Get-TargetAppList -KeepPatterns @() -KeepStore:$false -RemoveEssentials)
        Assert-Equal 72 $targets.Count 'Nombre d''applications ciblées avec -RemoveEssentials'
        foreach ($essential in $script:EssentialApps) {
            Assert-True ($targets -contains $essential) "Accessoire attendu dans les cibles : $essential"
        }
    }

    Test-Case 'Get-TargetAppList : -KeepApps (exact, jokers, accessoires) filtre correctement' {
        $targets = @(Get-TargetAppList -KeepPatterns @('Clipchamp.Clipchamp', 'Microsoft.Teams') -KeepStore:$false -RemoveEssentials:$false)
        Assert-Equal 59 $targets.Count 'Deux applications retirées des cibles'
        Assert-True (-not ($targets -contains 'Clipchamp.Clipchamp')) 'Clipchamp doit être conservé'
        Assert-True (-not ($targets -contains 'Microsoft.Teams')) 'Teams doit être conservé'

        $targets = @(Get-TargetAppList -KeepPatterns @('Microsoft.Xbox*') -KeepStore:$false -RemoveEssentials:$false)
        Assert-Equal 55 $targets.Count 'Six applications Xbox retirées des cibles'
        foreach ($xbox in @('Microsoft.Xbox.TCUI', 'Microsoft.XboxApp', 'Microsoft.XboxGameOverlay', 'Microsoft.XboxGamingOverlay', 'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay')) {
            Assert-True (-not ($targets -contains $xbox)) "Application Xbox ciblée à tort : $xbox"
        }

        $targets = @(Get-TargetAppList -KeepPatterns @('Microsoft.ZuneVideo') -KeepStore:$false -RemoveEssentials:$false)
        Assert-Equal 60 $targets.Count 'ZuneVideo conservé'
        Assert-True (-not ($targets -contains 'Microsoft.ZuneVideo')) 'ZuneVideo ne doit pas être ciblé'

        $targets = @(Get-TargetAppList -KeepPatterns @('Microsoft.WindowsNotepad', 'Microsoft.Paint') -KeepStore:$false -RemoveEssentials)
        Assert-Equal 70 $targets.Count 'Deux accessoires conservés sous -RemoveEssentials'
        Assert-True (-not ($targets -contains 'Microsoft.WindowsNotepad')) 'Bloc-notes conservé'
        Assert-True (-not ($targets -contains 'Microsoft.Paint')) 'Paint conservé'
        Assert-True ($targets -contains 'Microsoft.Windows.Photos') 'Photos doit rester ciblé'

        $targets = @(Get-TargetAppList -KeepPatterns @('Microsoft.WindowsStore', 'Microsoft.Windows*') -KeepStore -RemoveEssentials:$false)
        Assert-Equal 54 $targets.Count 'Cinq applications Microsoft.Windows* retirées des cibles (AIHub, DevHome, FeedbackHub, WindowsMaps, windowscommunicationsapps)'
        Assert-True (-not ($targets -contains 'Microsoft.WindowsMaps')) 'WindowsMaps conservé par le joker'
        Assert-True (-not ($targets -contains 'Microsoft.Windows.DevHome')) 'DevHome conservé par le joker'
    }

    # ========================================================================
    #  Plan de registre
    # ========================================================================
    Test-Case 'Plan complet par défaut : 189 opérations registre sur 72 clés, 11 services, 32 tâches' {
        Initialize-FullTestPlan
        $uniqueKeys = @($script:RegOps | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique)
        Assert-Equal 189 $script:RegOps.Count 'Opérations registre'
        Assert-Equal 72 $uniqueKeys.Count 'Clés de registre'
        Assert-Equal 11 $script:ServicesToChange.Count 'Services'
        Assert-Equal 72 (Get-PlanKeyCount) 'Compteur de clés'
        Assert-Equal 32 $script:TelemetryTasks.Count 'Tâches planifiées'
        $duplicates = @($script:RegOps | Group-Object { '{0}\{1}::{2}' -f $_.Hive, $_.Path, $_.Name } | Where-Object { $_.Count -gt 1 })
        Assert-Equal 0 $duplicates.Count ("Aucun doublon dans le plan registre : " + (($duplicates | ForEach-Object { $_.Name }) -join ' | '))
        Assert-Equal 0 @($script:RegOps | Where-Object { [string]::IsNullOrWhiteSpace($_.Category) }).Count 'Chaque opération registre porte une catégorie'
        Assert-Equal 0 @($script:ServicesToChange | Where-Object { $_.Category -ne 'Services' }).Count 'Chaque service porte la catégorie Services'
        Assert-Equal 0 @($script:TelemetryTasks | Where-Object { $_.Category -ne 'Tasks' }).Count 'Chaque tâche porte la catégorie Tasks'
        Assert-Equal 0 @(Get-SafetyInvariantViolation -TargetApps @(Get-TargetAppList -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false) -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $script:TelemetryTasks).Count 'Invariants du plan par défaut'
    }

    Test-Case 'Plan registre : nouveaux réglages v1.2.0 (PCA, presse-papiers, verrouillage, Edge, Widgets, assistance)' {
        Initialize-FullTestPlan
        $expectations = @(
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\AppCompat'; Name = 'DisablePCA'; Value = 1; Category = 'Telemetry' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'AllowCrossDeviceClipboard'; Value = 0; Category = 'Privacy' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'AllowClipboardHistory'; Value = 0; Category = 'Privacy' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'RotatingLockScreenEnabled'; Value = 0; Category = 'Ads' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Edge'; Name = 'AddressBarTrendingSuggestEnabled'; Value = 0; Category = 'Edge' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Edge'; Name = 'VisualSearchEnabled'; Value = 0; Category = 'Edge' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Dsh'; Name = 'DisableWidgetsBoard'; Value = 1; Category = 'WidgetsGame' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Dsh'; Name = 'DisableWidgetsOnLockScreen'; Value = 1; Category = 'WidgetsGame' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'; Name = 'fAllowToGetHelp'; Value = 0; Category = 'System' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'; Name = 'fAllowUnsolicited'; Value = 0; Category = 'System' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\Device Metadata'; Name = 'PreventDeviceMetadataFromNetwork'; Value = 1; Category = 'System' },
            @{ Hive = 'HKLM'; Path = 'SYSTEM\CurrentControlSet\Control\Session Manager'; Name = 'DisableWpbtExecution'; Value = 1; Category = 'System' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'; Name = 'DODownloadMode'; Value = 0; Category = 'System' }
        )
        foreach ($expected in $expectations) {
            $op = @(Get-PlanOperation -Hive $expected.Hive -Path $expected.Path -Name $expected.Name)
            Assert-Equal 1 $op.Count "Opération absente : $($expected.Hive)\$($expected.Path)::$($expected.Name)"
            Assert-Equal $expected.Value $op[0].Value "Valeur de $($expected.Name)"
            Assert-Equal 'DWord' $op[0].Type "Type de $($expected.Name)"
            Assert-Equal $expected.Category $op[0].Category "Catégorie de $($expected.Name)"
        }
    }

    Test-Case 'Plan registre : catégories des réglages partagés (Store, Privacy, AI, Explorer, WidgetsGame, Ads, OneDrive)' {
        Initialize-FullTestPlan
        $categoryExpectations = @(
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\Explorer'; Name = 'NoUseStoreOpenWith'; Category = 'Store' },
            @{ Hive = 'HKCU'; Path = 'Software\Policies\Microsoft\Windows\Explorer'; Name = 'NoUseStoreOpenWith'; Category = 'Store' },
            @{ Hive = 'HKCU'; Path = 'Software\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableTailoredExperiencesWithDiagnosticData'; Category = 'Privacy' },
            @{ Hive = 'HKCU'; Path = 'Software\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableWindowsSpotlightFeatures'; Category = 'Ads' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowCopilotButton'; Category = 'AI' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'RecallPin'; Category = 'AI' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarDa'; Category = 'WidgetsGame' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarMn'; Category = 'Explorer' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideFileExt'; Category = 'Explorer' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\OneDrive'; Name = 'DisableFileSyncNGSC'; Category = 'OneDrive' },
            @{ Hive = 'HKLM'; Path = 'SYSTEM\CurrentControlSet\Services\DiagTrack'; Name = 'Start'; Category = 'Services' },
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowTelemetry'; Category = 'Telemetry' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'BingSearchEnabled'; Category = 'Search' }
        )
        foreach ($expected in $categoryExpectations) {
            $op = @(Get-PlanOperation -Hive $expected.Hive -Path $expected.Path -Name $expected.Name)
            Assert-Equal 1 $op.Count "Opération absente : $($expected.Path)::$($expected.Name)"
            Assert-Equal $expected.Category $op[0].Category "Catégorie de $($expected.Name)"
        }
        foreach ($op in $script:RegOps) {
            $known = @($script:ModificationCatalog | Where-Object { $_.Id -eq $op.Category }).Count
            Assert-True ($known -eq 1) "Catégorie inconnue pour $($op.Hive)\$($op.Path)::$($op.Name) : $($op.Category)"
        }
    }

    Test-Case 'Plan registre : DataCollection et DisableOneSettingsDownloads' {
        Initialize-FullTestPlan
        $telemetry = @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry')
        Assert-Equal 1 $telemetry.Count
        Assert-Equal 'DWord' $telemetry[0].Type
        Assert-Equal 0 $telemetry[0].Value
        $oneSettings = @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'DisableOneSettingsDownloads')
        Assert-Equal 1 $oneSettings.Count
        Assert-Equal 'DWord' $oneSettings[0].Type
        Assert-Equal 1 $oneSettings[0].Value
        $legacy = @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' -Name 'AllowTelemetry')
        Assert-Equal 1 $legacy.Count
        Assert-Equal 0 $legacy[0].Value
    }

    Test-Case 'Plan registre : CloudContent réparti correctement entre HKLM et HKCU' {
        Initialize-FullTestPlan
        $machineOps = @(Get-PlanOperationsByPath -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\CloudContent')
        $machineNames = @($machineOps | ForEach-Object { $_.Name } | Sort-Object)
        $expectedMachine = @('DisableCloudOptimizedContent', 'DisableConsumerAccountStateContent', 'DisableCopilotPinScreen', 'DisableGetStarted', 'DisableSoftLanding', 'DisableWindowsConsumerFeatures')
        Assert-Equal ($expectedMachine -join ',') ($machineNames -join ',') 'Valeurs CloudContent HKLM'
        foreach ($op in $machineOps) { Assert-Equal 1 $op.Value "Valeur HKLM $($op.Name)" }
        foreach ($userOnly in @('DisableWindowsSpotlightFeatures', 'DisableWindowsSpotlightOnSettings', 'DisableWindowsSpotlightOnActionCenter', 'DisableWindowsSpotlightWindowsWelcomeExperience', 'DisableThirdPartySuggestions', 'DisableTailoredExperiencesWithDiagnosticData', 'DisableSpotlightCollectionOnDesktop')) {
            Assert-Equal 0 @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name $userOnly).Count "Valeur utilisateur à tort sous HKLM : $userOnly"
        }

        $userOps = @(Get-PlanOperationsByPath -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\CloudContent')
        $userNames = @($userOps | ForEach-Object { $_.Name } | Sort-Object)
        $expectedUser = @('DisableSpotlightCollectionOnDesktop', 'DisableTailoredExperiencesWithDiagnosticData', 'DisableThirdPartySuggestions', 'DisableWindowsSpotlightFeatures', 'DisableWindowsSpotlightOnActionCenter', 'DisableWindowsSpotlightOnSettings', 'DisableWindowsSpotlightWindowsWelcomeExperience')
        Assert-Equal ($expectedUser -join ',') ($userNames -join ',') 'Valeurs CloudContent HKCU'
        foreach ($op in $userOps) { Assert-Equal 1 $op.Value "Valeur HKCU $($op.Name)" }
        foreach ($machineOnly in @('DisableWindowsConsumerFeatures', 'DisableConsumerAccountStateContent', 'DisableCloudOptimizedContent', 'DisableSoftLanding', 'DisableCopilotPinScreen', 'DisableGetStarted')) {
            Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\CloudContent' -Name $machineOnly).Count "Valeur machine à tort sous HKCU : $machineOnly"
        }
    }

    Test-Case 'Plan registre : WindowsAI, Copilot et menu contextuel' {
        Initialize-FullTestPlan
        $hklmAi = @(Get-PlanOperationsByPath -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\WindowsAI')
        $hklmAiNames = @($hklmAi | ForEach-Object { $_.Name } | Sort-Object)
        $expectedHklmAi = @('AllowRecallEnablement', 'AllowRecallExport', 'DisableAIDataAnalysis', 'DisableClickToDo', 'DisableSettingsAgent', 'TurnOffSavingSnapshots')
        Assert-Equal ($expectedHklmAi -join ',') ($hklmAiNames -join ',') 'Valeurs WindowsAI HKLM'
        Assert-Equal 1 @($hklmAi | Where-Object { $_.Name -eq 'DisableAIDataAnalysis' })[0].Value
        Assert-Equal 1 @($hklmAi | Where-Object { $_.Name -eq 'DisableClickToDo' })[0].Value
        Assert-Equal 0 @($hklmAi | Where-Object { $_.Name -eq 'AllowRecallEnablement' })[0].Value
        Assert-Equal 0 @($hklmAi | Where-Object { $_.Name -eq 'AllowRecallExport' })[0].Value
        Assert-Equal 1 @($hklmAi | Where-Object { $_.Name -eq 'TurnOffSavingSnapshots' })[0].Value
        Assert-Equal 1 @($hklmAi | Where-Object { $_.Name -eq 'DisableSettingsAgent' })[0].Value

        $hkcuAi = @(Get-PlanOperationsByPath -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\WindowsAI')
        $hkcuAiNames = @($hkcuAi | ForEach-Object { $_.Name } | Sort-Object)
        Assert-Equal 'DisableAIDataAnalysis,DisableClickToDo' ($hkcuAiNames -join ',') 'Valeurs WindowsAI HKCU (portée utilisateur uniquement)'

        Assert-Equal 1 @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot').Count
        Assert-Equal 1 @(Get-PlanOperation -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot').Count
        Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\WindowsCopilot' -Name 'AllowCopilotRuntime').Value
        $blocked = @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked' -Name '{CB3B0003-8088-4EDE-8769-8B354AB2FF8C}')
        Assert-Equal 1 $blocked.Count 'Blocage Ask Copilot'
        Assert-Equal 'String' $blocked[0].Type
        Assert-Equal 0 ([string]$blocked[0].Value).Length
    }

    Test-Case 'Plan registre : Explorateur, HideRecommendedPersonalizedSites et NoUseStoreOpenWith' {
        Initialize-FullTestPlan
        foreach ($hive in @('HKLM', 'HKCU')) {
            $path = if ($hive -eq 'HKLM') { 'SOFTWARE\Policies\Microsoft\Windows\Explorer' } else { 'Software\Policies\Microsoft\Windows\Explorer' }
            $op = @(Get-PlanOperation -Hive $hive -Path $path -Name 'HideRecommendedPersonalizedSites')
            Assert-Equal 1 $op.Count "$hive HideRecommendedPersonalizedSites"
            Assert-Equal 1 $op[0].Value "$hive HideRecommendedPersonalizedSites valeur"
            $op = @(Get-PlanOperation -Hive $hive -Path $path -Name 'NoUseStoreOpenWith')
            Assert-Equal 1 $op.Count "$hive NoUseStoreOpenWith (Store retiré par défaut)"
            Assert-Equal 1 $op[0].Value "$hive NoUseStoreOpenWith valeur"
        }
        Assert-Equal 1 @(Get-PlanOperation -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions').Count

        Initialize-RegistryPlan -KeepStore
        Add-ServiceOperation -AvailableServices $script:AllTestServices
        Assert-Equal 187 $script:RegOps.Count 'Opérations avec -KeepStore'
        Assert-Equal 72 (Get-PlanKeyCount) 'Clés avec -KeepStore'
        foreach ($hive in @('HKLM', 'HKCU')) {
            $path = if ($hive -eq 'HKLM') { 'SOFTWARE\Policies\Microsoft\Windows\Explorer' } else { 'Software\Policies\Microsoft\Windows\Explorer' }
            Assert-Equal 0 @(Get-PlanOperation -Hive $hive -Path $path -Name 'NoUseStoreOpenWith').Count "$hive NoUseStoreOpenWith doit être absent avec -KeepStore"
            Assert-Equal 1 @(Get-PlanOperation -Hive $hive -Path $path -Name 'HideRecommendedPersonalizedSites').Count "$hive HideRecommendedPersonalizedSites avec -KeepStore"
        }
    }

    Test-Case 'Plan registre : OneDrive (stratégies et suppressions) selon -KeepOneDrive' {
        Initialize-FullTestPlan
        Assert-Equal 1 @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Name 'DisableFileSyncNGSC').Count
        Assert-Equal 1 @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Name 'DisableLibrariesDefaultSaveToOneDrive').Count
        foreach ($deletion in @(
            @{ Hive = 'HKLM'; Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Name = 'OneDriveSetup' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Run'; Name = 'OneDrive' },
            @{ Hive = 'HKCU'; Path = 'Software\Microsoft\Windows\CurrentVersion\Run'; Name = 'OneDriveSetup' }
        )) {
            $op = @(Get-PlanOperation -Hive $deletion.Hive -Path $deletion.Path -Name $deletion.Name)
            Assert-Equal 1 $op.Count "Suppression OneDrive $($deletion.Hive) $($deletion.Name)"
            Assert-Equal 'Delete' $op[0].Action "Action de suppression $($deletion.Name)"
        }

        Initialize-FullTestPlan -KeepOneDrive
        Assert-Equal 184 $script:RegOps.Count 'Opérations avec -KeepOneDrive'
        Assert-Equal 69 (Get-PlanKeyCount) 'Clés avec -KeepOneDrive'
        Assert-Equal 0 @(Get-PlanOperationsByPath -Hive HKLM -Path 'SOFTWARE\Policies\Microsoft\Windows\OneDrive').Count 'Stratégie OneDrive HKLM'
        Assert-Equal 0 @(Get-PlanOperationsByPath -Hive HKCU -Path 'Software\Policies\Microsoft\Windows\OneDrive').Count 'Stratégie OneDrive HKCU'
        Assert-Equal 0 @(Get-PlanOperation -Hive HKLM -Path 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDriveSetup').Count 'Suppression HKLM Run OneDriveSetup'
        Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive').Count 'Suppression HKCU Run OneDrive'
        Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDriveSetup').Count 'Suppression HKCU Run OneDriveSetup'
    }

    Test-Case 'Plan registre : recherche sans Bing ni Cortana et suggestions' {
        Initialize-FullTestPlan
        $search = @{
            'BackgroundAppGlobalToggle' = 0
            'BingSearchEnabled'         = 0
            'CortanaConsent'            = 0
            'ShowCortanaButton'         = 0
        }
        foreach ($name in $search.Keys) {
            $op = @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Search' -Name $name)
            Assert-Equal 1 $op.Count "Recherche : $name"
            Assert-Equal $search[$name] $op[0].Value "Recherche : $name valeur"
        }
        $searchSettings = @{ 'IsStoreSuggestionsEnabled' = 0; 'IsDynamicSearchBoxEnabled' = 0 }
        foreach ($name in $searchSettings.Keys) {
            $op = @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\SearchSettings' -Name $name)
            Assert-Equal 1 $op.Count "SearchSettings : $name"
            Assert-Equal $searchSettings[$name] $op[0].Value "SearchSettings : $name valeur"
        }
    }

    Test-Case 'Plan registre : ShouldPrelaunchFileExplorer uniquement avec -PerformanceVisuals' {
        Initialize-FullTestPlan
        Assert-Equal 0 @($script:RegOps | Where-Object { $_.Name -eq 'ShouldPrelaunchFileExplorer' }).Count 'ShouldPrelaunchFileExplorer ne doit pas être appliqué par défaut'
        Assert-Equal 1 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'LaunchTo').Count 'LaunchTo par défaut'
        Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency').Count 'EnableTransparency par défaut'

        Initialize-FullTestPlan -PerformanceVisuals
        Assert-Equal 195 $script:RegOps.Count 'Opérations avec -PerformanceVisuals'
        Assert-Equal 76 (Get-PlanKeyCount) 'Clés avec -PerformanceVisuals'
        $op = @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ShouldPrelaunchFileExplorer')
        Assert-Equal 1 $op.Count 'ShouldPrelaunchFileExplorer avec -PerformanceVisuals'
        Assert-Equal 0 $op[0].Value 'Valeur ShouldPrelaunchFileExplorer'
        Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency')[0].Value
        Assert-Equal 0 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarAnimations')[0].Value
        Assert-Equal 2 @(Get-PlanOperation -Hive HKCU -Path 'Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name 'VisualFXSetting')[0].Value
        $menu = @(Get-PlanOperation -Hive HKCU -Path 'Control Panel\Desktop' -Name 'MenuShowDelay')
        Assert-Equal 'String' $menu[0].Type
        Assert-Equal '0' $menu[0].Value
    }

    Test-Case 'Add-ServiceOperation : services présents, types de démarrage et absence de doublon' {
        Initialize-RegistryPlan
        Add-ServiceOperation -AvailableServices @('DiagTrack', 'lfsvc', 'ServiceInexistant')
        Assert-Equal 2 $script:ServicesToChange.Count 'Deux services disponibles'
        Assert-Equal 'DiagTrack' $script:ServicesToChange[0].Name
        Assert-Equal 4 $script:ServicesToChange[0].Start
        Assert-Equal 'lfsvc' $script:ServicesToChange[1].Name
        Assert-Equal 4 $script:ServicesToChange[1].Start
        Assert-Equal 180 $script:RegOps.Count '178 réglages de base + 2 services'
        Assert-Equal 1 @(Get-PlanOperation -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Services\DiagTrack' -Name 'Start').Count
        Assert-Equal 4 @(Get-PlanOperation -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Services\DiagTrack' -Name 'Start')[0].Value
        Assert-Equal 'Services' @(Get-PlanOperation -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Services\DiagTrack' -Name 'Start')[0].Category 'Catégorie des réglages de service'

        Initialize-RegistryPlan
        Add-ServiceOperation -AvailableServices @()
        Assert-Equal 0 $script:ServicesToChange.Count 'Aucun service disponible'
        Assert-Equal 178 $script:RegOps.Count 'Aucune opération de service'

        Add-ServiceOperation -AvailableServices $script:AllTestServices
        Assert-Equal 11 $script:ServicesToChange.Count 'Les services ne doivent pas se cumuler'
        Assert-Equal 189 $script:RegOps.Count 'Les opérations ne doivent pas se cumuler'
        $wai = @($script:ServicesToChange | Where-Object { $_.Name -eq 'WSAIFabricSvc' })
        Assert-Equal 1 $wai.Count
        Assert-Equal 3 $wai[0].Start 'WSAIFabricSvc doit être en démarrage manuel'
        foreach ($manualService in @('DPS', 'PcaSvc')) {
            $entry = @($script:ServicesToChange | Where-Object { $_.Name -eq $manualService })
            Assert-Equal 1 $entry.Count "$manualService doit être présent"
            Assert-Equal 3 $entry[0].Start "$manualService doit être en démarrage manuel"
            Assert-Equal 3 @(Get-PlanOperation -Hive HKLM -Path "SYSTEM\CurrentControlSet\Services\$manualService" -Name 'Start')[0].Value "$manualService valeur Start"
        }
    }

    Test-Case 'Liste des tâches planifiées : 32 tâches uniques, sûres, catégorisées et à jour' {
        Assert-Equal 32 $script:TelemetryTasks.Count 'Nombre de tâches planifiées'
        $fullNames = @($script:TelemetryTasks | ForEach-Object { "$($_.Path)$($_.Name)" })
        Assert-Equal 32 @($fullNames | Sort-Object -Unique).Count 'Doublons dans les tâches'
        Assert-Equal 0 @($script:TelemetryTasks | Where-Object { $_.Category -ne 'Tasks' }).Count 'Catégorie Tasks attendue sur chaque tâche'
        foreach ($task in $script:TelemetryTasks) {
            Assert-True ($task.Path.StartsWith('\') -and $task.Path.EndsWith('\')) "Chemin de tâche invalide : $($task.Path)"
            Assert-True (-not [string]::IsNullOrWhiteSpace($task.Name)) 'Tâche sans nom'
            Assert-True (-not (Test-IsProtectedTask -Path $task.Path -Name $task.Name)) "Tâche protégée ciblée : $($task.Path)$($task.Name)"
        }
        foreach ($expectedTask in @(
            '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
            '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser Exp',
            '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
            '\Microsoft\Windows\Application Experience\StartupAppTask',
            '\Microsoft\Windows\Application Experience\MareBackup',
            '\Microsoft\Windows\Application Experience\PcaPatchDbTask',
            '\Microsoft\Windows\Application Experience\SdbinstMergeDbTask',
            '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
            '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
            '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
            '\Microsoft\Windows\Autochk\Proxy',
            '\Microsoft\Windows\Feedback\Siuf\DmClient',
            '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload',
            '\Microsoft\Windows\Windows Error Reporting\QueueReporting',
            '\Microsoft\Windows\PerformanceTrace\ShowFeedbackToast',
            '\Microsoft\Windows\Sustainability\SustainabilityTelemetry',
            '\Microsoft\Windows\Device Information\Device',
            '\Microsoft\Windows\Device Information\Device User',
            '\Microsoft\Windows\Location\WindowsActionDialog',
            '\Microsoft\Windows\Maps\MapsToastTask',
            '\Microsoft\Windows\Maps\MapsUpdateTask',
            '\Microsoft\Windows\CloudExperienceHost\CreateObjectTask',
            '\Microsoft\Windows\Shell\CreateObjectTask',
            '\Microsoft\Windows\Flighting\OneSettings\RefreshCache',
            '\Microsoft\Windows\Flighting\FeatureConfig\UsageDataReporting',
            '\Microsoft\Windows\Flighting\FeatureConfig\UsageDataFlushing',
            '\Microsoft\Windows\Flighting\FeatureConfig\UsageDataReceiver',
            '\Microsoft\Windows\Flighting\FeatureConfig\GovernedFeatureUsageProcessing',
            '\Microsoft\Windows\Flighting\FeatureConfig\BootstrapUsageDataReporting',
            '\Microsoft\Windows\Windows Media Sharing\UpdateLibrary',
            '\Microsoft\Windows\Speech\SpeechModelDownloadTask',
            '\Microsoft\Windows\PerfTrack\BackgroundConfigSurveyor'
        )) {
            Assert-True ($fullNames -contains $expectedTask) "Tâche attendue absente : $expectedTask"
        }
        foreach ($keptTask in @(
            '\Microsoft\Windows\Flighting\FeatureConfig\ReconcileFeatures',
            '\Microsoft\Windows\Flighting\FeatureConfig\ReconcileConfigs',
            '\Microsoft\Windows\Flighting\FeatureConfig\SafeguardsReconciliation'
        )) {
            Assert-True (-not ($fullNames -contains $keptTask)) "Tâche de déploiement/mise à jour à tort ciblée : $keptTask"
        }
    }

    # ========================================================================
    #  Catalogue des catégories et consentement par catégorie
    # ========================================================================
    Test-Case 'Get-ModificationCatalog : 16 catégories ordonnées, complètes et uniques' {
        $catalog = @(Get-ModificationCatalog)
        Assert-Equal 16 $catalog.Count 'Nombre de catégories'
        $expectedIds = @('Apps', 'Store', 'Accessories', 'OneDrive', 'Telemetry', 'Ads', 'Privacy', 'AI', 'Search', 'WidgetsGame', 'Edge', 'Explorer', 'System', 'Services', 'Tasks', 'Visuals')
        Assert-Equal ($expectedIds -join ',') (@($catalog | ForEach-Object { $_.Id }) -join ',') 'Ordre des catégories'
        Assert-Equal 16 @($catalog | ForEach-Object { $_.Id } | Sort-Object -Unique).Count 'Identifiants uniques'
        foreach ($definition in $catalog) {
            Assert-True (-not [string]::IsNullOrWhiteSpace($definition.Title)) "Titre manquant : $($definition.Id)"
            Assert-True ($definition.Benefit.Length -ge 40) "Apport trop court : $($definition.Id)"
            Assert-True (-not [string]::IsNullOrWhiteSpace($definition.Content)) "Contenu manquant : $($definition.Id)"
        }
        Assert-Equal 'Telemetry' (Resolve-OperationCategory -Category 'Telemetry') 'Catégorie explicite valide'
        $previousCategory = $script:CurrentCategory
        try {
            $script:CurrentCategory = 'AI'
            Assert-Equal 'AI' (Resolve-OperationCategory) 'Catégorie courante utilisée par défaut'
            $thrown = $false
            try { $null = Resolve-OperationCategory -Category 'Inexistante' } catch { $thrown = $true }
            Assert-True $thrown 'Une catégorie inconnue doit être refusée'
            $script:CurrentCategory = $null
            $thrown = $false
            try { $null = Resolve-OperationCategory } catch { $thrown = $true }
            Assert-True $thrown 'Une catégorie manquante doit être refusée'
        }
        finally { $script:CurrentCategory = $previousCategory }
    }

    Test-Case 'Get-CandidateAppPlan classe les applications par catégorie' {
        $plan = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false)
        Assert-Equal 61 $plan.Count 'Applications candidates par défaut'
        Assert-Equal 59 @($plan | Where-Object { $_.Category -eq 'Apps' }).Count 'Catégorie Apps'
        Assert-Equal 2 @($plan | Where-Object { $_.Category -eq 'Store' }).Count 'Catégorie Store'
        Assert-Equal 0 @($plan | Where-Object { $_.Category -eq 'Accessories' }).Count 'Accessoires non proposés par défaut'
        Assert-Equal 1 @($plan | Where-Object { $_.Name -eq 'Microsoft.WindowsStore' -and $_.Category -eq 'Store' }).Count 'Store classé dans Store'
        Assert-Equal 1 @($plan | Where-Object { $_.Name -eq 'Clipchamp.Clipchamp' -and $_.Category -eq 'Apps' }).Count 'Clipchamp classé dans Apps'

        $kept = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore -RemoveEssentials:$false)
        Assert-Equal 59 $kept.Count 'Applications candidates avec -KeepStore'
        Assert-Equal 0 @($kept | Where-Object { $_.Category -eq 'Store' }).Count 'Aucune application Store avec -KeepStore'

        $essentials = @(Get-CandidateAppPlan -KeepPatterns @('Microsoft.WindowsNotepad') -KeepStore:$false -RemoveEssentials)
        Assert-Equal 71 $essentials.Count '72 - 1 accessoire conservé'
        Assert-Equal 10 @($essentials | Where-Object { $_.Category -eq 'Accessories' }).Count 'Accessoires avec -RemoveEssentials (Bloc-notes conservé)'
        Assert-Equal 1 @($essentials | Where-Object { $_.Name -eq 'Microsoft.Windows.Photos' -and $_.Category -eq 'Accessories' }).Count 'Photos classé dans Accessories'
    }

    Test-Case 'Get-ConsentCategoryList : 14 catégories par défaut, omises ou ajoutées selon les options' {
        Initialize-FullTestPlan
        $defaultApps = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false)
        $categories = @(Get-ConsentCategoryList -AppPlan $defaultApps -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $script:TelemetryTasks)
        Assert-Equal 14 $categories.Count 'Catégories proposées par défaut'
        Assert-Equal 'Apps,Store,OneDrive,Telemetry,Ads,Privacy,AI,Search,WidgetsGame,Edge,Explorer,System,Services,Tasks' (@($categories | ForEach-Object { $_.Id }) -join ',') 'Ordre et contenu des catégories par défaut'
        $byId = @{}
        foreach ($category in $categories) { $byId[$category.Id] = $category }
        Assert-Equal 59 $byId['Apps'].AppCount 'Apps'
        Assert-Equal 2 $byId['Store'].AppCount 'Store applications'
        Assert-Equal 2 $byId['Store'].RegOpCount 'Store réglages'
        Assert-Equal 5 $byId['OneDrive'].RegOpCount 'OneDrive'
        Assert-Equal 17 $byId['Telemetry'].RegOpCount 'Telemetry'
        Assert-Equal 35 $byId['Ads'].RegOpCount 'Ads'
        Assert-Equal 17 $byId['Privacy'].RegOpCount 'Privacy'
        Assert-Equal 22 $byId['AI'].RegOpCount 'AI'
        Assert-Equal 17 $byId['Search'].RegOpCount 'Search'
        Assert-Equal 8 $byId['WidgetsGame'].RegOpCount 'WidgetsGame'
        Assert-Equal 32 $byId['Edge'].RegOpCount 'Edge'
        Assert-Equal 17 $byId['Explorer'].RegOpCount 'Explorer'
        Assert-Equal 6 $byId['System'].RegOpCount 'System'
        Assert-Equal 11 $byId['Services'].RegOpCount 'Services réglages Start'
        Assert-Equal 11 $byId['Services'].ServiceCount 'Services'
        Assert-Equal 32 $byId['Tasks'].TaskCount 'Tasks'
        Assert-Equal 293 (@($categories | ForEach-Object { $_.TotalCount }) | Measure-Object -Sum).Sum 'Total des effets (61 applications + 189 opérations registre + 11 services + 32 tâches)'
        foreach ($category in $categories) {
            Assert-True (-not [string]::IsNullOrWhiteSpace($category.Benefit)) "Apport absent : $($category.Id)"
            Assert-True ($category.TotalCount -gt 0) "Catégorie vide proposée : $($category.Id)"
        }

        Initialize-FullTestPlan -KeepStore -KeepOneDrive
        $appsKept = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore -RemoveEssentials:$false)
        $keptCategories = @(Get-ConsentCategoryList -AppPlan $appsKept -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $script:TelemetryTasks)
        Assert-Equal 12 $keptCategories.Count 'Catégories avec -KeepStore -KeepOneDrive'
        Assert-Equal 0 @($keptCategories | Where-Object { $_.Id -eq 'Store' -or $_.Id -eq 'OneDrive' }).Count 'Store et OneDrive omis'

        Initialize-FullTestPlan -PerformanceVisuals
        $perfCategories = @(Get-ConsentCategoryList -AppPlan $defaultApps -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $script:TelemetryTasks)
        Assert-Equal 15 $perfCategories.Count 'Catégories avec -PerformanceVisuals'
        $visuals = @($perfCategories | Where-Object { $_.Id -eq 'Visuals' })[0]
        Assert-Equal 6 $visuals.RegOpCount 'Effets visuels : 6 réglages'

        Initialize-FullTestPlan
        $essentialsApps = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore:$false -RemoveEssentials)
        $essentialsCategories = @(Get-ConsentCategoryList -AppPlan $essentialsApps -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $script:TelemetryTasks)
        Assert-Equal 15 $essentialsCategories.Count 'Catégories avec -RemoveEssentials'
        $accessories = @($essentialsCategories | Where-Object { $_.Id -eq 'Accessories' })[0]
        Assert-Equal 11 $accessories.AppCount 'Accessoires : 11 applications'

        $onlyTasks = @(Get-ConsentCategoryList -Tasks @(@{ Path = '\Test\'; Name = 'T'; Category = 'Tasks' }))
        Assert-Equal 1 $onlyTasks.Count 'Les catégories sans aucun effet sont omises'
        Assert-Equal 'Tasks' $onlyTasks[0].Id 'Seule la catégorie Tasks est présente'
    }

    Test-Case 'Format-ConsentEffect et Format-ConsentQuestion produisent un texte clair et accordé' {
        Assert-Equal '59 applications' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 59; RegOpCount = 0; ServiceCount = 0; TaskCount = 0 }))
        Assert-Equal '1 application' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 1; RegOpCount = 0; ServiceCount = 0; TaskCount = 0 }))
        Assert-Equal '2 applications, 2 réglages registre' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 2; RegOpCount = 2; ServiceCount = 0; TaskCount = 0 }))
        Assert-Equal '1 réglage registre, 1 service, 1 tâche planifiée' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 0; RegOpCount = 1; ServiceCount = 1; TaskCount = 1 }))
        Assert-Equal '11 réglages registre, 11 services' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 0; RegOpCount = 11; ServiceCount = 11; TaskCount = 0 }))
        Assert-Equal '32 tâches planifiées' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 0; RegOpCount = 0; ServiceCount = 0; TaskCount = 32 }))
        Assert-Equal 'aucun élément' (Format-ConsentEffect -Category ([pscustomobject]@{ AppCount = 0; RegOpCount = 0; ServiceCount = 0; TaskCount = 0 }))

        $category = [pscustomobject]@{ Id = 'Store'; Title = 'Microsoft Store'; Benefit = 'Apport de test.'; AppCount = 2; RegOpCount = 2; ServiceCount = 0; TaskCount = 0 }
        $question = Format-ConsentQuestion -Category $category -Position 2 -Total 14
        Assert-Match $question '^\[2/14\] \[Store\] Microsoft Store — 2 applications, 2 réglages registre' 'En-tête de question'
        Assert-Match $question 'Apport : Apport de test\.' 'Apport dans la question'
        Assert-Match $question '\[O\]ui\s+\[N\]on\s+\[A\] tout accepter\s+\[R\] tout refuser\s+\[\?\] détails' 'Choix proposés'
        Assert-Match $question 'Entrée = Non' 'Valeur par défaut'
    }

    Test-Case 'Get-ConsentCategoryDetail détaille applications, registre, services et tâches' {
        Initialize-FullTestPlan
        $apps = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false)
        $services = @($script:ServicesToChange.ToArray())
        $ops = @($script:RegOps.ToArray())
        $tasks = @($script:TelemetryTasks)
        $categories = @(Get-ConsentCategoryList -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks)
        $byId = @{}
        foreach ($category in $categories) { $byId[$category.Id] = $category }

        $appsLines = (@(Get-ConsentCategoryDetail -Category $byId['Apps'] -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks)) -join "`n"
        Assert-HasText $appsLines 'Contenu :' 'Contenu Apps'
        Assert-HasText $appsLines 'Applications (59) : ' 'Liste des applications'
        Assert-HasText $appsLines 'Clipchamp.Clipchamp' 'Application dans les détails'
        Assert-HasNoText $appsLines 'Registre (' 'Pas de registre pour Apps'
        Assert-HasNoText $appsLines 'Services (' 'Pas de services pour Apps'

        $telemetryLines = (@(Get-ConsentCategoryDetail -Category $byId['Telemetry'] -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks)) -join "`n"
        Assert-Match $telemetryLines 'Registre \(17 op\S* sur \d+ cl\S*\) : ' 'Résumé registre Telemetry'
        Assert-HasText $telemetryLines 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'Clé DataCollection dans les détails'
        Assert-HasText $telemetryLines 'HKCU\Software\Microsoft\Siuf\Rules' 'Clé SIUF dans les détails'
        Assert-HasText $telemetryLines 'AppCompat' 'Clé AppCompat dans les détails'
        Assert-HasNoText $telemetryLines 'Applications (' 'Pas d''applications pour Telemetry'
        Assert-HasNoText $telemetryLines 'Services (' 'Pas de services pour Telemetry'

        $serviceLines = (@(Get-ConsentCategoryDetail -Category $byId['Services'] -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks)) -join "`n"
        Assert-HasText $serviceLines 'Services (11) : ' 'Liste des services'
        Assert-HasText $serviceLines 'DiagTrack (désactivé)' 'Service désactivé'
        Assert-HasText $serviceLines 'DPS (manuel)' 'Service manuel DPS'
        Assert-HasText $serviceLines 'PcaSvc (manuel)' 'Service manuel PcaSvc'
        Assert-HasNoText $serviceLines 'Registre (' 'Les réglages Start des services ne sont pas répétés'
        Assert-HasNoText $serviceLines 'Applications (' 'Pas d''applications pour Services'

        $taskLines = (@(Get-ConsentCategoryDetail -Category $byId['Tasks'] -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks)) -join "`n"
        Assert-HasText $taskLines 'Tâches planifiées (32) : ' 'Liste des tâches'
        Assert-HasText $taskLines '\Microsoft\Windows\Speech\SpeechModelDownloadTask' 'Tâche Speech dans les détails'
        Assert-HasText $taskLines '\Microsoft\Windows\PerfTrack\BackgroundConfigSurveyor' 'Tâche PerfTrack dans les détails'
        Assert-HasText $taskLines '\Microsoft\Windows\Windows Media Sharing\UpdateLibrary' 'Tâche partage multimédia dans les détails'
        Assert-HasNoText $taskLines 'Applications (' 'Pas d''applications pour Tasks'

        $storeLines = (@(Get-ConsentCategoryDetail -Category $byId['Store'] -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks)) -join "`n"
        Assert-HasText $storeLines 'Applications (2) : Microsoft.WindowsStore, Microsoft.StorePurchaseApp' 'Applications du Store'
        Assert-Match $storeLines 'Registre \(2 op\S* sur 2 cl\S*\) : ' 'Deux clés NoUseStoreOpenWith'
    }

    Test-Case 'ConvertTo-ConsentAnswer normalise toutes les réponses (défaut : Non)' {
        foreach ($yes in @('o', 'O', 'oui', 'OUI', ' y ', 'Yes')) { Assert-Equal 'Yes' (ConvertTo-ConsentAnswer -Text $yes) "Réponse positive : [$yes]" }
        foreach ($no in @('n', 'N', 'non', 'No', '', '   ', $null)) { Assert-Equal 'No' (ConvertTo-ConsentAnswer -Text $no) "Réponse négative : [$no]" }
        foreach ($all in @('a', 'A', 'tout', 'ALL')) { Assert-Equal 'All' (ConvertTo-ConsentAnswer -Text $all) "Tout accepter : [$all]" }
        foreach ($none in @('r', 'R', 'rien', 'aucun', 'NONE')) { Assert-Equal 'None' (ConvertTo-ConsentAnswer -Text $none) "Tout refuser : [$none]" }
        foreach ($details in @('?', 'd', 'D', 'details', 'détails', 'Détails')) { Assert-Equal 'Details' (ConvertTo-ConsentAnswer -Text $details) "Détails : [$details]" }
        foreach ($unknown in @('z', 'peut-être', 'oui non', '0', 'yes!')) { Assert-Equal 'Unknown' (ConvertTo-ConsentAnswer -Text $unknown) "Réponse inconnue : [$unknown]" }
    }

    Test-Case 'Resolve-ConsentDecision : O/N, ?, réponse inconnue, A, R, Force et cas limites' {
        $cats = @(
            [pscustomobject]@{ Id = 'Un'; Title = 'Catégorie Un' },
            [pscustomobject]@{ Id = 'Deux'; Title = 'Catégorie Deux' },
            [pscustomobject]@{ Id = 'Trois'; Title = 'Catégorie Trois' },
            [pscustomobject]@{ Id = 'Quatre'; Title = 'Catégorie Quatre' }
        )

        $answers = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($a in @('?', 'o', 'z', 'n', 'a')) { $answers.Enqueue($a) }
        $promptCalls = New-Object 'System.Collections.Generic.List[string]'
        $detailCalls = New-Object 'System.Collections.Generic.List[string]'
        $prompt = {
            param($category, $position, $total)
            $promptCalls.Add(("{0}:{1}/{2}" -f $category.Id, $position, $total))
            if ($answers.Count -gt 0) { return $answers.Dequeue() }
            return 'n'
        }
        $onDetails = { param($category) $detailCalls.Add($category.Id) }
        $result = Resolve-ConsentDecision -Categories $cats -Prompt $prompt -OnDetails $onDetails
        Assert-Equal 'Un,Trois,Quatre' ($result.Accepted -join ',') 'Acceptées (Un explicite puis A pour Trois/Quatre)'
        Assert-Equal 'Deux' ($result.Declined -join ',') 'Refusées (Deux)'
        Assert-Equal 'Un:1/4,Un:1/4,Deux:2/4,Deux:2/4,Trois:3/4' ($promptCalls -join ',') 'Questions posées : ? et réponse inconnue reposés'
        Assert-Equal 'Un' ($detailCalls -join ',') 'Détails affichés une fois pour Un'
        Assert-Equal 4 @($result.Decisions).Count 'Décisions'
        Assert-Equal 'explicit,explicit,all,all' (@($result.Decisions | ForEach-Object { $_.Reason }) -join ',') 'Raisons des décisions'
        Assert-Equal 'Un:True,Deux:False,Trois:True,Quatre:True' (@($result.Decisions | ForEach-Object { '{0}:{1}' -f $_.Id, $_.Accepted }) -join ',') 'Décisions détaillées'
        Assert-True ($result.AcceptedSet.ContainsKey('Un') -and $result.AcceptedSet.ContainsKey('Quatre')) 'AcceptedSet'
        Assert-True ($result.DeclinedSet.ContainsKey('Deux') -and -not $result.DeclinedSet.ContainsKey('Un')) 'DeclinedSet'

        $emptyAnswers = Resolve-ConsentDecision -Categories $cats -Prompt { '' }
        Assert-Equal 0 @($emptyAnswers.Accepted).Count 'Entrée seule = Non'
        Assert-Equal 'Un,Deux,Trois,Quatre' ($emptyAnswers.Declined -join ',') 'Toutes refusées par défaut'
        Assert-Equal 'explicit' (@($emptyAnswers.Decisions | ForEach-Object { $_.Reason } | Sort-Object -Unique) -join ',') 'Raison explicite'

        $refuseAnswers = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($a in @('n', 'r')) { $refuseAnswers.Enqueue($a) }
        $refuseAll = Resolve-ConsentDecision -Categories $cats -Prompt { $refuseAnswers.Dequeue() }
        Assert-Equal 0 @($refuseAll.Accepted).Count 'R : aucune acceptée'
        Assert-Equal 'Un,Deux,Trois,Quatre' ($refuseAll.Declined -join ',') 'R : toutes refusées'
        Assert-Equal 'explicit,none,none,none' (@($refuseAll.Decisions | ForEach-Object { $_.Reason }) -join ',') 'R : raisons'

        $acceptAll = Resolve-ConsentDecision -Categories $cats -Prompt { 'a' }
        Assert-Equal 'Un,Deux,Trois,Quatre' ($acceptAll.Accepted -join ',') 'A : toutes acceptées'
        Assert-Equal 0 @($acceptAll.Declined).Count 'A : aucune refusée'
        Assert-Equal 'all' (@($acceptAll.Decisions | ForEach-Object { $_.Reason } | Sort-Object -Unique) -join ',') 'A : raison'

        $force = Resolve-ConsentDecision -Categories $cats -Force -Prompt { throw 'Le prompt ne doit pas être appelé avec -Force' }
        Assert-Equal 'Un,Deux,Trois,Quatre' ($force.Accepted -join ',') 'Force : toutes acceptées'
        Assert-Equal 0 @($force.Declined).Count 'Force : aucune refusée'
        Assert-Equal 'force' (@($force.Decisions | ForEach-Object { $_.Reason } | Sort-Object -Unique) -join ',') 'Force : raison'
        Assert-Equal 4 $force.AcceptedSet.Count 'Force : AcceptedSet complet'

        $emptyCategories = Resolve-ConsentDecision -Categories @() -Prompt { throw 'Ne doit pas être appelé' }
        Assert-Equal 0 @($emptyCategories.Accepted).Count 'Aucune catégorie : rien accepté'
        Assert-Equal 0 @($emptyCategories.Decisions).Count 'Aucune catégorie : aucune décision'

        $thrown = $false
        try { $null = Resolve-ConsentDecision -Categories $cats } catch { $thrown = $true }
        Assert-True $thrown 'Un prompt est requis sans -Force'
    }

    Test-Case 'Get-FilteredDebloatPlan ne conserve que les catégories acceptées' {
        Initialize-FullTestPlan
        $apps = @(Get-CandidateAppPlan -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false)
        $services = @($script:ServicesToChange.ToArray())
        $ops = @($script:RegOps.ToArray())
        $tasks = @($script:TelemetryTasks)

        $storeOnly = Get-FilteredDebloatPlan -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks -AcceptedCategories @('Store')
        Assert-Equal 'Microsoft.WindowsStore,Microsoft.StorePurchaseApp' ($storeOnly.Apps -join ',') 'Applications du Store uniquement'
        Assert-Equal 0 @($storeOnly.Services).Count 'Aucun service'
        Assert-Equal 0 @($storeOnly.Tasks).Count 'Aucune tâche'
        Assert-Equal 2 @($storeOnly.RegistryOps).Count 'NoUseStoreOpenWith HKLM + HKCU'
        Assert-Equal 0 @($storeOnly.RegistryOps | Where-Object { $_.Category -ne 'Store' }).Count 'Registre Store uniquement'

        $privacyOnly = Get-FilteredDebloatPlan -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks -AcceptedCategories @('Privacy')
        Assert-Equal 0 @($privacyOnly.Apps).Count 'Aucune application pour Vie privée'
        Assert-Equal 17 @($privacyOnly.RegistryOps).Count '17 réglages Vie privée'
        Assert-Equal 0 @($privacyOnly.RegistryOps | Where-Object { $_.Category -ne 'Privacy' }).Count 'Registre Privacy uniquement'
        Assert-Equal 1 @($privacyOnly.RegistryOps | Where-Object { $_.Name -eq 'DisableTailoredExperiencesWithDiagnosticData' }).Count 'DisableTailoredExperiencesWithDiagnosticData suit Vie privée (et non Ads)'
        Assert-Equal 0 @($privacyOnly.RegistryOps | Where-Object { $_.Name -eq 'DisableWindowsSpotlightFeatures' }).Count 'DisableWindowsSpotlightFeatures reste dans Ads'
        Assert-Equal 1 @($privacyOnly.RegistryOps | Where-Object { $_.Name -eq 'AllowClipboardHistory' }).Count 'AllowClipboardHistory dans Privacy'

        $refusals = Get-FilteredDebloatPlan -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks -AcceptedCategories @('Store', 'Services')
        Assert-Equal 0 @($refusals.RegistryOps | Where-Object { $_.Name -eq 'DisableTailoredExperiencesWithDiagnosticData' }).Count 'Vie privée refusée : réglage Privacy absent'
        Assert-Equal 2 @($refusals.RegistryOps | Where-Object { $_.Category -eq 'Store' }).Count 'Store accepté'

        $servicesAndTasks = Get-FilteredDebloatPlan -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks -AcceptedCategories @('Services', 'Tasks')
        Assert-Equal 0 @($servicesAndTasks.Apps).Count 'Aucune application'
        Assert-Equal 11 @($servicesAndTasks.Services).Count '11 services'
        Assert-Equal 11 @($servicesAndTasks.RegistryOps).Count '11 valeurs Start'
        Assert-Equal 32 @($servicesAndTasks.Tasks).Count '32 tâches'
        Assert-Equal 0 @($servicesAndTasks.Tasks | Where-Object { $_.Category -ne 'Tasks' }).Count 'Tâches de la catégorie Tasks'

        $accessoriesOnly = Get-FilteredDebloatPlan -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks -AcceptedCategories @('Accessories')
        Assert-Equal 0 @($accessoriesOnly.Apps).Count 'Accessoires non candidats par défaut'
        Assert-Equal 0 @($accessoriesOnly.RegistryOps).Count 'Aucun réglage Accessories'

        $nothing = Get-FilteredDebloatPlan -AppPlan $apps -Services $services -RegistryOps $ops -Tasks $tasks -AcceptedCategories @()
        Assert-Equal 0 @($nothing.Apps).Count 'Rien accepté : apps'
        Assert-Equal 0 @($nothing.Services).Count 'Rien accepté : services'
        Assert-Equal 0 @($nothing.RegistryOps).Count 'Rien accepté : registre'
        Assert-Equal 0 @($nothing.Tasks).Count 'Rien accepté : tâches'
    }

    # ========================================================================
    #  Journalisation du plan, application registre en DryRun et dans une clé temporaire
    # ========================================================================
    Test-Case 'Write-DebloatPlan journalise le détail complet du plan' {
        $oldLogPath = $script:LogPath
        $planLog = Join-Path $tempRoot 'plan-detail.log'
        try {
            $script:LogPath = $planLog
            $planOps = @(
                [pscustomobject]@{ Action = 'Set'; Hive = 'HKLM'; Path = 'SOFTWARE\Test'; Name = 'ValeurTest'; Type = 'DWord'; Value = 1 },
                [pscustomobject]@{ Action = 'Delete'; Hive = 'HKCU'; Path = 'Software\Test'; Name = 'ValeurSupprimee'; Type = $null; Value = $null }
            )
            Write-DebloatPlan -TargetApps @('App.Une', 'App.Deux') -Services @([pscustomobject]@{ Name = 'DiagTrack'; Start = 4 }, [pscustomobject]@{ Name = 'WSAIFabricSvc'; Start = 3 }) -RegistryOps $planOps -Tasks @(@{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'MareBackup' })
        }
        finally {
            $script:LogPath = $oldLogPath
        }
        $logText = [IO.File]::ReadAllText($planLog, [Text.Encoding]::UTF8)
        Assert-HasText $logText 'Applications ciblées (2) : App.Une, App.Deux'
        Assert-Match $logText 'Service prévu : DiagTrack -> démarrage 4 \(désactivé\)'
        Assert-Match $logText 'Service prévu : WSAIFabricSvc -> démarrage 3 \(manuel\)'
        Assert-HasText $logText 'Tâche prévue : \Microsoft\Windows\Application Experience\MareBackup'
        Assert-HasText $logText 'Registre prévu : Set HKLM\SOFTWARE\Test :: ValeurTest = 1 (DWord)'
        Assert-HasText $logText 'Registre prévu : Delete HKCU\Software\Test :: ValeurSupprimee'
        Assert-HasText $logText 'Fin du plan détaillé.'
    }

    Test-Case 'Invoke-RegistryPlan écrit, remplace et supprime des valeurs HKCU (clé temporaire)' {
        $testSubKey = 'Software\_EnterpriseLTSCDebloatTest_' + [guid]::NewGuid().ToString('N')
        $regPath = "Registry::HKEY_CURRENT_USER\$testSubKey"
        $warningsBefore = $script:WarningCount
        $ops = @(
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKCU'; Path = $testSubKey; Name = 'TestDword'; Type = 'DWord'; Value = 42 },
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKCU'; Path = $testSubKey; Name = 'TestString'; Type = 'String'; Value = 'abc' },
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKCU'; Path = $testSubKey; Name = 'TestEmpty'; Type = 'String'; Value = '' },
            [pscustomobject]@{ Action = 'Delete'; Hive = 'HKCU'; Path = $testSubKey; Name = 'Absent'; Type = $null; Value = $null }
        )
        try {
            $dryResult = Invoke-RegistryPlan -Ops $ops -ApplyToDefaultHive:$false -DryRun
            Assert-Equal 0 $dryResult.Ok 'DryRun ne doit rien appliquer'
            Assert-Equal 0 $dryResult.Fail 'DryRun sans échec'
            Assert-True (-not (Test-Path -LiteralPath $regPath)) 'DryRun ne doit pas créer la clé'

            $result = Invoke-RegistryPlan -Ops $ops -ApplyToDefaultHive:$false
            Assert-Equal 4 $result.Ok 'Valeurs appliquées'
            Assert-Equal 0 $result.Fail 'Échecs registre'
            Assert-Equal 0 $result.DefaultOk 'Profil par défaut non touché'
            Assert-Equal 0 $result.DefaultFail 'Profil par défaut non touché'
            Assert-Equal $false $result.DefaultProfileApplied 'Aucun profil par défaut chargé ici'
            Assert-Equal $true $result.DefaultHiveReleased 'Ruche considérée libérée'

            $item = Get-ItemProperty -LiteralPath $regPath -ErrorAction Stop
            Assert-Equal 42 $item.TestDword 'Valeur DWord'
            Assert-Equal 'abc' $item.TestString 'Valeur chaîne'
            Assert-True ($item.PSObject.Properties.Name -contains 'TestEmpty') 'Valeur chaîne vide absente'
            Assert-Equal 0 ([string]$item.TestEmpty).Length 'La valeur vide doit être une chaîne vide'

            $deleteOps = @(
                [pscustomobject]@{ Action = 'Delete'; Hive = 'HKCU'; Path = $testSubKey; Name = 'TestDword'; Type = $null; Value = $null }
            )
            $deleteResult = Invoke-RegistryPlan -Ops $deleteOps -ApplyToDefaultHive:$false
            Assert-Equal 1 $deleteResult.Ok 'Suppression appliquée'
            Assert-Equal 0 $deleteResult.Fail 'Suppression sans échec'
            $item2 = Get-ItemProperty -LiteralPath $regPath -ErrorAction Stop
            Assert-True (-not ($item2.PSObject.Properties.Name -contains 'TestDword')) 'La valeur supprimée doit avoir disparu'
            Assert-Equal $warningsBefore $script:WarningCount 'Aucun avertissement attendu pendant le test registre'
        }
        finally {
            if (Test-Path -LiteralPath $regPath) {
                Remove-Item -LiteralPath $regPath -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    Test-Case 'Invoke-RegistryPlan ignore toute opération interdite (défense en profondeur)' {
        $testSubKey = 'Software\_EnterpriseLTSCDebloatForbiddenTest_' + [guid]::NewGuid().ToString('N')
        $regPath = "Registry::HKEY_CURRENT_USER\$testSubKey"
        $warningsBefore = $script:WarningCount
        $ops = @(
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKCU'; Path = $testSubKey; Name = 'DisableRealtimeMonitoring'; Type = 'DWord'; Value = 1 },
            [pscustomobject]@{ Action = 'Set'; Hive = 'HKCU'; Path = $testSubKey; Name = 'ValeurAutorisee'; Type = 'DWord'; Value = 7 }
        )
        try {
            $result = Invoke-RegistryPlan -Ops $ops -ApplyToDefaultHive:$false
            Assert-Equal 1 $result.Ok 'Seule la valeur autorisée doit être appliquée'
            Assert-Equal 0 $result.Fail 'Aucun échec attendu'
            Assert-Equal ($warningsBefore + 1) $script:WarningCount 'Un avertissement doit signaler l''opération interdite'
            $item = Get-ItemProperty -LiteralPath $regPath -ErrorAction Stop
            Assert-True ($item.PSObject.Properties.Name -contains 'ValeurAutorisee') 'Valeur autorisée absente'
            Assert-True (-not ($item.PSObject.Properties.Name -contains 'DisableRealtimeMonitoring')) 'La valeur interdite ne doit pas être écrite'
        }
        finally {
            if (Test-Path -LiteralPath $regPath) {
                Remove-Item -LiteralPath $regPath -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    Test-Case 'Le programme principal : invariants, consentement, filtrage, étapes conditionnelles et restauration' {
        Assert-Match $sourceText 'New-SystemRestorePoint -Skip:\$SkipRestorePoint' 'Paramètre -Skip non transmis au point de restauration'
        Assert-HasText $sourceText 'Assert-SafetyInvariant -TargetApps $candidateAppNames -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks' 'Invariants non vérifiés sur le plan candidat'
        Assert-HasText $sourceText 'Assert-SafetyInvariant -TargetApps $script:TargetApps -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $activeTasks' 'Invariants non vérifiés sur le plan retenu'
        Assert-HasText $sourceText 'Get-CandidateAppPlan -KeepPatterns $script:KeepPatterns' 'Plan candidat des applications absent'
        Assert-HasText $sourceText 'Get-ConsentCategoryList -AppPlan $candidateApps -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks' 'Catégories de consentement absentes'
        Assert-HasText $sourceText '$consent = Resolve-ConsentDecision -Categories $categories -Prompt $promptBlock -OnDetails $detailsBlock -Force:$Force' 'Consentement par catégorie non appelé'
        Assert-HasText $sourceText 'Get-FilteredDebloatPlan -AppPlan $candidateApps -Services $candidateServices -RegistryOps $candidateRegistryOps -Tasks $candidateTasks -AcceptedCategories $acceptedCategories' 'Filtrage par catégories acceptées absent'
        Assert-HasText $sourceText 'Remove-OneDriveClient -KeepOneDrive:$oneDriveKeptEffective' 'Option -KeepOneDrive non transmise selon le choix'
        Assert-HasText $sourceText 'Disable-TelemetryTask -Tasks $activeTasks' 'Tâches retenues non transmises'
        Assert-HasText $sourceText 'Invoke-RegistryPlan -Ops $script:RegOps.ToArray() -ApplyToDefaultHive:$hasHkcuOps' 'Registre non conditionné aux opérations retenues'
        Assert-HasText $sourceText 'if ($acceptedCategories.Count -eq 0)' 'Sortie sans modification si aucune catégorie acceptée absente'
        Assert-HasNoText $sourceText 'Remove-OneDriveClient -KeepOneDrive:$KeepOneDrive' 'La désinstallation de OneDrive ne doit plus dépendre uniquement de l''option -KeepOneDrive'
    }

    # ========================================================================
    #  DryRun dans un processus enfant (script enveloppe simulant Windows 11 Enterprise)
    # ========================================================================
    if ($SkipDryRun) {
        Skip-Case 'DryRun en processus enfant' '-SkipDryRun demandé'
    }
    else {
        $wrapperPath = Join-Path $tempRoot 'dryrun-wrapper.ps1'
        $wrapperSource = @'
param(
    [Parameter(Mandatory = $true)][string]$TargetScript,
    [switch]$KeepStore,
    [switch]$KeepOneDrive,
    [switch]$RemoveEssentials,
    [switch]$PerformanceVisuals,
    [string[]]$KeepApps = @()
)
$ErrorActionPreference = 'Continue'

# Simulation du système d'exploitation pour permettre les tests DryRun sur tout hôte Windows
# (y compris un runner d'intégration continue Windows Server, qui ne possède ni les mêmes
# services, ni les mêmes tâches planifiées, ni les mêmes applications préinstallées).
function Get-CimInstance {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$ClassName)
    if ($ClassName -eq 'Win32_OperatingSystem') {
        return [pscustomobject]@{
            Caption     = 'Microsoft Windows 11 Enterprise (test)'
            BuildNumber = '26100'
        }
    }
    return $null
}

function Get-ItemProperty {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$LiteralPath,
        [string]$Path
    )
    $candidate = if ($LiteralPath) { $LiteralPath } else { $Path }
    if ($candidate -eq 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion') {
        return [pscustomobject]@{
            EditionID = 'Enterprise'
            UBR       = 9999
        }
    }
    return $null
}

function Get-Service {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string[]]$Name)

    $simulated = @(
        'DiagTrack', 'dmwappushservice', 'WerSvc', 'MapsBroker', 'RetailDemo',
        'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc', 'DPS', 'PcaSvc'
    )
    foreach ($requested in @($Name)) {
        if ($simulated -contains $requested) {
            [pscustomobject]@{ Name = $requested; Status = 'Stopped'; StartType = 'Manual' }
        }
    }
}

function Get-ScheduledTask {
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Application Experience\'; TaskName = 'ProgramDataUpdater'; State = 'Ready' },
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Application Experience\'; TaskName = 'MareBackup'; State = 'Ready' },
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Feedback\Siuf\'; TaskName = 'DmClient'; State = 'Disabled' },
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Defrag\'; TaskName = 'ScheduledDefrag'; State = 'Ready' }
    )
}

function Get-AppxPackage {
    [CmdletBinding()]
    param([switch]$AllUsers)

    $packages = @(
        [pscustomobject]@{ Name = 'Clipchamp.Clipchamp'; PackageFullName = 'Clipchamp.Clipchamp_1.0.0.0_x64__8wekyb3d8bbwe' },
        [pscustomobject]@{ Name = 'Microsoft.ZuneVideo'; PackageFullName = 'Microsoft.ZuneVideo_4.53.0.0_x64__8wekyb3d8bbwe' },
        [pscustomobject]@{ Name = 'Contoso.FakeApplication'; PackageFullName = 'Contoso.FakeApplication_1.0.0.0_x64__8wekyb3d8bbwe' }
    )
    if ($AllUsers) {
        # Paquet installé pour un autre utilisateur : visible uniquement avec -AllUsers.
        $packages += [pscustomobject]@{ Name = 'Contoso.AutreUtilisateur'; PackageFullName = 'Contoso.AutreUtilisateur_1.0.0.0_x64__8wekyb3d8bbwe' }
    }
    return $packages
}

function Get-AppxProvisionedPackage {
    [CmdletBinding()]
    param([switch]$Online)

    if (-not $Online) { return @() }
    return @(
        [pscustomobject]@{ PackageName = 'Microsoft.VCLibs.140.00_14.0.33519.0_x64__8wekyb3d8bbwe' },
        [pscustomobject]@{ PackageName = 'Microsoft.WindowsStore_22304.1401.2.0_neutral_~_8wekyb3d8bbwe' }
    )
}

& $TargetScript -DryRun -KeepStore:$KeepStore -KeepOneDrive:$KeepOneDrive -RemoveEssentials:$RemoveEssentials -PerformanceVisuals:$PerformanceVisuals -KeepApps $KeepApps
exit $LASTEXITCODE
'@
        [IO.File]::WriteAllText($wrapperPath, $wrapperSource, (New-Object System.Text.UTF8Encoding($true)))

        $baseDataDir = Join-Path $env:ProgramData 'EnterpriseLTSC-Debloat'
        $filesBefore = if (Test-Path -LiteralPath $baseDataDir) { @(Get-ChildItem -LiteralPath $baseDataDir -Recurse -File -ErrorAction SilentlyContinue).Count } else { -1 }

        $scenarioDefinitions = @(
            @{ Name = 'Default'; Args = @() },
            @{ Name = 'KeepStore'; Args = @('-KeepStore') },
            @{ Name = 'KeepAppsStore'; Args = @('-KeepApps', 'Microsoft.WindowsStore') },
            @{ Name = 'KeepAppsList'; Args = @('-KeepApps', 'Microsoft.ZuneMusic,Microsoft.WindowsTerminal') },
            @{ Name = 'KeepAppsCommaSpace'; Args = @('-KeepApps', 'Clipchamp.Clipchamp, Microsoft.ZuneVideo') },
            @{ Name = 'RemoveEssentials'; Args = @('-RemoveEssentials') },
            @{ Name = 'PerformanceVisuals'; Args = @('-PerformanceVisuals') },
            @{ Name = 'KeepOneDrive'; Args = @('-KeepOneDrive') },
            @{ Name = 'Combined'; Args = @('-KeepStore', '-KeepOneDrive', '-KeepApps', 'Microsoft.Xbox*') }
        )
        $script:DryRunResults = @{}
        foreach ($definition in $scenarioDefinitions) {
            $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $wrapperPath, '-TargetScript', $resolvedScript) + @($definition.Args)
            $result = Invoke-NativePowerShellFile -FilePath $powershellExe -Arguments $arguments
            $metrics = $null
            if ($result.ExitCode -eq 0) {
                try {
                    $metrics = Get-PlanMetric -Text $result.Output
                }
                catch {
                    $metrics = $null
                }
            }
            $script:DryRunResults[$definition.Name] = [pscustomobject]@{
                ExitCode = $result.ExitCode
                Output   = $result.Output
                Metrics  = $metrics
            }
        }

        $filesAfter = if (Test-Path -LiteralPath $baseDataDir) { @(Get-ChildItem -LiteralPath $baseDataDir -Recurse -File -ErrorAction SilentlyContinue).Count } else { -1 }

        Test-Case 'DryRun : aucune modification (ni journal ni sauvegarde créés)' {
            Assert-Equal $filesBefore $filesAfter 'DryRun ne doit créer aucun fichier sous ProgramData'
        }

        $commonDryRunChecks = {
            param($Scenario)
            Assert-Equal 0 $Scenario.ExitCode "Code de sortie : $($Scenario.ExitCode)`n$($Scenario.Output)"
            Assert-NotMatch $Scenario.Output '\[ERROR\]' 'Aucune erreur ne doit apparaître en DryRun'
            Assert-NotMatch $Scenario.Output 'Votre choix' 'DryRun ne doit poser aucune question de consentement'
            Assert-Match $Scenario.Output 'invariants de s\S*curit\S* : OK \(aucun composant prot' 'Contrôle des invariants OK absent'
            Assert-Match $Scenario.Output 'Cat\S*gories de modifications \(\d+\)' 'Liste des catégories absente en DryRun'
            Assert-Match $Scenario.Output '\[Apps\] Applications grand public .* \d+ applications \| Apport : ' 'Catégorie Apps avec effet et apport'
            Assert-Match $Scenario.Output '\[Edge\] Microsoft Edge .* 32 r\S*glages registre \| Apport : ' 'Catégorie Edge avec effet et apport'
            Assert-Match $Scenario.Output '\[Services\] Services en arri\S*re-plan .* 11 r\S*glages registre, 11 services \| Apport : ' 'Catégorie Services avec effet et apport'
            Assert-Match $Scenario.Output '\[Tasks\] T\S*ches planifi\S*es .* 32 t\S*ches planifi\S*es \| Apport : ' 'Catégorie Tasks avec effet et apport'
            Assert-Match $Scenario.Output 'T\S*ches planifi\S*es qui seraient d\S*sactiv\S*es \(2\) : \\Microsoft\\Windows\\Application Experience\\ProgramDataUpdater, \\Microsoft\\Windows\\Application Experience\\MareBackup' 'Tâches simulées à désactiver (2)'
            Assert-NotMatch $Scenario.Output 'DmClient' 'Une tâche déjà désactivée ne doit pas être listée'
            Assert-NotMatch $Scenario.Output 'ScheduledDefrag' 'Une tâche hors télémétrie ne doit pas être listée'
            Assert-True ($null -ne $Scenario.Metrics) 'Ligne Plan candidat introuvable'
            Assert-Equal $Scenario.Metrics.RegOps $Scenario.Metrics.RegDry 'Cohérence des compteurs registre'
            Assert-Equal 32 $Scenario.Metrics.Tasks 'Nombre de tâches planifiées dans le plan'
            Assert-Equal 11 $Scenario.Metrics.Services 'Nombre de services simulés'
        }

        Test-Case 'DryRun par défaut (61 applications, 14 catégories, Store et OneDrive retirés)' {
            $scenario = $script:DryRunResults['Default']
            & $commonDryRunChecks $scenario
            Assert-Equal 61 $scenario.Metrics.Apps 'Applications ciblées'
            Assert-Equal 189 $scenario.Metrics.RegOps 'Opérations registre par défaut'
            Assert-Equal 14 $scenario.Metrics.Categories 'Catégories proposées par défaut'
            Assert-Equal 72 $scenario.Metrics.Keys 'Clés de registre'
            Assert-Match $scenario.Output 'Services \S* configurer : DiagTrack \(Start=4\), dmwappushservice \(Start=4\), WerSvc \(Start=4\), MapsBroker \(Start=4\), RetailDemo \(Start=4\), WMPNetworkSvc \(Start=4\), RemoteRegistry \(Start=4\), lfsvc \(Start=4\), WSAIFabricSvc \(Start=3\), DPS \(Start=3\), PcaSvc \(Start=3\)' 'Liste des services simulés'
            Assert-Match $scenario.Output 'Pr\S*sentes maintenant \((2|3)\) : Clipchamp\.Clipchamp, (Microsoft\.WindowsStore, )?Microsoft\.ZuneVideo' 'Inventaire simulé (Store visible en plus avec les droits administrateur)'
            Assert-NotMatch $scenario.Output 'Contoso\.' 'Les applications hors cibles ne doivent pas être listées comme présentes'
            Assert-NotMatch $scenario.Output 'Microsoft\.VCLibs' 'Un runtime protégé ne doit pas être listé comme présent'
            Assert-Match $scenario.Output 'Microsoft Store : retir' 'Store retiré par défaut'
            Assert-Match $scenario.Output 'OneDrive : d\S*sinstallation via OneDriveSetup\.exe /uninstall' 'OneDrive désinstallé par défaut'
            Assert-Match $scenario.Output '\[Store\] Microsoft Store .* 2 applications, 2 r\S*glages registre \| Apport : ' 'Catégorie Store proposée'
            Assert-Match $scenario.Output '\[OneDrive\] OneDrive .* 5 r\S*glages registre \| Apport : ' 'Catégorie OneDrive proposée'
            Assert-NotMatch $scenario.Output '\[Accessories\]' 'Accessoires non proposés sans -RemoveEssentials'
            Assert-NotMatch $scenario.Output '\[Visuals\]' 'Effets visuels non proposés sans -PerformanceVisuals'
        }

        Test-Case 'DryRun -KeepStore et -KeepApps Microsoft.WindowsStore (59 applications, -2 opérations)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            foreach ($name in @('KeepStore', 'KeepAppsStore')) {
                $scenario = $script:DryRunResults[$name]
                & $commonDryRunChecks $scenario
                Assert-Equal 59 $scenario.Metrics.Apps "$name : applications ciblées"
                Assert-Equal ($baseline.RegOps - 2) $scenario.Metrics.RegOps "$name : opérations registre (sans NoUseStoreOpenWith)"
                Assert-Equal $baseline.Keys $scenario.Metrics.Keys "$name : mêmes clés de registre"
                Assert-Equal 13 $scenario.Metrics.Categories "$name : catégories (sans Store)"
                Assert-Match $scenario.Output 'Pr\S*sentes maintenant \(2\) : Clipchamp\.Clipchamp, Microsoft\.ZuneVideo' "$name : inventaire simulé sans le Store conservé"
                Assert-Match $scenario.Output 'Microsoft Store : conserv' "$name : Store conservé"
                Assert-NotMatch $scenario.Output 'NoUseStoreOpenWith' "$name : NoUseStoreOpenWith ne doit pas apparaître dans le plan DryRun"
                Assert-NotMatch $scenario.Output '\[Store\]' "$name : la catégorie Store ne doit pas être proposée"
                Assert-Match $scenario.Output '\[OneDrive\]' "$name : la catégorie OneDrive reste proposée"
            }
        }

        Test-Case 'DryRun -KeepApps avec liste, virgules et espaces' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $listScenario = $script:DryRunResults['KeepAppsList']
            & $commonDryRunChecks $listScenario
            Assert-Equal 61 $listScenario.Metrics.Apps 'Applications non ciblées par défaut : le total reste 61'
            Assert-Equal $baseline.RegOps $listScenario.Metrics.RegOps 'Opérations registre inchangées'

            $commaScenario = $script:DryRunResults['KeepAppsCommaSpace']
            & $commonDryRunChecks $commaScenario
            Assert-Equal 59 $commaScenario.Metrics.Apps 'Clipchamp et ZuneVideo retirés des cibles'
            Assert-Equal $baseline.RegOps $commaScenario.Metrics.RegOps 'Opérations registre inchangées'
            Assert-Match $commaScenario.Output 'Applications cibl\S* \(59\)' 'Liste des applications ciblées (59)'
            Assert-NotMatch $commaScenario.Output 'Clipchamp\.Clipchamp' 'Clipchamp doit être absent des cibles'
            Assert-NotMatch $commaScenario.Output 'Microsoft\.ZuneVideo' 'ZuneVideo doit être absent des cibles'
        }

        Test-Case 'DryRun -RemoveEssentials (72 applications)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $scenario = $script:DryRunResults['RemoveEssentials']
            & $commonDryRunChecks $scenario
            Assert-Equal 72 $scenario.Metrics.Apps 'Applications ciblées avec accessoires'
            Assert-Equal $baseline.RegOps $scenario.Metrics.RegOps 'Opérations registre inchangées'
            Assert-Equal 15 $scenario.Metrics.Categories 'Catégories avec -RemoveEssentials (+ Accessories)'
            Assert-Match $scenario.Output '\[Accessories\] Accessoires Windows .* 11 applications \| Apport : ' 'Catégorie Accessories proposée avec -RemoveEssentials'
            Assert-Match $scenario.Output 'Microsoft\.WindowsNotepad' 'Bloc-notes dans les cibles'
            Assert-Match $scenario.Output 'Microsoft\.WindowsTerminal' 'Terminal dans les cibles'
        }

        Test-Case 'DryRun -PerformanceVisuals (+6 opérations, +4 clés)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $scenario = $script:DryRunResults['PerformanceVisuals']
            & $commonDryRunChecks $scenario
            Assert-Equal 61 $scenario.Metrics.Apps 'Applications inchangées'
            Assert-Equal ($baseline.RegOps + 6) $scenario.Metrics.RegOps 'Opérations registre avec effets visuels'
            Assert-Equal ($baseline.Keys + 4) $scenario.Metrics.Keys 'Clés avec effets visuels'
            Assert-Equal 15 $scenario.Metrics.Categories 'Catégories avec -PerformanceVisuals (+ Visuals)'
            Assert-Match $scenario.Output '\[Visuals\] Effets visuels \(performance\) .* 6 r\S*glages registre \| Apport : ' 'Catégorie Visuals proposée avec -PerformanceVisuals'
            Assert-NotMatch $scenario.Output '\[Accessories\]' 'Accessoires toujours non proposés'
        }

        Test-Case 'DryRun -KeepOneDrive (-5 opérations, -3 clés)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $scenario = $script:DryRunResults['KeepOneDrive']
            & $commonDryRunChecks $scenario
            Assert-Equal 61 $scenario.Metrics.Apps 'Applications inchangées'
            Assert-Equal ($baseline.RegOps - 5) $scenario.Metrics.RegOps 'Opérations registre sans OneDrive'
            Assert-Equal ($baseline.Keys - 3) $scenario.Metrics.Keys 'Clés sans OneDrive'
            Assert-Equal 13 $scenario.Metrics.Categories 'Catégories sans OneDrive'
            Assert-Match $scenario.Output 'OneDrive : conserv' 'OneDrive conservé'
            Assert-NotMatch $scenario.Output '\[OneDrive\]' 'La catégorie OneDrive ne doit pas être proposée avec -KeepOneDrive'
            Assert-Match $scenario.Output '\[Store\]' 'La catégorie Store reste proposée'
        }

        Test-Case 'DryRun combiné (-KeepStore -KeepOneDrive -KeepApps Microsoft.Xbox*)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $scenario = $script:DryRunResults['Combined']
            & $commonDryRunChecks $scenario
            Assert-Equal 53 $scenario.Metrics.Apps '61 - 2 (Store) - 6 (Xbox) = 53'
            Assert-Equal ($baseline.RegOps - 7) $scenario.Metrics.RegOps 'Opérations registre combinées'
            Assert-Equal ($baseline.Keys - 3) $scenario.Metrics.Keys 'Clés combinées'
            Assert-Equal 12 $scenario.Metrics.Categories 'Catégories combinées (sans Store ni OneDrive)'
            Assert-NotMatch $scenario.Output '\[Store\]' 'Store omis'
            Assert-NotMatch $scenario.Output '\[OneDrive\]' 'OneDrive omis'
            Assert-Match $scenario.Output 'Pr\S*sentes maintenant \(2\) : Clipchamp\.Clipchamp, Microsoft\.ZuneVideo' 'Inventaire simulé sans le Store conservé'
            Assert-Match $scenario.Output 'Microsoft Store : conserv' 'Store conservé'
            Assert-Match $scenario.Output 'OneDrive : conserv' 'OneDrive conservé'
        }
    }

    # ========================================================================
    #  Mode interactif : consentement par catégorie (processus enfant, réponses simulées)
    # ========================================================================
    if ($SkipDryRun) {
        Skip-Case 'Mode interactif en processus enfant' '-SkipDryRun demandé'
    }
    else {
        $interactiveWrapperPath = Join-Path $tempRoot 'interactive-wrapper.ps1'
        $interactiveWrapperSource = @'
param(
    [Parameter(Mandatory = $true)][string]$TargetScript,
    [string]$AnswerSequence = 'n'
)
$ErrorActionPreference = 'Continue'

# Charge le script (garde dot-source) puis remplace l'élévation, la saisie et les fonctions
# de modification par des simulations : les tests interactifs n'appliquent jamais rien.
. $TargetScript

function Get-CimInstance {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$ClassName)
    if ($ClassName -eq 'Win32_OperatingSystem') {
        return [pscustomobject]@{
            Caption     = 'Microsoft Windows 11 Enterprise (test)'
            BuildNumber = '26100'
        }
    }
    return $null
}

function Get-ItemProperty {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$LiteralPath,
        [string]$Path
    )
    $candidate = if ($LiteralPath) { $LiteralPath } else { $Path }
    if ($candidate -eq 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion') {
        return [pscustomobject]@{
            EditionID = 'Enterprise'
            UBR       = 9999
        }
    }
    return $null
}

function Get-Service {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string[]]$Name)

    $simulated = @(
        'DiagTrack', 'dmwappushservice', 'WerSvc', 'MapsBroker', 'RetailDemo',
        'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc', 'DPS', 'PcaSvc'
    )
    foreach ($requested in @($Name)) {
        if ($simulated -contains $requested) {
            [pscustomobject]@{ Name = $requested; Status = 'Stopped'; StartType = 'Manual' }
        }
    }
}

function Get-ScheduledTask {
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Application Experience\'; TaskName = 'ProgramDataUpdater'; State = 'Ready' },
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Application Experience\'; TaskName = 'MareBackup'; State = 'Ready' },
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Feedback\Siuf\'; TaskName = 'DmClient'; State = 'Disabled' },
        [pscustomobject]@{ TaskPath = '\Microsoft\Windows\Defrag\'; TaskName = 'ScheduledDefrag'; State = 'Ready' }
    )
}

function Get-AppxPackage {
    [CmdletBinding()]
    param([switch]$AllUsers)

    $packages = @(
        [pscustomobject]@{ Name = 'Clipchamp.Clipchamp'; PackageFullName = 'Clipchamp.Clipchamp_1.0.0.0_x64__8wekyb3d8bbwe' },
        [pscustomobject]@{ Name = 'Microsoft.ZuneVideo'; PackageFullName = 'Microsoft.ZuneVideo_4.53.0.0_x64__8wekyb3d8bbwe' }
    )
    if ($AllUsers) {
        $packages += [pscustomobject]@{ Name = 'Contoso.AutreUtilisateur'; PackageFullName = 'Contoso.AutreUtilisateur_1.0.0.0_x64__8wekyb3d8bbwe' }
    }
    return $packages
}

function Get-AppxProvisionedPackage {
    [CmdletBinding()]
    param([switch]$Online)

    if (-not $Online) { return @() }
    return @(
        [pscustomobject]@{ PackageName = 'Microsoft.WindowsStore_22304.1401.2.0_neutral_~_8wekyb3d8bbwe' }
    )
}

function Test-IsAdministrator { return $true }

$script:TestAnswers = New-Object 'System.Collections.Generic.Queue[string]'
foreach ($item in @($AnswerSequence -split ',')) { $script:TestAnswers.Enqueue([string]$item) }
function Read-Host {
    param([Parameter(Position = 0)][string]$Prompt)
    Write-Host ("READHOST_PROMPT={0}" -f $Prompt)
    if ($script:TestAnswers.Count -gt 0) { return $script:TestAnswers.Dequeue() }
    return 'n'
}

# Stubs de modification : toute étape réelle est signalée et fait échouer le test (code 99).
function New-SystemRestorePoint { Write-Host 'MODIFICATION_CALLED=New-SystemRestorePoint'; exit 99 }
function Export-RegistryBackup { Write-Host 'MODIFICATION_CALLED=Export-RegistryBackup'; exit 99 }
function Invoke-RegistryPlan { Write-Host 'MODIFICATION_CALLED=Invoke-RegistryPlan'; exit 99 }
function Invoke-ServiceChange { Write-Host 'MODIFICATION_CALLED=Invoke-ServiceChange'; exit 99 }
function Disable-TelemetryTask { Write-Host 'MODIFICATION_CALLED=Disable-TelemetryTask'; exit 99 }
function Remove-TargetApp { Write-Host 'MODIFICATION_CALLED=Remove-TargetApp'; exit 99 }
function Remove-OneDriveClient { Write-Host 'MODIFICATION_CALLED=Remove-OneDriveClient'; exit 99 }

Invoke-EnterpriseLTSCDebloat
exit 0
'@
        [IO.File]::WriteAllText($interactiveWrapperPath, $interactiveWrapperSource, (New-Object System.Text.UTF8Encoding($true)))

        $interactiveScenarios = @(
            @{ Name = 'DetailsPuisNon'; Sequence = '?,n' },
            @{ Name = 'ToutAccepterPuisAnnuler'; Sequence = 'a,NON' },
            @{ Name = 'ToutRefuser'; Sequence = 'r' },
            @{ Name = 'AppsSeulPuisAnnuler'; Sequence = 'o,n' }
        )
        $script:InteractiveResults = @{}
        foreach ($definition in $interactiveScenarios) {
            $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $interactiveWrapperPath, '-TargetScript', $resolvedScript, '-AnswerSequence', $definition.Sequence)
            $result = Invoke-NativePowerShellFile -FilePath $powershellExe -Arguments $arguments
            $script:InteractiveResults[$definition.Name] = [pscustomobject]@{
                ExitCode = $result.ExitCode
                Output   = $result.Output
            }
        }

        Test-Case 'Mode interactif : ? affiche les détails, réponse inconnue reposée, N par défaut → aucune modification' {
            $scenario = $script:InteractiveResults['DetailsPuisNon']
            $out = $scenario.Output
            Assert-Equal 0 $scenario.ExitCode "Code de sortie : $($scenario.ExitCode)`n$out"
            Assert-NotMatch $out '\[ERROR\]' 'Aucune erreur attendue'
            Assert-NotMatch $out 'MODIFICATION_CALLED' 'Aucune fonction de modification ne doit être appelée'
            Assert-Match $out 'Vous allez choisir chaque cat\S*gorie' 'Annonce du choix par catégorie absente'
            Assert-Equal 2 ([regex]::Matches($out, '\[1/14\] \[Apps\]')).Count 'La question Apps doit être reposée après les détails'
            Assert-Match $out 'Contenu : ' 'Début des détails (?) absent'
            Assert-Match $out 'Applications \(59\) : Clipchamp\.Clipchamp' 'Liste des applications dans les détails'
            Assert-Match $out '\[2/14\] \[Store\]' 'Question suivante après refus'
            Assert-Equal 1 ([regex]::Matches($out, '\[2/14\] \[Store\]')).Count 'La question Store ne doit être posée qu''une fois'
            Assert-Equal 1 ([regex]::Matches($out, '\[14/14\] \[Tasks\]')).Count 'Dernière catégorie posée une fois'
            Assert-NotMatch $out '\[15/14\]' 'Aucune 15e catégorie ne doit être posée'
            Assert-Match $out 'Aucune cat\S*gorie accept\S*e' 'Message « aucune catégorie acceptée » absent'
            Assert-NotMatch $out 'R\S*capitulatif des modifications' 'Pas de récapitulatif si rien n''est accepté'
            Assert-NotMatch $out 'Tapez OUI' 'Pas de confirmation finale si rien n''est accepté'
        }

        Test-Case 'Mode interactif : A accepte tout, récapitulatif puis NON à la confirmation → annulation sans modification' {
            $scenario = $script:InteractiveResults['ToutAccepterPuisAnnuler']
            $out = $scenario.Output
            Assert-Equal 0 $scenario.ExitCode "Code de sortie : $($scenario.ExitCode)`n$out"
            Assert-NotMatch $out '\[ERROR\]' 'Aucune erreur attendue'
            Assert-NotMatch $out 'MODIFICATION_CALLED' 'Aucune fonction de modification ne doit être appelée'
            Assert-Equal 1 ([regex]::Matches($out, '\[1/14\] \[Apps\]')).Count 'A doit répondre dès la première question'
            Assert-NotMatch $out '\[2/14\]' 'A accepte sans poser les questions suivantes'
            Assert-Match $out 'Plan retenu : 14 cat\S*gories accept\S*es, 0 refus\S*es \| 61 applications \| 189 op\S* registre \| 11 services \| 32 t\S*ches' 'Plan retenu complet attendu'
            Assert-Match $out 'R\S*capitulatif des modifications qui vont \S*tre appliqu\S*es' 'Récapitulatif absent'
            Assert-Match $out '\[x\] Applications grand public' 'Catégorie acceptée absente du récapitulatif'
            Assert-Match $out '\[x\] Microsoft Store' 'Store accepté absent du récapitulatif'
            Assert-Match $out '\[x\] T\S*ches planifi\S*es' 'Dernière catégorie du récapitulatif (Tasks)'
            Assert-NotMatch $out '\[ \] ' 'Aucune catégorie refusée ne doit apparaître dans le récapitulatif'
            Assert-Match $out 'Tapez OUI pour appliquer ces modifications' 'Confirmation finale absente'
            Assert-Match $out 'Op\S*ration annul\S*e\. Aucune modification effectu\S*e' 'Annulation sur réponse NON absente'
            Assert-NotMatch $out '===================== TERMIN' 'Le traitement ne doit pas démarrer après annulation'
        }

        Test-Case 'Mode interactif : R refuse tout dès la première question' {
            $scenario = $script:InteractiveResults['ToutRefuser']
            $out = $scenario.Output
            Assert-Equal 0 $scenario.ExitCode "Code de sortie : $($scenario.ExitCode)`n$out"
            Assert-NotMatch $out 'MODIFICATION_CALLED' 'Aucune fonction de modification ne doit être appelée'
            Assert-Equal 1 ([regex]::Matches($out, '\[1/14\] \[Apps\]')).Count 'R doit répondre dès la première question'
            Assert-NotMatch $out '\[2/14\]' 'R refuse sans poser les questions suivantes'
            Assert-Match $out 'Aucune cat\S*gorie accept\S*e' 'Message « aucune catégorie acceptée » absent'
            Assert-NotMatch $out 'Tapez OUI' 'Pas de confirmation finale si tout est refusé'
        }

        Test-Case 'Mode interactif : O pour Apps, N pour Store, Entrée = Non → seule Apps est retenue puis annulation' {
            $scenario = $script:InteractiveResults['AppsSeulPuisAnnuler']
            $out = $scenario.Output
            Assert-Equal 0 $scenario.ExitCode "Code de sortie : $($scenario.ExitCode)`n$out"
            Assert-NotMatch $out 'MODIFICATION_CALLED' 'Aucune fonction de modification ne doit être appelée'
            Assert-Match $out 'Plan retenu : 1 cat\S*gories accept\S*es, 13 refus\S*es \| 59 applications \| 0 op\S* registre \| 0 services \| 0 t\S*ches' 'Seule la catégorie Apps doit être retenue (59 applications, sans les 2 du Store)'
            Assert-Equal 15 ([regex]::Matches($out, 'READHOST_PROMPT=')).Count '14 questions de catégorie + 1 confirmation finale attendues'
            Assert-Match $out '\[x\] Applications grand public' 'Apps acceptée dans le récapitulatif'
            Assert-Match $out '\[ \] Microsoft Store .* refus\S*e' 'Store refusée dans le récapitulatif'
            Assert-Match $out 'OneDrive sera conserv\S* \(aucune d\S*sinstallation\)' 'OneDrive conservé puisque sa catégorie est refusée'
            Assert-Match $out 'Op\S*ration annul\S*e' 'Annulation (Entrée = Non à la confirmation finale) attendue'
        }
    }
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host '======================================================================' -ForegroundColor Cyan
Write-Host ("Résultat des tests : {0} réussis, {1} échoués, {2} ignorés." -f $script:TestsPassed, $script:TestsFailed, $script:TestsSkipped) -ForegroundColor $(if ($script:TestsFailed -gt 0) { 'Red' } else { 'Green' })
if ($script:Failures.Count -gt 0) {
    Write-Host ''
    Write-Host 'Échecs :' -ForegroundColor Red
    foreach ($failure in $script:Failures) {
        Write-Host ("  - {0}" -f $failure) -ForegroundColor Red
    }
}
Write-Host '======================================================================' -ForegroundColor Cyan

if ($script:TestsFailed -gt 0) { $finalExitCode = 1 }
exit $finalExitCode
