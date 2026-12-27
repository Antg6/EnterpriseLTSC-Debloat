# Politique de sécurité

## Versions prises en charge

| Version | Prise en charge |
|---|---|
| 1.2.x | Oui |
| 1.1.x | Non (utilisez 1.2.0 ou supérieur) |
| 1.0.x | Non (utilisez 1.2.0 ou supérieur) |

## Signaler une vulnérabilité

Merci de **ne pas ouvrir d'issue publique** pour signaler une faille de sécurité.

Utilisez de préférence l'onglet **Security > Advisories > Report a vulnerability** du dépôt GitHub (GitHub Security Advisories). Si ce canal n'est pas disponible, contactez le mainteneur du dépôt en privé.

Merci d'inclure :

- la version du script et l'édition/build de Windows ;
- une description du problème et de son impact ;
- les étapes de reproduction ;
- les options utilisées ;
- tout élément utile pour évaluer et corriger le problème.

## Périmètre

Le script s'exécute avec des privilèges administrateur et modifie le registre, des services, des tâches planifiées et des paquets d'applications. Sont notamment considérés comme relevant de la sécurité :

- une élévation de privilèges non intentionnelle ;
- une suppression ou une altération de fichiers personnels ;
- la désactivation non intentionnelle d'un composant de sécurité (Defender, Windows Update, pare-feu, BITS, notifications Push, Edge Update) ;
- le contournement des garde-fous et invariants de sécurité (applications, services, registre, tâches planifiées protégés) ;
- l'exécution de code arbitraire à partir d'une entrée non fiable ;
- une injection de commande via les options, les noms de paquets ou les fichiers de sauvegarde.

Les demandes de fonctionnalités ou les bugs fonctionnels doivent être signalés via les modèles d'issue habituels.

## Bonnes pratiques pour les utilisateurs

- Lisez le script avant de l'exécuter et vérifiez son empreinte si nécessaire.
- Testez d'abord avec `-DryRun`, puis dans une machine virtuelle.
- Récupérez le script uniquement depuis ce dépôt ou une source de confiance.
- Conservez le dossier de sauvegarde créé sous `C:\ProgramData\EnterpriseLTSC-Debloat\Backup\`.
