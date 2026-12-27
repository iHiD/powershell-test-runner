. $PSScriptRoot/interop.ps1

# PowerShell runs an alias before a function with the same name, and `move` is its alias for `Move-Item`.
Remove-Item -Path 'Alias:move', 'Alias:turn-left', 'Alias:turn-right', 'Alias:can-move' -Force -ErrorAction Ignore

# Moves the character one cell forward.
function move {
    $null = ExecInterop 'move'
}

# Turns the character 90 degrees to its left.
function turn-left {
    $null = ExecInterop 'turn_left'
}

# Turns the character 90 degrees to its right.
function turn-right {
    $null = ExecInterop 'turn_right'
}

# Says whether the cell ahead of the character is free.
function can-move {
    (ExecInterop 'can_move') -eq 'true'
}
