@{
    # Мастер разговаривает с человеком в консоли, поэтому Write-Host здесь правильный выбор.
    # ShouldProcess (-WhatIf) и единственное число в именах функций для мастера смысла не имеют.
    ExcludeRules = @(
        'PSAvoidUsingWriteHost',
        'PSUseShouldProcessForStateChangingFunctions',
        'PSUseSingularNouns'
    )
}
