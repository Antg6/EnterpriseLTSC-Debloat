@{
    # Règles analysées par défaut (erreurs et avertissements).
    Severity = @('Error', 'Warning')

    # Règles volontairement exclues, avec justification :
    ExcludeRules = @(
        # Write-Host est utilisé intentionnellement pour l'affichage console coloré :
        # la journalisation fichier est assurée en parallèle par Write-Log / Write-Detail,
        # et le script n'est pas destiné à être utilisé comme bibliothèque dans un pipeline.
        'PSAvoidUsingWriteHost',

        # Les fonctions qui modifient l'état du système sont internes et ne sont appelées
        # qu'après la confirmation globale du programme principal (réponse OUI ou option -Force).
        # Elles ne sont pas exposées comme cmdlets autonomes.
        'PSUseShouldProcessForStateChangingFunctions'
    )
}
