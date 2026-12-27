# Options du script

## Syntaxe

```powershell
.\Invoke-EnterpriseLTSCDebloat.ps1
    [-DryRun]
    [-Force]
    [-SkipRestorePoint]
    [-KeepStore]
    [-KeepOneDrive]
    [-RemoveEssentials]
    [-PerformanceVisuals]
    [-KeepApps <String[]>]
```

Depuis une console où la stratégie d'exécution est restrictive, utilisez :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 [options]
```

## Détail des options

### `-DryRun`

Affiche le plan sans effectuer aucune modification :

- applications ciblées et applications présentes dans l'inventaire accessible ;
- nombre d'opérations de registre et de clés concernées ;
- services et tâches planifiées qui seraient modifiés ;
- action prévue pour OneDrive.

Sans élévation, l'inventaire est limité au compte courant et les paquets provisionnés ne sont pas visibles. Pour un inventaire complet, lancez `-DryRun` dans une console élevée.

### `-KeepStore`

Conserve `Microsoft.WindowsStore` et `Microsoft.StorePurchaseApp`.

Sans cette option, le Microsoft Store est retiré (comportement par défaut, proche d'IoT Enterprise LTSC). Pour le réinstaller plus tard : `wsreset -i`.

### `-KeepOneDrive`

Conserve OneDrive : ni désinstallation, ni suppression des tâches planifiées, ni stratégies de blocage de synchronisation.

Sans cette option, OneDrive est désinstallé mais **les fichiers personnels ne sont pas supprimés**.

### `-KeepApps`

Liste de noms de paquets ou de motifs avec jokers (`*`) à ne jamais retirer, même s'ils figurent dans les listes de débloatage.

```powershell
# Depuis PowerShell
.\Invoke-EnterpriseLTSCDebloat.ps1 -KeepApps 'Microsoft.ZuneMusic','Microsoft.WindowsNotepad'

# Avec powershell.exe -File, une liste séparée par des virgules est aussi acceptée
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepApps 'Microsoft.ZuneMusic,Microsoft.WindowsNotepad'

# Motif générique
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepApps 'Microsoft.Xbox*'
```

Si `Microsoft.WindowsStore` correspond à un motif de `-KeepApps`, le Store et `StorePurchaseApp` sont conservés, comme avec `-KeepStore`.

Les runtimes protégés (`Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`) ne peuvent pas être retirés, quelle que soit la combinaison d'options.

### `-RemoveEssentials`

Retire aussi les accessoires Windows conservés par défaut :

- Bloc-notes (`Microsoft.WindowsNotepad`) ;
- Paint (`Microsoft.Paint`, `Microsoft.MSPaint`) ;
- Photos (`Microsoft.Windows.Photos`) ;
- Capture d'écran (`Microsoft.ScreenSketch`) ;
- Calculatrice (`Microsoft.WindowsCalculator`) ;
- Horloge (`Microsoft.WindowsAlarms`) ;
- Appareil photo (`Microsoft.WindowsCamera`) ;
- Enregistreur vocal (`Microsoft.WindowsSoundRecorder`) ;
- Lecteur multimédia (`Microsoft.ZuneMusic`) ;
- Terminal (`Microsoft.WindowsTerminal`).

Un accessoire listé dans `-KeepApps` n'est pas retiré.

### `-PerformanceVisuals`

Applique des réglages visuels plus sobres, au compte courant et au profil par défaut :

- transparence désactivée ;
- animations de la barre des tâches désactivées ;
- `VisualFXSetting = 2` (« Ajuster afin d'obtenir les meilleures performances ») ;
- délai des menus à `0` ;
- animation de réduction/agrandissement des fenêtres désactivée (`MinAnimate = 0`).

Ce n'est pas le réglage LTSC par défaut : l'option est destinée aux utilisateurs qui privilégient la performance.

### `-SkipRestorePoint`

N'essaie pas de créer un point de restauration système. La sauvegarde du registre, du profil par défaut et le journal restent effectués.

### `-Force`

Supprime la question de confirmation. À utiliser pour une exécution automatisée ou scriptée.

## Exemples

```powershell
# Simulation complète
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun

# Exécution par défaut avec confirmation
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1

# Conserver Store et OneDrive, sans question
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore -KeepOneDrive -Force

# Conserver des applications et retirer les accessoires
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -RemoveEssentials -KeepApps 'Microsoft.ZuneMusic,Microsoft.WindowsTerminal'

# Sans point de restauration
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -SkipRestorePoint

# Aide intégrée
powershell.exe -NoProfile -Command "Get-Help '.\Invoke-EnterpriseLTSCDebloat.ps1' -Full"
```

## Codes de sortie

| Code | Signification |
|---|---|
| `0` | Exécution terminée, simulation terminée ou opération annulée par l'utilisateur |
| `1` | Édition ou build non pris en charge, droits insuffisants, PowerShell 7 / 32 bits, erreur bloquante ou erreur inattendue |

Les échecs d'opérations individuelles (une application, une clé de registre, un service, une tâche) sont journalisés et n'interrompent pas le script ; ils apparaissent dans le résumé final.
