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
    'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc'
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
    $plan = [regex]::Match($Text, 'Plan : (\d+) applications cibl\S* \| (\d+) op\S* registre \| (\d+) services \| (\d+) t\S*ches planifi')
    if (-not $plan.Success) { throw 'Ligne « Plan : ... » introuvable dans la sortie DryRun.' }
    $reg = [regex]::Match($Text, 'Registre : (\d+) op\S* sur (\d+) cl\S*s')
    if (-not $reg.Success) { throw 'Ligne « Registre : ... » introuvable dans la sortie DryRun.' }
    return [pscustomobject]@{
        Apps     = [int]$plan.Groups[1].Value
        RegOps   = [int]$plan.Groups[2].Value
        Services = [int]$plan.Groups[3].Value
        Tasks    = [int]$plan.Groups[4].Value
        Keys     = [int]$reg.Groups[2].Value
        RegDry   = [int]$reg.Groups[1].Value
    }
}

$finalExitCode = 0
try {
    # ========================================================================
    #  Structure, encodage, aide et garde dot-source
    # ========================================================================
    Test-Case 'Le script principal existe et porte la version 1.1.0' {
        Assert-True (Test-Path -LiteralPath $resolvedScript -PathType Leaf) 'Script introuvable'
        Assert-Equal '1.1.0' $script:ScriptVersion 'Version de script'
        Assert-HasText $sourceText "Version : 1.1.0" 'Version dans les notes d''aide'
        Assert-HasText $sourceText "`$script:ScriptVersion = '1.1.0'" 'Initialisation de la version'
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
        Assert-Match $notes '1\.1\.0' 'Version dans les NOTES de l''aide'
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
        Assert-Match $dotResult.Output 'VERSION=1\.1\.0' 'Version non chargée par dot-source'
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
            'MicrosoftWindows.Client.Core*', 'MicrosoftWindows.Client.FileExp*'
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
            'MicrosoftWindows.Client.Core', 'MicrosoftWindows.Client.FileExp', 'Microsoft.DesktopAppInstaller'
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
            'EventLog', 'RpcSs', 'DcomLaunch', 'Power', 'PlugPlay'
        )) {
            Assert-True (Test-IsProtectedService -Name $protectedService) "Service non protégé : $protectedService"
        }
        foreach ($removableService in @('DiagTrack', 'dmwappushservice', 'WerSvc', 'MapsBroker', 'RetailDemo', 'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc')) {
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
            @{ Path = '\Microsoft\Windows\Windows Defender\'; Name = 'VerifyTask' }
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
    Test-Case 'Plan complet par défaut : 177 opérations registre sur 69 clés, 9 services' {
        Initialize-FullTestPlan
        $uniqueKeys = @($script:RegOps | ForEach-Object { '{0}\{1}' -f $_.Hive, $_.Path } | Sort-Object -Unique)
        Assert-Equal 177 $script:RegOps.Count 'Opérations registre'
        Assert-Equal 69 $uniqueKeys.Count 'Clés de registre'
        Assert-Equal 9 $script:ServicesToChange.Count 'Services'
        Assert-Equal 69 (Get-PlanKeyCount) 'Compteur de clés'
        Assert-Equal 28 $script:TelemetryTasks.Count 'Tâches planifiées'
        Assert-Equal 0 @(Get-SafetyInvariantViolation -TargetApps @(Get-TargetAppList -KeepPatterns @() -KeepStore:$false -RemoveEssentials:$false) -Services $script:ServicesToChange.ToArray() -RegistryOps $script:RegOps.ToArray() -Tasks $script:TelemetryTasks).Count 'Invariants du plan par défaut'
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
        Assert-Equal 175 $script:RegOps.Count 'Opérations avec -KeepStore'
        Assert-Equal 69 (Get-PlanKeyCount) 'Clés avec -KeepStore'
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
        Assert-Equal 172 $script:RegOps.Count 'Opérations avec -KeepOneDrive'
        Assert-Equal 66 (Get-PlanKeyCount) 'Clés avec -KeepOneDrive'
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
        Assert-Equal 183 $script:RegOps.Count 'Opérations avec -PerformanceVisuals'
        Assert-Equal 73 (Get-PlanKeyCount) 'Clés avec -PerformanceVisuals'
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
        Assert-Equal 170 $script:RegOps.Count '168 réglages de base + 2 services'
        Assert-Equal 1 @(Get-PlanOperation -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Services\DiagTrack' -Name 'Start').Count
        Assert-Equal 4 @(Get-PlanOperation -Hive HKLM -Path 'SYSTEM\CurrentControlSet\Services\DiagTrack' -Name 'Start')[0].Value

        Initialize-RegistryPlan
        Add-ServiceOperation -AvailableServices @()
        Assert-Equal 0 $script:ServicesToChange.Count 'Aucun service disponible'
        Assert-Equal 168 $script:RegOps.Count 'Aucune opération de service'

        Add-ServiceOperation -AvailableServices $script:AllTestServices
        Assert-Equal 9 $script:ServicesToChange.Count 'Les services ne doivent pas se cumuler'
        Assert-Equal 177 $script:RegOps.Count 'Les opérations ne doivent pas se cumuler'
        $wai = @($script:ServicesToChange | Where-Object { $_.Name -eq 'WSAIFabricSvc' })
        Assert-Equal 1 $wai.Count
        Assert-Equal 3 $wai[0].Start 'WSAIFabricSvc doit être en démarrage manuel'
    }

    Test-Case 'Liste des tâches planifiées : 28 tâches uniques, sûres et à jour' {
        Assert-Equal 28 $script:TelemetryTasks.Count 'Nombre de tâches planifiées'
        $fullNames = @($script:TelemetryTasks | ForEach-Object { "$($_.Path)$($_.Name)" })
        Assert-Equal 28 @($fullNames | Sort-Object -Unique).Count 'Doublons dans les tâches'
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
            '\Microsoft\Windows\Flighting\FeatureConfig\GovernedFeatureUsageProcessing'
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

    Test-Case 'Le programme principal appelle le point de restauration avec -Skip' {
        Assert-Match $sourceText 'New-SystemRestorePoint -Skip:\$SkipRestorePoint' 'Paramètre -Skip non transmis au point de restauration'
        Assert-HasText $sourceText 'Assert-SafetyInvariant -TargetApps $script:TargetApps' 'Invariants non vérifiés dans le programme principal'
        Assert-HasText $sourceText 'Remove-OneDriveClient -KeepOneDrive:$KeepOneDrive' 'Option -KeepOneDrive non transmise'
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
        'WMPNetworkSvc', 'RemoteRegistry', 'lfsvc', 'WSAIFabricSvc'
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
            Assert-Match $Scenario.Output 'invariants de s\S*curit\S* : OK \(aucun composant prot' 'Contrôle des invariants OK absent'
            Assert-Match $Scenario.Output 'T\S*ches planifi\S*es qui seraient d\S*sactiv\S*es \(2\) : \\Microsoft\\Windows\\Application Experience\\ProgramDataUpdater, \\Microsoft\\Windows\\Application Experience\\MareBackup' 'Tâches simulées à désactiver (2)'
            Assert-NotMatch $Scenario.Output 'DmClient' 'Une tâche déjà désactivée ne doit pas être listée'
            Assert-NotMatch $Scenario.Output 'ScheduledDefrag' 'Une tâche hors télémétrie ne doit pas être listée'
            Assert-True ($null -ne $Scenario.Metrics) 'Ligne Plan introuvable'
            Assert-Equal $Scenario.Metrics.RegOps $Scenario.Metrics.RegDry 'Cohérence des compteurs registre'
            Assert-Equal 28 $Scenario.Metrics.Tasks 'Nombre de tâches planifiées dans le plan'
        }

        Test-Case 'DryRun par défaut (61 applications, Store et OneDrive retirés)' {
            $scenario = $script:DryRunResults['Default']
            & $commonDryRunChecks $scenario
            Assert-Equal 61 $scenario.Metrics.Apps 'Applications ciblées'
            Assert-Equal 9 $scenario.Metrics.Services 'Services simulés (hôte complet)'
            Assert-Match $scenario.Output 'Services \S* configurer : DiagTrack \(Start=4\), dmwappushservice \(Start=4\), WerSvc \(Start=4\), MapsBroker \(Start=4\), RetailDemo \(Start=4\), WMPNetworkSvc \(Start=4\), RemoteRegistry \(Start=4\), lfsvc \(Start=4\), WSAIFabricSvc \(Start=3\)' 'Liste des services simulés'
            Assert-Match $scenario.Output 'Pr\S*sentes maintenant \((2|3)\) : Clipchamp\.Clipchamp, (Microsoft\.WindowsStore, )?Microsoft\.ZuneVideo' 'Inventaire simulé (Store visible en plus avec les droits administrateur)'
            Assert-NotMatch $scenario.Output 'Contoso\.' 'Les applications hors cibles ne doivent pas être listées comme présentes'
            Assert-NotMatch $scenario.Output 'Microsoft\.VCLibs' 'Un runtime protégé ne doit pas être listé comme présent'
            Assert-Match $scenario.Output 'Microsoft Store : retir' 'Store retiré par défaut'
            Assert-Match $scenario.Output 'OneDrive : d\S*sinstallation via OneDriveSetup\.exe /uninstall' 'OneDrive désinstallé par défaut'
        }

        Test-Case 'DryRun -KeepStore et -KeepApps Microsoft.WindowsStore (59 applications, -2 opérations)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            foreach ($name in @('KeepStore', 'KeepAppsStore')) {
                $scenario = $script:DryRunResults[$name]
                & $commonDryRunChecks $scenario
                Assert-Equal 59 $scenario.Metrics.Apps "$name : applications ciblées"
                Assert-Equal ($baseline.RegOps - 2) $scenario.Metrics.RegOps "$name : opérations registre (sans NoUseStoreOpenWith)"
                Assert-Equal $baseline.Keys $scenario.Metrics.Keys "$name : mêmes clés de registre"
                Assert-Match $scenario.Output 'Pr\S*sentes maintenant \(2\) : Clipchamp\.Clipchamp, Microsoft\.ZuneVideo' "$name : inventaire simulé sans le Store conservé"
                Assert-Match $scenario.Output 'Microsoft Store : conserv' "$name : Store conservé"
                Assert-NotMatch $scenario.Output 'NoUseStoreOpenWith' "$name : NoUseStoreOpenWith ne doit pas apparaître dans le plan DryRun"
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
        }

        Test-Case 'DryRun -KeepOneDrive (-5 opérations, -3 clés)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $scenario = $script:DryRunResults['KeepOneDrive']
            & $commonDryRunChecks $scenario
            Assert-Equal 61 $scenario.Metrics.Apps 'Applications inchangées'
            Assert-Equal ($baseline.RegOps - 5) $scenario.Metrics.RegOps 'Opérations registre sans OneDrive'
            Assert-Equal ($baseline.Keys - 3) $scenario.Metrics.Keys 'Clés sans OneDrive'
            Assert-Match $scenario.Output 'OneDrive : conserv' 'OneDrive conservé'
        }

        Test-Case 'DryRun combiné (-KeepStore -KeepOneDrive -KeepApps Microsoft.Xbox*)' {
            $baseline = $script:DryRunResults['Default'].Metrics
            $scenario = $script:DryRunResults['Combined']
            & $commonDryRunChecks $scenario
            Assert-Equal 53 $scenario.Metrics.Apps '61 - 2 (Store) - 6 (Xbox) = 53'
            Assert-Equal ($baseline.RegOps - 7) $scenario.Metrics.RegOps 'Opérations registre combinées'
            Assert-Equal ($baseline.Keys - 3) $scenario.Metrics.Keys 'Clés combinées'
            Assert-Match $scenario.Output 'Pr\S*sentes maintenant \(2\) : Clipchamp\.Clipchamp, Microsoft\.ZuneVideo' 'Inventaire simulé sans le Store conservé'
            Assert-Match $scenario.Output 'Microsoft Store : conserv' 'Store conservé'
            Assert-Match $scenario.Output 'OneDrive : conserv' 'OneDrive conservé'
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
