<#  
    Update-Daytime.ps1
    -----------------------
    Updates day_in_year, its date comment, regional summer_time (CET/CEST for ETS2 and PST/PDT for ATS), and thunderstorm_probability in each available env_data.sii file.
    By default it will use the day number of the upcoming Wednesday.
#>

# Resolve Documents through Windows so OneDrive folder redirection is honored.
param(
    [string]$Ets2File = [System.IO.Path]::Combine(
        [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::MyDocuments),
        'SCS Workshop Uploader\ETS2 Daytime\latest\def\env_data.sii'
    ),
    [string]$AtsFile = [System.IO.Path]::Combine(
        [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::MyDocuments),
        'SCS Workshop Uploader\ATS Daytime\latest\def\env_data.sii'
    )
)

$scriptWasDotSourced = $MyInvocation.InvocationName -eq '.'

function Get-NextWednesday {
    $today = Get-Date
    $daysUntilWed = ([DayOfWeek]::Wednesday - $today.DayOfWeek + 7) % 7
    if ($daysUntilWed -eq 0) { $daysUntilWed = 7 }
    return $today.AddDays($daysUntilWed)
}

function Get-DstRange {
    param(
        [string]$TimeZoneId,
        [int]$Year
    )

    # Check each date at noon so the DST transition dates are included.
    $timeZone = [System.TimeZoneInfo]::FindSystemTimeZoneById($TimeZoneId)
    $startDate = [datetime]::new($Year, 1, 1)
    $endDate = [datetime]::new($Year, 12, 31)

    $dstStart = $null
    $dstEnd = $null
    $wasDst = $timeZone.IsDaylightSavingTime($startDate.AddHours(12))

    for ($date = $startDate.AddDays(1); $date -le $endDate; $date = $date.AddDays(1)) {
        $isDst = $timeZone.IsDaylightSavingTime($date.AddHours(12))

        if (-not $wasDst -and $isDst -and $null -eq $dstStart) {
            $dstStart = $date
        }

        if ($wasDst -and -not $isDst -and $null -eq $dstEnd) {
            $dstEnd = $date.AddDays(-1)
            break
        }

        $wasDst = $isDst
    }

    if ($null -eq $dstStart) {
        return [pscustomobject]@{
            StartDate = $null
            EndDate = $null
        }
    }

    if ($null -eq $dstEnd) {
        $dstEnd = $endDate
    }

    return [pscustomobject]@{
        StartDate = $dstStart
        EndDate = $dstEnd
    }
}

function Get-ThunderstormProbability {
    param(
        [int]$DayOfYear,
        [datetime]$ReferenceDate
    )

    # Interpolate through the annual cycle, peaking at midsummer and bottoming at midwinter.
    # The values represent average thunderstorm probability in the Northern Hemisphere.
    $daysInYear = 365
    $midsummerDay = 175
    $midwinterDay = 355
    if ([DateTime]::IsLeapYear($ReferenceDate.Year)) {
        $daysInYear = 366
        $midsummerDay = 176
        $midwinterDay = 356
    }

    if ($DayOfYear -ge $midsummerDay -and $DayOfYear -le $midwinterDay) {
        $progress = ($DayOfYear - $midsummerDay) / ($midwinterDay - $midsummerDay)
        $value = 0.37 + ($progress * (0.01 - 0.37))
    }
    elseif ($DayOfYear -gt $midwinterDay) {
        # Continue the rising curve through year-end toward next year's midsummer.
        $nextMidsummerDay = 175
        if ([DateTime]::IsLeapYear($ReferenceDate.Year + 1)) {
            $nextMidsummerDay = 176
        }

        $rampLength = $daysInYear - $midwinterDay + $nextMidsummerDay
        $daysSinceMidwinter = $DayOfYear - $midwinterDay
        $progress = $daysSinceMidwinter / $rampLength
        $value = 0.01 + ($progress * (0.37 - 0.01))
    }
    else {
        # Continue the rising curve from last year's midwinter across January.
        $previousYear = $ReferenceDate.Year - 1
        $previousDaysInYear = 365
        $previousMidwinterDay = 355
        if ([DateTime]::IsLeapYear($previousYear)) {
            $previousDaysInYear = 366
            $previousMidwinterDay = 356
        }

        $daysAfterPreviousMidwinter = $previousDaysInYear - $previousMidwinterDay
        $rampLength = $daysAfterPreviousMidwinter + $midsummerDay
        $daysSinceMidwinter = $daysAfterPreviousMidwinter + $DayOfYear
        $progress = $daysSinceMidwinter / $rampLength
        $value = 0.01 + ($progress * (0.37 - 0.01))
    }

    return [math]::Round($value, 2)
}

# Updates the env_data.sii files
function Update-EnvProfileFile {
    param(
        [string]$Path,
        [string]$TimeZoneId,
        [int]$NewDay,
        [datetime]$NewDate,
        [double]$ThunderstormProbability
    )

    try {
        if (-not (Test-Path -Path $Path -PathType Leaf)) {
            throw "File not found: $Path"
        }

        $content = Get-Content -Path $Path -Raw -ErrorAction Stop

        $dayPattern = '(?m)^([ \t]*)day_in_year:[ \t]*\d+[ \t]*(//[^\r\n]*)?[ \t]*(?=\r?$)'
        $dayMatches = [regex]::Matches($content, $dayPattern)
        if ($dayMatches.Count -ne 1) {
            throw "Expected exactly one 'day_in_year' line in $Path, but found $($dayMatches.Count)."
        }
        $formattedDate = $NewDate.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        $dayReplacement = '$1day_in_year: {0}    // {1}' -f $NewDay, $formattedDate
        $content = [regex]::Replace($content, $dayPattern, $dayReplacement, 1)

        $dstRange = Get-DstRange -TimeZoneId $TimeZoneId -Year $NewDate.Year
        if ($null -eq $dstRange.StartDate -or $null -eq $dstRange.EndDate) {
            throw "Could not determine DST range for $TimeZoneId in $($NewDate.Year)."
        }
        $currentYearDstRange = $dstRange

        $dateOnly = $NewDate.Date
        if ($dateOnly -gt $dstRange.EndDate) {
            # Once this year's DST period has ended, report the next season.
            $dstYear = $NewDate.Year + 1
            $dstRange = Get-DstRange -TimeZoneId $TimeZoneId -Year $dstYear
            if ($null -eq $dstRange.StartDate -or $null -eq $dstRange.EndDate) {
                throw "Could not determine DST range for $TimeZoneId in $dstYear."
            }
        }

        $isDstActive = $dateOnly -ge $dstRange.StartDate -and $dateOnly -le $dstRange.EndDate
        $summerTimeValue = if ($isDstActive) { 1 } else { 0 }
        $dstStartText = $dstRange.StartDate.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        $dstEndText = $dstRange.EndDate.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        $summerTimeComment = "DST is $dstStartText to $dstEndText"

        $summerPattern = '(?m)^([ \t]*)summer_time:[ \t]*(\d+)(?:[ \t]+(//[^\r\n]*))?[ \t]*(?=\r?$)'
        $summerMatch = [regex]::Match($content, $summerPattern)
        if (-not $summerMatch.Success) {
            throw "summer_time line not found in $Path"
        }

        $summerIndent = $summerMatch.Groups[1].Value
        $summerCurrentValue = [int]$summerMatch.Groups[2].Value
        $summerCurrentComment = if ($summerMatch.Groups[3].Success) { $summerMatch.Groups[3].Value.Trim() } else { '' }
        $expectedSummerComment = "// $summerTimeComment"
        $dstTransitionDate = $null

        if ($summerCurrentValue -ne $summerTimeValue) {
            if ($summerTimeValue -eq 1) {
                $dstTransitionDate = $currentYearDstRange.StartDate
            }
            elseif ($dateOnly -gt $currentYearDstRange.EndDate) {
                $dstTransitionDate = $currentYearDstRange.EndDate.AddDays(1)
            }
            else {
                $previousYear = $NewDate.Year - 1
                $previousDstRange = Get-DstRange -TimeZoneId $TimeZoneId -Year $previousYear
                if ($null -eq $previousDstRange.StartDate -or $null -eq $previousDstRange.EndDate) {
                    throw "Could not determine DST range for $TimeZoneId in $previousYear."
                }
                $dstTransitionDate = $previousDstRange.EndDate.AddDays(1)
            }
        }

        if ($summerCurrentValue -ne $summerTimeValue -or $summerCurrentComment -ne $expectedSummerComment) {
            $summerReplacement = "{0}summer_time: {1}`t// {2}" -f $summerIndent, $summerTimeValue, $summerTimeComment
            $content = [regex]::Replace($content, $summerPattern, $summerReplacement, 1)
        }

        # Determine probability of thunderstorms (.01 to .37)
        $thunderstormValue = $ThunderstormProbability
        $thunderstormPattern = '(?m)^([ \t]*)thunderstorm_probability:[ \t]*[0-9.]+[ \t]*(//[^\r\n]*)?[ \t]*(?=\r?$)'
        $thunderstormMatch = [regex]::Match($content, $thunderstormPattern)
        if (-not $thunderstormMatch.Success) {
            throw "thunderstorm_probability line not found in $Path"
        }

        $thunderstormIndent = $thunderstormMatch.Groups[1].Value
        $thunderstormComment = if ($thunderstormMatch.Groups[3].Success) { $thunderstormMatch.Groups[3].Value.Trim() } else { '' }

        $formattedThunderstormValue = $thunderstormValue.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
        $thunderstormReplacement = "{0}thunderstorm_probability: {1}`t{2}" -f $thunderstormIndent, $formattedThunderstormValue, $thunderstormComment
        $content = [regex]::Replace($content, $thunderstormPattern, $thunderstormReplacement, 1)

        # Strip trailing spaces on lines and whitespace at the end of the file.
        $content = [regex]::Replace($content, '(?m)[ \t]+(?=\r?$)', '')
        $content = $content.TrimEnd()
        Set-Content -Path $Path -Value $content -Encoding UTF8 -ErrorAction Stop

        return [pscustomobject]@{
            PreviousSummerTime = $summerCurrentValue
            SummerTime = $summerTimeValue
            DstTransitionDate = $dstTransitionDate
            ThunderstormProbability = $thunderstormValue
        }
    }
    catch {
        throw $_
    }
}

# If there was a DST transition, write a report to the console.
function Write-DstTransitionReport {
    param(
        [string]$Name,
        [pscustomobject]$Update
    )

    if ($Update.PreviousSummerTime -eq $Update.SummerTime) {
        return
    }

    $transitionDate = $Update.DstTransitionDate.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
    if ($Update.SummerTime -eq 1) {
        $transition = 'entered'
        $color = [ConsoleColor]::Green
    }
    else {
        $transition = 'left'
        $color = [ConsoleColor]::Yellow
    }

    Write-Host "$Name $transition DST on $transitionDate" -ForegroundColor $color
}

function Show-ExitPrompt {
    # Wait for a key input before closing the file, unless it was dot-sourced
    if (-not $scriptWasDotSourced) {
        Write-Host
        Write-Host "Press any key to exit..."
        [System.Console]::ReadKey($true) | Out-Null
    }
}

# Write a report to the console
try {
    $profiles = @(
        [pscustomobject]@{
            Name = 'ETS2'
            Path = $Ets2File
            TimeZoneId = 'W. Europe Standard Time'
        },
        [pscustomobject]@{
            Name = 'ATS'
            Path = $AtsFile
            TimeZoneId = 'Pacific Standard Time'
        }
    )
    $availableProfiles = @($profiles | Where-Object { Test-Path -Path $_.Path -PathType Leaf })
    if ($availableProfiles.Count -eq 0) {
        throw "No ETS2 or ATS env_data.sii files found. Checked '$Ets2File' and '$AtsFile'."
    }

    $nextWed = Get-NextWednesday
    $day = $nextWed.DayOfYear
    $thunderstormProbability = Get-ThunderstormProbability -DayOfYear $day -ReferenceDate $nextWed

    $updates = @(
        foreach ($profile in $availableProfiles) {
            $profileUpdate = Update-EnvProfileFile -Path $profile.Path -TimeZoneId $profile.TimeZoneId -NewDay $day -NewDate $nextWed -ThunderstormProbability $thunderstormProbability
            [pscustomobject]@{
                Name = $profile.Name
                Update = $profileUpdate
            }
        }
    )

    $thunderstormPercent = [int][math]::Round($updates[0].Update.ThunderstormProbability * 100)
    $updatedNames = ($updates | ForEach-Object { $_.Name }) -join ' and '
    Write-Host "Updated ${updatedNames}:"
    Write-Host ("  {0,-14}:" -f 'day in year') -ForegroundColor Cyan -NoNewline
    Write-Host " $day"
    Write-Host ("  {0,-14}:" -f 'current date') -ForegroundColor Cyan -NoNewline
    Write-Host " $($nextWed.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture))"
    Write-Host ("  {0,-14}:" -f 'thunderstorms') -ForegroundColor Cyan -NoNewline
    Write-Host " ${thunderstormPercent}%"

    $hasDstTransition = @($updates | Where-Object {
        $_.Update.PreviousSummerTime -ne $_.Update.SummerTime
    }).Count -gt 0
    if ($hasDstTransition) {
        Write-Host
    }

    foreach ($item in $updates) {
        Write-DstTransitionReport -Name $item.Name -Update $item.Update
    }
}
catch {
    Write-Error $_.Exception.Message
    if (-not $scriptWasDotSourced) {
        Show-ExitPrompt
    }
    return
}

Show-ExitPrompt
