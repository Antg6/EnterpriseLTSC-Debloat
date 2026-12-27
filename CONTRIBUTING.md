# Contribuer

Merci de votre intérêt pour EnterpriseLTSC-Debloat. Les contributions sont bienvenues : correction de bug, amélioration de la documentation, nouveau réglage de type LTSC ou retour d'expérience.

## Règles du projet

- Le script doit rester **autonome** dans `Invoke-EnterpriseLTSCDebloat.ps1` et compatible **Windows PowerShell 5.1** (pas de syntaxe réservée à PowerShell 7).
- Les commentaires, l'aide et les messages destinés à l'utilisateur sont rédigés en **français**.
- Le fichier `Invoke-EnterpriseLTSCDebloat.ps1` doit rester encodé en **UTF-8 avec BOM**.
- Ne pas désactiver Defender, Windows Update, le pare-feu, BITS, WpnService, Edge Update, l'imprimante ou SysMain.
- Ne pas couper la recherche locale et l'indexation (`WSearch`), l'audio, le réseau ni le plan d'alimentation ; ne supprimer aucun fichier personnel.
- Ne pas retirer Edge, WebView2 ni les runtimes protégés (`Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*`, `Microsoft.DesktopAppInstaller*`, `Microsoft.Windows.SecHealthUI*`).
- Ne pas ajouter de script d'activation, de contournement de licence ou de contenu tiers sans rapport avec le débloatage.
- Toute nouvelle opération doit gérer ses erreurs individuellement et ne pas interrompre le reste du script. Elle doit aussi être rattachée à une catégorie du catalogue (`$script:ModificationCatalog`, portée par `$script:CurrentCategory` ou par l'objet application/service/tâche) afin de respecter le consentement par catégorie et d'être correctement filtrée par `Get-FilteredDebloatPlan`.
- Toute nouvelle cible doit respecter les garde-fous : ajouter les motifs nécessaires dans les listes de protection (`ProtectedAppPatterns`, `ProtectedServices`, `ProtectedRegistryPathPatterns`, `ForbiddenRegistryValueNames`, `ProtectedTaskPathPatterns`) et les tests correspondants.
- Le script principal doit conserver sa garde dot-source en fin de fichier (`if ($MyInvocation.InvocationName -ne '.')`), afin que `tests/Test-DebloatScript.ps1` puisse charger les fonctions sans exécuter le programme principal.
- Toute nouvelle fonction destinée aux tests doit rester sans effet de bord ; les opérations réelles sont regroupées dans les fonctions d'exécution (`Invoke-RegistryPlan`, `Invoke-ServiceChange`, `Disable-TelemetryTask`, `Remove-TargetApp`, `Remove-OneDriveClient`). Le consentement est géré par les fonctions sans effet de bord `Get-ConsentCategoryList`, `Get-ConsentCategoryDetail`, `ConvertTo-ConsentAnswer`, `Resolve-ConsentDecision` et `Get-FilteredDebloatPlan`.

## Proposer une modification

1. Ouvrez une issue pour discuter d'un changement important avant de coder.
2. Créez une branche depuis `main` :

   ```powershell
   git switch -c feat/mon-changement
   ```

3. Modifiez le script, les tests (`tests/Test-DebloatScript.ps1`) et, si nécessaire, la documentation (`README.md`, `docs/`, `CHANGELOG.md`).
4. Exécutez le harnais de tests automatisés (syntaxe, BOM, aide, garde dot-source, protections, plan, catalogue des catégories, consentement et filtrage, `-DryRun` et scénarios interactifs simulés dans un processus enfant) :

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DebloatScript.ps1
   ```

5. Si le module PSScriptAnalyzer est disponible, vérifiez l'analyse statique :

   ```powershell
   Invoke-ScriptAnalyzer -Path .\Invoke-EnterpriseLTSCDebloat.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
   Invoke-ScriptAnalyzer -Path .\tests\Test-DebloatScript.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
   ```

   Les exclusions de `PSScriptAnalyzerSettings.psd1` (`PSAvoidUsingWriteHost`, `PSUseShouldProcessForStateChangingFunctions`) sont justifiées dans le fichier. N'ajoutez pas d'exclusion sans justification.

6. Testez aussi la simulation sur une machine Windows 11 cible, si possible avec les options concernées :

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun -KeepStore -KeepOneDrive -KeepApps 'Microsoft.ZuneMusic,Microsoft.WindowsNotepad'
   ```

   Le script de test simule Windows 11 Enterprise (système, services, tâches planifiées et inventaire Appx) pour les scénarios `-DryRun` et le mode interactif (réponses simulées : `?`, `O`, `N`, `A`, `R`, confirmation finale), y compris en intégration continue sur un runner Windows Server ; les tests réels restent à faire en VM (notamment pour vérifier l'affichage des questions et de l'apport de chaque catégorie).

7. Ajoutez une entrée dans `CHANGELOG.md` si le changement est visible pour l'utilisateur.
8. Ouvrez une pull request en remplissant le modèle fourni.

## Tests réels

Une exécution réelle doit être effectuée dans une **machine virtuelle** ou sur un poste de test, jamais sur un poste de production sans sauvegarde ni point de restauration. Indiquez dans la pull request l'édition et le build Windows testés, ainsi que les options utilisées.

## Sécurité

Pour signaler une vulnérabilité, ne créez pas d'issue publique : suivez [SECURITY.md](SECURITY.md).
