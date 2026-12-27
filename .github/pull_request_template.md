## Description

Décrivez le changement et le problème résolu.

## Type de changement

- [ ] Correction de bug
- [ ] Nouvelle fonctionnalité ou option
- [ ] Documentation uniquement
- [ ] Autre (précisez) :

## Tests effectués

- [ ] Syntaxe PowerShell validée (0 erreur)
- [ ] Aide intégrée reconnue (`Get-Help`)
- [ ] Tests automatisés réussis (`tests/Test-DebloatScript.ps1`)
- [ ] PSScriptAnalyzer sans avertissement (`PSScriptAnalyzerSettings.psd1`)
- [ ] `-DryRun` par défaut testé
- [ ] Options concernées testées avec `-DryRun`
- [ ] Test réel effectué dans une machine virtuelle ou sur un poste de test (si applicable)

Édition et build Windows testés :

```text
Windows 11 ...
```

Options utilisées :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun ...
```

## Vérifications

- [ ] Le script reste autonome et compatible Windows PowerShell 5.1.
- [ ] Le fichier `Invoke-EnterpriseLTSCDebloat.ps1` (et `tests/Test-DebloatScript.ps1`) reste encodé en UTF-8 avec BOM.
- [ ] Les invariants de sécurité et les tests couvrent les nouvelles cibles ou options.
- [ ] Les commentaires, messages et documents sont en français.
- [ ] Defender, Windows Update, le pare-feu, BITS, WpnService, Edge Update, l'imprimante et SysMain ne sont pas désactivés.
- [ ] Edge, WebView2 et les runtimes protégés ne sont pas retirés.
- [ ] La documentation et `CHANGELOG.md` sont mis à jour si nécessaire.
- [ ] Aucun secret ni fichier de sauvegarde locale n'est inclus.
