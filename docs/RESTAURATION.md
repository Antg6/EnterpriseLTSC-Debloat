# Sauvegarde et restauration

## Emplacements

| Élément | Chemin |
|---|---|
| Journal | `C:\ProgramData\EnterpriseLTSC-Debloat\Logs\debloat-<horodatage>.log` |
| Sauvegarde | `C:\ProgramData\EnterpriseLTSC-Debloat\Backup\<horodatage>\` |

## Contenu de la sauvegarde

| Fichier | Rôle |
|---|---|
| `*.reg` | Export des clés de registre **avant** modification |
| `manifest.txt` | Correspondance entre chaque fichier `.reg` et la clé exportée |
| `cles-creees.txt` | Clés qui n'existaient pas avant l'exécution (non exportables) |
| `taches-desactivees.txt` | Tâches planifiées désactivées lors de cette exécution et commandes pour les réactiver |
| `NTUSER.DAT.default.bak` | Copie du profil utilisateur par défaut avant modification |
| `LISEZ-MOI.txt` | Rappel de la procédure de restauration |

> **Mode interactif :** seules les catégories que vous avez acceptées (et confirmées par `OUI`) sont modifiées. La sauvegarde, les exports `.reg`, la copie du profil par défaut et `taches-desactivees.txt` ne contiennent donc que le périmètre retenu. Le journal `debloat-<horodatage>.log` conserve le détail des décisions : catégories acceptées et refusées, raison du choix (choix explicite, tout accepter, tout refuser, `-Force`), options et plan retenu.

## Restaurer le registre

Ouvrez une console **PowerShell en administrateur**, puis :

```powershell
$backup = 'C:\ProgramData\EnterpriseLTSC-Debloat\Backup\<horodatage>'
Set-Location -LiteralPath $backup

# Importer les clés qui existaient avant l'exécution
Get-ChildItem -Filter *.reg | ForEach-Object { reg.exe import $_.FullName }
```

> Les imports `.reg` ne suppriment pas les valeurs créées dans des clés qui n'existaient pas avant l'exécution. Consultez `cles-creees.txt` et supprimez manuellement les clés ou valeurs concernées si nécessaire.

Les exports HKCU correspondent au compte utilisé pour lancer le script. Les réglages du profil par défaut ne sont pas restaurés par un import HKCU classique : voir la section suivante.

## Restaurer les tâches planifiées

Affichez d'abord le contenu de `taches-desactivees.txt`, puis exécutez les commandes `Enable-ScheduledTask` utiles dans une console PowerShell élevée :

```powershell
Get-Content -LiteralPath .\taches-desactivees.txt
```

Exemple de commande générée :

```powershell
Enable-ScheduledTask -TaskPath '\Microsoft\Windows\Customer Experience Improvement Program\' -TaskName 'Consolidator'
```

Les tâches OneDrive supprimées ne figurent pas dans ce fichier ; une réinstallation de OneDrive recrée ses tâches planifiées.

## Restaurer le profil par défaut

Le profil par défaut ne peut pas être restauré de façon fiable pendant que des comptes sont ouverts. Procédure recommandée :

1. Démarrez en environnement de récupération (Windows RE) ou utilisez un support de démarrage.
2. Remplacez `C:\Users\Default\NTUSER.DAT` par `NTUSER.DAT.default.bak`.
3. Redémarrez normalement.

## Point de restauration système

Si le script a créé un point de restauration, lancez :

```powershell
rstrui.exe
```

Choisissez le point nommé « Debloat Enterprise vers IoT LTSC ».

## Réinstaller les applications

- **Microsoft Store :** `wsreset -i` dans une console Windows (PowerShell ou Invite de commandes).
- **Applications Microsoft :** depuis le Microsoft Store ou avec `winget` (App Installer est conservé par le script).
- **Paquets hors Store :** téléchargez le paquet MSIX/Appx officiel et installez-le avec `Add-AppxPackage`.
- **OneDrive :** réinstallez-le depuis le site officiel Microsoft. Les fichiers déjà présents dans le dossier OneDrive n'ont pas été supprimés.

Pour les applications provisionnées, la réinstallation pour de nouveaux profils peut nécessiter une commande `Add-AppxProvisionedPackage` avec le paquet officiel correspondant.

## Réactiver les services

Les valeurs `Start` des services modifiés sont incluses dans les exports `.reg` (clés `HKLM\SYSTEM\CurrentControlSet\Services\<service>`). Après import du registre, redémarrez le PC pour que les changements de démarrage des services soient pris en compte.

Le script désactive 8 services (`DiagTrack`, `dmwappushservice`, `WerSvc`, `MapsBroker`, `RetailDemo`, `WMPNetworkSvc`, `RemoteRegistry`, `lfsvc`) et passe 3 services en démarrage manuel (`WSAIFabricSvc`, `DPS`, `PcaSvc`). Pour réactiver manuellement un service, utilisez par exemple :

```powershell
Set-Service -Name DiagTrack -StartupType Automatic
Set-Service -Name DPS -StartupType Automatic
Set-Service -Name PcaSvc -StartupType Automatic
```

Adaptez le type de démarrage (`Automatic`, `Manual`, etc.) selon le service concerné et son état d'origine.
