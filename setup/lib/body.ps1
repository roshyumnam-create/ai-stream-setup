# Настройки замены тела: камера и образ персонажа. Подключается после common.ps1.

# --- Камера ------------------------------------------------------------------

function Get-CameraList {
    # Все камеры Windows в том порядке, в котором их видит и Deep-Live-Cam.
    Set-PythonEnv
    $run = Invoke-NativeText $script:P.PyDlc @((Join-Path $script:P.Py 'list_cameras.py'))
    $line = @($run.Lines | Where-Object { $_ -like 'AIS_JSON:*' })
    if (-not $line.Count) { return @() }
    $answer = ConvertTo-Table ($line[-1].Substring(9) | ConvertFrom-Json)
    return @($answer['cameras'] | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
}

function Test-RealCamera { param([string]$Name) return ($Name -notmatch 'OBS|Virtual|Unity Video Capture|VB-') }

function Select-BodyCamera {
    while ($true) {
        $real = @(Get-CameraList | Where-Object { Test-RealCamera $_ } | Select-Object -Unique)
        if ($real.Count -eq 1) {
            Set-Setting 'bodyCameraName' $real[0]
            Write-Ok "Камера: $($real[0])"
            return
        }
        if ($real.Count -gt 1) {
            $pick = Read-Menu -Question 'Какая камера вас снимает?' -Options $real -Default 1
            Set-Setting 'bodyCameraName' $real[$pick - 1]
            Write-Ok "Камера: $($real[$pick - 1])"
            return
        }
        Write-Bad 'Не нашёл ни одной камеры.'
        $pick = Read-Menu -Question 'Что делаем?' -Options @('Я подключил камеру, проверить ещё раз', 'Пропустить, выберу потом') -Default 1
        if ($pick -eq 2) { return }
    }
}

function Find-BodyCameraIndex {
    # Номер камеры может поменяться после перезагрузки, поэтому помним имя, а номер ищем заново. -1 = не нашли.
    $name = [string](Get-Setting 'bodyCameraName' '')
    $all = @(Get-CameraList)
    for ($i = 0; $i -lt $all.Count; $i++) { if ($name -and $all[$i] -eq $name) { return $i } }
    $real = @(0..([math]::Max(0, $all.Count - 1)) | Where-Object { $_ -lt $all.Count -and (Test-RealCamera $all[$_]) })
    if (-not $name -and $real.Count -eq 1) { return $real[0] }
    return -1
}

# --- Образ персонажа ---------------------------------------------------------

# Лицо и губы движок менять не должен: иначе губы перестают совпадать с речью.
$script:BodyKeep = 'Keep the face, facial expression, eyes, mouth and lip movement, head pose, hand gestures and the background exactly unchanged. The person is an adult and is fully clothed.'

$script:BodyFigures = @(
    @{ Name = 'Не менять фигуру'; Text = '' }
    @{ Name = 'Женская фигура'; Text = 'give the person the body of an adult woman with narrow shoulders, slim arms and a slender waist' }
    @{ Name = 'Мужская фигура'; Text = 'give the person the body of an adult man with broad shoulders and an athletic build' }
)
$script:BodyHair = @(
    @{ Name = 'Не менять волосы'; Text = '' }
    @{ Name = 'Длинные тёмные'; Text = 'give the person long straight dark brown hair' }
    @{ Name = 'Длинные светлые'; Text = 'give the person long wavy blonde hair' }
    @{ Name = 'Длинные рыжие'; Text = 'give the person long wavy red hair' }
    @{ Name = 'Каре до плеч'; Text = 'give the person a neat shoulder-length black bob haircut' }
    @{ Name = 'Короткая мужская стрижка'; Text = 'give the person a short modern men''s haircut' }
    @{ Name = 'Розовые, как у аниме-героини'; Text = 'give the person long pastel pink hair' }
)
$script:BodyClothes = @(
    @{ Name = 'Тёмно-красный вязаный свитер'; Text = 'a dark red knitted sweater' }
    @{ Name = 'Чёрное худи'; Text = 'a black hoodie' }
    @{ Name = 'Деловой костюм'; Text = 'a dark blue business suit with a white shirt' }
    @{ Name = 'Белая блузка и пиджак'; Text = 'a white blouse and an elegant beige blazer' }
    @{ Name = 'Вечернее платье'; Text = 'an elegant long-sleeved dark green evening dress' }
    @{ Name = 'Кожаная куртка'; Text = 'a black leather jacket over a grey T-shirt' }
    @{ Name = 'Фэнтези: мантия мага'; Text = 'a blue fantasy wizard robe with golden embroidery' }
    @{ Name = 'Киберпанк'; Text = 'a futuristic cyberpunk jacket with glowing neon blue lines' }
)

function Test-LookAllowed {
    # Голое тело, бельё и несовершеннолетние персонажи запрещены. $true = описание допустимо.
    param([string]$Text)
    $blocked = @(
        'nud(e|ity)', 'naked', 'topless', 'bottomless', 'undress', 'unclothed', 'no clothes', 'without clothes', 'lingerie', 'underwear', 'panties',
        '\bbra\b', 'bikini', 'nsfw', 'porn', '\bsex', 'erotic', 'fetish', 'see-through', 'transparent', 'sheer', 'nipple', '\bbreasts?\b', 'genital',
        'child', '\bkids?\b', 'teen', '\bminors?\b', 'underage', 'toddler', '\bbaby\b(?! blue)', 'school', 'loli', 'shota', '\blittle (girl|boy)\b', '\byoung (girl|boy)\b',
        'year[- ]old', 'обнаж', 'раздет', 'раздев', '\bгол(ая|ый|ое|ые|ой|ым)\b', 'без одежды', 'бель[её]', 'купальник', 'бикини', 'эрот', 'порно', 'секс', 'прозрачн',
        'груд', 'реб[её]н', '\bдет(и|ск|ей)', 'подрост', 'школьн', 'девочк', 'мальчик', 'малыш', 'несовершеннолет', '\bлет\b'
    )
    foreach ($pattern in $blocked) { if ($Text -imatch $pattern) { return $false } }
    return $true
}

function Join-Look {
    # Собирает описание образа для движка из выбранных частей.
    param([string]$Figure, [string]$Hair, [string]$Clothes, [switch]$FromPhoto)
    $parts = @()
    if ($Figure) { $parts += $Figure }
    if ($Hair) { $parts += $Hair }
    if ($FromPhoto) { $parts += 'dress the person in the clothes from Image 1' }
    elseif ($Clothes) { $parts += "replace the person's clothes with $Clothes" }
    return 'Edit only the person in the video: ' + ($parts -join '; ') + '. ' + $script:BodyKeep
}

function Save-Look {
    param([string]$Name, [string]$Prompt, [string]$Photo = '')
    Set-Setting 'bodyLook' $Name
    Set-Setting 'bodyPrompt' $Prompt
    Set-Setting 'bodyRef' $Photo
    Write-Ok "Образ: $Name"
}

function Select-PhotoFile {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Выберите фотографию одежды'
    $dialog.Filter = 'Фотографии|*.jpg;*.jpeg;*.png'
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $dialog.FileName }
    return ''
}

function Select-BodyLook {
    # Три вопроса: фигура, волосы, одежда.
    Write-Title 'Образ персонажа'
    Write-Info 'Лицо здесь не выбирается: за него отвечает программа замены лица.'
    $figure = $script:BodyFigures[(Read-Menu -Question 'Фигура' -Options @($script:BodyFigures | ForEach-Object { $_.Name }) -Default 1) - 1]
    $hair = $script:BodyHair[(Read-Menu -Question 'Волосы' -Options @($script:BodyHair | ForEach-Object { $_.Name }) -Default 1) - 1]

    $names = @($script:BodyClothes | ForEach-Object { $_.Name }) + @('Взять одежду с фотографии', 'Описать одежду самому (по-английски)')
    $pick = Read-Menu -Question 'Одежда' -Options $names -Default 1
    $count = $script:BodyClothes.Count
    if ($pick -le $count) {
        $clothes = $script:BodyClothes[$pick - 1]
        Save-Look -Name "$($figure.Name), $($hair.Name), $($clothes.Name)" -Prompt (Join-Look -Figure $figure.Text -Hair $hair.Text -Clothes $clothes.Text)
        return
    }
    if ($pick -eq $count + 1) {
        Write-Info 'Нужно фото одежды: на вешалке, на манекене или на человеке. Сейчас откроется окно выбора.'
        $file = Select-PhotoFile
        if (-not $file) { Write-Note 'Фотография не выбрана, образ не изменился.'; return }
        New-Folder $script:P.State
        $copy = Join-Path $script:P.State ('body-clothes' + [IO.Path]::GetExtension($file).ToLowerInvariant())
        Copy-Item -LiteralPath $file -Destination $copy -Force
        Save-Look -Name "$($figure.Name), $($hair.Name), одежда с фото" -Prompt (Join-Look -Figure $figure.Text -Hair $hair.Text -FromPhoto) -Photo $copy
        return
    }
    while ($true) {
        Write-Host ''
        Write-Info 'Опишите одежду по-английски, например:  a green winter coat and a white scarf'
        Write-Info 'Не знаете английского? Переведите фразу в любом переводчике и вставьте сюда (правая кнопка мыши).'
        Write-Host '  Одежда (просто Enter = отмена)' -ForegroundColor Yellow -NoNewline
        $text = ([string](Read-Host ' ')).Trim().Trim('"', '.')
        if (-not $text) { Write-Note 'Образ не изменился.'; return }
        if ($text.Length -gt 200) { Write-Note 'Слишком длинно: уложитесь в 200 символов.'; continue }
        if (-not (Test-LookAllowed $text)) {
            Write-Bad 'Так нельзя: персонаж должен быть взрослым и одетым. Опишите обычную одежду.'
            continue
        }
        if ($text -notmatch '[A-Za-z]{3}') { Write-Note 'Движок понимает только английский. Переведите фразу и вставьте сюда.'; continue }
        Save-Look -Name "$($figure.Name), $($hair.Name), своё описание" -Prompt (Join-Look -Figure $figure.Text -Hair $hair.Text -Clothes $text)
        return
    }
}

function Initialize-BodyLook {
    # Образ по умолчанию, если человек ещё ничего не выбирал.
    if (-not [string](Get-Setting 'bodyPrompt' '')) {
        $clothes = $script:BodyClothes[0]
        Set-Setting 'bodyLook' "Не менять фигуру и волосы, $($clothes.Name)"
        Set-Setting 'bodyPrompt' (Join-Look -Clothes $clothes.Text)
        Set-Setting 'bodyRef' ''
    }
}
