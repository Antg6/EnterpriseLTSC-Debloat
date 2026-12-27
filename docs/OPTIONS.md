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

## Mode interactif (par défaut)

Sans `-Force`, le script demande votre accord pour **chaque catégorie de modifications** en expliquant brièvement ce que chacune apporte. Rien n'est modifié avant le récapitulatif et la confirmation finale.

### Catégories proposées

Le catalogue comporte 16 catégories. Par défaut, **14 sont proposées** ; les catégories vides (aucune opération retenue, par exemple un service absent) sont omises.

| Catégorie (`Id`) | Proposée | Apport et contenu principal |
|---|---|---|
| Applications grand public (`Apps`) | Toujours | Retire 59 applications préinstallées non essentielles (Bing, Copilot, Teams, Xbox, Dev Home…) : moins de processus, d'espace disque et de mises à jour imposées. |
| Microsoft Store (`Store`) | Sans `-KeepStore` | Retire le Store et `StorePurchaseApp`, comme sur IoT LTSC, et masque « Rechercher des applications dans le Microsoft Store » (`NoUseStoreOpenWith`, HKLM et HKCU). Réinstallation possible avec `wsreset -i`. |
| Accessoires Windows (`Accessories`) | Avec `-RemoveEssentials` | Retire les 11 accessoires fournis par défaut (Bloc-notes, Paint, Photos, Capture d'écran, Calculatrice, Horloge, Appareil photo, Enregistreur vocal, Lecteur multimédia, Terminal). |
| OneDrive (`OneDrive`) | Sans `-KeepOneDrive` | Désinstalle OneDrive (sans supprimer vos fichiers) et bloque sa synchronisation : moins de processus au démarrage et de rappels. |
| Télémétrie et diagnostics (`Telemetry`) | Toujours | Réduit la télémétrie au minimum, coupe les rapports d'erreurs, les demandes de commentaires et l'assistant de compatibilité (PCA) : 17 opérations de registre. |
| Publicités et suggestions (`Ads`) | Toujours | Coupe publicités, suggestions et contenus poussés (écran de verrouillage tournant, Démarrer, notifications, Paramètres, partage) : 35 opérations de registre. |
| Vie privée (`Privacy`) | Toujours | Désactive le suivi publicitaire, l'historique d'activité, la personnalisation par télémétrie, la saisie et la dictée en ligne, l'historique et le partage du presse-papiers et les applications en arrière-plan : 17 opérations de registre. |
| IA, Copilot et Recall (`AI`) | Toujours | Désactive Copilot, Recall, Click to Do et les fonctions IA de Paint, du Bloc-notes et du menu contextuel : 22 opérations de registre. |
| Recherche et localisation (`Search`) | Toujours | Désactive Bing, Cortana et la recherche cloud dans la recherche Windows ainsi que la géolocalisation (l'indexation locale est conservée) : 17 opérations de registre. |
| Widgets et jeux (`WidgetsGame`) | Toujours | Désactive le tableau Widgets, les widgets sur l'écran de verrouillage et l'enregistrement de jeux (Game DVR) : 8 opérations de registre. |
| Microsoft Edge (`Edge`) | Toujours | Allège Edge (publicités, suggestions, widgets, campagnes, IA, démarrage et exécution en arrière-plan) sans le retirer ni couper ses mises à jour : 32 stratégies. |
| Explorateur, Démarrer et barre des tâches (`Explorer`) | Toujours | Masque recommandations, publicités et raccourcis dans l'Explorateur, le Démarrer et la barre des tâches, et affiche les extensions de fichiers : 17 opérations de registre. |
| Système, firmware et mises à jour (`System`) | Toujours | Bloque les métadonnées de périphériques, WPBT, l'assistance à distance et le partage pair-à-pair de Delivery Optimization, sans désactiver Windows Update : 6 opérations de registre. |
| Services en arrière-plan (`Services`) | Toujours | Désactive 8 services non essentiels et passe 3 services en manuel (selon leur présence) : moins de processus résidents et de mémoire utilisée. |
| Tâches planifiées (`Tasks`) | Toujours | Désactive 32 tâches de télémétrie, de collecte et de compatibilité : moins de réveils et de travail en arrière-plan. |
| Effets visuels (performance) (`Visuals`) | Avec `-PerformanceVisuals` | Coupe transparence, animations, délai des menus et préchargement de l'Explorateur : interface plus réactive (6 opérations de registre). |

### Déroulement des questions

Pour chaque catégorie, le script affiche son titre, son effet résumé et son apport, puis attend une réponse :

| Réponse | Effet |
|---|---|
| `O` (ou `OUI`, `Y`, `YES`) | Accepte la catégorie et passe à la suivante. |
| `N` (ou `NON`) | Refuse la catégorie et passe à la suivante. |
| `A` | Accepte la catégorie courante et **toutes les suivantes** sans poser d'autre question. |
| `R` | Refuse la catégorie courante et **toutes les suivantes** sans poser d'autre question. |
| `?` | Affiche le détail de la catégorie (contenu, applications, opérations de registre et clés, services, tâches) puis repose la question. |
| Entrée seule | Refuse la catégorie (Non par défaut). |
| Autre réponse | Repose la question sans rien décider. |

Une fois toutes les catégories traitées :

- si **aucune catégorie n'est acceptée**, le script affiche « Aucune catégorie acceptée : aucune modification ne sera effectuée. » et s'arrête avec le code `0` ;
- sinon, le plan est filtré selon vos choix (les catégories refusées ne sont pas exécutées : ni applications, ni registre, ni services, ni tâches), puis recontrôlé par les invariants de sécurité ;
- un **récapitulatif** indique les catégories acceptées (`[x]`) et refusées (`[ ]`), le nombre d'applications, de réglages de registre, de services et de tâches concernés, le sort de OneDrive et la sauvegarde prévue ;
- une **confirmation finale** est demandée : tapez `OUI` (ou `O`, `Y`, `YES`, sans distinction de casse) pour appliquer. Toute autre réponse (y compris Entrée seule) annule l'opération, sans aucune modification, avec le code `0`.

## Détail des options

### `-DryRun`

Affiche le plan complet et les catégories avec leur apport et leur effet, sans poser aucune question et sans effectuer aucune modification :

- catégories proposées avec leur titre, leur effet et leur apport ;
- applications ciblées et applications présentes dans l'inventaire accessible ;
- nombre d'opérations de registre et de clés concernées ;
- services et tâches planifiées qui seraient modifiés ;
- action prévue pour OneDrive ;
- résultat du contrôle des invariants de sécurité (aucun composant protégé ciblé).

À titre indicatif, sur une machine où les 11 services ciblés sont présents, le plan par défaut comporte 14 catégories, 61 applications ciblées, 189 opérations de registre sur 72 clés et 32 tâches planifiées. Sans élévation, l'inventaire est limité au compte courant et les paquets provisionnés ne sont pas visibles. Pour un inventaire complet, lancez `-DryRun` dans une console élevée.

### `-KeepStore`

Ne propose pas la catégorie Store et conserve `Microsoft.WindowsStore` et `Microsoft.StorePurchaseApp` (59 applications ciblées au lieu de 61). Les valeurs `NoUseStoreOpenWith` (HKLM et HKCU) sont retirées du plan de registre, qui passe de 189 à 187 opérations (72 clés).

Sans cette option, le Store est proposé dans la catégorie Store : il n'est retiré que si vous l'acceptez (comportement par défaut, proche d'IoT Enterprise LTSC). Pour le réinstaller plus tard : `wsreset -i`.

### `-KeepOneDrive`

Ne propose pas la catégorie OneDrive et conserve OneDrive : ni désinstallation, ni suppression des tâches planifiées, ni stratégies de blocage de synchronisation (5 opérations de registre et 3 clés en moins : plan à 184 opérations sur 69 clés).

Sans cette option, OneDrive est proposé dans la catégorie OneDrive : il n'est désinstallé que si vous l'acceptez, **sans que les fichiers personnels soient supprimés**.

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

Si `Microsoft.WindowsStore` correspond à un motif de `-KeepApps`, le Store et `StorePurchaseApp` sont conservés, comme avec `-KeepStore` (y compris si le motif cible aussi `StorePurchaseApp` seul), et la catégorie Store n'est pas proposée.

Les applications protégées (runtimes `Microsoft.UI.Xaml*`, `Microsoft.VCLibs*`, `Microsoft.WindowsAppRuntime*`, `Microsoft.WindowsAppRuntime.CBS*`, `Microsoft.NET.Native.*`, Edge, WebView2, shell, `Microsoft.DesktopAppInstaller*`, `Microsoft.Windows.SecHealthUI*`) ne peuvent pas être retirées, quelle que soit la combinaison d'options.

### `-RemoveEssentials`

Ajoute la catégorie Accessoires Windows, qui propose de retirer les 11 accessoires conservés par défaut :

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

En mode interactif, ils ne sont retirés que si la catégorie Accessoires est acceptée (ou avec `-Force`). Un accessoire listé dans `-KeepApps` n'est pas retiré. Le plan passe à 72 applications ciblées (70 avec `-KeepStore`).

### `-PerformanceVisuals`

Ajoute la catégorie Effets visuels (performance), qui applique des réglages visuels plus sobres, au compte courant et au profil par défaut :

- transparence désactivée ;
- animations de la barre des tâches désactivées ;
- préchargement de l'Explorateur désactivé (`ShouldPrelaunchFileExplorer = 0`, appliqué uniquement avec cette option) ;
- `VisualFXSetting = 2` (« Ajuster afin d'obtenir les meilleures performances ») ;
- délai des menus à `0` ;
- animation de réduction/agrandissement des fenêtres désactivée (`MinAnimate = 0`).

Soit 6 opérations de registre et 4 clés supplémentaires (plan à 195 opérations sur 76 clés). En mode interactif, ces réglages ne sont appliqués que si la catégorie Effets visuels est acceptée (ou avec `-Force`). Ce n'est pas le réglage LTSC par défaut : l'option est destinée aux utilisateurs qui privilégient la performance.

### `-SkipRestorePoint`

N'essaie pas de créer un point de restauration système. La sauvegarde du registre, du profil par défaut et le journal restent effectués.

### `-Force`

Accepte toutes les catégories proposées sans poser aucune question : le récapitulatif et la confirmation finale sont ignorés. À utiliser pour une exécution automatisée ou scriptée. Le plan reste filtré selon les options (`-KeepStore`, `-KeepOneDrive`, `-KeepApps`, présence des services, etc.) et contrôlé par les invariants de sécurité.

## Compteurs du plan par défaut

Sur une machine où les 11 services ciblés sont présents :

| Scénario | Catégories | Applications | Opérations registre | Clés | Services | Tâches |
|---|---|---|---|---|---|---|
| Par défaut | 14 | 61 | 189 | 72 | 11 | 32 |
| `-KeepStore` | 13 | 59 | 187 | 72 | 11 | 32 |
| `-KeepOneDrive` | 13 | 61 | 184 | 69 | 11 | 32 |
| `-PerformanceVisuals` | 15 | 61 | 195 | 76 | 11 | 32 |
| `-RemoveEssentials` | 15 | 72 | 189 | 72 | 11 | 32 |
| `-KeepStore -KeepOneDrive -KeepApps 'Microsoft.Xbox*'` | 12 | 53 | 182 | 69 | 11 | 32 |

Les nombres exacts sont affichés par `-DryRun` et journalisés au début de chaque exécution réelle (`Write-DebloatPlan`).

## Exemples

```powershell
# Simulation complète (catégories et apport affichés, aucune question)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -DryRun

# Exécution par défaut : choix par catégorie, récapitulatif puis confirmation finale
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1

# Conserver Store et OneDrive, tout accepter sans aucune question
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -KeepStore -KeepOneDrive -Force

# Proposer aussi les accessoires et les effets visuels
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EnterpriseLTSCDebloat.ps1 -RemoveEssentials -PerformanceVisuals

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
| `0` | Exécution terminée, simulation terminée, aucune catégorie acceptée ou opération annulée par l'utilisateur (confirmation finale différente de `OUI`) |
| `1` | Édition ou build non pris en charge, droits insuffisants, PowerShell 7 / 32 bits, invariant de sécurité violé, erreur bloquante ou erreur inattendue |

Les échecs d'opérations individuelles (une application, une clé de registre, un service, une tâche) sont journalisés et n'interrompent pas le script ; ils apparaissent dans le résumé final.

## Invariants de sécurité

Avant toute action (y compris en `-DryRun`), le plan candidat est contrôlé par `Assert-SafetyInvariant`, puis le plan retenu après filtrage selon vos choix est recontrôlé avant la confirmation finale et l'exécution : applications protégées, services protégés ou type de démarrage hors `3` (manuel) / `4` (désactivé), clés ou valeurs de registre interdites (Defender, pare-feu, Windows Update, BITS, clés `Services` des services protégés) et tâches planifiées de mise à jour, de maintenance, de sécurité, SysMain ou Windows Search. En cas de violation, le script affiche le détail et s'arrête avec le code `1` sans rien modifier.

Chaque fonction d'exécution applique en outre ses propres protections : une entrée protégée est ignorée avec un avertissement, sans interrompre le reste du script. Voir [FONCTIONNEMENT.md](FONCTIONNEMENT.md#garde-fous-et-invariants-de-sécurité).
