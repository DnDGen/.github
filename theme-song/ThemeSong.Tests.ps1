BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent

    function Get-FileLines([string] $RelativePath) {
        $text = Get-Content -Raw -LiteralPath (Join-Path $script:Root $RelativePath)
        return @($text -replace "`r`n", "`n" -split "`n")
    }

    function Get-FlatText([string] $RelativePath) {
        return (Get-FileLines $RelativePath | Out-String) -replace '\s+', ' '
    }

    # Every line of the section, blank lines included, with code blocks kept whole.
    function Get-RawSection([string[]] $Lines, [string] $Heading) {
        $section = @()
        $inSection = $false
        $inCodeBlock = $false

        foreach ($line in $Lines) {
            if ($line.StartsWith('```')) { $inCodeBlock = -not $inCodeBlock }

            if (-not $inCodeBlock -and $line.StartsWith('## ')) {
                $inSection = $line -eq "## $Heading"
            }
            elseif ($inSection) {
                $section += $line
            }
        }

        return $section
    }

    function Get-Section([string[]] $Lines, [string] $Heading) {
        return @(Get-RawSection $Lines $Heading | Where-Object { $_.Trim() })
    }

    function Get-Headings([string[]] $Lines) {
        $inCodeBlock = $false
        foreach ($line in $Lines) {
            if ($line.StartsWith('```')) { $inCodeBlock = -not $inCodeBlock }
            elseif (-not $inCodeBlock -and $line -match '^#{1,6} ') { $line }
        }
    }

    function Get-CodeBlock([string[]] $Lines, [string] $Heading) {
        $blocks = @()
        $block = $null

        foreach ($line in (Get-RawSection $Lines $Heading)) {
            if (-not $line.StartsWith('```')) {
                if ($null -ne $block) { $block += $line }
            }
            elseif ($null -eq $block) {
                $block = @()
            }
            else {
                $blocks += , (($block -join "`n").Trim("`n"))
                $block = $null
            }
        }

        return , $blocks
    }

    function Get-Table([string[]] $Section) {
        if (-not $Section) { return @() }

        $rows = @($Section |
                Where-Object { $_.StartsWith('|') } |
                ForEach-Object { , @($_.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }) } |
                Where-Object { @($_ | Where-Object { $_ -notmatch '^:?-+:?$' }).Count -gt 0 })

        return $rows
    }

    function Get-DistinctLyricLines([string] $Lyrics) {
        return @($Lyrics -split "`n" |
                ForEach-Object { $_.Trim() } |
                Where-Object { $_ -and -not $_.StartsWith('[') -and -not ($_.StartsWith('(') -and $_.EndsWith(')')) } |
                Select-Object -Unique)
    }

    function ConvertTo-Anchor([string] $Heading) {
        return (($Heading -replace '^#+\s+', '').ToLowerInvariant() -replace '[^a-z0-9 -]', '') -replace ' ', '-'
    }

    $script:Record = Get-FileLines 'theme-song/README.md'
}

Describe 'The main theme record' {
    Context 'As a contributor opening the record, when I look for the Suno fields' {
        It 'Should have the standard sections in order, then the organization-wide sections, each with content' {
            $expected = @(
                'Updating', 'Title', 'Style', 'Lyrics', 'Sources', 'Suno Notes', 'Album Art',
                'Leitmotifs', 'Soundtrack Plan', 'New Theme Songs'
            ) | ForEach-Object { "## $_" }
            $headings = @(Get-Headings $script:Record | Where-Object { $_.StartsWith('## ') })

            $headings | Should -Be $expected

            foreach ($heading in $expected) {
                Get-Section $script:Record $heading.Substring(3) | Should -Not -BeNullOrEmpty -Because "$heading is empty"
            }
        }

        It 'Should keep the <Field> within Suno''s limit of <Limit> characters' -ForEach @(
            @{ Field = 'Title'; Limit = 80 }
            @{ Field = 'Style'; Limit = 1000 }
            @{ Field = 'Lyrics'; Limit = 5000 }
        ) {
            $blocks = Get-CodeBlock $script:Record $Field

            $blocks | Should -HaveCount 1 -Because "## $Field needs exactly one code block"
            $blocks[0].Length | Should -BeGreaterThan 0
            $blocks[0].Length | Should -BeLessOrEqual $Limit
        }

        It 'Should name the three files the lyrics draw from in the Updating section' {
            $updating = (Get-Section $script:Record 'Updating') -join "`n"

            foreach ($file in 'README.md', 'constitution/CONSTITUTION.md', 'profile/README.md') {
                $updating | Should -Match ([regex]::Escape("``$file``")) -Because "Updating needs to name ``$file``"
            }
        }
    }

    Context 'As a maintainer changing a source file, when the lyrics no longer match it' {
        It 'Should give each distinct lyric line one Sources row, in the order it is first sung' {
            $table = @(Get-Table (Get-Section $script:Record 'Sources'))
            $lyrics = Get-DistinctLyricLines (Get-CodeBlock $script:Record 'Lyrics')[0]

            $table[0] | Should -Be @('Lyric', 'Sources')
            $sourced = @($table | Select-Object -Skip 1 | ForEach-Object { $_[0] -split '<br>' })
            $sourced | Should -Be $lyrics -Because 'each lyric line needs one Sources row, in the order it is first sung'
        }

        It 'Should have, in every Sources row, a reason it is not from the files, or a quoted phrase from a named file' {
            $rows = @(Get-Table (Get-Section $script:Record 'Sources') | Select-Object -Skip 1)
            $rows | Should -Not -BeNullOrEmpty -Because 'the Sources table has no rows'
            $problems = @()

            foreach ($row in $rows) {
                foreach ($entry in ($row[1] -split '<br>')) {
                    if ($entry -match '^Not from the source files: \S') { continue }
                    if ($entry -notmatch '^`([^`]+)`: (.+)$') {
                        $problems += "$($row[0]): '$entry' is neither a reason nor a file and quoted phrase"
                        continue
                    }

                    if (-not (Test-Path -LiteralPath (Join-Path $script:Root $Matches[1]))) {
                        $problems += "$($row[0]): $($Matches[1]) does not exist"
                    }
                    if ($Matches[2] -notmatch '"[^"]+"') {
                        $problems += "$($row[0]): '$entry' quotes no phrase"
                    }
                }
            }

            $problems | Should -BeNullOrEmpty
        }

        It 'Should find every quoted phrase in the file it names' {
            $rows = @(Get-Table (Get-Section $script:Record 'Sources') | Select-Object -Skip 1)
            $rows | Should -Not -BeNullOrEmpty -Because 'the Sources table has no rows'
            $missing = @()

            foreach ($row in $rows) {
                foreach ($entry in ($row[1] -split '<br>')) {
                    if ($entry -notmatch '^`([^`]+)`: (.+)$') { continue }

                    $file = $Matches[1]
                    $phrases = [regex]::Matches($Matches[2], '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
                    $text = Get-FlatText $file

                    foreach ($phrase in $phrases) {
                        if (-not $text.Contains($phrase)) { $missing += "${file}: $phrase" }
                    }
                }
            }

            $missing | Select-Object -Unique | Should -BeNullOrEmpty -Because 'a source changed under the song: follow the Updating section'
        }

        It 'Should sing every leitmotif in the Leitmotifs table' {
            $lyrics = (Get-CodeBlock $script:Record 'Lyrics')[0]
            $leitmotifs = @(Get-Table (Get-Section $script:Record 'Leitmotifs') |
                    Select-Object -Skip 1 |
                    ForEach-Object { $_[1] })

            $leitmotifs | Should -Not -BeNullOrEmpty
            $unsung = @($leitmotifs | Where-Object { $lyrics -notmatch [regex]::Escape($_) })
            $unsung | Should -BeNullOrEmpty
        }
    }

    Context 'As a listener, when I follow the links to the song' {
        It 'Should link the album art to the same Suno song as Listen on Suno' {
            $text = $script:Record -join "`n"
            $cover = @([regex]::Matches($text, '\[!\[[^\]]*\]\(cover\.png\)\]\(([^)]+)\)') | ForEach-Object { $_.Groups[1].Value })
            $listen = @([regex]::Matches($text, '\*\*Listen on \[Suno\]\(([^)]+)\)\.\*\*') | ForEach-Object { $_.Groups[1].Value })

            $listen | Should -HaveCount 1
            $listen[0] | Should -Match '^https://suno\.com/s/'
            $cover | Should -Be $listen
        }

        It 'Should link the same Suno song from the organization README''s badge and Soundtrack row' {
            $listen = [regex]::Match(($script:Record -join "`n"), '\*\*Listen on \[Suno\]\(([^)]+)\)\.\*\*').Groups[1].Value
            $profile = Get-FileLines 'profile/README.md'
            $badge = @($profile | Where-Object { $_ -match '^\[!\[Theme Song\]' })
            $row = @($profile | Where-Object { $_ -match '\*\*Rogante Marendor\*\*' })

            $badge | Should -HaveCount 1
            $badge[0] | Should -Match ([regex]::Escape("($listen)"))
            $row | Should -HaveCount 1
            $row[0] | Should -Match ([regex]::Escape("[Listen]($listen)"))
        }

        It 'Should have the album art and its sources next to the record' {
            foreach ($file in 'cover.png', 'cover.html', 'Cinzel.ttf', 'Cinzel-OFL.txt') {
                Join-Path $PSScriptRoot $file | Should -Exist
            }
        }

        It 'Should link every theme-song anchor in the other READMEs to a heading in the record' {
            $anchors = @(Get-Headings $script:Record | ForEach-Object { ConvertTo-Anchor $_ })
            $broken = @()

            foreach ($file in 'README.md', 'avatar/README.md', 'profile/README.md') {
                $links = [regex]::Matches((Get-FileLines $file | Out-String), 'theme-song/README\.md#([a-z0-9-]+)')
                foreach ($link in $links) {
                    if ($anchors -notcontains $link.Groups[1].Value) { $broken += "$file#$($link.Groups[1].Value)" }
                }
            }

            $broken | Should -BeNullOrEmpty
        }
    }

    Context 'As a contributor adding the next theme song, when I read the Soundtrack Plan' {
        It 'Should describe written songs, not proposals' {
            $plan = (Get-Section $script:Record 'Soundtrack Plan') -join "`n"

            $plan | Should -Not -Match 'proposals'
        }

        It 'Should link, for every other song, the same Suno song as the organization README''s Soundtrack table' {
            $main = [regex]::Match(($script:Record -join "`n"), '\*\*Listen on \[Suno\]\(([^)]+)\)\.\*\*').Groups[1].Value
            $suno = 'https://suno\.com/s/[A-Za-z0-9]+'
            $planned = @([regex]::Matches(((Get-Section $script:Record 'Soundtrack Plan') -join "`n"), $suno) | ForEach-Object { $_.Value } | Sort-Object -Unique)
            $table = @([regex]::Matches(((Get-Section (Get-FileLines 'profile/README.md') 'Soundtrack') -join "`n"), $suno) | ForEach-Object { $_.Value } | Where-Object { $_ -ne $main } | Sort-Object -Unique)

            $planned | Should -Not -BeNullOrEmpty
            $planned | Should -Be $table
        }
    }
}
