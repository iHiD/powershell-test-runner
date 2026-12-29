# bin/run-program.sh runs this file in place of main.ps1.
# It runs main.ps1, and if main.ps1 doesn't parse, or stops with an error that
# nothing catches, it sends the error to the caller as data.
# PowerShell still prints the error, and the program exits with code 1.

class ReportErrors {
    [System.IO.StreamWriter] $Calls
    [string] $Path
    [string] $Folder

    ReportErrors([string] $calls, [string] $folder) {
        $this.Calls = [System.IO.StreamWriter]::new($calls)
        $this.Calls.AutoFlush = $true
        $this.Folder = $folder
        $this.Path = Join-Path $folder 'main.ps1'
    }

    [void] Send([string] $name, [object[]] $fields) {
        $escaped = foreach ($field in $fields) {
            "$field".Replace('\', '\\').Replace("`t", '\t').Replace("`n", '\n').Replace("`r", '\r')
        }
        $this.Calls.Write(((@("@$name") + $escaped) -join "`t") + "`n")
    }

    [void] SyntaxErrors([object[]] $problems) {
        foreach ($problem in $problems) {
            $extent = $problem.Extent
            $this.Send('error_raised', @('syntax', $extent.StartLineNumber, 'ParseError', $problem.Message,
                'file', 'main.ps1', 'start_column', $extent.StartColumnNumber,
                'end_line', $extent.EndLineNumber, 'end_column', $extent.EndColumnNumber,
                'raw', "main.ps1:$($extent.StartLineNumber): $($problem.Message)"))
        }
    }

    [void] RuntimeError([System.Management.Automation.ErrorRecord] $record) {
        $exception = $record.Exception
        # PowerShell wraps an exception from .NET, such as dividing by zero, in its own.
        $type = if ($exception -is [System.Management.Automation.RuntimeException] -and $exception.InnerException) {
            $exception.InnerException.GetType().Name
        } else {
            $exception.GetType().Name
        }

        # The stack names the innermost place first, as "at walk, /folder/main.ps1: line 5".
        $frames = @(foreach ($row in "$($record.ScriptStackTrace)" -split "`n") {
            if ($row -match '^at (.+), (.+): line (\d+)$' -and $Matches[2] -eq $this.Path) {
                @{ Line = [int] $Matches[3]; Function = $(if ($Matches[1] -eq '<ScriptBlock>') { '' } else { $Matches[1] }) }
            }
        })

        $details = @()
        $invocation = $record.InvocationInfo
        if ($invocation -and $invocation.ScriptName -eq $this.Path) {
            $details = @('start_column', $invocation.OffsetInLine)
            # The place PowerShell underlines when it prints the error.
            $property = $invocation.GetType().GetProperty('ScriptPosition', [Reflection.BindingFlags] 'NonPublic, Instance')
            $extent = if ($property) { $property.GetValue($invocation) }
            if ($extent -and $extent.StartLineNumber -eq $invocation.ScriptLineNumber) {
                $details = @('start_column', $extent.StartColumnNumber, 'end_line', $extent.EndLineNumber, 'end_column', $extent.EndColumnNumber)
            }
        }
        $line = if ($frames.Count -gt 0) { $frames[0].Line } else { '' }
        $raw = ($record | Out-String).Trim().Replace("$($this.Folder)$([IO.Path]::DirectorySeparatorChar)", '')

        $this.Send('error_raised', @('runtime', $line, $type, $exception.Message, 'file', 'main.ps1') + $details + @('raw', $raw))
        foreach ($frame in $frames) {
            $this.Send('error_frame_added', @($frame.Line, 'main.ps1', $frame.Function))
        }
    }
}

# The set-up runs in its own scope, so that main.ps1 sees none of its variables.
& {
    if ($env:INTEROP_CALLS) { $global:__ReportErrors = [ReportErrors]::new($env:INTEROP_CALLS, $PWD.Path) }

    $tokens = $null
    $problems = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PWD 'main.ps1'), [ref] $tokens, [ref] $problems)
    if ($problems.Count -gt 0) {
        if ($global:__ReportErrors) { $global:__ReportErrors.SyntaxErrors($problems) }
        # Dot-sourcing the file raises its error, which stops this file as it
        # would stop `pwsh -File main.ps1`.
        $global:ErrorActionPreference = 'Stop'
    }
}

$global:LASTEXITCODE = 0

# Dot-sourcing runs main.ps1 in this file's scope. An `exit` in main.ps1 comes
# back here with its exit code.
try {
    . "$PSScriptRoot/stdout-per-line.ps1"
} catch {
    if ($global:__ReportErrors -and $_.Exception -isnot [System.Management.Automation.ParseException]) {
        $global:__ReportErrors.RuntimeError($_)
    }
    # Throwing the error again leaves PowerShell to print it and stop.
    throw
}
exit $LASTEXITCODE
