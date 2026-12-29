# bin/run-program.sh runs this file in place of main.ps1.
# It runs main.ps1, and sends each thing the program prints to the caller, with
# the line of main.ps1 that printed it, in place of the program's output.

class StdoutPerLine {
    [System.IO.StreamWriter] $Calls
    [string] $Path

    StdoutPerLine([string] $calls, [string] $path) {
        $this.Calls = [System.IO.StreamWriter]::new($calls)
        $this.Calls.AutoFlush = $true
        $this.Path = $path
    }

    # The line is the nearest place in main.ps1 on the stack. A print inside a
    # function names the line in the function.
    [void] Send([string] $text) {
        if ($text -eq '') { return }
        $line = ''
        foreach ($frame in [runspace]::DefaultRunspace.Debugger.GetCallStack()) {
            if ($frame.ScriptName -eq $this.Path) {
                $line = $frame.ScriptLineNumber
                break
            }
        }
        $escaped = $text.Replace('\', '\\').Replace("`t", '\t').Replace("`n", '\n').Replace("`r", '\r')
        $this.Calls.Write("@stdout_written`t$line`t$escaped`n")
    }
}

if ($env:INTEROP_CALLS) {
    $global:__StdoutPerLine = [StdoutPerLine]::new($env:INTEROP_CALLS, (Join-Path $PWD 'main.ps1'))

    # Write-Host writes to the screen, and not to the program's output, so it
    # gets a function of the same name in its place. PowerShell runs a
    # function before a cmdlet with the same name.
    function global:Write-Host {
        param(
            [Parameter(Position = 0, ValueFromPipeline, ValueFromRemainingArguments)] [object[]] $Object,
            [switch] $NoNewline,
            [object] $Separator = ' ',
            [System.ConsoleColor] $ForegroundColor,
            [System.ConsoleColor] $BackgroundColor
        )
        process {
            $text = @($Object | ForEach-Object { $_ }) -join $Separator
            $global:__StdoutPerLine.Send($(if ($NoNewline) { $text } else { "$text`n" }))
        }
    }
}

# Dot-sourcing a file that doesn't parse raises its error, which stops this
# file as it would stop `pwsh -File main.ps1`.
& {
    $tokens = $null
    $problems = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PWD 'main.ps1'), [ref] $tokens, [ref] $problems)
    if ($problems.Count -gt 0) { $global:ErrorActionPreference = 'Stop' }
}

$global:LASTEXITCODE = 0

# Dot-sourcing runs main.ps1 in this file's scope. Each thing the program
# outputs reaches the ForEach-Object while main.ps1 is still at the line that
# output it, and Out-String formats it as PowerShell would print it.
# An `exit` in main.ps1 comes back here with its exit code.
if ($global:__StdoutPerLine) {
    . "$PSScriptRoot/trace-lines.ps1" | ForEach-Object { $global:__StdoutPerLine.Send(($_ | Out-String)) }
} else {
    . "$PSScriptRoot/trace-lines.ps1"
}
exit $LASTEXITCODE
