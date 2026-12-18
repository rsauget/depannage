@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Scripts interactifs de depannage : l'affichage console est voulu.
        'PSAvoidUsingWriteHost',
        # Verbes francais / metier assumes (Enable-JournalPrint, Show-Synthese...).
        'PSUseApprovedVerbs',
        'PSUseSingularNouns',
        # Les modifications sont confirmees explicitement (Confirmer) plutot que par -WhatIf.
        'PSUseShouldProcessForStateChangingFunctions',
        'PSAvoidUsingPositionalParameters',
        # Faux positifs : selecteurs de jeux de parametres et variables lues dans des blocs.
        'PSReviewUnusedParameter'
    )
}
