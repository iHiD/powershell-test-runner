# bin/run-program.sh runs this file in place of main.ps1.
# It puts a breakpoint on every line of main.ps1, and each breakpoint sends the
# line to the caller, with the variables the line before it changed.
# It then runs main.ps1 in its own scope, as `pwsh -File main.ps1` would.

class TraceLines {
    static [int] $LineLimit = 10000
    static [int] $ValueLimit = 100

    [System.IO.StreamWriter] $Calls
    [string[]] $Names
    [string[]] $Source
    # The loops whose body starts below the loop's own line, by the body's first line.
    # PowerShell stops on a foreach or for line only once, so the tracer sends
    # it again each time the body starts over.
    [hashtable] $Loops
    [int] $Lines = 0
    [bool] $Stopped = $false
    # One entry for each function that is running, and one for the program,
    # with the line it is on.
    [System.Collections.Generic.List[hashtable]] $Scopes = [System.Collections.Generic.List[hashtable]]::new()
    # Each variable's value as it was when the tracer last looked. A call gets
    # new variables, so each is kept by the variable itself, and not its name.
    [System.Collections.Generic.Dictionary[object, string]] $Values =
        [System.Collections.Generic.Dictionary[object, string]]::new([System.Collections.Generic.ReferenceEqualityComparer]::Instance)

    TraceLines([string] $calls, [string[]] $names, [string[]] $source, [hashtable] $loops) {
        $this.Calls = [System.IO.StreamWriter]::new($calls)
        $this.Calls.AutoFlush = $true
        $this.Names = $names
        $this.Source = $source
        $this.Loops = $loops
    }

    [void] Send([string] $name, [object[]] $fields) {
        $escaped = foreach ($field in $fields) {
            "$field".Replace('\', '\\').Replace("`t", '\t').Replace("`n", '\n').Replace("`r", '\r')
        }
        $this.Calls.Write((@("@$name") + $escaped) -join "`t")
        $this.Calls.Write("`n")
    }

    # A breakpoint on this line was reached, in the code described by stack.
    # variables holds the variables that the running code sees, for each name in main.ps1.
    [void] Reach([int] $line, [object[]] $stack, [object[]] $variables) {
        if ($this.Stopped) { return }
        $depth = $stack.Count
        $invocation = $stack[1].InvocationInfo

        while ($this.Scopes.Count -gt 0 -and $this.Scopes[-1].Depth -gt $depth) { $this.Scopes.RemoveAt($this.Scopes.Count - 1) }
        $scope = if ($this.Scopes.Count -gt 0) { $this.Scopes[-1] }
        if ($scope -and $scope.Depth -eq $depth -and -not [object]::ReferenceEquals($scope.Invocation, $invocation)) {
            # The code that was running here has returned, and this is another
            # call of it. The variables it shares with this call, as a
            # ForEach-Object block shares the program's, changed on its line.
            $this.SendChanges($scope.Line, $variables, $true)
            $this.Scopes.RemoveAt($this.Scopes.Count - 1)
            $scope = $null
        }
        if ($scope -and $scope.Depth -eq $depth) {
            $loop = $this.Loops[$line]
            if ($loop -and $scope.Line -ge $line -and $scope.Line -le $loop.End) {
                # The loop's body has started over, after its loop line set its variables.
                $this.SendChanges($scope.Line, @($variables | Where-Object { $_.Name -notin $loop.Names }), $false)
                $this.Send('line_started', @($loop.Line))
                $scope.Line = $loop.Line
            }
            $this.SendChanges($scope.Line, $variables, $false)
        } else {
            # A function's parameters are sent at its next line, as set by its first.
            $scope = @{ Depth = $depth; Invocation = $invocation; Line = $null }
            $this.Scopes.Add($scope)
        }

        # PowerShell also stops on a line that only closes or opens a block,
        # such as a function's last `}` or `} else {`. Its changes are sent,
        # but the line isn't.
        if ($line -le $this.Source.Count -and $this.Source[$line - 1] -match '^[\s{}()]*(else|try|finally|do)?[\s{}()]*$') { return }

        $this.Lines += 1
        if ($this.Lines -gt [TraceLines]::LineLimit) {
            $this.Stopped = $true
            Get-PSBreakpoint | Remove-PSBreakpoint
            $this.Send('lines_stopped', @($line))
            return
        }
        if ($scope.Line -ne $line) { $this.Send('line_started', @($line)) }
        $scope.Line = $line
    }

    # The program has ended without an error, so its last line's changes are sent.
    [void] Finish([object[]] $variables) {
        if ($this.Stopped -or $this.Scopes.Count -eq 0) { return }
        $this.SendChanges($this.Scopes[0].Line, $variables, $false)
    }

    [void] SendChanges([object] $line, [object[]] $variables, [bool] $seenOnly) {
        foreach ($variable in $variables) {
            if ($null -eq $variable) { continue }
            $held = $null
            $seen = $this.Values.TryGetValue($variable, [ref] $held)
            if ($seenOnly -and -not $seen) { continue }
            $value = [TraceLines]::Show($variable.Value, 0)
            if ($value.Length -gt [TraceLines]::ValueLimit) { $value = $value.Substring(0, [TraceLines]::ValueLimit) }
            if ($seen -and $held -eq $value) { continue }
            if ($null -ne $line) { $this.Send('variable_changed', @($line, $variable.Name, $value)) }
            $this.Values[$variable] = $value
        }
    }

    # Writes a value as PowerShell code would write it.
    static [string] Show([object] $value, [int] $depth) {
        if ($null -eq $value) { return '$null' }
        if ($value -is [bool]) { return '$' + "$value".ToLower() }
        if ($value -is [string] -or $value -is [char]) { return "'" + "$value".Replace("'", "''") + "'" }
        if ($depth -gt 2) { return '...' }
        if ($value -is [System.Collections.IDictionary]) {
            $pairs = foreach ($key in @($value.Keys) | Select-Object -First 30) { "$key = $([TraceLines]::Show($value[$key], $depth + 1))" }
            return '@{' + ($pairs -join '; ') + '}'
        }
        if ($value -is [System.Collections.IList]) {
            $items = foreach ($item in @($value) | Select-Object -First 30) { [TraceLines]::Show($item, $depth + 1) }
            return '@(' + ($items -join ', ') + ')'
        }
        return "$value"
    }
}

# The set-up runs in its own scope, so that main.ps1 sees none of its variables.
& {
    $path = Join-Path (Get-Location) 'main.ps1'
    $tokens = $null
    $problems = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref] $tokens, [ref] $problems)

    # A file that doesn't parse runs nothing. Dot-sourcing it raises its error,
    # which stops this file as it would stop `pwsh -File main.ps1`.
    if ($problems.Count -gt 0) { $global:ErrorActionPreference = 'Stop' }
    if ($env:INTEROP_CALLS -and $problems.Count -eq 0) {
        # The variables are the names main.ps1 uses, apart from the ones PowerShell sets itself.
        $automatic = 'true', 'false', 'null', '_', 'PSItem', 'args', 'input', 'this', 'foreach', 'switch', 'Matches',
            'PSScriptRoot', 'PSCommandPath', 'MyInvocation', 'PSBoundParameters', 'LASTEXITCODE', 'Error'
        $names = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) |
            Where-Object { -not $_.VariablePath.IsDriveQualified -or $_.VariablePath.IsScript -or $_.VariablePath.IsGlobal -or $_.VariablePath.IsLocal } |
            ForEach-Object { $_.VariablePath.UserPath -replace '^(script|global|local|private):', '' } |
            Where-Object { $_ -notin $automatic } |
            Sort-Object -Unique
        $loops = @{}
        $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.LoopStatementAst] }, $true) | ForEach-Object {
            $first = @($_.Body.Statements)[0]
            if ($_ -is [System.Management.Automation.Language.ForEachStatementAst]) {
                $set = @($_.Variable)
            } elseif ($_ -is [System.Management.Automation.Language.ForStatementAst] -and $_.Iterator) {
                $set = $_.Iterator.FindAll({ $args[0] -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
            } else {
                return
            }
            if ($first -and $first.Extent.StartLineNumber -gt $_.Extent.StartLineNumber) {
                $loops[$first.Extent.StartLineNumber] = @{
                    Line = $_.Extent.StartLineNumber
                    End = $_.Extent.EndLineNumber
                    Names = @($set | ForEach-Object { $_.VariablePath.UserPath -replace '^(script|global|local|private):', '' })
                }
            }
        }
        $global:__TraceLines = [TraceLines]::new($env:INTEROP_CALLS, @($names), @(Get-Content $path), $loops)

        # The action runs in a scope of its own inside the code that reached the
        # line, so it sees the variables that code sees. Its only variable is
        # `$__name`, because a variable of its own would hide the program's.
        # The cmdlets Get-Variable and Get-PSCallStack would take ten times as long.
        $null = Set-PSBreakpoint -Script $path -Line (1..[Math]::Max(1, $global:__TraceLines.Source.Count)) -Action {
            $global:__TraceLines.Reach(
                $_.Line,
                @([runspace]::DefaultRunspace.Debugger.GetCallStack()),
                @(foreach ($__name in $global:__TraceLines.Names) { $ExecutionContext.SessionState.PSVariable.Get($__name) }))
        }
    }
}

$global:LASTEXITCODE = 0

# Dot-sourcing runs main.ps1 in this file's scope, so its variables are still
# here when it ends. An `exit` in main.ps1 comes back here with its exit code.
. "$PWD/main.ps1"

if ($global:__TraceLines) {
    $global:__TraceLines.Finish(@(foreach ($__name in $global:__TraceLines.Names) { $ExecutionContext.SessionState.PSVariable.Get($__name) }))
}
exit $LASTEXITCODE
