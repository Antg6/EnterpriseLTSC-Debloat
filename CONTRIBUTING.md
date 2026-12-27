# Contribuer

Merci de votre intérêt pour EnterpriseLTSC-Debloat. Les contributions sont bienvenues : correction de bug, amélioration de la documentation, nouveau réglage de type LTSC ou retour d'expérience.

## Règles du projet

- Le script doit rester **autonome** dans `Invoke-EnterpriseLTSCDebloat.ps1` et compatible **Windows PowerShell 5.1** (pas de syntaxe réservée à PowerShell 7).
- Les commentaires, l'aide et les messages destinés à l'utilisateur sont rédigés en **français**.
- Le fichier `Invoke-EnterpriseLTSCDebloat.ps1` doit rester encodé en **UTF-8 avec BOM**.
- Ne pas désactiver Defender, Windows Update, le pare-feu, BITS, WpnService, Edge Update, l'imprimante ou SysMain.
- Ne pas retirer Edge, WebView2 ni les runtimes protégés (`Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`).
- Ne pas ajouter de script d'activation, de contournement de licence ou de contenu tiers sans rapport avec le débloatage.
- Toute nouvelle opération doit gérer ses erreurs individuellement et ne pas interrompre le reste du script.

## Proposer une modification

1. Ouvrez une issue pour discuter d'un changement important avant de coder.
2. Créez une branche depuis `main` :

   ```powershell
   git switch -c feat/mon-changement
   ```

3. Modifiez le script et, si nécessaire, la documentation (`README.md`, `docs/`, `CHANGELOG.md`).
4. Vérifiez la syntaxe et l'aide :

   ```powershell
   $tokens = $null; $errors = $null
   [System.Management.Automation.Language.Parser]::ParseFile(
       (Resolve-Path '.\Invoke-EnterpriseLTSCDebloat.ps1'), [ref]$tokens, [ref]$errors
   ) | Out-Null
   if ($errors.Count -gt 0) { $errors | Format-List; exit 1 }

   powershell.exe -NoProfile -Command "Get-Help '.\Invoke-EnterpriseLTSCDebloat.ps1' | Select-Object Name, Synopsis"
   ```

5. Testez la simulation :

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun
   ```

   Si possible, testez aussi les options concernées, par exemple :

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun -KeepStore -KeepOneDrive -KeepApps 'Microsoft.ZuneMusic,Microsoft.WindowsNotepad'
   ```

6. Ajoutez une entrée dans `CHANGELOG.md` si le changement est visible pour l'utilisateur.
7. Ouvrez une pull request en remplissant le modèle fourni.

## Tests réels

Une exécution réelle doit être effectuée dans une **machine virtuelle** ou sur un poste de test, jamais sur un poste de production sans sauvegarde ni point de restauration. Indiquez dans la pull request l'édition et le build Windows testés, ainsi que les options utilisées.

## Sécurité

Pour signaler une vulnérabilité, ne créez pas d'issue publique : suivez [SECURITY.md](SECURITY.md).
