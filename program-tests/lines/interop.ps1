$script:InteropCalls = [System.IO.StreamWriter]::new($env:INTEROP_CALLS)
$script:InteropReplies = [System.IO.StreamReader]::new($env:INTEROP_REPLIES)

function ExecInterop([string] $name) {
    $line = 0
    foreach ($frame in Get-PSCallStack) {
        if ($frame.ScriptName -and (Split-Path -Leaf $frame.ScriptName) -eq 'main.ps1') {
            $line = $frame.ScriptLineNumber
            break
        }
    }
    $fields = @($name, $line) + @($args | ForEach-Object { if ($_ -is [bool]) { "$_".ToLower() } else { [string] $_ } })
    $script:InteropCalls.Write(($fields -join "`t") + "`n")
    $script:InteropCalls.Flush()

    $status, $value = "$($script:InteropReplies.ReadLine())".Split("`t", 2)
    # [Environment]::Exit stops the program at once, where `exit` would still run a `finally` block.
    if ($status -eq 'done') { [Environment]::Exit(0) }
    if ($status -ne 'ok') { [Environment]::Exit(1) }
    "$value"
}

# PowerShell prints most errors and carries on.
# This stops the program at its first error, so that the error is the last thing that happened.
$ErrorActionPreference = 'Stop'

$null = ExecInterop 'program_started'
